import Foundation

/// What the workout editor goes by, resolved: the section of the same name in
/// Settings, with whatever this workout changed for itself on top.
nonisolated struct EditorSettings: Equatable {
    var collapseOtherExercises: Bool
    var showLastPerformance: Bool
    var showExerciseTexts: Bool
    var startWithOneSet: Bool
    var guideThroughWorkout: Bool
    var usesRestTimer: Bool
    var tickOff: TickOff
    /// Whether sets of cardio and isometrics offer Start: see `SetTiming`.
    var timesSets: Bool
    var defaultRestSeconds: Int
    var betweenSidesRestSeconds: Int
    /// How exercises added from here on rate their sets.
    var effortScale: EffortScale
    var sideLayout: SideLayout

    func ticksSets(isPlanned: Bool) -> Bool {
        tickOff.ticksSets(isPlanned: isPlanned, usesRestTimer: usesRestTimer)
    }

    /// With what cannot work without ticks turned off where there are none:
    /// a tick starts the rest, and the guide goes to the next set without one.
    func inEffect(ticksSets: Bool) -> EditorSettings {
        guard !ticksSets else { return self }
        var settings = self
        settings.usesRestTimer = false
        settings.guideThroughWorkout = false
        return settings
    }

    /// The rest that a set of an exercise starts: its own, or else the
    /// default. Nil when none does — with the timer off, not even its own.
    func restAfterSet(exercise seconds: Int?) -> Int? {
        usesRestTimer ? RestDuration.seconds(exercise: seconds, setting: defaultRestSeconds) : nil
    }

    /// The rest between the two sides of a set, nil when there is none.
    var restBetweenSides: Int? {
        usesRestTimer ? RestDuration.seconds(exercise: nil, setting: betweenSidesRestSeconds) : nil
    }

    /// What the cards show as the default beside an exercise's own rest;
    /// nil when they show no rests.
    var shownDefaultRest: Int? {
        usesRestTimer ? defaultRestSeconds : nil
    }
}

/// What one workout changed about the editor. Nil follows Settings, so a
/// setting left alone here still moves with its default there. Lives as long
/// as the workout is being edited, and never reaches the defaults: a workout
/// changes itself, not the next one.
nonisolated struct EditorSettingsOverrides: Codable, Equatable {
    var collapseOtherExercises: Bool?
    var showLastPerformance: Bool?
    var showExerciseTexts: Bool?
    var startWithOneSet: Bool?
    var guideThroughWorkout: Bool?
    var usesRestTimer: Bool?
    var tickOff: TickOff?
    var timesSets: Bool?
    var defaultRestSeconds: Int?
    var betweenSidesRestSeconds: Int?
    var effortScale: EffortScale?
    var sideLayout: SideLayout?

    var isEmpty: Bool {
        self == EditorSettingsOverrides()
    }

    func applied(to defaults: EditorSettings) -> EditorSettings {
        EditorSettings(
            collapseOtherExercises: collapseOtherExercises ?? defaults.collapseOtherExercises,
            showLastPerformance: showLastPerformance ?? defaults.showLastPerformance,
            showExerciseTexts: showExerciseTexts ?? defaults.showExerciseTexts,
            startWithOneSet: startWithOneSet ?? defaults.startWithOneSet,
            guideThroughWorkout: guideThroughWorkout ?? defaults.guideThroughWorkout,
            usesRestTimer: usesRestTimer ?? defaults.usesRestTimer,
            tickOff: tickOff ?? defaults.tickOff,
            timesSets: timesSets ?? defaults.timesSets,
            defaultRestSeconds: defaultRestSeconds ?? defaults.defaultRestSeconds,
            betweenSidesRestSeconds: betweenSidesRestSeconds ?? defaults.betweenSidesRestSeconds,
            effortScale: effortScale ?? defaults.effortScale,
            sideLayout: sideLayout ?? defaults.sideLayout
        )
    }

    /// Changes one setting. Back at its default it follows the default again,
    /// rather than holding on to the value it happens to have today.
    mutating func set<Value: Equatable>(
        _ override: WritableKeyPath<EditorSettingsOverrides, Value?>,
        to value: Value,
        default defaultValue: Value
    ) {
        self[keyPath: override] = value == defaultValue ? nil : value
    }
}
