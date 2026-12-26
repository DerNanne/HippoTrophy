import SwiftUI

/// Settings → Workout Editor: what every workout starts with. One workout
/// changes them for itself in `EditorSettingsSheet`.
struct WorkoutEditorSettingsView: View {
    @AppStorage(SettingsKey.collapseOtherExercises) private var collapseOtherExercises = false
    @AppStorage(SettingsKey.showLastPerformance) private var showLastPerformance = true
    @AppStorage(SettingsKey.showExerciseTexts) private var showExerciseTexts = true
    @AppStorage(SettingsKey.startWithOneSet) private var startWithOneSet = false
    @AppStorage(SettingsKey.guideThroughWorkout) private var guideThroughWorkout = true
    @AppStorage(SettingsKey.usesRestTimer) private var usesRestTimer = true
    @AppStorage(SettingsKey.tickOff) private var tickOff = TickOff.standard
    @AppStorage(SettingsKey.timesSets) private var timesSets = true
    @AppStorage(SettingsKey.defaultRestSeconds) private var defaultRestSeconds = RestDuration.defaultSeconds
    @AppStorage(SettingsKey.betweenSidesRestSeconds) private var betweenSidesRestSeconds = RestDuration.defaultBetweenSidesSeconds
    @AppStorage(SettingsKey.effortScale) private var effortScale = EffortScale.defaultForNewEntries
    @AppStorage(SettingsKey.sideLayout) private var sideLayout = SideLayout.standard

    var body: some View {
        List {
            EditorSettingsSections(
                collapseOtherExercises: $collapseOtherExercises,
                showLastPerformance: $showLastPerformance,
                showExerciseTexts: $showExerciseTexts,
                startWithOneSet: $startWithOneSet,
                guideThroughWorkout: $guideThroughWorkout,
                usesRestTimer: $usesRestTimer,
                tickOff: $tickOff,
                timesSets: $timesSets,
                defaultRestSeconds: $defaultRestSeconds,
                betweenSidesRestSeconds: $betweenSidesRestSeconds,
                effortScale: $effortScale,
                sideLayout: $sideLayout,
                showsTraining: true,
                showsTickOff: true,
                explains: true
            )
            Section {
            } footer: {
                Text("Every workout starts with these. Editor Settings inside a workout changes them for that one alone.")
            }
        }
        .navigationTitle("Workout Editor")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: usesRestTimer) { _, isOn in
            if !isOn { stopRest() }
        }
        .onChange(of: tickOff) { _, tickOff in
            if tickOff == .never { stopRest() }
        }
    }

    /// A rest running when the timer is turned off goes with it — unless the
    /// workout being trained has turned its own on.
    private func stopRest() {
        let overrides = RunningWorkoutCenter.shared.running?.editorOverrides
        guard overrides?.tickOff ?? tickOff == .never || overrides?.usesRestTimer ?? usesRestTimer == false else { return }
        RestTimerCenter.shared.stop()
    }
}

/// The editor's settings in their groups, the same in Settings and in the
/// editor's own sheet, so that a setting is found in the same place in both.
struct EditorSettingsSections: View {
    @Binding var collapseOtherExercises: Bool
    @Binding var showLastPerformance: Bool
    @Binding var showExerciseTexts: Bool
    @Binding var startWithOneSet: Bool
    @Binding var guideThroughWorkout: Bool
    @Binding var usesRestTimer: Bool
    @Binding var tickOff: TickOff
    @Binding var timesSets: Bool
    @Binding var defaultRestSeconds: Int
    @Binding var betweenSidesRestSeconds: Int
    @Binding var effortScale: EffortScale
    @Binding var sideLayout: SideLayout
    /// Whether what only happens while training is there too.
    let showsTraining: Bool
    let showsTickOff: Bool
    /// Whether a setting says in a line under its name what it does.
    let explains: Bool

    var body: some View {
        Section("Exercises") {
            Toggle(isOn: $collapseOtherExercises) {
                label("Collapse Other Exercises", "Only the current one stays open.")
            }
            Toggle(isOn: $showLastPerformance) {
                label("Show Last Performance", "What you logged the time before.")
            }
            Toggle(isOn: $showExerciseTexts) {
                label("Show Instructions and Notes", "Off, the note button still opens them.")
            }
            Picker(selection: $sideLayout) {
                ForEach(SideLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            } label: {
                label("Show Left and Right", "For exercises logged L/R.")
            }
        }

        Section {
            Toggle(isOn: $startWithOneSet) {
                label("Start with One Set", "A new exercise comes with its first set.")
            }
            if showsTickOff {
                Picker("Tick Off Sets", selection: $tickOff) {
                    ForEach(TickOff.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
            }
            if showsTraining {
                // The guide and the rest go by the ticks.
                if tickOff != .never {
                    Toggle(isOn: $guideThroughWorkout) {
                        label("Guide Through Workout", "Highlights the next set and moves you to it after a rest.")
                    }
                }
                Toggle(isOn: $timesSets) {
                    label("Time Cardio and Isometrics", "Adds a Start button to their sets.")
                }
            }
            Picker("Rate Effort", selection: $effortScale) {
                ForEach(EffortScale.allCases) { scale in
                    Text(scale.name).tag(scale)
                }
            }
        } header: {
            Text("Sets")
        } footer: {
            // Not under their names as with the others: next to a long line
            // of its own, a picker's value wraps below it.
            if explains {
                VStack(alignment: .leading, spacing: 6) {
                    if showsTickOff {
                        Text(tickOff.explanation)
                    }
                    Text("Rate Effort is for exercises you add from now on.")
                }
            }
        }

        if showsTraining, tickOff != .never {
            Section("Rest") {
                Toggle(isOn: $usesRestTimer) {
                    label("Rest Timer", "Off, no exercise times a rest.")
                }
                if usesRestTimer {
                    restPicker("Rest After a Set", $defaultRestSeconds)
                    restPicker("Rest Between Sides", $betweenSidesRestSeconds)
                }
            }
        }
    }

    /// Two texts, which a toggle or a picker sets as a title and the line
    /// under it.
    @ViewBuilder private func label(_ title: LocalizedStringKey, _ explanation: LocalizedStringKey) -> some View {
        Text(title)
        if explains {
            Text(explanation)
        }
    }

    private func restPicker(_ title: LocalizedStringKey, _ selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(RestDuration.choices, id: \.self) { seconds in
                Text(RestDuration.text(seconds)).tag(seconds)
            }
        }
    }
}

#Preview {
    NavigationStack {
        WorkoutEditorSettingsView()
    }
}
