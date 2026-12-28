import SwiftUI
import SwiftData

@main
struct HippoTrophyApp: App {
    @UIApplicationDelegateAdaptor private var orientationLock: OrientationLock
    @Environment(\.scenePhase) private var scenePhase
    /// The store, with a run of the sync that the end of the app broke off
    /// brought in order first, the catalog brought in before anything else
    /// reads it, and
    /// the own exercises settled the first time after the update that
    /// brought bilateral and unilateral, every own exercise never used
    /// dropped once more with build 22, any undecided one never used
    /// dropped every time after, and values without a field given one. Any of them failing leaves the app as it
    /// was, not unusable.
    private let store = Result { try AppSchema.openStore() }.map { container in
        if !HippoTrophyApp.hostsTests { ServerCenter.shared.start(with: container) }
        try? CatalogSync.run(in: container.mainContext)
        try? SidesSettlement.runOnce(in: container.mainContext)
        try? SidesSettlement.dropUnusedOnce(in: container.mainContext)
        try? SidesSettlement.dropLeftovers(in: container.mainContext)
        // With a server it waits for a sync, and `ServerCenter` does it.
        if !HippoTrophyApp.hostsTests, !ServerCenter.shared.isOn { _ = try? ExtraValues.settleIfDue(in: container.mainContext) }
        return container
    }

    init() {
        // Here, not on a view: the watch may wake the app without a scene.
        if case .success(let container) = store {
            WatchLink.shared.start(with: container)
            if !Self.hostsTests {
                IdleWorkoutCenter.shared.start(with: container)
                HealthKeeper.shared.start()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            switch store {
            case .success(let container):
                RootView()
                    .modelContainer(container)
                    // A rest may have ended while the app was away.
                    .onChange(of: scenePhase, initial: true) { _, phase in
                        if phase == .active {
                            RestTimerCenter.shared.refresh()
                            WatchLink.shared.schedulePublish()
                            IdleWorkoutCenter.shared.appBecameActive()
                            HealthKeeper.shared.refresh()
                            askForWhatIsNewInHealth()
                        }
                        sync(on: phase, in: container.mainContext)
                    }
                    .onChange(of: RunningWorkoutCenter.shared.running?.sessionID) { _, started in
                        if started != nil, !Self.hostsTests { WatchLink.shared.openWatchAppToMeasure() }
                    }
                    // A workout finished or discarded: what it changed goes
                    // to the server.
                    .onChange(of: RunningWorkoutCenter.shared.running == nil) { _, ended in
                        guard ended, !Self.hostsTests else { return }
                        SyncCenter.shared.syncInBackground(.automatic, in: container.mainContext)
                        ServerCenter.shared.syncAfterChanges()
                        askForWhatIsNewInHealth()
                    }
            case .failure(let error):
                StoreUnavailableView(error: error)
            }
        }
    }

    /// Whether this launch only hosts the unit tests. Then the app leaves
    /// the server alone: a simulator connected to one would otherwise bring
    /// in what is there in the middle of a test run.
    static let hostsTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Between workouts: the watch measures calories since an update.
    private func askForWhatIsNewInHealth() {
        guard !Self.hostsTests, RunningWorkoutCenter.shared.running == nil,
              UserDefaults.standard.bool(forKey: SettingsKey.measuresHeartRate)
        else { return }
        Task { await HealthAccess.requestWhatIsNew() }
    }

    /// Going away, the sync puts up what changed. Coming back, it tries again
    /// if the last upload failed, and takes what other devices left on the
    /// server.
    private func sync(on phase: ScenePhase, in context: ModelContext) {
        guard !Self.hostsTests else { return }
        switch phase {
        case .background: ServerCenter.shared.syncAfterChanges()
        case .active: ServerCenter.shared.syncWhatCame()
        default: break
        }
        let center = SyncCenter.shared
        switch phase {
        case .background: center.syncInBackground(.automatic, in: context)
        case .active where center.owesUpload: center.syncInBackground(.automatic, in: context)
        default: break
        }
    }
}
