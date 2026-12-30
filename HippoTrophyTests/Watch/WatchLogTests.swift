import Foundation
import Testing
@testable import HippoTrophy

/// The watch's side of a workout: what a tick does, what the iPhone is told,
/// and what its answer does to what is on the watch.
@MainActor
struct WatchLogTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func value(_ key: String = "weight", _ kind: WatchFieldKind = .weight, number: Double? = 60, hint: Double? = nil) -> WatchValue {
        WatchValue(fieldKey: key, label: key, kindRawValue: kind.rawValue, orderIndex: 0, text: nil, number: number, hint: hint)
    }

    private func set(_ number: Int, of exercise: WatchExercise, side: SetSide = .both, values: [WatchValue]? = nil) -> WatchSet {
        WatchSet(id: UUID(), exerciseID: exercise.id, setNumber: number, sideRawValue: side.rawValue, sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: values ?? [value()])
    }

    private func exercise(mode: UnilateralMode = .bilateral, supersetID: UUID? = nil, rest: Int? = nil) -> WatchExercise {
        WatchExercise(id: UUID(), name: "Curl", orderIndex: 0, definitionID: UUID(), catalogKey: nil, instructions: "", supersetID: supersetID, modeRawValue: mode.rawValue, effortScale: .levels, assistanceRawValue: Assistance.unassisted.rawValue, startSideRawValue: nil, machineID: nil, tracksSets: true, restSeconds: rest)
    }

    private func template(_ exercises: [WatchExercise], _ sets: [WatchSet], defaultRest: Int = 120, betweenSides: Int = 30) -> WatchWorkout {
        WatchWorkout(id: UUID(), name: "Push", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: defaultRest, betweenSidesRestSeconds: betweenSides, exercises: exercises, sets: sets)
    }

    private func started(_ template: WatchWorkout) -> WatchLog {
        var log = WatchLog()
        log.start(template, at: now)
        return log
    }

    private func simple() -> WatchLog {
        let curl = exercise()
        return started(template([curl], [set(1, of: curl), set(2, of: curl), set(3, of: curl)]))
    }

    private func context(running: WatchWorkout? = nil, watchWorkout: WatchWorkout? = nil, applied: [UUID: Int] = [:]) -> WatchContext {
        WatchContext(weightUnitRawValue: "kg", templates: [], running: running, watchWorkout: watchWorkout, applied: applied)
    }

    // MARK: - Starting

    @Test func aWorkoutStartedGetsIdsOfItsOwnAndTellsTheIPhoneAllOfIt() throws {
        let curl = exercise()
        let plan = template([curl], [set(1, of: curl)])
        let log = started(plan)
        let workout = try #require(log.workout)

        #expect(workout.id != plan.id)
        #expect(workout.exercises[0].id != curl.id)
        #expect(workout.sets[0].exerciseID == workout.exercises[0].id)
        #expect(workout.startedAt == now)
        #expect(log.pending.map(\.kind) == [.start(workout)])
    }

    /// A superset stays paired, under an id of its own, as in `copy`.
    @Test func aStartedSupersetStaysPairedUnderANewId() throws {
        let id = UUID()
        let a = exercise(supersetID: id)
        let b = exercise(supersetID: id)
        let workout = try #require(started(template([a, b], [set(1, of: a), set(1, of: b)])).workout)

        #expect(workout.exercises[0].supersetID == workout.exercises[1].supersetID)
        #expect(workout.exercises[0].supersetID != id)
    }

    @Test func nothingStartsOverAWorkoutRunning() throws {
        var log = simple()
        let running = try #require(log.workout?.id)
        let curl = exercise()
        log.start(template([curl], [set(1, of: curl)]), at: now)
        #expect(log.workout?.id == running)
    }

    // MARK: - Ticking

    @Test func doneMovesOnToTheNextSetAndStartsARest() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)

        #expect(log.workout?.sets[0].isDone == true)
        #expect(log.currentSetID == sets[1].id)
        #expect(log.rest?.setID == sets[0].id)
        #expect(log.rest?.totalSeconds == 120)
    }

    @Test func aTickKeepsItsTimeAndTakingItBackForgetsIt() throws {
        var log = simple()
        let first = try #require(log.currentSetID)
        log.tick(first, at: now + 60)
        #expect(log.workout?.sets[0].doneAt == now + 60)
        log.tick(first, at: now + 90)
        #expect(log.workout?.sets[0].doneAt == nil)
    }

    @Test func doneOnTheLastSetLeavesItOnScreen() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl)]))
        let only = try #require(log.currentSetID)
        log.tick(only, at: now)
        #expect(log.currentSetID == only)
    }

    // MARK: - All sets done

    @Test func finishIsOfferedOnceTheLastSetIsDone() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)
        log.tick(sets[1].id, at: now)
        #expect(!log.offersFinish)
        #expect(log.rest != nil)

        log.tick(sets[2].id, at: now)
        #expect(log.offersFinish)
        #expect(log.rest == nil)
    }

    /// A set passed over is still to do, whichever was done last.
    @Test func finishIsNotOfferedWithASetPassedOver() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        log.select(sets[2].id)
        log.tick(sets[2].id, at: now)
        #expect(!log.offersFinish)
        #expect(log.rest != nil)
    }

    @Test func oneSideOfTheLastSetDoesNotOfferFinish() throws {
        let row = exercise(mode: .oneSided)
        var log = started(template([row], [set(1, of: row)]))
        let only = try #require(log.currentSetID)
        log.tick(only, at: now)
        #expect(!log.offersFinish)
        #expect(log.rest?.kind == .betweenSides)
        log.tick(only, at: now)
        #expect(log.offersFinish)
    }

    @Test func aSetGoneBackToShowsInsteadOfFinishUntilItIsLeft() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        for set in sets { log.tick(set.id, at: now) }

        log.select(sets[0].id)
        #expect(!log.offersFinish)
        #expect(log.isLookingBack)
        log.stopLookingBack()
        #expect(log.offersFinish)
    }

    @Test func aTickTakenBackAndSetAgainOffersFinishAgain() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        for set in sets { log.tick(set.id, at: now) }

        log.select(sets[2].id)
        log.tick(sets[2].id, at: now)
        #expect(!log.offersFinish)
        log.tick(sets[2].id, at: now)
        #expect(log.offersFinish)
    }

    @Test func aSetAddedAfterTheLastIsToDoFirst() throws {
        var log = simple()
        let workout = try #require(log.workout)
        for set in workout.sets { log.tick(set.id, at: now) }
        log.addSet(to: workout.exercises[0].id)
        #expect(!log.offersFinish)
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.offersFinish)
    }

    @Test func theLastSetDoneOnTheIPhoneOffersFinishAndEndsTheRest() throws {
        var log = simple()
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)
        log.tick(sets[1].id, at: now)
        var there = try #require(log.workout)
        there.sets[2].isDone = true
        log.receive(context(watchWorkout: there, applied: [there.id: 100]), at: now)
        #expect(log.offersFinish)
        #expect(log.rest == nil)
    }

    @Test func aWorkoutWithoutSetsDoesNotOfferFinish() {
        #expect(!started(template([], [])).offersFinish)
    }

    @Test func doneAgainTakesTheTickBack() throws {
        var log = simple()
        let first = try #require(log.currentSetID)
        log.tick(first, at: now)
        log.tick(first, at: now)
        #expect(log.workout?.sets[0].isDone == false)
    }

    /// What the watch showed from the last time is what Done means.
    @Test func doneLogsWhatWasOfferedWhereNothingWasEntered() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl, values: [value(number: nil, hint: 62.5)])]))
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.workout?.sets[0].values[0].number == 62.5)
    }

    @Test func doneLeavesAFieldWithNothingOfferedEmpty() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl, values: [value(number: nil)])]))
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.workout?.sets[0].values[0].number == nil)
        #expect(log.workout?.sets[0].isDone == true)
    }

    /// Same Weight takes two ticks, with the rest between sides after the
    /// first; only the second makes it a set done.
    @Test func aSameWeightSetTakesTwoTicks() throws {
        let row = exercise(mode: .oneSided)
        var log = started(template([row], [set(1, of: row), set(2, of: row)]))
        let first = try #require(log.currentSetID)

        log.tick(first, at: now)
        #expect(log.workout?.sets[0].isDone == false)
        #expect(log.oneSideDone.contains(first))
        #expect(log.rest?.kind == .betweenSides)
        #expect(log.rest?.totalSeconds == 30)
        #expect(log.currentSetID == first)

        log.tick(first, at: now)
        #expect(log.workout?.sets[0].isDone == true)
        #expect(log.rest?.kind == .afterSet)
    }

    /// One side done is not sent: on the iPhone too it is only a step.
    @Test func oneSideDoneTellsTheIPhoneNothing() throws {
        let row = exercise(mode: .oneSided)
        var log = started(template([row], [set(1, of: row)]))
        let count = log.pending.count
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.pending.count == count)
    }

    @Test func leftThenRightRestsBetweenTheSides() throws {
        let row = exercise(mode: .perSide)
        var log = started(template([row], [set(1, of: row, side: .left), set(1, of: row, side: .right), set(2, of: row, side: .left)]))
        let sets = try #require(log.workout?.sets)

        log.tick(sets[0].id, at: now)
        #expect(log.rest?.kind == .betweenSides)
        log.tick(sets[1].id, at: now)
        #expect(log.rest?.kind == .afterSet)
    }

    /// In a superset only a round rests: not after A, after B.
    @Test func aSupersetRestsOnlyAfterARound() throws {
        let id = UUID()
        let a = exercise(supersetID: id)
        let b = exercise(supersetID: id, rest: 90)
        var log = started(template([a, b], [set(1, of: a), set(1, of: b), set(2, of: a), set(2, of: b)]))
        let sets = try #require(log.workout?.sets)

        log.tick(sets[0].id, at: now)
        #expect(log.rest == nil)
        log.tick(sets[1].id, at: now)
        #expect(log.rest?.totalSeconds == 90)
    }

    /// The round starts again with the other exercise, and that is what the
    /// notification at the end of the rest says.
    @Test func theRestAfterARoundLeadsToTheOtherExercise() throws {
        let id = UUID()
        let a = exercise(supersetID: id)
        var b = exercise(supersetID: id)
        b.name = "Row"
        var log = started(template([a, b], [set(1, of: a), set(1, of: b), set(2, of: a), set(2, of: b)]))
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)
        log.tick(sets[1].id, at: now)

        let rest = try #require(log.rest)
        #expect(rest.kind == .afterSet)
        #expect(RestEndMessage(for: rest).body == "Next up: Curl.")
    }

    @Test func aRestSetToNoneDoesNotStart() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl)], defaultRest: 0))
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.rest == nil)
    }

    @Test func takingMoreOffARestThanIsLeftEndsIt() throws {
        var log = simple()
        log.tick(try #require(log.currentSetID), at: now)
        log.adjustRest(by: -500, at: now)
        #expect(log.rest == nil)
    }

    // MARK: - On the way to another exercise

    private func twoExercises() -> WatchLog {
        let curl = exercise()
        var row = exercise()
        row.name = "Row"
        return started(template([curl, row], [set(1, of: curl), set(2, of: curl), set(1, of: row), set(2, of: row)]))
    }

    @Test func theLastSetOfAnExerciseCountsUpToTheNextOne() throws {
        var log = twoExercises()
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)
        #expect(log.rest?.kind == .afterSet)
        log.tick(sets[1].id, at: now + 100)
        #expect(log.rest?.kind == .nextExercise)
        #expect(log.rest?.shownExerciseName == "Row")
        #expect(log.rest?.totalSeconds == 120)
        log.tick(sets[2].id, at: now + 400)
        #expect(log.rest?.kind == .afterSet)
    }

    @Test func theLastSetOfTheWorkoutIsNotRestedFrom() throws {
        var log = twoExercises()
        for set in try #require(log.workout?.sets) { log.tick(set.id, at: now) }
        #expect(log.rest == nil)
    }

    /// A set passed over earlier is what comes after the last one.
    @Test func goingBackToAnExerciseCountsUpToo() throws {
        var log = twoExercises()
        let sets = try #require(log.workout?.sets)
        for index in [0, 2, 3] { log.tick(sets[index].id, at: now) }
        #expect(log.rest?.kind == .nextExercise)
        #expect(log.rest?.shownExerciseName == "Curl")
    }

    /// Its two exercises are one place: only after its last round is there
    /// somewhere to go, and into a superset there is as well.
    @Test func aSupersetIsOnePlace() throws {
        let id = UUID()
        let a = exercise(supersetID: id)
        let b = exercise(supersetID: id)
        let row = exercise()
        var log = started(template([row, a, b], [set(1, of: row), set(1, of: a), set(1, of: b), set(2, of: a), set(2, of: b), set(2, of: row)]))
        let sets = try #require(log.workout?.sets)
        var kinds: [RestKind?] = []
        for set in sets.prefix(5) {
            log.tick(set.id, at: now)
            kinds.append(log.rest?.kind)
        }
        #expect(kinds == [.nextExercise, nil, .afterSet, nil, .nextExercise])
    }

    @Test func noRestMeansNothingCountsUpEither() throws {
        let curl = exercise(rest: 0)
        let row = exercise()
        var log = started(template([curl, row], [set(1, of: curl), set(1, of: row)]))
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.rest == nil)
    }

    /// Counting up it would never end by itself.
    @Test func theNextSetDoneOnTheIPhoneEndsIt() throws {
        var log = twoExercises()
        let sets = try #require(log.workout?.sets)
        log.tick(sets[0].id, at: now)
        log.tick(sets[1].id, at: now)
        var there = try #require(log.workout)
        log.receive(context(running: there, applied: [there.id: log.pending.last?.seq ?? 0]), at: now + 10)
        #expect(log.rest?.kind == .nextExercise, "nothing done since")
        there.sets[2].isDone = true
        log.receive(context(running: there), at: now + 200)
        #expect(log.rest == nil)
        #expect(log.currentSetID == there.sets[3].id)
    }

    // MARK: - Changing a set

    @Test func theCrownMovesAWeightInHalvesAndTheButtonsInPlates() throws {
        var log = simple()
        let id = try #require(log.currentSetID)
        log.step("weight", of: id, by: 3, .crown)
        #expect(log.workout?.sets[0].values[0].number == 61.5)
        log.step("weight", of: id, by: -1, .button)
        #expect(log.workout?.sets[0].values[0].number == 59)
    }

    /// A quarter step stays what it was: the crown moves from the number, it
    /// does not snap it to its own.
    @Test func aQuarterStepKeepsItsQuarter() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl, values: [value(number: 11.25)])]))
        log.step("weight", of: try #require(log.currentSetID), by: 1, .crown)
        #expect(log.workout?.sets[0].values[0].number == 11.75)
    }

    @Test func aStepStartsFromWhatWasOffered() throws {
        let curl = exercise()
        var log = started(template([curl], [set(1, of: curl, values: [value("reps", .reps, number: nil, hint: 8)])]))
        log.step("reps", of: try #require(log.currentSetID), by: 2, .crown)
        #expect(log.workout?.sets[0].values[0].number == 10)
    }

    @Test func nothingGoesBelowZero() throws {
        var log = simple()
        log.step("weight", of: try #require(log.currentSetID), by: -1000, .button)
        #expect(log.workout?.sets[0].values[0].number == 0)
    }

    @Test func aPoundStepIsAPound() {
        #expect(abs(WatchStep.size(of: .weight, .crown, unit: .pounds) - 0.45359237) < 0.000001)
        #expect(abs(WatchStep.size(of: .weight, .button, unit: .pounds) - 5 * 0.45359237) < 0.000001)
    }

    /// Turning the crown from 60 to 80 is one change, not forty.
    @Test func manyTurnsLeaveOneOperationStanding() throws {
        var log = simple()
        let id = try #require(log.currentSetID)
        for _ in 0..<40 { log.step("weight", of: id, by: 1, .crown) }

        let updates = log.pending.filter { if case .update = $0.kind { return true } else { return false } }
        #expect(updates.count == 1)
        #expect(log.pending.count == 2)
        #expect(log.pending.map(\.seq) == log.pending.map(\.seq).sorted())
    }

    @Test func theSameRatingAgainTakesItBack() throws {
        var log = simple()
        let id = try #require(log.currentSetID)
        log.rate(id, .level(.hard))
        #expect(log.workout?.sets[0].effortValue == 2)
        log.rate(id, .level(.hard))
        #expect(log.workout?.sets[0].effortValue == nil)
    }

    @Test func switchingTheScaleDropsTheRatingsAndTellsTheIPhone() throws {
        var log = simple()
        let workout = try #require(log.workout)
        let exerciseID = workout.exercises[0].id
        log.rate(workout.sets[0].id, .level(.hard))
        #expect(log.ratingsDiscarded(bySwitchingScaleOf: exerciseID) == 1)

        log.switchEffortScale(of: exerciseID, to: .rir)

        #expect(log.workout?.exercises[0].effortScale == .rir)
        #expect(log.workout?.sets.allSatisfy { $0.effortValue == nil } == true)
        #expect(log.ratingsDiscarded(bySwitchingScaleOf: exerciseID) == 0)
        #expect(log.pending.last?.kind == .switchScale(exerciseID: exerciseID, to: .rir))
    }

    /// The iPhone answers before it has heard of the switch: the scale and a
    /// rating given on it since stand on top of its word.
    @Test func aScaleSwitchedHereStaysOnTopOfTheIPhonesWord() throws {
        var log = simple()
        let before = try #require(log.workout)
        log.switchEffortScale(of: before.exercises[0].id, to: .rir)
        log.rate(before.sets[0].id, .rir(2))

        log.receive(context(running: before, applied: [before.id: 1]))

        #expect(log.workout?.exercises[0].effortScale == .rir)
        #expect(log.workout?.sets[0].effortValue == 2)
    }

    @Test func anAddedSetCopiesTheLastAndGoesToIt() throws {
        var log = simple()
        let exerciseID = try #require(log.workout?.exercises[0].id)
        log.addSet(to: exerciseID)
        let sets = try #require(log.workout?.sets)

        #expect(sets.map(\.setNumber) == [1, 2, 3, 4])
        #expect(sets[3].values == sets[2].values)
        #expect(sets[3].isDone == false)
        #expect(log.currentSetID == sets[3].id)
        #expect(log.pending.last?.kind == .addSet(sets[3], after: sets[2].id))
    }

    // MARK: - Ending

    @Test func finishSaysHowLongItTookAndWhatBecomesOfTheOpenSets() throws {
        var log = simple()
        let id = try #require(log.workout?.id)
        log.finish(openSets: .remove, at: now.addingTimeInterval(1800))

        #expect(log.workout == nil)
        #expect(log.pending.last == WatchOp(seq: 2, workoutID: id, kind: .finish(durationSeconds: 1800, openSets: .remove)))
    }

    /// An answer on its way from before the iPhone heard of the end.
    // MARK: - Forgotten

    private let hour: TimeInterval = 3600

    @Test func anHourWithoutAChangeAsksAndTwoEnd() throws {
        var log = simple()
        #expect(log.idleVerdict(at: now + hour - 1) == .active)
        #expect(log.idleVerdict(at: now + hour) == .ask)
        #expect(log.idleVerdict(at: now + 2 * hour) == .end)

        log.goOn(at: now + hour)
        #expect(log.idleVerdict(at: now + 2 * hour) == .ask)
        #expect(log.pending.last?.kind == .goOn(at: now + hour))
    }

    @Test func aForgottenWorkoutEndsWithItsLastSet() throws {
        var log = simple()
        let set = try #require(log.currentSetID)
        log.tick(set, at: now + 600)
        log.touch(at: now + 700)
        log.finishIdle()
        #expect(log.workout == nil)
        #expect(log.pending.last?.kind == .finishIdle(endedAt: now + 600, idleSince: now + 700))
    }

    @Test func withNothingDoneItStaysUnlessTheAnswerWasFinish() {
        var log = simple()
        log.finishIdle()
        #expect(log.workout != nil)
        log.finishForgotten(at: now + hour)
        #expect(log.workout == nil)
        #expect(log.pending.last?.kind == .finish(durationSeconds: 3600, openSets: .keep))
    }

    /// Resumed on the iPhone after the watch had ended it.
    @Test func aWorkoutTakenUpAgainOnTheIPhoneComesBack() throws {
        var log = simple()
        let workout = try #require(log.workout)
        log.finish(openSets: .keep, at: now + 60)
        let ending = try #require(log.pending.last?.seq)

        log.receive(context(running: workout, applied: [workout.id: ending - 1]))
        #expect(log.workout == nil)
        log.receive(context(applied: [workout.id: ending]))
        // On its way since before the iPhone heard of the end.
        log.receive(context(running: workout, applied: [workout.id: ending - 1]))
        #expect(log.workout == nil)
        log.receive(context(running: workout, applied: [workout.id: ending]))
        #expect(log.workout?.id == workout.id)
    }

    @Test func aChangeFromTheIPhoneStartsTheHourAnew() throws {
        var log = simple()
        var workout = try #require(log.workout)
        log.receive(context(running: workout), at: now + 100)
        #expect(log.lastActivityAt == now)
        workout.sets[0].isDone = true
        log.receive(context(running: workout), at: now + 200)
        #expect(log.lastActivityAt == now + 200)
        #expect(log.lastActivityHere == false)
    }

    // MARK: - Heart rate

    private func measuring() -> WatchLog {
        var log = WatchLog()
        var word = context()
        word.measuresHeartRate = true
        log.receive(word)
        let curl = exercise()
        log.start(template([curl], [set(1, of: curl), set(2, of: curl)]), at: now)
        return log
    }

    private func heartRates(in log: WatchLog) -> [HeartRate] {
        log.pending.compactMap { if case .heartRate(let rate) = $0.kind { rate } else { nil } }
    }

    @Test func itAsksOnceAndTheAnswerStandsUntilTheIPhoneHasIt() throws {
        var log = simple()
        #expect(log.asksAboutHeartRate)
        #expect(!log.measures(at: now))
        log.answerAboutHeartRate(true)
        #expect(!log.asksAboutHeartRate)
        #expect(log.measures(at: now))
        #expect(log.keepsInHealth)
        #expect(log.pending.last?.kind == .measureHeartRate(true))

        // An answer from before it heard.
        log.receive(context(running: log.workout))
        #expect(log.measures(at: now))
    }

    @Test func nothingIsMeasuredWithoutAWorkoutOrInOneLogged() throws {
        var log = measuring()
        #expect(log.measures(at: now))
        var workout = try #require(log.workout)
        workout.startedAt = nil
        var word = context(running: workout)
        word.measuresHeartRate = true
        log.receive(word)
        #expect(!log.measures(at: now))
        log.discard()
        #expect(!log.measures(at: now))
    }

    /// It stays open with nothing done, but nobody measures an evening.
    @Test func measuringEndsInAWorkoutLeftAloneWithNothingDone() {
        var log = measuring()
        log.heard(80, at: now + 5)
        #expect(!log.measures(at: now + 2 * hour))
        log.finishIdle()
        #expect(log.workout != nil)
        #expect(log.recorder == nil)
    }

    @Test func finishHandsOverWhatWasMeasuredBeforeTheEnd() throws {
        var log = measuring()
        for second in stride(from: 0, to: 60, by: 5) { log.heard(100, at: now + Double(second)) }
        log.finish(openSets: .keep, at: now + 60)
        #expect(heartRates(in: log).map(\.average) == [100])
        guard case .finish = log.pending.last?.kind else { Issue.record("the end comes last"); return }
        #expect(log.lastEnding?.endedAt == now + 60)
    }

    @Test func aForgottenWorkoutIsMeasuredUpToItsLastSet() throws {
        var log = measuring()
        log.heard(120, at: now)
        log.tick(try #require(log.currentSetID), at: now + 10)
        log.touch(at: now + 10)
        log.heard(60, at: now + 20)
        log.finishIdle()
        let rate = try #require(heartRates(in: log).first)
        #expect(rate.parts.flatMap(\.values) == [120])
        #expect(log.lastEnding?.endedAt == now + 10)
    }

    @Test func discardedTheMeasurementGoesToo() {
        var log = measuring()
        log.heard(120, at: now)
        log.discard()
        #expect(heartRates(in: log).isEmpty)
        #expect(log.lastEnding != nil)
        #expect(log.lastEnding?.endedAt == nil)
    }

    /// Finished on the iPhone, the measurement is still owed; discarded there,
    /// it is not.
    @Test func anEndOnTheIPhoneIsTheMeasurementsToo() throws {
        for endedAt in [now + 20, nil] {
            var log = measuring()
            let workout = try #require(log.workout)
            var word = context(running: workout, applied: [workout.id: 1])
            word.measuresHeartRate = true
            log.receive(word)
            for second in stride(from: 0, to: 40, by: 10) { log.heard(100, at: now + Double(second)) }
            var over = context(applied: [workout.id: 1])
            over.measuresHeartRate = true
            over.endings = [WorkoutEnding(workoutID: workout.id, endedAt: endedAt)]
            log.receive(over)
            #expect(log.workout == nil)
            #expect(heartRates(in: log).map { $0.parts.flatMap(\.values).count } == (endedAt == nil ? [] : [2]))
            #expect(log.lastEnding == WorkoutEnding(workoutID: workout.id, endedAt: endedAt))
        }
    }

    private func energies(in log: WatchLog) -> [BurnedEnergy] {
        log.pending.compactMap { if case .energy(let energy) = $0.kind { energy } else { nil } }
    }

    @Test func finishHandsOverTheCalories() {
        var log = measuring()
        log.burned(active: 4, resting: 1, at: now + 60)
        log.burned(active: 90, resting: 20, at: now + 600)
        log.finish(openSets: .keep, at: now + 620)
        #expect(energies(in: log) == [BurnedEnergy(active: 90, resting: 20)])
        guard case .finish = log.pending.last?.kind else { Issue.record("the end comes last"); return }
    }

    /// What the evening after it burned is no part of a forgotten workout.
    @Test func aForgottenWorkoutCountsUpToItsLastSet() throws {
        var log = measuring()
        for minute in 1...40 { log.burned(active: Double(minute) * 10, resting: Double(minute), at: now + Double(minute) * 60) }
        log.tick(try #require(log.currentSetID), at: now + 20 * 60)
        log.touch(at: now + 20 * 60)
        log.finishIdle()
        #expect(energies(in: log) == [BurnedEnergy(active: 200, resting: 20)])
    }

    @Test func discardedTheCaloriesGoToo() {
        var log = measuring()
        log.burned(active: 90, resting: 20, at: now + 600)
        log.discard()
        #expect(energies(in: log).isEmpty)
    }

    @Test func aWorkoutEndedHereIsNotBroughtBackByALateAnswer() throws {
        var log = simple()
        let workout = try #require(log.workout)
        log.finish(openSets: .keep, at: now)
        log.receive(context(running: workout))
        #expect(log.workout == nil)
    }

    // MARK: - The iPhone's answer

    @Test func whatTheIPhoneTookInIsForgotten() throws {
        var log = simple()
        let workout = try #require(log.workout)
        log.tick(workout.sets[0].id, at: now)
        log.receive(context(running: workout, applied: [workout.id: 1]))
        #expect(log.pending.map(\.seq) == [2])
    }

    /// What the iPhone has not heard yet is not undone by what it says.
    @Test func whatTheIPhoneHasNotHeardStaysOnTopOfItsWord() throws {
        var log = simple()
        let workout = try #require(log.workout)
        log.tick(workout.sets[0].id, at: now)
        log.receive(context(running: workout, applied: [workout.id: 1]))
        #expect(log.workout?.sets[0].isDone == true)
    }

    @Test func whatChangedOnTheIPhoneComesOver() throws {
        var log = simple()
        var workout = try #require(log.workout)
        workout.sets[1].values[0].number = 100
        workout.name = "Renamed"
        log.receive(context(running: workout, applied: [workout.id: 1]))
        #expect(log.workout?.sets[1].values[0].number == 100)
        #expect(log.workout?.name == "Renamed")
    }

    @Test func aSetDoneOnTheIPhoneMovesTheGuideOn() throws {
        var log = simple()
        var workout = try #require(log.workout)
        workout.sets[0].isDone = true
        log.receive(context(running: workout, applied: [workout.id: 1]))
        #expect(log.currentSetID == workout.sets[1].id)
    }

    /// Gone back to in the list, to correct it: an answer does not move it on.
    @Test func aSetGoneBackToStaysWhenTheIPhoneAnswers() throws {
        var log = simple()
        let workout = try #require(log.workout)
        log.tick(workout.sets[0].id, at: now)
        log.select(workout.sets[0].id)
        var answer = workout
        answer.sets[0].isDone = true
        log.receive(context(running: answer, applied: [workout.id: 2]))
        #expect(log.currentSetID == workout.sets[0].id)
    }

    @Test func aTemplateWithoutSetsIsNotOfferedToStart() {
        let curl = exercise()
        let empty = template([curl], [])
        let planned = template([curl], [set(1, of: curl)])
        var log = WatchLog()
        log.receive(WatchContext(weightUnitRawValue: "kg", templates: [empty, planned], running: nil, watchWorkout: nil, applied: [:]))
        #expect(log.startableTemplates.map(\.id) == [planned.id])
    }

    @Test func aSetDeletedOnTheIPhoneMovesTheGuideOn() throws {
        var log = simple()
        var workout = try #require(log.workout)
        workout.sets.removeFirst()
        log.receive(context(running: workout, applied: [workout.id: 1]))
        #expect(log.currentSetID == workout.sets[0].id)
    }

    /// Started here and not heard of over there: an answer without it says
    /// nothing, as the iPhone may simply not have it yet.
    @Test func aWorkoutTheIPhoneHasNotHeardOfGoesOn() {
        var log = simple()
        log.receive(context())
        #expect(log.workout != nil)
    }

    @Test func aWorkoutTheIPhoneTookInAndNoLongerHasEndedThere() throws {
        var log = simple()
        let id = try #require(log.workout?.id)
        log.receive(context(applied: [id: 1]))
        #expect(log.workout == nil)
    }

    /// The iPhone trains another: the watch's goes on, as the one it reports
    /// apart.
    @Test func aWorkoutBesidesTheOneOnTheIPhoneGoesOn() throws {
        var log = simple()
        let workout = try #require(log.workout)
        let curl = exercise()
        log.receive(context(running: template([curl], [set(1, of: curl)]), watchWorkout: workout, applied: [workout.id: 1]))
        #expect(log.workout?.id == workout.id)
    }

    @Test func aWorkoutStartedOnTheIPhoneComesOverWithItsCurrentSet() throws {
        let curl = exercise()
        var sets = [set(1, of: curl), set(2, of: curl)]
        sets[0].isDone = true
        var log = WatchLog()
        log.receive(context(running: template([curl], sets)))
        #expect(log.currentSetID == sets[1].id)
        #expect(log.pending.isEmpty)
    }

    @Test func aWorkoutOverOnTheIPhoneIsOverHere() throws {
        let curl = exercise()
        let running = template([curl], [set(1, of: curl)])
        var log = WatchLog()
        log.receive(context(running: running))
        log.receive(context())
        #expect(log.workout == nil)
    }

    /// A reinstalled watch counts from where the iPhone stands, or the iPhone
    /// would take its new operations for ones it has.
    @Test func numberingGoesOnFromWhatTheIPhoneHas() throws {
        let curl = exercise()
        let running = template([curl], [set(1, of: curl)])
        var log = WatchLog()
        log.receive(context(running: running, applied: [running.id: 7]))
        log.tick(running.sets[0].id, at: now)
        #expect(log.pending.first?.seq == 8)
    }

    @Test func aLogSurvivesBeingKept() throws {
        var log = simple()
        log.tick(try #require(log.currentSetID), at: now)
        let data = try JSONEncoder().encode(log)
        #expect(try JSONDecoder().decode(WatchLog.self, from: data) == log)
    }

    @Test func theLayoutForRatingsComesFromTheIPhone() {
        var log = WatchLog()
        #expect(log.effortLayout == .list)
        log.receive(WatchContext(weightUnitRawValue: "kg", effortLayout: .grid, templates: [], running: nil, watchWorkout: nil, applied: [:]))
        #expect(log.effortLayout == .grid)
    }

    // MARK: - Words that overtake each other

    private func word(_ unit: String, madeAt: Date?) -> WatchContext {
        WatchContext(weightUnitRawValue: unit, templates: [], running: nil, watchWorkout: nil, applied: [:], madeAt: madeAt)
    }

    @Test func anOlderWordIsNoWord() {
        var log = WatchLog()
        log.receive(word("lb", madeAt: now + 10), isAnswer: true)
        log.receive(word("kg", madeAt: now))
        #expect(log.weightUnitRawValue == "lb")
        log.receive(word("kg", madeAt: now + 11))
        #expect(log.weightUnitRawValue == "kg")
    }

    /// The same one again may bring the history an answer had no room for.
    @Test func theSameWordAgainIsTaken() {
        var log = WatchLog()
        let answer = word("kg", madeAt: now)
        log.receive(answer, isAnswer: true)
        #expect(log.history == nil)
        var whole = answer
        whole.history = [UUID(): []]
        log.receive(whole)
        #expect(log.history == whole.history)
    }

    /// The iPhone's clock was set back an hour: what it answers is still now,
    /// and what follows is measured by that.
    @Test func anAnswerCountsWhateverTheClockSays() {
        var log = WatchLog()
        log.receive(word("kg", madeAt: now + 3600))
        log.receive(word("lb", madeAt: now), isAnswer: true)
        #expect(log.weightUnitRawValue == "lb")
        log.receive(word("kg", madeAt: now + 1))
        #expect(log.weightUnitRawValue == "kg")
    }

    /// The watch app is updated apart from the iPhone's, which then says no
    /// moment.
    @Test func aWordWithoutAMomentIsTakenAsEver() {
        var log = WatchLog()
        log.receive(word("kg", madeAt: now))
        log.receive(word("lb", madeAt: nil))
        #expect(log.weightUnitRawValue == "lb")
    }

    // MARK: - On screen

    @Test func anEmptyFieldShowsWhatIsOffered() {
        #expect(value(number: nil, hint: 62.5).displayText(unit: .kilograms) == 62.5.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)))
        #expect(value(number: nil).displayText(unit: .kilograms) == nil)
    }

    @Test func aDurationReadsAsMinutes() {
        #expect(value("t", .time, number: 510).displayText(unit: .kilograms) == "8:30")
    }
}
