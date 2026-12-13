import HealthKit
import SwiftUI

/// Settings → Apple Health: whether finished workouts go there. Not only for
/// someone with a watch: without one, Health gets the kind and the time.
struct HealthSettingsSection: View {
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    /// Nil until somebody said; see `HealthKeeper.savesWorkouts`.
    @AppStorage(SettingsKey.savesToHealth) private var chosen: Bool?
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRefused = false

    private var savesToHealth: Bool { chosen ?? measuresHeartRate }

    var body: some View {
        Section {
            Toggle("Save to Apple Health", isOn: Binding(get: { savesToHealth }, set: { turn(on: $0) }))
            if savesToHealth, isRefused {
                HealthRefusedLabel(text: "Apple Health does not let HippoTrophy save workouts.")
            }
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Saves each workout you finish to Apple Health: what kind it was, when and how long, and with an Apple Watch measuring, your heart rate and calories. Change the workout here, and its entry there follows. A workout's page says whether it is in Apple Health. Entries already there stay when you turn this off.")
        }
        .onChange(of: scenePhase, initial: true) { check() }
        .onChange(of: measuresHeartRate) { check() }
    }

    private func turn(on: Bool) {
        chosen = on
        guard on else { return }
        Task {
            _ = await HealthAccess.request(measuring: measuresHeartRate)
            check()
            HealthKeeper.shared.refresh()
        }
    }

    private func check() {
        isRefused = HealthAccess.status == .sharingDenied
    }
}

/// What to do where Apple Health refuses: only the Health app can change it.
struct HealthRefusedLabel: View {
    let text: String

    static let remedy = "Turn it on in the Health app: your picture, then Apps, then HippoTrophy."

    var body: some View {
        Label {
            Text("\(text) \(Self.remedy)")
                .font(.subheadline)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
    }
}
