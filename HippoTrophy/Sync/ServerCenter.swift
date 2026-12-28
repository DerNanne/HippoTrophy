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
        didSet {
            defaults.set(try? JSONEncoder().encode(state), forKey: Self.stateKey)
            if state.isSignedOut != oldValue.isSignedOut { isReminderClosed = false }
        }
    }
    /// What the last run stopped for.
    private(set) var question: SyncRun.Question? {
        didSet { if question != oldValue { isReminderClosed = false } }
    }
    /// What came from other devices.
    private(set) var notice: SyncNotice?
    /// Why taking something back did not work.
    private(set) var undoProblem: ServerProblem?
    /// What kept the last run from getting through; nil where it did, or only
    /// waits.
    private(set) var lastProblem: ServerProblem?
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
    /// Reads the notice of before the launch.
    @ObservationIgnored private var showing: Task<Void, Never>?

    /// Not a `SettingsKey`: this is state, not a setting.
    static let stateKey = "serverState"

    init(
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
        if let text = defaults.string(forKey: SettingsKey.server), let user = defaults.string(forKey: SettingsKey.serverUser),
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
        showing = Task {
            await engine.loadNoticeAside()
            if self.engine === engine { notice = engine.notice }
        }
    }

    /// Waits until what came before the launch is shown; for tests.
    func shown() async { await showing?.value }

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
        (notice, undoProblem, lastProblem) = (nil, nil, nil)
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
        lastProblem = nil
        switch outcome {
        case .synced:
            state.lastSync = now()
            state.lastError = nil
            settleExtraValues()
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

    /// Only now that this device holds what the others do: they come to the
    /// same, and what it changes here goes to them with the next run.
    /// Where the user began something meanwhile, a run after that does it.
    private func settleExtraValues() {
        guard let context, !isResting else {
            if ExtraValues.areDue(defaults: defaults), !isTraining() { goOnOnceFree() }
            return
        }
        if (try? ExtraValues.settleIfDue(in: context, defaults: defaults)) == true { isDue = true }
    }

    private func failed(_ problem: ServerProblem) {
        if problem == .signedOut { state.isSignedOut = true }
        state.lastError = problem.localizedDescription
        lastProblem = problem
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
    func remindAgain() { isReminderClosed = false }

    /// Takes back one item of the notice, or all that came, and brings that
    /// to the other devices.
    /// - Parameter evenIfChanged: also where the item was changed here since.
    func undo(_ item: SyncRecord? = nil, evenIfChanged: Bool = false) async {
        while let running { await running.value }
        guard isOn, context != nil else { return }
        undoProblem = nil
        let task = Task {
            defer { running = nil }
            do {
                guard let engine = try currentEngine() else { return }
                _ = try await engine.undo(item, evenIfChanged: evenIfChanged) { [unowned self] in
                    if isTraining() { throw ServerProblem.workoutRuns }
                    if isHeld() { throw ServerProblem.pageIsOpen }
                }
                guard !Task.isCancelled else { return }
                notice = engine.notice
                await tellHealth()
            } catch {
                if !Task.isCancelled { undoProblem = .from(error) }
            }
        }
        running = task
        await task.value
        await sync()
    }

    /// Where its file cannot be written, the notice is right until the app
    /// ends all the same.
    private func withNotice(_ change: (SyncRun) throws -> Void) {
        guard let engine = try? currentEngine() else { return }
        try? change(engine)
        notice = engine.notice
    }

    // MARK: Apple Health

    /// Entries of this iPhone's go along with workouts changed on another
    /// device. One deleted there keeps its entry until the user, asked in the
    /// notice, says otherwise. Where nobody can look whether there is one,
    /// the next run asks again.
    private func tellHealth() async {
        guard health.isOn, let engine, !engine.healthNews.isEmpty else { return }
        let news = engine.healthNews
        let sessions = workouts(news.changed.union(news.again).union(news.deleted))
        health.follow(sessions.filter { news.changed.contains(SyncID($0.id)) })
        sessions.filter { news.again.contains(SyncID($0.id)) }.forEach(health.add)

        let deleted = Set(news.deleted.map(\.uuid)).subtracting(sessions.map(\.id))
        let left = await health.lookUp(deleted)
        // Disconnected meanwhile: then nobody is asked.
        guard isOn, self.engine === engine else { return }
        if let left {
            health.forget(deleted)
            withNotice { try $0.foundInHealth(Set(left.map(SyncID.init))) }
        }
        try? engine.heardInHealth(left == nil ? news.withoutDeleted : news)
    }

    private func workouts(_ ids: Set<SyncID>) -> [WorkoutSession] {
        guard !ids.isEmpty else { return [] }
        return ((try? context?.fetch(FetchDescriptor(predicate: WorkoutSession.trained))) ?? []).filter { ids.contains(SyncID($0.id)) }
    }

    /// The answer in the notice: out of Apple Health too. Not one that is
    /// back by now, whatever brought it.
    func removeFromHealth() {
        guard let left = notice?.leftInHealth, !left.isEmpty else { return }
        let gone = left.subtracting(workouts(left).map { SyncID($0.id) })
        health.remove(Set(gone.map(\.uuid)))
        withNotice { try $0.tookOutOfHealth(gone) }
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
            brings: { [defaults] in ExtraValues.setDue(true, defaults: defaults) }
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
