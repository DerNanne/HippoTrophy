import SwiftUI

/// A workout on the watch, pages across like Apple's own Workout app: the way
/// out, the set to do, the last times of its exercise, and all the sets. Across rather than down, as
/// the crown belongs to the number on the set's page.
struct WorkoutPager: View {
    private enum Page {
        case controls, set, history, list
    }

    private let store = WatchStore.shared
    @State private var page = Page.set
    /// The time is being picked, as the answer to the question.
    @State private var picksTime = false
    /// A phase of intervals to be done was chosen from the list, to change it
    /// or tick it off without the timer.
    @State private var showsPhase = false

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
                    } else if let set = store.log.currentSet, set.clocked.clock != nil, let status = store.log.workout?.intervals(at: .now) {
                        IntervalPage(status: status)
                    } else if let set = store.log.currentSet, store.log.workout?.offersStart(set) == true, set.intervalPhase != nil, !showsPhase {
                        IntervalStartPage(set: set) { showsPhase = true }
                    } else if let set = store.log.currentSet, let timing = set.clocked.clock {
                        ClockPage(set: set, timing: timing)
                    } else if store.log.offersFinish {
                        AllSetsDonePage()
                    } else {
                        SetPage(isShown: page == .set)
                    }
                }
            }
            .tag(Page.set)
            // In a stack, so that what scrolls up fades out below the clock.
            NavigationStack { HistoryPage() }
                .tag(Page.history)
            SetListPage {
                showsPhase = true
                page = .set
            }
                .tag(Page.list)
        }
        .tabViewStyle(.page)
        // A set gone back to is left by leaving for the controls or the list.
        // The last times beside it are still about it.
        .onChange(of: page) { _, page in
            if page == .controls || page == .list { showsPhase = false }
            guard page == .controls || page == .list, store.log.isLookingBack else { return }
            store.update { $0.stopLookingBack() }
        }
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
        .onChange(of: store.log.workout?.clockedSet == nil) { _, _ in showsPhase = false }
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
                        // More intervals are more rounds, and those are planned
                        // on the iPhone.
                        if exercise.tracksSets, workout.sets(of: exercise.id).first?.intervalPhase == nil {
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
        if let phase = set.intervalPhase { return phase.text }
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
