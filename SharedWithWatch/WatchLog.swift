import Foundation

/// How far a turn or a tap moves a value, in what the value is stored in.
enum WatchStep {
    enum Stride {
        /// One notch of the Digital Crown: fine.
        case crown
        /// One tap on minus or plus: what comes next on the bar.
        case button
    }

    static func size(of kind: WatchFieldKind, _ stride: Stride, unit: WeightUnit) -> Double {
        switch kind {
        case .weight, .assistance:
            let inUnit: Double
            switch (unit, stride) {
            case (.kilograms, .crown): inUnit = 0.5
            case (.kilograms, .button): inUnit = 2.5
            case (.pounds, .crown): inUnit = 1
            case (.pounds, .button): inUnit = 5
            }
            return unit.kilograms(from: inUnit)
        case .reps, .number, .text:
            return 1
        case .time:
            return stride == .crown ? 5 : 15
        }
    }
}

/// The watch's side of a workout, everything about it and no view: which set
/// comes next, what a tick does, what is still to be told to the iPhone, and
/// what becomes of all that when the iPhone answers. Lives on the watch, so
/// the iPhone can stay in the locker; the views and `WatchStore` carry out
/// what it decides.
struct WatchLog: Codable, Equatable {
    private(set) var templates: [WatchWorkout] = []
    private(set) var weightUnitRawValue = WeightUnit.kilograms.rawValue
    private(set) var effortLayout = WatchEffortLayout.standard
    private(set) var workout: WatchWorkout?
    private(set) var currentSetID: UUID?
    private(set) var rest: RestTimer?
    /// The sets with one side ticked off; see `SetTick`. Like on the iPhone
    /// only a step on the way to done, and never sent.
    private(set) var oneSideDone: Set<UUID> = []
    /// Whether the iPhone has been heard to know the workout. Until then, not
    /// finding it in an answer says nothing.
    private(set) var iPhoneKnowsWorkout = false
    /// When something last changed in the workout, here or on the iPhone, and
    /// whether it was here. Optional, so a log kept by an earlier build reads.
    private(set) var lastActivityAt: Date?
    private(set) var lastActivityHere: Bool?
    /// The setting on the iPhone; nil as long as nobody was asked.
    private(set) var measuresHeartRate: Bool?
    private(set) var savesToHealth: Bool?
    /// The heart rate of `workout` so far.
    private(set) var recorder: HeartRateRecorder?
    /// How the last workout here ended, for the measurement still running.
    private(set) var lastEnding: WorkoutEnding?
    /// What the iPhone has not confirmed yet, oldest first.
    private(set) var pending: [WatchOp] = []
    private var lastSeq = 0
    /// Workouts ended here, which an answer sent before it heard of that must
    /// not bring back.
    private var endedWorkoutIDs: [UUID] = []
    /// The operation that ended each. Optional, so a log kept by an earlier
    /// build reads.
    private var endedWith: [UUID: Int]?

    var weightUnit: WeightUnit {
        WeightUnit(rawValue: weightUnitRawValue) ?? .kilograms
    }

    var currentSet: WatchSet? {
        workout?.sets.first { $0.id == currentSetID }
    }

    /// The templates to train from here. One without sets has nothing to
    /// log, and exercises are added on the iPhone.
    var startableTemplates: [WatchWorkout] {
        templates.filter { !$0.sets.isEmpty }
    }

    // MARK: - Starting

    /// Starts training from a template. Everything gets an id of its own, so
    /// the workout is the same one on the iPhone when it arrives. Nothing is
    /// done yet, as in `WorkoutSession.copy`.
    mutating func start(_ template: WatchWorkout, at now: Date) {
        guard workout == nil else { return }
        var started = template
        started.id = UUID()
        started.startedAt = now
        var exerciseIDs: [UUID: UUID] = [:]
        var supersetIDs: [UUID: UUID] = [:]
        started.exercises = template.exercises.map { exercise in
            var copy = exercise
            copy.id = UUID()
            exerciseIDs[exercise.id] = copy.id
            if let old = exercise.supersetID {
                copy.supersetID = supersetIDs[old] ?? UUID()
                supersetIDs[old] = copy.supersetID
            }
            return copy
        }
        started.sets = template.sets.map { set in
            var copy = set
            copy.id = UUID()
            copy.exerciseID = exerciseIDs[set.exerciseID] ?? set.exerciseID
            copy.isDone = false
            copy.doneAt = nil
            return copy
        }
        workout = started
        currentSetID = started.sets.first?.id
        iPhoneKnowsWorkout = false
        rest = nil
        oneSideDone = []
        record(.start(started), workoutID: started.id)
        touch(at: now)
    }

