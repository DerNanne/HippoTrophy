import SwiftUI

/// A workout on the watch, three pages across like Apple's own Workout app:
/// the way out, the set to do, and all the sets. Across rather than down, as
/// the crown belongs to the number on the set's page.
struct WorkoutPager: View {
    private enum Page {
        case controls, set, list
    }

    private let store = WatchStore.shared
    @State private var page = Page.set
    /// The time is being picked, as the answer to the question.
    @State private var picksTime = false

    private var clockedExerciseName: String {
        guard let workout = store.log.workout, let set = workout.clockedSet else { return "Exercise" }
        return workout.exercise(of: set)?.name ?? "Exercise"
    }

    private var clockQuestion: String {
        guard let timing = store.log.workout?.clockedSet?.timing else { return "" }
        let counted = "\(DurationFormat.text(forSeconds: Int(timing.elapsed(at: .now)))) on the clock"
        return (timing.plannedSeconds.map { "\(counted), \(DurationFormat.text(forSeconds: $0)) planned." }) ?? "\(counted)."
    }

    var body: some View {
        TabView(selection: $page) {
            WorkoutControlsPage()
                .tag(Page.controls)
            NavigationStack {
                Group {
                    if store.log.rest != nil {
                        RestPage()
                    } else if let set = store.log.currentSet, let timing = set.clocked.clock {
                        ClockPage(set: set, timing: timing)
                    } else {
                        SetPage()
                    }
                }
            }
            .tag(Page.set)
            SetListPage { page = .set }
                .tag(Page.list)
        }
        .tabViewStyle(.page)
        .alert("Still Training?", isPresented: Binding(get: { store.isAskingWhetherItGoesOn }, set: { _ in })) {
            Button("Still Training") { store.goOn() }
            Button("Finish") { store.update { $0.finishForgotten(at: .now) } }
        } message: {
            Text("Nothing has changed for an hour. Finish ends it with your last set.")
        }
        .alert("\(clockedExerciseName): Still Going?", isPresented: Binding(get: { store.isAskingAboutClock && !picksTime }, set: { _ in })) {
            Button("Keep Going") { store.update { $0.keepClockGoing(at: .now) } }
            Button("Done Now") { store.update { $0.finishClock(at: .now) } }
            Button("Set Time…") { picksTime = true }
        } message: {
            Text(clockQuestion)
        }
        .sheet(isPresented: $picksTime) {
            if let timing = store.log.workout?.clockedSet?.timing {
                ClockTimePage(timing: timing) { seconds in
                    picksTime = false
                    store.update { $0.finishClock(at: .now, after: seconds) }
                }
            }
        }
        // Answered on the iPhone meanwhile.
        .onChange(of: store.log.workout?.clockedSet == nil) { _, isOver in
            if isOver { picksTime = false }
        }
        .alert("Measure Heart Rate?", isPresented: Binding(get: { store.log.asksAboutHeartRate && !store.isAskingWhetherItGoesOn && !store.isAskingAboutClock }, set: { _ in })) {
            Button("Measure") { store.answerAboutHeartRate(true) }
            Button("Don't Measure", role: .cancel) { store.answerAboutHeartRate(false) }
        } message: {
            Text("Kept with the workout, in Apple Health and in your backups.")
        }
    }
}

/// The time so far, what is done, and the two ways to end it. Finish asks the
/// editor's question about sets not ticked off.
private struct WorkoutControlsPage: View {
    private let store = WatchStore.shared
    @State private var askingAboutOpenSets = false
    @State private var askingToDiscard = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let startedAt = store.log.workout?.startedAt {
                    Text(startedAt, style: .timer)
                        .font(.system(.title2, design: .rounded).monospacedDigit())
                        .foregroundStyle(.yellow)
                }
                HeartRateLine()
                if let workout = store.log.workout {
                    Text("\(workout.sets.count(where: \.isDone)) of \(CountFormat.text(workout.sets.count, "set", "sets")) done")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if store.log.openSetCount > 0 {
                        askingAboutOpenSets = true
                    } else {
                        store.update { $0.finish(openSets: .keep, at: .now) }
                    }
                } label: {
                    Label("Finish", systemImage: "flag.checkered")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .tint(.green)
                Button(role: .destructive) {
                    askingToDiscard = true
                } label: {
                    Label("Discard", systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                if !store.log.pending.isEmpty {
                    WaitingForIPhoneLine(count: store.log.pending.count)
                }
            }
        }
        .confirmationDialog(
            CountFormat.text(store.log.openSetCount, "Set Not Done", "Sets Not Done"),
            isPresented: $askingAboutOpenSets
        ) {
            Button("Keep as Not Done") { store.update { $0.finish(openSets: .keep, at: .now) } }
            Button("Count as Done") { store.update { $0.finish(openSets: .markDone, at: .now) } }
            Button("Remove", role: .destructive) { store.update { $0.finish(openSets: .remove, at: .now) } }
            Button("Back to Workout", role: .cancel) {}
        }
        .confirmationDialog("Discard this workout?", isPresented: $askingToDiscard) {
            Button("Discard", role: .destructive) { store.update { $0.discard() } }
            Button("Back to Workout", role: .cancel) {}
        }
    }
}

