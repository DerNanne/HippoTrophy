import HealthKit
import SwiftUI
import WatchKit

@main
struct HippoTrophyWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @Environment(\.scenePhase) private var scenePhase
    private let store = WatchStore.shared

    init() {
        WatchStore.shared.activate()
        #if DEBUG
        if let state = UserDefaults.standard.string(forKey: "watchDemo") {
            WatchStore.shared.loadDemo(state)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if store.log.workout != nil {
                    WorkoutPager()
                } else {
                    TemplatesView()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    store.refresh()
                    store.checkIdle()
                }
            }
        }
    }
}

/// Opened by the iPhone, which started a workout to be measured. A session the
/// system kept through a restart is taken up in `WatchStore.activate`.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        WatchStore.shared.expectWorkout(isCardio: workoutConfiguration.activityType == .mixedCardio)
    }
}