    // MARK: - Forgotten

    /// Something changed here, or the user said the workout goes on.
    mutating func touch(at now: Date, here: Bool = true) {
        lastActivityAt = now
        lastActivityHere = here
    }

    /// What to make of nothing having changed for a while. A workout not
    /// timed is being logged, and takes as long as it takes.
    func idleVerdict(at now: Date) -> WorkoutIdle.Verdict {
        guard workout?.startedAt != nil, let lastActivityAt else { return .active }
        return WorkoutIdle.verdict(idleSince: lastActivityAt, at: now)
    }

    /// The question answered with yes. The iPhone hears of it, or it would
    /// end the workout on its own count.
    mutating func goOn(at now: Date) {
        guard let workout else { return }
        touch(at: now)
        pending.removeAll { op in
            if case .goOn = op.kind { return op.workoutID == workout.id }
            return false
        }
        record(.goOn(at: now), workoutID: workout.id)
    }

    /// The question answered with Finish: with the last set, or now where
    /// nothing is done. Sets not done stay as planned.
    mutating func finishForgotten(at now: Date) {
        finishIdle()
        if workout != nil { finish(openSets: .keep, at: now) }
    }

    /// Ends a forgotten workout with its last set. With nothing done there is
    /// nothing to end, and it stays.
    mutating func finishIdle() {
        guard let workout, let lastActivityAt else { return }
        let done = workout.sets.filter(\.isDone)
        guard let endedAt = WorkoutIdle.end(lastDoneAt: done.compactMap(\.doneAt).max(), anyDone: !done.isEmpty, idleSince: lastActivityAt) else {
            recorder = nil
            return
        }
        handOverHeartRate(of: workout.id, until: endedAt)
        record(.finishIdle(endedAt: endedAt, idleSince: lastActivityAt), workoutID: workout.id)
        end(workout.id, at: endedAt)
    }

    // MARK: - Heart rate

    /// Whether to measure now: a workout being trained, not one logged, and
    /// not one lying forgotten with nothing done in it.
    func measures(at now: Date) -> Bool {
        workout?.startedAt != nil && measuresHeartRate == true && idleVerdict(at: now) != .end
    }

    /// Whether a measured workout is kept in Apple Health: as the iPhone's
    /// `HealthKeeper.savesWorkouts`.
    var keepsInHealth: Bool {
        savesToHealth ?? (measuresHeartRate == true)
    }

    /// Whether to ask about it: once, with the first workout.
    var asksAboutHeartRate: Bool {
        workout?.startedAt != nil && measuresHeartRate == nil
    }

    mutating func answerAboutHeartRate(_ measures: Bool) {
        guard let workout else { return }
        measuresHeartRate = measures
        record(.measureHeartRate(measures), workoutID: workout.id)
    }

    mutating func heard(_ beatsPerMinute: Double, at date: Date) {
        guard workout != nil else { return }
        recorder = recorder ?? HeartRateRecorder()
        recorder?.add(beatsPerMinute, at: date)
    }

    private mutating func handOverHeartRate(of workoutID: UUID, until end: Date?) {
        if let heartRate = recorder?.heartRate(until: end) {
            record(.heartRate(heartRate), workoutID: workoutID)
        }
        recorder = nil
    }

    // MARK: - Moving through the sets

    mutating func select(_ setID: UUID) {
        currentSetID = setID
    }

