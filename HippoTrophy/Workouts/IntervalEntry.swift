import Foundation
import SwiftData

extension FieldValue: IntervalValue {
    var kindRawValue: String { typeRawValue }
    var text: String? { textValue }
    var number: Double? { numberValue }
}

/// An exercise of intervals in a workout: its sets read as the phases of a
/// training, planned as one and run as one.
extension ExerciseEntry {
    /// Whether its sets are the phases of an interval training. Asked of the
    /// first set: they all have the exercise's fields.
    var trainsIntervals: Bool {
        sets.first.map { IntervalPhase($0.sortedValues) != nil } ?? false
    }

    var intervalPhases: [IntervalPhase] {
        sortedSets.compactMap { IntervalPhase($0.sortedValues) }
    }

    /// The sets on their clocks. Writing touches only what differs.
    var intervalRun: IntervalRun {
        get { IntervalRun(sortedSets.map(\.clocked)) }
        set {
            for (set, phase) in zip(sortedSets, newValue.phases) where set.clocked != phase { set.clocked = phase }
        }
    }

    /// The plan its sets come to, every phase as long as it was meant; nil
    /// where they are no intervals.
    var plannedIntervals: IntervalPlan? {
        IntervalPlan(sortedSets.compactMap { $0.intervalPhase?.planned(by: $0.timing) })
    }

    /// What was trained of it; nil where nothing was, or it has no intervals.
    var intervalResult: IntervalResult? {
        guard trainsIntervals, hasLoggedData else { return nil }
        return IntervalResult(phases: intervalPhases, isDone: sortedSets.map(\.isDone))
    }

    /// Whether the plan can still be changed as a whole: nothing of it was
    /// trained yet.
    var canPlanIntervals: Bool {
        !sets.contains { $0.isDone || $0.clocked.clock != nil }
    }

    /// Lays the sets out as `plan` says. A set that stays keeps its id and what
    /// else was typed into it. The caller saves.
    func plan(_ plan: IntervalPlan, definition: ExerciseDefinition?, in context: ModelContext) {
        let phases = plan.phases
        while sets.count > phases.count, let last = sortedSets.last { deleteSet(last, in: context) }
        while sets.count < phases.count { addSet(on: .both, definition: definition, in: context) }
        for (set, phase) in zip(sortedSets, phases) { set.write(phase) }
    }
}

extension ExerciseDefinition {
    /// Whether what it logs makes it an exercise of intervals.
    var trainsIntervals: Bool {
        tracksSets && IntervalField.roles(of: sortedFields.map { ($0.label, $0.typeRawValue) }) != nil
    }
}

extension SetEntry {
    var intervalPhase: IntervalPhase? { IntervalPhase(sortedValues) }

    /// The value a phase holds in `role`, and the set's own fields for it.
    private func values(as role: IntervalField.Role) -> [FieldValue] {
        let values = sortedValues
        guard let roles = IntervalField.roles(of: values.map { ($0.label, $0.typeRawValue) }) else { return [] }
        return zip(values, roles).filter { $0.1 == role }.map(\.0)
    }

    /// What is set on the machine, level or incline; nil where nothing is.
    var intervalSettingLabel: String? { values(as: .setting).first?.label }

    /// Whether a phase has a place for the heart rate to train at.
    var takesIntervalTarget: Bool { !values(as: .target).isEmpty }

    /// The fields a phase shows besides its round, its intensity and its time:
    /// the level or incline, then what is known only afterwards. The target
    /// stands with the heart rate it is for.
    var intervalDetails: [FieldValue] {
        values(as: .setting) + values(as: .result)
    }

    /// `Level 8 · 148 of 150 bpm`, or `Level 8 · Target 150 bpm` before there
    /// is a heart rate; nil without any.
    func intervalDetailText(unit: WeightUnit) -> String? {
        let phase = intervalPhase
        var texts = intervalDetails.filter { !$0.isEmpty }.map { value in
            guard value.type == .heartRate else { return "\(value.label) \(value.displayText(unit: unit))" }
            return value.beatsPerMinute.flatMap { phase?.heartRateText($0) } ?? "\(value.displayText(unit: unit)) bpm"
        }
        if let target = phase?.targetText, intervalHeartRate == nil { texts.append(target) }
        return texts.isEmpty ? nil : texts.joined(separator: " · ")
    }

    /// What the phase was trained at, measured or typed in.
    private var intervalHeartRate: Int? {
        values(as: .result).lazy.filter { $0.type == .heartRate }.compactMap(\.beatsPerMinute).first
    }

    fileprivate func write(_ phase: IntervalPhase) {
        values(as: .round).first?.numberValue = phase.round.map(Double.init)
        values(as: .intensity).first?.textValue = phase.intensity.isEmpty ? nil : phase.intensity
        values(as: .duration).first?.durationSeconds = phase.seconds
        values(as: .setting).first?.numberValue = phase.setting
        values(as: .target).first?.numberValue = phase.target.map(Double.init)
    }

    /// What a copy to train again takes along of a value. The result of an
    /// interval is no plan for the next one, and a phase cut short was meant
    /// to be as long as it was planned.
    func plannedNumber(of value: FieldValue) -> Double? {
        if values(as: .result).contains(where: { $0.id == value.id }) { return nil }
        if value.type == .time, intervalPhase != nil, let planned = timing?.plannedSeconds { return Double(planned) }
        return value.numberValue
    }
}
