import Foundation
import HealthKit
import Observation
import SwiftData
import WatchConnectivity

/// The iPhone's end of the connection to the watch: tells it the templates and
/// the workout whenever the store changes, and carries out what comes back.
/// Without a watch with the app on it, it does nothing.
@MainActor
@Observable
final class WatchLink: NSObject {
    static let shared = WatchLink()

    /// Whether there is a watch to set anything for. False until the
    /// connection is up, a moment after the app starts.
    private(set) var isPaired = false
    /// The app the watch ran when it last had a word; nil before it did.
    private(set) var watchBuild: AppBuild?

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    /// The last word to the watch, whichever way it went.
    @ObservationIgnored private var lastContext: WatchContext?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private static let appliedKey = "watchAppliedOperations"
    private static let workoutKey = "watchWorkoutID"
    /// How long the store is left to settle before the watch hears of it.
    private static let settling: Duration = .seconds(1)
    /// How many workouts are remembered as taken in. A repeat from further
    /// back than this can no longer be on its way.
    private static let rememberedWorkouts = 20
    /// A message takes about 65 KB.
    private static let largestReply = 60_000

    /// The last operation taken in per workout. State, not a setting, and like
    /// the workout being trained nothing a backup carries.
    private var applied: [UUID: Int] {
        get {
            defaults.data(forKey: Self.appliedKey)
                .flatMap { try? JSONDecoder().decode([UUID: Int].self, from: $0) } ?? [:]
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.appliedKey)
        }
    }

    /// The workout the watch started and has not ended.
    private var watchWorkoutID: UUID? {
        get { defaults.string(forKey: Self.workoutKey).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Self.workoutKey) }
    }

    func start(with container: ModelContainer) {
        guard WCSession.isSupported() else { return }
        self.container = container
        // The settings the watch goes by are in the defaults, and what is being
        // trained too. Telling the watch writes to neither, so this settles.
        for name in [ModelContext.didSave, UserDefaults.didChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedulePublish() }
            }
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// A workout was started here: the watch app opens on it and measures. A
    /// watch out of reach, or on its charger, is left alone, and the workout
    /// goes on without.
    func openWatchAppToMeasure() {
        guard let container, isPaired, HealthAccess.isAvailable,
              defaults.bool(forKey: SettingsKey.measuresHeartRate),
              let id = RunningWorkoutCenter.shared.running?.sessionID
        else { return }
        // Now rather than when the store has settled: the watch is waiting.
        publish()
        let context = container.mainContext
        let kind = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first?.kind()) ?? .strength
        Task { try? await HealthAccess.store.startWatchApp(toHandle: HealthAccess.configuration(for: kind)) }
    }

    func schedulePublish() {
        publishTask?.cancel()
        publishTask = Task {
            try? await Task.sleep(for: Self.settling)
            guard !Task.isCancelled else { return }
            publish()
        }
    }

    /// Whether the watch app is installed is not asked: the answer was seen to
    /// turn wrong while the app ran, and with no watch app this only fails.
    private func publish() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, let context = watchContext() else { return }
        // Too large is the one way this fails. The history is what can wait,
        // and without it too, the watch goes on with what it has.
        for context in [context, context.withoutHistory] {
            guard let data = try? WatchWire.encode(context) else { continue }
            if (try? session.updateApplicationContext([WatchWire.contextKey: data])) != nil { return }
        }
    }

    private func watchContext() -> WatchContext? {
        guard let container else { return nil }
        let builder = WatchContextBuilder(context: container.mainContext, defaults: defaults)
        let made = try? builder.make(
            running: RunningWorkoutCenter.shared.running,
            watchWorkoutID: watchWorkoutID,
            applied: applied,
            endings: RunningWorkoutCenter.shared.endings
        )
        guard let context = made?.dated(.now, after: lastContext) else { return nil }
        lastContext = context
        return context
    }

    /// What fits into a message: without the history if need be, which then
    /// comes with the application context.
    private func replyData() -> Data? {
        guard let context = watchContext() else { return nil }
        return [context, context.withoutHistory].lazy
            .compactMap { try? WatchWire.encode($0) }
            .first { $0.count < Self.largestReply }
    }

    private func receive(_ data: Data) {
        guard let container, let operations = try? WatchWire.decode([WatchOp].self, from: data) else { return }
        let context = container.mainContext
        let carriedOut = WatchOperations(context: context, running: .shared) { session in
            Task {
                try? await Task.sleep(for: .seconds(1))
                context.delete(session)
                try? context.save()
            }
        }
        let before = RunningWorkoutCenter.shared.running
        guard let nowApplied = carriedOut.apply(operations, after: applied) else { return }
        var bringsMeasurement = false
        for op in operations {
            switch op.kind {
            case .start: watchWorkoutID = op.workoutID
            case .finish, .finishIdle, .discard: if watchWorkoutID == op.workoutID { watchWorkoutID = nil }
            case .heartRate:
                bringsMeasurement = true
                HealthKeeper.shared.measured(op.workoutID)
            case .energy:
                bringsMeasurement = true
            case .update(let set):
                // Training went on over there, and what counts up here would
                // not end.
                if set.isDone, let doneAt = set.doneAt, let rest = RestTimerCenter.shared.timer, doneAt > rest.startedAt {
                    RestTimerCenter.shared.stopCountingUp()
                }
            case .addSet, .switchScale, .goOn, .measureHeartRate: break
            }
        }
        // The ones still open stay; of the rest, the newest.
        let kept = nowApplied.sorted { $0.value > $1.value }.prefix(Self.rememberedWorkouts)
        applied = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        // After the save, which counts as a change made here.
        let ofRunning = operations.filter { RunningWorkoutCenter.shared.isRunning($0.workoutID) }
        if ofRunning.contains(where: { $0.isMeasurement != true }) {
            RunningWorkoutCenter.shared.touch(onWatch: true)
        } else if !ofRunning.isEmpty, let before, let at = before.lastActivityAt {
            // Nobody did anything: the training goes on where it did.
            RunningWorkoutCenter.shared.touch(at: at, onWatch: before.lastActivityOnWatch ?? false)
        }
        // Finished on the iPhone, the workout went to the server before the
        // watch had handed over what it measured.
        if bringsMeasurement, RunningWorkoutCenter.shared.running == nil {
            SyncCenter.shared.syncInBackground(.automatic, in: context)
            ServerCenter.shared.syncAfterChanges()
        }
        schedulePublish()
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in watchStateChanged() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch was paired: go on with that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in watchStateChanged() }
    }

    private func watchStateChanged() {
        isPaired = WCSession.default.activationState == .activated && WCSession.default.isPaired
        readBuild(from: WCSession.default.receivedApplicationContext[WatchWire.buildKey] as? Data)
        schedulePublish()
    }

    private func readBuild(from data: Data?) {
        guard let data, let build = try? WatchWire.decode(AppBuild.self, from: data), build != watchBuild else { return }
        watchBuild = build
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext[WatchWire.buildKey] as? Data
        Task { @MainActor in readBuild(from: data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchWire.operationsKey] as? Data else { return }
        Task { @MainActor in receive(data) }
    }

    /// Nothing the watch waits for an answer to: its heart rate now.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WatchWire.heartRateKey] as? Data else { return }
        Task { @MainActor in
            guard let reading = try? WatchWire.decode(LiveHeartRate.self, from: data) else { return }
            LiveHeartRateCenter.shared.receive(reading)
        }
    }

    /// The answer is the iPhone's word on everything, so a watch that asks or
    /// sends knows at once, whatever the application context does. Past what
    /// a message takes, it waits for the context.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message[WatchWire.operationsKey] as? Data
        Task { @MainActor in
            if let data { receive(data) }
            // Awake anyway: a workout forgotten here ends before the answer.
            IdleWorkoutCenter.shared.refresh()
            replyHandler(replyData().map { [WatchWire.contextKey: $0] } ?? [:])
        }
    }
}
