import SwiftUI

/// The sets of an interval exercise in the workout editor: the plan in one
/// line, Start, and a line for each phase, which opens to be corrected. As sets
/// like any other they would fill several screens.
struct IntervalSets: View {
    let exercise: ExerciseEntry
    let weightUnit: WeightUnit
    let currentSetID: UUID?
    let plan: (IntervalPlan) -> Void
    let deleteSet: (SetEntry) -> Void
    let copySet: (SetEntry) -> Void
    let effortChanged: () -> Void

    @Environment(\.clockStart) private var clockStart
    private let setClock = SetClockCenter.shared
    @State private var showsPlan = false
    @State private var openSetID: UUID?

    var body: some View {
        planRow
        if offersStart, let first = exercise.intervalRun.next {
            startButton(exercise.sortedSets[first])
        }
        ForEach(exercise.sortedSets) { set in
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation { openSetID = openSetID == set.id ? nil : set.id }
                } label: {
                    IntervalPhaseRow(set: set, unit: weightUnit, clock: runningClock(on: set), showsState: !exercise.isInTemplate)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(openSetID == set.id ? "Closes the interval" : "Opens the interval to change it")
                if openSetID == set.id {
                    SetRowView(setEntry: set, showsSetControls: true) {
                        deleteSet(set)
                    } onCopy: {
                        copySet(set)
                    } onEffortChange: {
                        effortChanged()
                    }
                }
            }
            .listRowBackground(set.id == currentSetID ? GuideHighlight() : nil)
        }
    }

    private func runningClock(on set: SetEntry) -> SetTiming? {
        setClock.clock.flatMap { $0.setID == set.id ? $0.timing : nil }
    }

    private var offersStart: Bool {
        setClock.clock == nil && clockStart.exerciseIDs.contains(exercise.id)
    }

    private var planRow: some View {
        let canPlan = exercise.canPlanIntervals
        let current = exercise.plannedIntervals
        return Button {
            showsPlan = true
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(current?.blockText ?? "No intervals planned")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    if let current {
                        Text(Self.details(of: current))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if canPlan {
                    Text("Edit Plan")
                        .font(.subheadline)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Disabled it would be gray, and it is still what was planned.
        .allowsHitTesting(canPlan)
        .accessibilityRemoveTraits(canPlan ? [] : .isButton)
        .sheet(isPresented: $showsPlan) {
            IntervalPlanSheet(
                plan: current ?? .standard,
                exerciseName: exercise.name,
                settingLabel: exercise.sortedSets.first?.intervalSettingLabel,
                takesTarget: exercise.sortedSets.first?.takesIntervalTarget ?? false,
                onSave: plan
            )
        }
    }

    /// `Warm-Up 5:00 · Cool-Down 5:00 · 22:00 in all`.
    private static func details(of plan: IntervalPlan) -> String {
        let ends = [plan.warmUp, plan.coolDown].compactMap(\.self).map {
            IntervalPhase(intensity: $0.intensity, seconds: $0.seconds > 0 ? $0.seconds : nil).text
        }
        return (ends + ["\(DurationFormat.text(forSeconds: plan.totalSeconds)) in all"]).joined(separator: " · ")
    }

    private func startButton(_ first: SetEntry) -> some View {
        Button {
            clockStart.start(first)
        } label: {
            // Not a `Label`: in a list it keeps the app's blue for the symbol
            // and spreads the two apart.
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .imageScale(.small)
                Text(exercise.doneSets.isEmpty ? "Start Intervals" : "Go On")
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
        .accessibilityHint("Leads through the intervals, with a sound at each change")
    }
}

/// One phase on one line, in the editor and wherever a workout is read: its
/// round, how hard, how long, and what else was logged.
struct IntervalPhaseRow: View {
    let set: SetEntry
    let unit: WeightUnit
    /// The clock, while it runs on this one.
    var clock: SetTiming?
    /// Off where every phase shown was done, or none is meant to be, as in a
    /// template.
    var showsState = true

    @ScaledMetric(relativeTo: .body) private var roundWidth: CGFloat = 20

    var body: some View {
        let phase = set.intervalPhase
        HStack(spacing: 8) {
            Text(phase?.round.map(String.init) ?? "")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: roundWidth, alignment: .trailing)
            Circle()
                .fill(phase?.color ?? .gray)
                .frame(width: 9, height: 9)
            Text(phase?.name ?? "")
            Text(phase?.seconds.map { DurationFormat.text(forSeconds: $0) } ?? "")
                .monospacedDigit()
                .fontWeight(.semibold)
            Text(set.intervalDetailText(unit: unit) ?? "")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if showsState {
                Image(systemName: clock != nil ? "stopwatch" : set.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(set.isDone || clock != nil ? Color.green : Color(.tertiaryLabel))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenText)
    }

    private var spokenText: String {
        let phase = set.intervalPhase
        return [
            phase?.round.map { "Round \($0)" }, phase?.text, set.intervalDetailText(unit: unit),
            showsState ? (clock != nil ? "running" : set.isDone ? "done" : "not done") : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// An interval training as a workout's page and the history show it: what it
/// came to, then the phases.
struct IntervalBlock: View {
    let exercise: ExerciseEntry
    let sets: [SetEntry]
    let unit: WeightUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.bottom, 2)
            ForEach(sets) { set in
                let row = IntervalPhaseRow(set: set, unit: unit, showsState: false)
                // In a template nothing is done, and nothing is missing.
                if exercise.isInTemplate { row } else { row.plannedSet(set) }
            }
        }
        .padding(.vertical, 10)
    }

    private var title: String {
        guard !exercise.isInTemplate, let result = exercise.intervalResult else { return exercise.plannedIntervals?.text ?? "" }
        return "\(result.roundsText) · \(DurationFormat.text(forSeconds: result.seconds)) trained"
    }
}