    /// A tap on Done, or on it again to take it back: `SetTick` decides. What
    /// was offered from the last time is what was done, and now stands in
    /// the set. A rest follows, and the guide moves on.
    mutating func tick(_ setID: UUID, at now: Date) {
        guard let workout, let index = workout.sets.firstIndex(where: { $0.id == setID }),
              let exercise = workout.exercise(of: workout.sets[index])
        else { return }
        let set = workout.sets[index]
        let tick = SetTick(isDone: set.isDone, oneSideDone: oneSideDone.contains(setID), mode: exercise.mode)
            .tapped(mode: exercise.mode)

        switch tick {
        case .oneSideDone:
            oneSideDone.insert(setID)
            startRest(workout.restBetweenSides, for: set, of: exercise, at: now)
        case .open:
            oneSideDone.remove(setID)
            change(setID) { set in
                set.isDone = false
                set.doneAt = nil
            }
        case .done:
            oneSideDone.remove(setID)
            change(setID) { set in
                set.isDone = true
                set.doneAt = workout.startedAt == nil ? nil : now
                for valueIndex in set.values.indices where set.values[valueIndex].isEmpty {
                    set.values[valueIndex].number = set.values[valueIndex].hint
                }
            }
            if let done = self.workout?.sets[index] {
                startRest(self.workout?.rest(after: done), for: done, of: exercise, at: now)
            }
            moveOn(after: setID)
        }
    }

    private mutating func startRest(_ planned: (seconds: Int, kind: RestKind)?, for set: WatchSet, of exercise: WatchExercise, at now: Date) {
        rest = planned.map { RestTimer(seconds: $0.seconds, exerciseName: exercise.name, setID: set.id, kind: $0.kind, from: now) }
    }

    private mutating func moveOn(after setID: UUID) {
        guard let workout else { return }
        let done = workout.sets.map(\.isDone)
        let index = workout.sets.firstIndex { $0.id == setID }
        let next = index.map { WorkoutGuide.next(after: $0, done: done) } ?? WorkoutGuide.current(done: done)
        // With all done the last one stays on screen, to take back or to see.
        if let next { currentSetID = workout.sets[next].id }
    }

    mutating func adjustRest(by seconds: TimeInterval, at now: Date) {
        rest?.adjust(by: seconds, at: now)
        if rest?.isOver(at: now) == true { rest = nil }
    }

    mutating func endRest() {
        rest = nil
    }

    // MARK: - Changing a set

    /// Moves a number by `steps`, from what was offered where nothing is
    /// entered yet. Never below zero.
    mutating func step(_ fieldKey: String, of setID: UUID, by steps: Int, _ stride: WatchStep.Stride) {
        let unit = weightUnit
        change(setID) { set in
            guard let index = set.values.firstIndex(where: { $0.fieldKey == fieldKey }) else { return }
            let value = set.values[index]
            let size = WatchStep.size(of: value.kind, stride, unit: unit)
            let start = value.number ?? value.hint ?? 0
            // A hint the first turn starts from is one step away from where
            // it was; nothing lands below zero.
            set.values[index].number = max(0, start + Double(steps) * size)
        }
    }

    mutating func setText(_ text: String, on fieldKey: String, of setID: UUID) {
        change(setID) { set in
            guard let index = set.values.firstIndex(where: { $0.fieldKey == fieldKey }) else { return }
            set.values[index].text = text.isEmpty ? nil : text
        }
    }

    /// A rating, read through the entry's scale; the same again takes it back.
    mutating func rate(_ setID: UUID, _ effort: SetEffort) {
        change(setID) { set in
            set.effortValue = set.effortValue == effort.storedValue ? nil : effort.storedValue
        }
    }

    /// How many ratings switching an exercise's scale would drop, for the
    /// question before it.
    func ratingsDiscarded(bySwitchingScaleOf exerciseID: UUID) -> Int {
        guard let workout, let exercise = workout.exercises.first(where: { $0.id == exerciseID }) else { return 0 }
        return workout.sets(of: exerciseID).filter { exercise.effortScale.effort(storedAs: $0.effortValue) != nil }.count
    }

