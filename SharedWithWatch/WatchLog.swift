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
        case .heartRate:
            return stride == .crown ? 1 : 5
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
    /// The set last chosen from the list. One gone back to with everything done
    /// shows itself, not that all is done. Optional, so a log kept by an
    /// earlier build reads.
    private var chosenSetID: UUID?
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
    /// A set ticked off while the clock of another ran, which asks whether that
    /// one still goes on. Its rest waits for the answer. Optional, so a log
    /// kept by an earlier build reads.
    private(set) var askedByTickOn: UUID?
    /// The phases of an interval training that ended or began by themselves
    /// since the iPhone was last heard or told. It works the same out from the
    /// same clocks, so it is not told of each: what the watch concluded from an
    /// old word must not stand against what was done over there since. With
    /// anything done here they go along. Optional, so a log kept by an earlier
    /// build reads.
    private var concluded: Set<UUID>?
    /// When the iPhone made the last word heard: `WatchContext.madeAt`.
    /// Optional, so a log kept by an earlier build reads.
    private(set) var iPhoneSpokeAt: Date?
    /// The setting on the iPhone; nil as long as nobody was asked.
    private(set) var measuresHeartRate: Bool?
    private(set) var savesToHealth: Bool?
    /// The last times of the exercises the watch knows, by their definition.
    /// Optional, so a log kept by an earlier build reads.
    private(set) var history: [UUID: [WatchPastTime]]?
    /// The heart rate of `workout` so far.
    private(set) var recorder: HeartRateRecorder?
    /// Its calories so far. Optional, so a log kept by an earlier build reads.
    private(set) var energyRecorder: EnergyRecorder?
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

    /// The exercise whose set is to do, during a rest the one after it.
    var currentExercise: WatchExercise? {
        currentSet.flatMap { workout?.exercise(of: $0) }
    }

    /// The last times of an exercise, newest first; empty without any.
    func pastTimes(of exercise: WatchExercise) -> [WatchPastTime] {
        history?[exercise.definitionID] ?? []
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
            copy.timing = nil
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
    /// timed is being logged, and takes as long as it takes. While a clock
    /// runs, the question is the clock's: see `clockVerdict`.
    func idleVerdict(at now: Date) -> WorkoutIdle.Verdict {
        guard workout?.startedAt != nil, let lastActivityAt else { return .active }
        if let clock = workout?.clockedSet?.timing, !clock.isPaused {
            return clock.verdict(at: now) == .end ? .end : .active
        }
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
        finishIdle(at: now)
        if workout != nil { finish(openSets: .keep, at: now) }
    }

    /// Ends a forgotten workout with its last set. With nothing done there is
    /// nothing to end, and it stays.
    mutating func finishIdle(at now: Date = .now) {
        advanceIntervals(to: now)
        recordConcluded()
        if let clocked = workout?.clockedSet { change(clocked.id) { $0.clocked.giveUp(at: now) } }
        guard let workout, let lastActivityAt else { return }
        let done = workout.sets.filter(\.isDone)
        guard let endedAt = WorkoutIdle.end(lastDoneAt: done.compactMap(\.doneAt).max(), anyDone: !done.isEmpty, idleSince: lastActivityAt) else {
            dropMeasurement()
            return
        }
        handOverMeasurement(of: workout.id, until: endedAt)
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

    /// The calories counted since measuring began.
    mutating func burned(active: Double, resting: Double?, at date: Date) {
        guard workout != nil else { return }
        energyRecorder = energyRecorder ?? EnergyRecorder()
        energyRecorder?.count(active: active, resting: resting, at: date)
    }

    private mutating func handOverMeasurement(of workoutID: UUID, until end: Date?) {
        if let heartRate = recorder?.heartRate(until: end) {
            record(.heartRate(heartRate), workoutID: workoutID)
        }
        if let energy = energyRecorder?.energy(until: end) {
            record(.energy(energy), workoutID: workoutID)
        }
        dropMeasurement()
    }

    private mutating func dropMeasurement() {
        recorder = nil
        energyRecorder = nil
    }

    // MARK: - Moving through the sets

    mutating func select(_ setID: UUID) {
        currentSetID = setID
        chosenSetID = setID
    }

    private var hasAllSetsDone: Bool {
        guard let sets = workout?.sets, !sets.isEmpty else { return false }
        return sets.allSatisfy(\.isDone)
    }

    /// Nothing left but to finish: no set to do, and none gone back to.
    var offersFinish: Bool {
        hasAllSetsDone && (chosenSetID == nil || chosenSetID != currentSetID)
    }

    /// Whether a set done is on screen because it was gone back to.
    var isLookingBack: Bool { hasAllSetsDone && !offersFinish }

    mutating func stopLookingBack() {
        chosenSetID = nil
    }

    /// A tap on Done, or on it again to take it back: `SetTick` decides. What
    /// was offered from the last time is what was done, and now stands in
    /// the set. A rest follows, and the guide moves on.
    mutating func tick(_ setID: UUID, at now: Date) {
        guard let workout, let index = workout.sets.firstIndex(where: { $0.id == setID }),
              let exercise = workout.exercise(of: workout.sets[index])
        else { return }
        let set = workout.sets[index]
        if set.clocked.clock != nil { return finishClock(at: now) }
        let tick = SetTick(isDone: set.isDone, oneSideDone: oneSideDone.contains(setID), mode: exercise.mode)
            .tapped(mode: exercise.mode)

        switch tick {
        case .oneSideDone:
            oneSideDone.insert(setID)
            startRest(workout.restBetweenSides, for: set, of: exercise, at: now)
        case .open:
            oneSideDone.remove(setID)
            change(setID) { $0.clocked.tick(false, at: nil) }
        case .done:
            oneSideDone.remove(setID)
            let measured = set.timing == nil ? nil : recorder?.heartRate()
            change(setID) { set in
                set.clocked.tick(true, at: workout.startedAt == nil ? nil : now, measured: measured)
                set.logHints()
            }
            if let clocked = self.workout?.clockedSet {
                // Intervals end by themselves, and stay on screen.
                if clocked.intervalPhase != nil { return currentSetID = clocked.id }
                // Something else was trained: is the bike still going?
                askedByTickOn = setID
            } else {
                startRest(after: setID, at: now)
            }
            moveOn(after: setID)
        }
    }

    /// None after the last set of all: there is nothing to rest for.
    private mutating func startRest(after setID: UUID, at now: Date) {
        guard !hasAllSetsDone else { return rest = nil }
        guard let workout, let done = workout.sets.first(where: { $0.id == setID }), let exercise = workout.exercise(of: done) else { return }
        startRest(workout.rest(after: done), for: done, of: exercise, at: now)
    }

    // MARK: - The clock of a set

    /// Whether to ask if the running clock goes on: it went long past its
    /// plan, or another set was ticked off meanwhile.
    func asksAboutClock(at now: Date) -> Bool {
        guard let clock = workout?.clockedSet?.timing else { return false }
        return askedByTickOn != nil || clock.verdict(at: now) == .ask
    }

    /// Start: the clock takes the place of a rest still running.
    mutating func startClock(on setID: UUID, at now: Date) {
        guard let workout, let set = workout.sets.first(where: { $0.id == setID }), workout.offersStart(set) else { return }
        rest = nil
        currentSetID = setID
        change(setID) { $0.clocked.start(at: now) }
    }

    mutating func pauseClock(at now: Date) {
        advanceIntervals(to: now)
        changeClock { $0.timing?.pause(at: now) }
    }

    mutating func resumeClock(at now: Date) {
        changeClock { $0.timing?.resume(at: now) }
    }

    mutating func cancelClock() {
        askedByTickOn = nil
        changeClock { $0.clocked.cancel() }
    }

    /// The question answered with Keep Going. The rest that waited for the
    /// answer does not come: the clock goes on in its place.
    mutating func keepClockGoing(at now: Date) {
        if askedByTickOn != nil, let clocked = workout?.clockedSet { currentSetID = clocked.id }
        askedByTickOn = nil
        changeClock { $0.timing?.keepGoing(at: now) }
    }

    /// Done, or an answer to the question: with all that was counted, or
    /// after `seconds`. Distance and the like are logged as offered, as by a
    /// tick; what was measured is not offered. After the first side of a Same
    /// Weight set the other follows, unless the workout ends with it.
    mutating func finishClock(at now: Date, after seconds: Int? = nil, endingWorkout: Bool = false) {
        guard let workout, let clocked = workout.clockedSet, let exercise = workout.exercise(of: clocked) else { return }
        if clocked.intervalPhase != nil { return endingWorkout ? stopIntervals(at: now) : skipInterval(at: now) }
        let setID = clocked.id
        let measured = recorder?.heartRate()
        let mode = endingWorkout ? .bilateral : exercise.mode
        let tick = SetTick(isDone: false, oneSideDone: oneSideDone.contains(setID), mode: mode)
        var next = tick
        changeClock { set in
            next = set.clocked.finish(at: now, after: seconds, measured: measured, tick: tick, mode: mode)
            if next == .done { set.logHints() }
        }
        if next == .oneSideDone {
            oneSideDone.insert(setID)
        } else {
            oneSideDone.remove(setID)
        }
        if let asked = askedByTickOn {
            askedByTickOn = nil
            startRest(after: asked, at: now)
        } else {
            // One that was over long ago is rested from by now.
            if seconds == nil {
                if next == .oneSideDone {
                    startRest(workout.restBetweenSides, for: clocked, of: exercise, at: now)
                } else {
                    startRest(after: setID, at: now)
                }
            }
            if next == .done, currentSetID == setID { moveOn(after: setID) }
        }
    }

    // MARK: - Intervals

    /// On to the next phase now.
    mutating func skipInterval(at now: Date) {
        changeIntervals { $0.skip(at: now, measured: $1) }
    }

    /// The end of the training before its last phase: what was trained stays.
    mutating func stopIntervals(at now: Date) {
        changeIntervals { $0.stop(at: now, measured: $1) }
    }

    /// Brings an interval training to where it is by `now`; see `IntervalRun`.
    /// Returns the phase that ended last, nil where nothing did.
    @discardableResult
    mutating func advanceIntervals(to now: Date) -> IntervalPhase? {
        guard var workout, let clocked = workout.clockedSet, clocked.intervalPhase != nil else { return nil }
        let sets = workout.sets(of: clocked.exerciseID)
        var run = workout.intervalRun(of: clocked.exerciseID)
        let touched = run.advance(to: now, measured: recorder?.heartRate())
        guard let last = touched.last(where: { run.phases[$0].isDone }) else { return nil }
        for index in touched {
            guard let place = workout.sets.firstIndex(where: { $0.id == sets[index].id }) else { continue }
            workout.sets[place].clocked = run.phases[index]
            concluded = (concluded ?? []).union([sets[index].id])
        }
        self.workout = workout
        lastActivityAt = [lastActivityAt, run.phases[last].doneAt].compactMap(\.self).max()
        followIntervals(from: clocked.id)
        // Trained here, it is told as soon as it is over: the iPhone may lie in
        // the locker, and nothing more may happen here.
        if run.current == nil, lastActivityHere == true { recordConcluded() }
        return sets[last].intervalPhase
    }

    private mutating func changeIntervals(_ change: (inout IntervalRun, HeartRate?) -> Void) {
        guard let workout, let clocked = workout.clockedSet, clocked.intervalPhase != nil else { return }
        let sets = workout.sets(of: clocked.exerciseID)
        var run = workout.intervalRun(of: clocked.exerciseID)
        change(&run, recorder?.heartRate())
        for (set, phase) in zip(sets, run.phases) where set.clocked != phase {
            self.change(set.id) { $0.clocked = phase }
        }
        followIntervals(from: clocked.id)
    }

    /// The screen goes along with the phases, unless it was somewhere else.
    private mutating func followIntervals(from setID: UUID) {
        guard currentSetID == setID else { return }
        if let clocked = workout?.clockedSet {
            currentSetID = clocked.id
        } else if currentSet?.isDone == true {
            moveOn(after: setID)
        }
    }

    /// Hands over what was concluded, as the sets now stand.
    private mutating func recordConcluded() {
        guard let concluded, !concluded.isEmpty, let workout else { return self.concluded = nil }
        self.concluded = nil
        for set in workout.sets where concluded.contains(set.id) { recordUpdate(of: set) }
    }

    private mutating func changeClock(_ edit: (inout WatchSet) -> Void) {
        guard let setID = workout?.clockedSet?.id else { return }
        change(setID, edit)
    }

    /// Fills the heart rate in where a timed set was done, or its duration
    /// corrected, on the iPhone, which has no measurement yet. Only what is
    /// known here: a set from before the watch was restarted is left alone.
    private mutating func measureTimedSets() {
        guard let workout, let measured = recorder?.heartRate() else { return }
        // One concluded here was measured here, and the iPhone has yet to
        // conclude it.
        for set in workout.sets where set.timing?.isRunning == false && concluded?.contains(set.id) != true {
            var clocked = set.clocked
            clocked.measure(measured)
            guard clocked != set.clocked, clocked.heartRate != nil, let index = workout.sets.firstIndex(where: { $0.id == set.id }) else { continue }
            self.workout?.sets[index].clocked = clocked
            if let set = self.workout?.sets[index] { recordUpdate(of: set, isMeasurement: true) }
        }
    }

    private mutating func startRest(_ planned: (seconds: Int, kind: RestKind)?, for set: WatchSet, of exercise: WatchExercise, at now: Date) {
        let next = workout?.nextSet(after: set).flatMap { workout?.exercise(of: $0)?.name }
        rest = planned.map { RestTimer(seconds: $0.seconds, exerciseName: exercise.name, nextExerciseName: next, setID: set.id, kind: $0.kind, from: now) }
    }

    private mutating func moveOn(after setID: UUID) {
        guard let workout else { return }
        chosenSetID = nil
        let done = workout.sets.map(\.isDone)
        let index = workout.sets.firstIndex { $0.id == setID }
        let next = index.map { WorkoutGuide.next(after: $0, done: done) } ?? WorkoutGuide.current(done: done)
        // With all done the last one stays, to rate and to go back to; see
        // `offersFinish`.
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
            // Nobody turns up from a heart rate of nothing.
            let start = value.number ?? value.hint ?? (value.kind == .heartRate ? 100 : 0)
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
        copy.timing = nil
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
        concluded?.remove(setID)
        recordConcluded()
        recordUpdate(of: workout.sets[index])
    }

    private mutating func recordUpdate(of set: WatchSet, isMeasurement: Bool = false) {
        guard let workout else { return }
        let earlier = pending.filter { op in
            if case .update(let old) = op.kind { return old.id == set.id }
            return false
        }
        pending.removeAll { op in earlier.contains { $0.seq == op.seq } }
        // Something done and not told yet goes along.
        record(.update(set), workoutID: workout.id, isMeasurement: isMeasurement && earlier.allSatisfy { $0.isMeasurement == true })
    }

    private mutating func record(_ kind: WatchOp.Kind, workoutID: UUID, isMeasurement: Bool = false) {
        lastSeq += 1
        pending.append(WatchOp(seq: lastSeq, workoutID: workoutID, kind: kind, isMeasurement: isMeasurement ? true : nil))
    }

    // MARK: - Ending

    /// How many sets Finish has to ask about: not the one the clock runs on,
    /// which Finish ends.
    var openSetCount: Int {
        workout?.sets.filter { !$0.isDone && $0.clocked.clock == nil }.count ?? 0
    }

    mutating func finish(openSets: WatchOp.OpenSets, at now: Date) {
        finishClock(at: now, endingWorkout: true)
        recordConcluded()
        guard let workout else { return }
        let duration = workout.startedAt.map { Int(now.timeIntervalSince($0).rounded()) }
        handOverMeasurement(of: workout.id, until: now)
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
        chosenSetID = nil
        rest = nil
        askedByTickOn = nil
        concluded = nil
        oneSideDone = []
        dropMeasurement()
        iPhoneKnowsWorkout = false
        lastActivityAt = nil
        lastActivityHere = nil
    }

    // MARK: - What the iPhone says

    /// The iPhone's word on everything: what it has taken in is forgotten
    /// here, and the workout is the iPhone's, with what it has not heard yet
    /// done over again on top. A workout it no longer has, and knew, ended
    /// over there.
    ///
    /// One made before the last one heard is no word at all. Taken for one, it
    /// would put back what was done since, and pass for a change made over
    /// there, which hands the signals to the iPhone. `isAnswer` is one given
    /// just now, which counts whatever the clocks say.
    mutating func receive(_ context: WatchContext, isAnswer: Bool = false, at now: Date = .now) {
        if !isAnswer, let madeAt = context.madeAt, let iPhoneSpokeAt, madeAt < iPhoneSpokeAt { return }
        iPhoneSpokeAt = context.madeAt ?? iPhoneSpokeAt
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
        if let history = context.history { self.history = history }

        let known = [context.running, context.watchWorkout].compactMap { $0 }
        if let workout {
            if let snapshot = known.first(where: { $0.id == workout.id }) {
                let wasOpen = currentSet?.isDone == false
                self.workout = replaying(pending, on: snapshot)
                iPhoneKnowsWorkout = true
                concluded = nil
                followClock(from: workout)
                advanceIntervals(to: now)
                measureTimedSets()
                if currentSet == nil {
                    guideToCurrent()
                } else if wasOpen, currentSet?.isDone == true, let currentSetID {
                    // Done on the iPhone. One gone back to on purpose was done
                    // before, and stays.
                    moveOn(after: currentSetID)
                    // Counting up it would go on without end.
                    if rest?.countsUp == true { rest = nil }
                }
                if hasAllSetsDone { rest = nil }
            } else if iPhoneKnowsWorkout || context.applied[workout.id] != nil {
                // Without a word on how it ended it was finished, just now.
                let ending = context.endings?.last { $0.workoutID == workout.id } ?? WorkoutEnding(workoutID: workout.id, endedAt: now)
                if let endedAt = ending.endedAt { handOverMeasurement(of: workout.id, until: endedAt) }
                lastEnding = ending
                clearWorkout()
            }
        } else if let running = context.running, !endedWorkoutIDs.contains(running.id) || isTakenUpAgain(running, in: context) {
            endedWorkoutIDs.removeAll { $0 == running.id }
            self.workout = replaying(pending, on: running)
            iPhoneKnowsWorkout = true
            guideToCurrent()
            concluded = nil
            followClock(from: nil)
            advanceIntervals(to: now)
        }
    }

    /// A clock started on the iPhone shows here, instead of a rest; one
    /// stopped there leaves nothing to ask.
    private mutating func followClock(from before: WatchWorkout?) {
        guard let clocked = workout?.clockedSet else { return askedByTickOn = nil }
        guard before?.clockedSet?.id != clocked.id else { return }
        rest = nil
        currentSetID = clocked.id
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
            case .start, .finish, .finishIdle, .goOn, .heartRate, .energy, .measureHeartRate, .discard:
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
        case .reps, .heartRate:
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
        case .heartRate: return "bpm"
        default: return label
        }
    }
}

extension WatchSet {
    /// What was offered from the last time is what was done, and now stands
    /// in the set. Not where a clock or a sensor had the say.
    fileprivate mutating func logHints() {
        for index in values.indices where values[index].isEmpty {
            if values[index].kind == .heartRate || (values[index].kind == .time && timing != nil) { continue }
            values[index].number = values[index].hint
        }
    }
}