/// The rest after a set: how long is left, moved like on the iPhone, and the
/// rating of the set just done, which is the moment one knows.
private struct RestPage: View {
    private let store = WatchStore.shared

    private var restedSet: WatchSet? {
        store.log.workout?.sets.first { $0.id == store.log.rest?.setID }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                if let rest = store.log.rest {
                    HStack(spacing: 8) {
                        Label(rest.kind.title, systemImage: rest.kind.symbolName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HeartRateLine()
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(DurationFormat.text(forSeconds: Int(rest.remaining(at: context.date).rounded(.up))))
                            .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.yellow)
                    }
                }
                // After one side the other is next; which one is worth knowing
                // before the rest is over.
                if let next = store.log.currentSet, let side = next.side.title {
                    HStack(spacing: 4) {
                        Text("Next")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        SideBadge(title: side)
                    }
                }
                HStack(spacing: 4) {
                    Button("−15") { store.update { $0.adjustRest(by: -RestTimer.step, at: .now) } }
                    Button("+15") { store.update { $0.adjustRest(by: RestTimer.step, at: .now) } }
                }
                .controlSize(.small)
                Button("Skip") { store.update { $0.endRest() } }
                    .tint(.green)
                    .controlSize(.small)
                if let restedSet {
                    EffortChoices(set: restedSet)
                }
            }
        }
    }
}

/// All the sets, ticked or not. A tap goes to one, to do it out of order or to
/// correct it; Add Set is the only way a workout grows on the watch.
private struct SetListPage: View {
    let goToSet: () -> Void
    private let store = WatchStore.shared

    var body: some View {
        List {
            if let workout = store.log.workout {
                ForEach(workout.exercises) { exercise in
                    Section(exercise.name) {
                        ForEach(workout.sets(of: exercise.id)) { set in
                            Button {
                                store.update {
                                    $0.select(set.id)
                                    $0.endRest()
                                }
                                goToSet()
                            } label: {
                                SetListRow(set: set, oneSideDone: store.log.oneSideDone.contains(set.id), isCurrent: set.id == store.log.currentSetID, unit: store.log.weightUnit)
                            }
                        }
                        if exercise.tracksSets {
                            Button {
                                store.update {
                                    $0.addSet(to: exercise.id)
                                    $0.endRest()
                                }
                                goToSet()
                            } label: {
                                Label("Add Set", systemImage: "plus")
                                    .font(.footnote)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SetListRow: View {
    let set: WatchSet
    let oneSideDone: Bool
    let isCurrent: Bool
    let unit: WeightUnit

    private var valuesText: String {
        let texts = set.values.compactMap { $0.isEmpty ? nil : $0.displayText(unit: unit) }
        return texts.isEmpty ? "—" : texts.joined(separator: " × ")
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: set.clocked.clock != nil ? "stopwatch" : set.isDone ? "checkmark.circle.fill" : oneSideDone ? "circle.lefthalf.filled" : "circle")
                .foregroundStyle(set.isDone || oneSideDone || set.clocked.clock != nil ? .green : .secondary)
            if let side = set.side.title { SideBadge(title: String(side.prefix(1))).accessibilityLabel(side) }
            Text("\(set.setNumber)")
                .font(.footnote.monospacedDigit().weight(isCurrent ? .bold : .regular))
                .foregroundStyle(isCurrent ? .blue : .secondary)
            Text(valuesText)
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}
