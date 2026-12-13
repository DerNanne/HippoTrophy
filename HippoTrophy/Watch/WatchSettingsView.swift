import HealthKit
import SwiftUI

/// Settings → Apple Watch: how the watch offers ratings, and whether it
/// measures. Only there with a watch.
struct WatchSettingsView: View {
    @AppStorage(SettingsKey.watchEffortLayout) private var watchEffortLayout = WatchEffortLayout.standard
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    @Environment(\.scenePhase) private var scenePhase
    /// Whether Apple Health refuses, which it is asked each time the app comes
    /// back: the switch for it is in another app.
    @State private var isRefused = false

    var body: some View {
        List {
            if HealthAccess.isAvailable {
                Section {
                    Toggle(isOn: $measuresHeartRate) {
                        Text("Heart Rate")
                        Text("Measured while you train.")
                    }
                    if measuresHeartRate, isRefused {
                        HealthRefusedLabel(text: "Apple Health does not let HippoTrophy save workouts, so the watch does not measure.")
                    }
                } footer: {
                    Text("It stays with the workout and goes into your backups, and to your own server unless you turn that off under Sync.")
                }
            }
            Section {
                Picker("Rate Effort", selection: $watchEffortLayout) {
                    ForEach(WatchEffortLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
            } footer: {
                Text("The list explains each rating, the grid fits all on one screen.")
            }
        }
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: measuresHeartRate) { _, measures in
            guard measures else { return }
            Task {
                _ = await HealthAccess.request(measuring: true)
                check()
                HealthKeeper.shared.refresh()
            }
        }
        .onChange(of: scenePhase, initial: true) { check() }
    }

    private func check() {
        isRefused = HealthAccess.status == .sharingDenied
    }
}
