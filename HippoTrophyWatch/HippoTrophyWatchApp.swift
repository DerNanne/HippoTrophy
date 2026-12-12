import SwiftUI

@main
struct HippoTrophyWatchApp: App {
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
