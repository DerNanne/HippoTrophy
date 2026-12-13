import Foundation

/// What comes after the rest, as the watch says it while it runs: where to go
/// and what to load there, without a look at the iPhone.
nonisolated struct NextSet: Equatable {
    var exerciseName: String
    /// The machine it is done at, where one is chosen.
    var machineName: String?
    /// `Set 2 of 4`; nil for an exercise logged once.
    var place: String?
    /// The side, for a set that is one of them.
    var side: String?
    /// `60 kg × 8`, what the set is planned with or offers from the last time;
    /// nil with neither.
    var load: String?
    /// The other fields that say something: `Seat 4 · Incline (%) 2`.
    var details: String?
}

extension WatchLog {
    /// The set to do when the rest is over: with one side done, the same once
    /// more. Nil once everything is done.
    var nextSet: NextSet? {
        guard let workout, let set = currentSet, !set.isDone, let exercise = workout.exercise(of: set) else { return nil }
        return NextSet(
            exerciseName: exercise.name,
            machineName: exercise.machineName.flatMap { $0.isEmpty ? nil : $0 },
            place: workout.place(of: set),
            side: set.side.title,
            load: set.load(unit: weightUnit),
            details: set.details(unit: weightUnit)
        )
    }
}

extension WatchWorkout {
    /// `Set 2 of 4`, counted on the set's own side; nil for an exercise that
    /// is logged once.
    func place(of set: WatchSet) -> String? {
        guard let exercise = exercise(of: set), exercise.tracksSets else { return nil }
        return "Set \(set.setNumber) of \(sets(of: exercise.id).count { $0.side == set.side })"
    }
}

extension WatchSet {
    /// Weight or help, reps and time, as a set is said: `60 kg × 8`,
    /// `20 kg · 0:45`, `12 reps`.
    func load(unit: WeightUnit) -> String? {
        func text(_ kinds: WatchFieldKind...) -> (text: String, kind: WatchFieldKind)? {
            values.first { kinds.contains($0.kind) }.flatMap { value in
                value.displayText(unit: unit).map { ($0, value.kind) }
            }
        }
        let weight = text(.weight, .assistance).map { "\($0.text) \(unit.symbol)\($0.kind == .assistance ? " assist" : "")" }
        let reps = text(.reps)?.text
        let counted = switch (weight, reps) {
        case let (weight?, reps?): "\(weight) × \(reps)"
        case let (weight?, nil): weight
        case let (nil, reps?): "\(reps) reps"
        case (nil, nil): String?.none
        }
        let parts = [counted, text(.time)?.text].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Everything else with a value, by its label. Not the heart rate, which
    /// is measured and not aimed at.
    func details(unit: WeightUnit) -> String? {
        let parts = values
            .filter { $0.kind == .number || $0.kind == .text }
            .compactMap { value in value.displayText(unit: unit).map { "\(value.label) \($0)" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