    /// Rates an exercise on another scale for the rest of this workout.
    mutating func switchEffortScale(of exerciseID: UUID, to scale: EffortScale) {
        guard var workout, workout.exercises.contains(where: { $0.id == exerciseID && $0.effortScale != scale }) else { return }
        workout.switchEffortScale(of: exerciseID, to: scale)
        self.workout = workout
        record(.switchScale(exerciseID: exerciseID, to: scale), workoutID: workout.id)
    }

    /// Another set of an exercise, a copy of its last, right behind it: what
    /// the editor's Copy does, values and rating included, and planned.
    mutating func addSet(to exerciseID: UUID) {
        guard var workout, let source = workout.sets(of: exerciseID).last,
              let exercise = workout.exercises.first(where: { $0.id == exerciseID }), exercise.tracksSets,
              let index = workout.sets.firstIndex(where: { $0.id == source.id })
        else { return }
        for other in workout.sets.indices where workout.sets[other].exerciseID == exerciseID && workout.sets[other].side == source.side && workout.sets[other].setNumber > source.setNumber {
            workout.sets[other].setNumber += 1
        }
        var copy = source
        copy.id = UUID()
        copy.setNumber = source.setNumber + 1
        copy.isDone = false
        copy.doneAt = nil
        workout.sets.insert(copy, at: index + 1)
        self.workout = workout
        currentSetID = copy.id
        record(.addSet(copy, after: source.id), workoutID: workout.id)
    }

    /// Changes a set, and leaves one operation for it standing: the set as it
    /// is now. Turning the crown from 60 to 80 is one change.
    private mutating func change(_ setID: UUID, _ edit: (inout WatchSet) -> Void) {
        guard var workout, let index = workout.sets.firstIndex(where: { $0.id == setID }) else { return }
        edit(&workout.sets[index])
        guard workout.sets[index] != self.workout?.sets[index] else { return }
        self.workout = workout
        pending.removeAll { op in
            if case .update(let set) = op.kind { return set.id == setID }
            return false
        }
        record(.update(workout.sets[index]), workoutID: workout.id)
    }

    private mutating func record(_ kind: WatchOp.Kind, workoutID: UUID) {
        lastSeq += 1
        pending.append(WatchOp(seq: lastSeq, workoutID: workoutID, kind: kind))
    }

    // MARK: - Ending

    /// How many sets Finish has to ask about.
    var openSetCount: Int {
        workout?.sets.filter { !$0.isDone }.count ?? 0
    }

    mutating func finish(openSets: WatchOp.OpenSets, at now: Date) {
        guard let workout else { return }
        let duration = workout.startedAt.map { Int(now.timeIntervalSince($0).rounded()) }
        handOverHeartRate(of: workout.id, until: now)
        record(.finish(durationSeconds: duration, openSets: openSets), workoutID: workout.id)
        end(workout.id, at: now)
    }

    mutating func discard() {
        guard let workout else { return }
        record(.discard, workoutID: workout.id)
        end(workout.id, at: nil)
    }

    private mutating func end(_ workoutID: UUID, at date: Date?) {
        lastEnding = WorkoutEnding(workoutID: workoutID, endedAt: date)
        endedWorkoutIDs = Array((endedWorkoutIDs + [workoutID]).suffix(20))
        endedWith = (endedWith ?? [:]).filter { endedWorkoutIDs.contains($0.key) }
        endedWith?[workoutID] = lastSeq
        clearWorkout()
    }

    private mutating func clearWorkout() {
        workout = nil
        currentSetID = nil
        rest = nil
        oneSideDone = []
        recorder = nil
        iPhoneKnowsWorkout = false
        lastActivityAt = nil
        lastActivityHere = nil
    }

    // MARK: - What the iPhone says

