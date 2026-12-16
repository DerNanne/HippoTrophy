import Foundation
import Observation
import SwiftData
import UIKit

/// The sync with the user's own HippoTrophy server, for the whole app:
/// whether there is one, what the last run came to, what it waits for, and
/// the one run at a time. `SyncRun` does the work. Without a server it does
/// nothing at all.
///
/// Beside it, `SyncCenter` puts a backup on a WebDAV server. Neither knows of
/// the other.
@MainActor
@Observable
final class ServerCenter {
    static let shared = ServerCenter(
        defaults: .standard, token: .serverToken, device: .device,
        folder: .applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)
    )

    /// Whether the settings offer it. Only in development builds, until the
    /// rest of it is there: the server and its web app are not published yet.
    #if DEBUG
    static let isOffered = true
    #else
    static let isOffered = false
    #endif

    struct Connection: Equatable {
        let address: ServerAddress
        let user: String
    }

    /// What a run stopped for.
    enum Question: Equatable {
        /// This device and the server both have data, and one of them has to
        /// give way.
        case whoseData(here: SyncStand, onServer: SyncStand)
        /// A lot would be deleted.
        case deletions(DeletionBrake.Deletions, here: DeletionList, onServer: DeletionList)
    }

    struct State: Codable, Equatable {
        /// When both last held the same.
        var lastSync: Date?
        var lastError: String?
        /// The server does not know this device, or not any more.
        var isSignedOut = false
    }

    private(set) var connection: Connection?
    private(set) var state: State {
        didSet { defaults.set(try? JSONEncoder().encode(state), forKey: Self.stateKey) }
    }
    private(set) var question: Question?
    private var running: Task<Void, Never>?

    var isOn: Bool { connection != nil }
    var isSyncing: Bool { running != nil }
    var waitsForUser: Bool { isOn && (question != nil || state.isSignedOut) }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let token: KeychainEntry
    @ObservationIgnored private let device: KeychainEntry
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let isTraining: @MainActor () -> Bool
    @ObservationIgnored private let isEditing: @MainActor () -> Bool
    @ObservationIgnored private let build: Int
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var engine: SyncRun?
    /// Asked for while a run was going on: what came up since is for the next.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var waiting: Task<Void, Never>?

    /// Not a `SettingsKey`: this is state, not a setting.
    static let stateKey = "serverState"

    init(
        defaults: UserDefaults,
        token: KeychainEntry,
        device: KeychainEntry,
        folder: URL,
        session: URLSession = .forServer,
        isTraining: @escaping @MainActor () -> Bool = { RunningWorkoutCenter.shared.running != nil },
        isEditing: @escaping @MainActor () -> Bool = { OpenEdits.shared.areThere },
        build: Int = Bundle.main.buildNumber,
        now: @escaping () -> Date = { .now },
        pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.defaults = defaults
        self.token = token
        self.device = device
        self.folder = folder
        self.session = session
        self.isTraining = isTraining
        self.isEditing = isEditing
        self.build = build
        self.now = now
        self.pause = pause
        state = defaults.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        if let text = defaults.string(forKey: SettingsKey.server), let user = defaults.string(forKey: SettingsKey.serverUser),
           case .success(let address) = ServerAddress.parse(text, allowsLoopback: true) {
            connection = Connection(address: address, user: user)
        }
    }

    /// The first thing after the store is open, before anything else writes
    /// into it: a run the end of the app broke off is brought in order.
    func start(with container: ModelContainer) {
        context = container.mainContext
        guard isOn else { return }
        try? currentEngine()?.recover()
    }

    // MARK: - Connecting

    /// Finds out whether there is a HippoTrophy server before the password
    /// goes anywhere. What is kept is what the server gives for it.
    func connect(address text: String, user: String, password: String) async -> ServerProblem? {
        do {
            let address = try ServerAddress.parse(text, allowsLoopback: true).get()
            let login = try await signIn(at: address, user: user, password: password)
            // Of an earlier connection nothing may be left: it would be taken
            // for what this device knows of this server.
            try SyncFiles(folder: folder).dropAll()
            try token.write(login.token)
            defaults.set(address.url.absoluteString, forKey: SettingsKey.server)
            defaults.set(login.user, forKey: SettingsKey.serverUser)
            (state, question, engine) = (State(), nil, nil)
            connection = Connection(address: address, user: login.user)
            return nil
        } catch {
            return .from(error)
        }
    }

    /// Goes on where it stopped: everything the sync remembers stays.
    func signInAgain(password: String) async -> ServerProblem? {
        guard let connection else { return nil }
        do {
            let login = try await signIn(at: connection.address, user: connection.user, password: password)
            try token.write(login.token)
            engine = nil
            state.isSignedOut = false
            state.lastError = nil
            return nil
        } catch {
            return .from(error)
        }
    }

    private func signIn(at address: ServerAddress, user: String, password: String) async throws -> ServerClient.Login {
        let client = ServerClient(address: address, session: session)
        try await client.check()
        return try await client.signIn(user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
    }

    /// Forgets the server. What is here stays here, and what is there, there.
    func disconnect() async {
        waiting?.cancel()
        waiting = nil
        isDue = false
        running?.cancel()
        await running?.value
        guard let connection else { return }
        let client = ServerClient(address: connection.address, token: try? token.read(), session: session)
        self.connection = nil
        (state, question, engine) = (State(), nil, nil)
        try? token.write(nil)
        try? SyncFiles(folder: folder).dropAll()
        for key in [SettingsKey.server, SettingsKey.serverUser, Self.stateKey] { defaults.removeObject(forKey: key) }
        // Where it cannot be reached it forgets this device in its own time.
        if client.token != nil { Task { try? await client.signOut() } }
    }

    // MARK: - When

    /// A workout is over, something was brought in, or the app goes away:
    /// notes what changed, at about the time it did, and goes to the server.
    /// The app gets a while for that after it left the screen.
    func syncAfterChanges() {
        guard isOn, context != nil else { return }
        let application = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = application.beginBackgroundTask(withName: "HippoTrophy server sync") {
            application.endBackgroundTask(task)
            task = .invalid
        }
        // Where this fails, the next run finds the changes all the same.
        if !isResting { try? currentEngine()?.stamp() }
        Task {
            await sync()
            if task != .invalid { application.endBackgroundTask(task) }
        }
    }

    /// The app is back, and other devices may have written since.
    func syncWhatCame() {
        guard isOn, context != nil else { return }
        Task { await sync() }
    }

    /// One run, or the next one where one is going on already.
    /// - Parameter choice: the answer to `whoseData`.
    func sync(choosing choice: SyncAnchor.Choice? = nil) async {
        while let running {
            // An answer is for a run of its own; anything else goes along.
            guard choice != nil else {
                isDue = true
                return
            }
            await running.value
        }
        guard isOn, context != nil, !state.isSignedOut else { return }
        let task = Task {
            var choice = choice
            repeat {
                isDue = false
                await run(choosing: choice)
                choice = nil
            } while isDue && !Task.isCancelled && !state.isSignedOut
            running = nil
        }
        running = task
        await task.value
    }

    /// The user's answer to `deletions`.
    func answer(_ deletions: DeletionBrake.Deletions, deletes: Bool) async {
        await running?.value
        do {
            guard let engine = try currentEngine() else { return }
            if deletes { try engine.confirm(deletions) } else { try engine.refuse(deletions) }
        } catch {
            return failed(.from(error))
        }
        question = nil
        await sync()
    }

    // MARK: - One run

    private var isResting: Bool { isTraining() || isEditing() }

    private func run(choosing choice: SyncAnchor.Choice?) async {
        do {
            guard let engine = try currentEngine() else { return }
            guard try token.read() != nil else { throw ServerProblem.signedOut }
            let outcome = try await engine.run(choosing: choice)
            // Disconnected meanwhile: nobody is asking any more.
            guard !Task.isCancelled else { return }
            took(outcome, engine)
        } catch {
            guard !Task.isCancelled else { return }
            failed(.from(error))
        }
    }

    private func took(_ outcome: SyncRun.Outcome, _ engine: SyncRun) {
        switch outcome {
        case .synced:
            question = nil
            state.lastSync = now()
            state.lastError = nil
        case .resting:
            // After a workout the app asks for a run by itself.
            if !isTraining() { goOnOnceFree() }
        case .needsChoice:
            question = engine.stands.map { .whoseData(here: $0.here, onServer: $0.onServer) }
            state.lastError = nil
        case .needsConfirmation(let deletions):
            let lists = engine.lists(of: deletions)
            question = .deletions(deletions, here: lists.here, onServer: lists.onServer)
            state.lastError = nil
        case .needsUpdate:
            failed(.appTooOld)
        case .later:
            failed(.busy)
        case .alreadyRunning:
            isDue = true
        }
    }

    private func failed(_ problem: ServerProblem) {
        if problem == .signedOut { state.isSignedOut = true }
        state.lastError = problem.localizedDescription
    }

    /// Looks now and then whether the user is done with what they have open,
    /// and runs then. Nothing tells when the last sheet is gone.
    private func goOnOnceFree() {
        guard waiting == nil else { return }
        waiting = Task {
            while !Task.isCancelled, isEditing(), !isTraining() {
                do { try await pause(.seconds(2)) } catch { break }
            }
            guard !Task.isCancelled else { return }
            waiting = nil
            await sync()
        }
    }

    // MARK: - What a run needs

    private func currentEngine() throws -> SyncRun? {
        if let engine { return engine }
        guard let context, let connection else { return nil }
        let engine = SyncRun(
            context: context,
            server: ServerClient(address: connection.address, token: try token.read(), session: session),
            files: SyncFiles(folder: folder),
            device: try deviceID(),
            build: build,
            isResting: { [unowned self] in isResting },
            withHealthData: { [defaults] in defaults.object(forKey: SettingsKey.syncsHealthData) as? Bool ?? true },
            now: now
        )
        self.engine = engine
        return engine
    }

    /// Made once for this iPhone, and not for one set up from its backup.
    /// Where the keychain is still locked this fails, and nothing is made.
    private func deviceID() throws -> SyncID {
        if let known = try device.read().flatMap({ SyncID($0) }) { return known }
        let new = SyncID(UUID())
        try device.write(new.description)
        return new
    }
}
