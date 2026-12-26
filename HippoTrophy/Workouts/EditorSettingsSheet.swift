import SwiftUI

/// The Workout Editor section of Settings, from inside the editor: changes
/// here hold for this workout, and Settings keeps what every workout starts
/// with. What only happens while training is left out of anything else.
struct EditorSettingsSheet: View {
    @Binding var overrides: EditorSettingsOverrides
    let defaults: EditorSettings
    let isBeingTrained: Bool
    /// A template's sets have no tick to begin with.
    let isTemplate: Bool
    @Environment(\.dismiss) private var dismiss

    private var settings: EditorSettings {
        overrides.applied(to: defaults)
    }

    var body: some View {
        NavigationStack {
            Form {
                EditorSettingsSections(
                    collapseOtherExercises: binding(\.collapseOtherExercises, \.collapseOtherExercises),
                    showLastPerformance: binding(\.showLastPerformance, \.showLastPerformance),
                    showExerciseTexts: binding(\.showExerciseTexts, \.showExerciseTexts),
                    startWithOneSet: binding(\.startWithOneSet, \.startWithOneSet),
                    guideThroughWorkout: binding(\.guideThroughWorkout, \.guideThroughWorkout),
                    usesRestTimer: binding(\.usesRestTimer, \.usesRestTimer),
                    tickOff: binding(\.tickOff, \.tickOff),
                    timesSets: binding(\.timesSets, \.timesSets),
                    defaultRestSeconds: binding(\.defaultRestSeconds, \.defaultRestSeconds),
                    betweenSidesRestSeconds: binding(\.betweenSidesRestSeconds, \.betweenSidesRestSeconds),
                    effortScale: binding(\.effortScale, \.effortScale),
                    sideLayout: binding(\.sideLayout, \.sideLayout),
                    showsTraining: isBeingTrained,
                    showsTickOff: !isTemplate,
                    explains: false
                )

                Section {
                } footer: {
                    Text("For this workout only. Settings → Workout Editor has what every workout starts with. Rate Effort is for exercises added from now on.")
                }

                if !overrides.isEmpty {
                    Section {
                        Button("Reset to Defaults") {
                            overrides = EditorSettingsOverrides()
                        }
                    }
                }
            }
            .navigationTitle("Editor Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func binding<Value: Equatable>(
        _ override: WritableKeyPath<EditorSettingsOverrides, Value?>,
        _ setting: KeyPath<EditorSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: setting] },
            set: { overrides.set(override, to: $0, default: defaults[keyPath: setting]) }
        )
    }
}

/// Whether the cards below show an exercise's instructions and note: Settings,
/// or what this workout changed. Handed down rather than through every card.
extension EnvironmentValues {
    @Entry var showsExerciseTexts = true
}
