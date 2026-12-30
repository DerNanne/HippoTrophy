import Foundation

extension WatchPastTime {
    /// Nil for an entry with nothing measured in it: a note is not what the
    /// watch's history is for.
    init?(entry: ExerciseEntry, unit: WeightUnit) {
        guard let date = entry.session?.date else { return nil }
        let sets = entry.setsInOrder()
            .filter(\.hasLoggedData)
            .compactMap { WatchPastSet(set: $0, unit: unit) }
        guard !sets.isEmpty else { return nil }
        self.init(date: date, effortScale: entry.effortScale, sets: sets)
    }
}

extension WatchPastSet {
    /// Nil for a set that says nothing: zero reps at no weight read as not
    /// logged, as in `LastPerformance`.
    init?(set: SetEntry, unit: WeightUnit) {
        if let phase = set.intervalPhase {
            let details = [phase.round.map { "Round \($0)" }, set.intervalDetailText(unit: unit)].compactMap(\.self)
            self.init(load: phase.text, details: details.isEmpty ? nil : details.joined(separator: " · "), effortValue: set.effortValue)
            return
        }
        let weight = set.weightKg.flatMap { $0 > 0 ? unit.formatted(kilograms: $0) : nil }
        let help = set.assistanceKg.map { "\(unit.formatted(kilograms: $0)) assist" }
        let reps = set.reps.flatMap { $0 > 0 ? CountFormat.text($0, "rep", "reps") : nil }
        let time = set.value(of: .time).flatMap { $0.isEmpty ? nil : $0.displayText(unit: unit) }
        let others = set.sortedValues
            .filter { !$0.isEmpty && [.number, .text, .heartRate].contains($0.type) }
            .map { $0.type == .heartRate ? "\($0.displayText(unit: unit)) bpm" : "\($0.label) \($0.displayText(unit: unit))" }

        let counted = [reps, time].compactMap(\.self)
        let load = help ?? weight
        guard load != nil || !counted.isEmpty || !others.isEmpty else { return nil }

        // A ride has no weight to leave out: its time is what it begins with.
        let takesWeight = set.value(of: .weight) != nil || set.value(of: .assistance) != nil || set.value(of: .reps) != nil
        self.init(
            sideRawValue: set.side == .both ? nil : set.sideRawValue,
            load: load ?? (takesWeight ? "—" : time),
            count: takesWeight && !counted.isEmpty ? counted.joined(separator: " · ") : nil,
            details: others.isEmpty ? nil : others.joined(separator: " · "),
            effortValue: set.effortValue
        )
    }
}
