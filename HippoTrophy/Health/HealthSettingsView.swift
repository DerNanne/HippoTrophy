import HealthKit
import SwiftUI

/// Settings → Apple Health: whether finished workouts go there. Not only for
/// someone with a watch: without one, Health gets the kind and the time.
struct HealthSettingsView: View {
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    /// Nil until somebody said; see `HealthKeeper.savesWorkouts`.
    @AppStorage(SettingsKey.savesToHealth) private var chosen: Bool?
    @AppStorage(SettingsKey.showsCalories) private var showsCalories = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRefused = false

    private var savesToHealth: Bool { chosen ?? measuresHeartRate }

    var body: some View {
        List {
            Section {
                Toggle("Save to Apple Health", isOn: Binding(get: { savesToHealth }, set: { turn(on: $0) }))
                if savesToHealth, isRefused {
                    HealthRefusedLabel(text: "Apple Health does not let HippoTrophy save workouts.")
                }
            } footer: {
                Text("Each finished workout, with its kind and time, and your heart rate and calories if your watch measured them. Changes you make here follow. Turn this off, and entries already there stay.")
            }
            Section {
                Toggle(isOn: $showsCalories) {
                    Text("Show Calories")
                    Text("On a workout's page, where they were measured.")
                }
            }
            Section {
                NavigationLink {
                    HealthImportView()
                } label: {
                    Label("Import Workouts", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Brings in what you recorded with other apps or your watch's own.")
            }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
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