    /// The iPhone's word on everything: what it has taken in is forgotten
    /// here, and the workout is the iPhone's, with what it has not heard yet
    /// done over again on top. A workout it no longer has, and knew, ended
    /// over there.
    mutating func receive(_ context: WatchContext, at now: Date = .now) {
        let before = workout
        defer {
            // What differs from what was here, the iPhone changed.
            if let workout, workout != before { touch(at: now, here: false) }
        }
        templates = context.templates
        weightUnitRawValue = context.weightUnitRawValue
        effortLayout = context.effortLayout
        pending.removeAll { op in
            context.applied[op.workoutID].map { op.seq <= $0 } ?? false
        }
        lastSeq = max(lastSeq, context.applied.values.max() ?? 0)
        // An answer given here the iPhone has not heard yet stands.
        if !pending.contains(where: { if case .measureHeartRate = $0.kind { true } else { false } }) {
            measuresHeartRate = context.measuresHeartRate
        }
        savesToHealth = context.savesToHealth

        let known = [context.running, context.watchWorkout].compactMap { $0 }
        if let workout {
            if let snapshot = known.first(where: { $0.id == workout.id }) {
                let wasOpen = currentSet?.isDone == false
                self.workout = replaying(pending, on: snapshot)
                iPhoneKnowsWorkout = true
                if currentSet == nil {
                    guideToCurrent()
                } else if wasOpen, currentSet?.isDone == true, let currentSetID {
                    // Done on the iPhone. One gone back to on purpose was done
                    // before, and stays.
                    moveOn(after: currentSetID)
                }
            } else if iPhoneKnowsWorkout || context.applied[workout.id] != nil {
                // Without a word on how it ended it was finished, just now.
                let ending = context.endings?.last { $0.workoutID == workout.id } ?? WorkoutEnding(workoutID: workout.id, endedAt: now)
                if let endedAt = ending.endedAt { handOverHeartRate(of: workout.id, until: endedAt) }
                lastEnding = ending
                clearWorkout()
            }
        } else if let running = context.running, !endedWorkoutIDs.contains(running.id) || isTakenUpAgain(running, in: context) {
            endedWorkoutIDs.removeAll { $0 == running.id }
            self.workout = replaying(pending, on: running)
            iPhoneKnowsWorkout = true
            guideToCurrent()
        }
    }

    /// A workout ended here which the iPhone, having heard of that, trains:
    /// it was resumed over there, or never ended for the iPhone.
    private func isTakenUpAgain(_ running: WatchWorkout, in context: WatchContext) -> Bool {
        guard let ending = endedWith?[running.id], let applied = context.applied[running.id] else { return false }
        return applied >= ending
    }

    private func replaying(_ operations: [WatchOp], on snapshot: WatchWorkout) -> WatchWorkout {
        var workout = snapshot
        for op in operations where op.workoutID == snapshot.id {
            switch op.kind {
            case .update(let set):
                if let index = workout.sets.firstIndex(where: { $0.id == set.id }) {
                    workout.sets[index] = set
                }
            case .addSet(let set, let source):
                guard !workout.sets.contains(where: { $0.id == set.id }),
                      let index = workout.sets.firstIndex(where: { $0.id == source })
                else { continue }
                workout.sets.insert(set, at: index + 1)
            case .switchScale(let exerciseID, let scale):
                workout.switchEffortScale(of: exerciseID, to: scale)
            case .start, .finish, .finishIdle, .goOn, .heartRate, .measureHeartRate, .discard:
                continue
            }
        }
        return workout
    }

    private mutating func guideToCurrent() {
        guard let workout else { return }
        currentSetID = WorkoutGuide.current(done: workout.sets.map(\.isDone)).map { workout.sets[$0].id }
            ?? workout.sets.last?.id
    }
}

extension WatchValue {
    /// The value as the watch shows it, without a unit; nil with nothing to
    /// show.
    func displayText(unit: WeightUnit) -> String? {
        switch kind {
        case .text:
            return isEmpty ? nil : text
        case .weight, .assistance:
            return (number ?? hint).map { unit.number(fromKilograms: $0) }
        case .reps:
            return (number ?? hint).map { String(Int($0)) }
        case .number:
            return (number ?? hint).map { $0.formatted(.number.grouping(.never)) }
        case .time:
            return (number ?? hint).map { DurationFormat.text(forSeconds: Int($0)) }
        }
    }

    /// What goes with the number on screen.
    func caption(unit: WeightUnit) -> String {
        switch kind {
        case .weight: return unit.symbol
        case .assistance: return "\(unit.symbol) assist"
        default: return label
        }
    }
}
