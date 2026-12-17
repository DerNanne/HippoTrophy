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
    /// What the last run stopped for.
    private(set) var question: SyncRun.Question? {
        didSet { if question != oldValue { isReminderClosed = false } }
    }
    /// What came from other devices.
    private(set) var notice: SyncNotice?
    /// Why taking something back did not work.
    private(set) var undoProblem: ServerProblem?
    private var isReminderClosed = false
    private var running: Task<Void, Never>?

    var isOn: Bool { connection != nil }
    var isSyncing: Bool { running != nil }
    var waitsForUser: Bool { isOn && (question != nil || state.isSignedOut) }

    /// What the app says over the tab bar of what it waits for, until it is
    /// answered or closed: nothing is synced meanwhile.
    var reminder: String? {
        guard isOn, !isReminderClosed else { return nil }
        if state.isSignedOut { return "The server no longer knows this iPhone. Sign in again to go on syncing." }
        return switch question {
        case .whoseData: "This iPhone and the server both have data. Choose which of the two stands."
        case .deletions: "A lot would be deleted. Nothing is synced until you say whether it may."
        case nil: nil
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let token: KeychainEntry
    @ObservationIgnored private let device: KeychainEntry
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let health: HealthKeeper
    @ObservationIgnored private let isTraining: @MainActor () -> Bool
    @ObservationIgnored private let isEditing: @MainActor () -> Bool
    @ObservationIgnored private let isHeld: @MainActor () -> Bool
    @ObservationIgnored private let build: Int
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var engine: SyncRun?
    /// Asked for while a run was going on: what came up since is for the next.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// News Apple Health has yet to hear of.
    @ObservationIgnored private var newsForHealth: [SyncNews] = []

    /// Not a `SettingsKey`: this is state, not a setting.
    static let stateKey = "serverState"

    /// - Parameter isOffered: where it is not, it rests, whatever an earlier
    ///   build left: its page is not there to answer it or turn it off.
    init(
        isOffered: Bool = ServerCenter.isOffered,
        defaults: UserDefaults,
        token: KeychainEntry,
        device: KeychainEntry,
        folder: URL,
        session: URLSession = .forServer,
        health: HealthKeeper = .shared,
        isTraining: @escaping @MainActor () -> Bool = { RunningWorkoutCenter.shared.running != nil },
        isEditing: @escaping @MainActor () -> Bool = { OpenEdits.shared.areThere },
        isHeld: @escaping @MainActor () -> Bool = { OpenEdits.shared.isHeld },
        build: Int = Bundle.main.buildNumber,
        now: @escaping () -> Date = { .now },
        pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.defaults = defaults
        self.token = token
        self.device = device
        self.folder = folder
        self.session = session
        self.health = health
        self.isTraining = isTraining
        self.isEditing = isEditing
        self.isHeld = isHeld
        self.build = build
        self.now = now
        self.pause = pause
        state = defaults.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        if isOffered, let text = defaults.string(forKey: SettingsKey.server), let user = defaults.string(forKey: SettingsKey.serverUser),
           case .success(let address) = ServerAddress.parse(text, allowsLoopback: true) {
            connection = Connection(address: address, user: user)
        }
    }

    /// The first thing after the store is open, before anything else writes
    /// into it: a run the end of the app broke off is brought in order.
    func start(with container: ModelContainer) {
        context = container.mainContext
        guard isOn, let engine = try? currentEngine() else { return }
        try? engine.recover()
        notice = engine.notice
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
            forget()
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
            // What was asked is asked again, over what is there by then.
            (question, engine) = (nil, nil)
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
        forget()
        try? token.write(nil)
        try? SyncFiles(folder: folder).dropAll()
        for key in [SettingsKey.server, SettingsKey.serverUser, Self.stateKey] { defaults.removeObject(forKey: key) }
        // Where it cannot be reached it forgets this device in its own time.
        if client.token != nil { Task { try? await client.signOut() } }
    }

    private func forget() {
        (state, question, engine) = (State(), nil, nil)
        (notice, undoProblem, newsForHealth) = (nil, nil, [])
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

    /// One run, or the next one where one is going on already. Back once
    /// that is over, whoever asked for it.
    /// - Parameter choice: the answer to `whoseData`.
    func sync(choosing choice: SyncAnchor.Choice? = nil) async {
        while let running {
            // An answer is for a run of its own; anything else goes along.
            if choice == nil { isDue = true }
            await running.value
            if choice == nil { return }
        }
        guard isOn, context != nil, !state.isSignedOut else { return }
        let task = Task {
            var choice = choice
            repeat {
                isDue = false
                await run(choosing: choice)
                await tellHealth()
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
            // Wherever it ends, it knows what is still to be answered.
            defer { if !Task.isCancelled { (question, notice) = (engine.question, engine.notice) } }
            let outcome = try await engine.run(choosing: choice)
            // Disconnected meanwhile: nobody is asking any more.
            guard !Task.isCancelled else { return }
            took(outcome)
        } catch {
            guard !Task.isCancelled else { return }
            failed(.from(error))
        }
    }

    private func took(_ outcome: SyncRun.Outcome) {
        switch outcome {
        case .synced:
            state.lastSync = now()
            state.lastError = nil
        case .resting:
            // After a workout the app asks for a run by itself.
            if !isTraining() { goOnOnceFree() }
        case .needsChoice, .needsConfirmation:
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

    // MARK: - The notice

    /// The user has read it. It can still be looked up in the settings.
    func closeNotice() {
        undoProblem = nil
        withNotice { try $0.closeNotice() }
    }

    func closeReminder() { isReminderClosed = true }

    /// Takes back one item of the notice, or all that came, and brings that
    /// to the other devices.
    /// - Parameter evenIfChanged: also where the item was changed here since.
    func undo(_ item: SyncRecord? = nil, evenIfChanged: Bool = false) async {
        while let running { await running.value }
        guard isOn, context != nil else { return }
        undoProblem = isTraining() ? .workoutRuns : isHeld() ? .pageIsOpen : nil
        guard undoProblem == nil else { return }
        let task = Task {
            defer { running = nil }
            do {
                let removed = notice?.removedFromHealth ?? []
                guard let engine = try currentEngine(), let undo = try await engine.undo(item, evenIfChanged: evenIfChanged) else { return }
                notice = engine.notice
                followInHealth(undo.workouts { _, isNow in isNow }, addingAgain: removed)
            } catch {
                if !Task.isCancelled { undoProblem = .from(error) }
            }
        }
        running = task
        await task.value
        await sync()
    }

    private func withNotice(_ change: (SyncRun) throws -> Void) {
        guard let engine = try? currentEngine() else { return }
        do {
            try change(engine)
        } catch {
            undoProblem = .from(error)
        }
        notice = engine.notice
    }

    // MARK: Apple Health

    /// Entries of this iPhone's go along with workouts changed on another
    /// device. One deleted there keeps its entry until the user, asked in the
    /// notice, says otherwise.
    private func tellHealth() async {
        let news = newsForHealth
        newsForHealth = []
        guard !news.isEmpty else { return }
        followInHealth(news.reduce(into: []) { $0.formUnion($1.workouts { $0 && $1 }) })
        let deleted = news.reduce(into: Set<UUID>()) { $0.formUnion($1.workouts { $0 && !$1 }) }
        let left = await health.inHealth(deleted)
        health.forget(deleted)
        // Disconnected meanwhile, or closed: then nobody is asked.
        if !left.isEmpty, isOn { withNotice { try $0.foundInHealth(Set(left.map(SyncID.init))) } }
    }

    private func followInHealth(_ workouts: Set<UUID>, addingAgain removed: Set<SyncID> = []) {
        guard !workouts.isEmpty else { return }
        let sessions = ((try? context?.fetch(FetchDescriptor(predicate: WorkoutSession.trained))) ?? []).filter { workouts.contains($0.id) }
        health.follow(sessions)
        sessions.filter { removed.contains(SyncID($0.id)) }.forEach(health.add)
    }

    /// The answer in the notice: out of Apple Health too.
    func removeFromHealth() {
        guard let left = notice?.leftInHealth, !left.isEmpty else { return }
        health.remove(Set(left.map(\.uuid)))
        withNotice { try $0.tookOutOfHealth() }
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
            now: now,
            tell: { [unowned self] in newsForHealth.append($0) }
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
