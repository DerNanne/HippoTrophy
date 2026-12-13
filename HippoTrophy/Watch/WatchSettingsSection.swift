import HealthKit
import SwiftUI

/// Settings → Apple Watch: how the watch offers ratings, and whether it
/// measures. Only there with a watch.
struct WatchSettingsSection: View {
    @AppStorage(SettingsKey.watchEffortLayout) private var watchEffortLayout = WatchEffortLayout.standard
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    @Environment(\.scenePhase) private var scenePhase
    /// Whether Apple Health refuses, which it is asked each time the app comes
    /// back: the switch for it is in another app.
    @State private var isRefused = false

    var body: some View {
        Section {
            Picker("Rate Effort", selection: $watchEffortLayout) {
                ForEach(WatchEffortLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            Text("How the watch offers a set's ratings. The list says what each one means; the grid shows them all at once, without scrolling.")
        }

        if HealthAccess.isAvailable {
            Section {
                Toggle("Heart Rate", isOn: $measuresHeartRate)
                if measuresHeartRate, isRefused {
                    HealthRefusedLabel(text: "Apple Health does not let HippoTrophy save workouts, so the watch does not measure.")
                }
            } footer: {
                Text("Your watch measures your heart rate while you train and shows it beside the set. Your iPhone shows it too, under the workout's clock, while the app is open. Average, highest and the curve stay with the workout, and go along in your backups and to your own server unless you turn that off there. The watch measures for one app at a time, so there is no need to start a workout in Apple's app as well.")
            }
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
    }

    private func check() {
        isRefused = HealthAccess.status == .sharingDenied
    }
}
