import Foundation
import Testing
@testable import HippoTrophy

/// The clock of a set on the watch, and what the iPhone hears of it.
@MainActor
struct WatchClockTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func exercise(_ name: String, category: ExerciseCategory, tracksSets: Bool, mode: UnilateralMode = .bilateral) -> WatchExercise {
        WatchExercise(id: UUID(), name: name, orderIndex: 0, definitionID: UUID(), catalogKey: nil, instructions: "", supersetID: nil, modeRawValue: mode.rawValue, effortScale: .off, assistanceRawValue: Assistance.unassisted.rawValue, startSideRawValue: nil, machineID: nil, tracksSets: tracksSets, restSeconds: nil, lastTime: nil, categoryRawValue: category.rawValue)
    }

    private func set(_ number: Int, of exercise: WatchExercise, _ fields: [(WatchFieldKind, Double?, Double?)]) -> WatchSet {
        WatchSet(id: UUID(), exerciseID: exercise.id, setNumber: number, sideRawValue: SetSide.both.rawValue, sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: fields.enumerated().map { index, field in
            WatchValue(fieldKey: "f\(index)", label: field.0.rawValue, kindRawValue: field.0.rawValue, orderIndex: index, text: nil, number: field.1, hint: field.2)
        })
    }

    /// Two sets on the bike, then one of curls.
    private func log(planned: Double? = 600, timesSets: Bool? = true, measures: Bool = false) -> WatchLog {
        let bike = exercise("Bike", category: .cardio, tracksSets: true)
        let curl = exercise("Curl", category: .strength, tracksSets: true)
        let template = WatchWorkout(id: UUID(), name: "Both", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, timesSets: timesSets, exercises: [bike, curl], sets: [
            set(1, of: bike, [(.time, planned, 480), (.number, nil, 5), (.heartRate, 150, nil)]),
            set(2, of: bike, [(.time, planned, 480), (.number, nil, 5), (.heartRate, 150, nil)]),
            set(1, of: curl, [(.weight, 20, nil)]),
        ])
        var log = WatchLog()
        log.receive(WatchContext(weightUnitRawValue: "kg", templates: [template], running: nil, watchWorkout: nil, applied: [:], measuresHeartRate: measures), at: now)
        log.start(template, at: now)
        return log
    }

    /// Two sets of a hold, planned with 45 seconds.
    private func holds(_ mode: UnilateralMode) -> WatchLog {
        let hold = exercise("Hold", category: .isometrics, tracksSets: true, mode: mode)
        var sets = [1, 2].flatMap { number in
            (mode == .perSide ? [SetSide.left, .right] : [.both]).map { side in
                var set = set(number, of: hold, [(.weight, 20, nil), (.time, 45, nil)])
                set.sideRawValue = side.rawValue
                return set
            }
        }
        for index in sets.indices { sets[index].id = UUID() }
        var log = WatchLog()
        log.start(WatchWorkout(id: UUID(), name: "Holds", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, timesSets: true, exercises: [hold], sets: sets), at: now)
        return log
    }

    private func sets(_ log: WatchLog) throws -> [WatchSet] { try #require(log.workout?.sets) }

    private func updates(_ log: WatchLog) -> [WatchSet] {
        log.pending.compactMap { if case .update(let set) = $0.kind { set } else { nil } }
    }

    @Test func onlyAnOpenCardioSetOffersStart() throws {
        var log = log()
        let workout = try #require(log.workout)
        #expect(workout.sets.map(workout.offersStart) == [true, true, false])
        log.startClock(on: workout.sets[0].id, at: now)
        let running = try #require(log.workout)
        #expect(running.sets.map(running.offersStart) == [false, false, false])
    }

    @Test func aHoldIsTimedLikeCardio() throws {
        var log = holds(.bilateral)
        let ids = try sets(log).map(\.id)
        let workout = try #require(log.workout)
        #expect(workout.sets.map(workout.offersStart) == [true, true])
        log.startClock(on: ids[0], at: now)
        log.finishClock(at: now + 38)
        #expect(try sets(log)[0].isDone)
        #expect(try sets(log)[0].values.map(\.number) == [20, 38])
        #expect(log.rest?.kind == .afterSet)
        #expect(log.currentSetID == ids[1])
    }

    /// One row for two sides: the clock runs once for each, as the tick takes
    /// two taps.
    @Test func sameWeightIsTimedOncePerSide() throws {
        var log = holds(.oneSided)
        let ids = try sets(log).map(\.id)
        log.startClock(on: ids[0], at: now)
        log.finishClock(at: now + 40)
        #expect(try !sets(log)[0].isDone)
        #expect(log.oneSideDone == [ids[0]])
        #expect(log.rest?.kind == .betweenSides)
        #expect(log.rest?.endsAt == now + 70)
        #expect(log.currentSetID == ids[0])
        #expect(updates(log).last?.timing == nil, "the iPhone's clock is over too")

        log.startClock(on: ids[0], at: now + 70)
        #expect(log.rest == nil)
        #expect(log.workout?.clockedSet?.timing?.plannedSeconds == 40)
        log.finishClock(at: now + 105)
        #expect(try sets(log)[0].isDone)
        #expect(try sets(log)[0].values.map(\.number) == [20, 35])
        #expect(log.oneSideDone.isEmpty)
        #expect(log.rest?.kind == .afterSet)
        #expect(log.currentSetID == ids[1])
    }

    @Test func leftAndRightHaveAClockEach() throws {
        var log = holds(.perSide)
        let ids = try sets(log).map(\.id)
        log.startClock(on: ids[0], at: now)
        log.finishClock(at: now + 45)
        #expect(try sets(log).map(\.isDone) == [true, false, false, false])
        #expect(log.rest?.kind == .betweenSides)
        #expect(log.currentSetID == ids[1])
    }

    /// The tick tapped while the clock runs is its Done, a side at a time.
    @Test func aTapOnTheTickEndsTheClockOfOneSide() throws {
        var log = holds(.oneSided)
        let id = try sets(log)[0].id
        log.startClock(on: id, at: now)
        log.tick(id, at: now + 40)
        #expect(try !sets(log)[0].isDone)
        #expect(log.oneSideDone == [id])
    }

    /// Nothing is left to train the other side in.
    @Test func finishOnTheFirstSideEndsTheWholeSet() throws {
        var log = holds(.oneSided)
        let id = try sets(log)[0].id
        log.startClock(on: id, at: now)
        log.finish(openSets: .keep, at: now + 40)
        #expect(updates(log).last?.isDone == true)
        #expect(updates(log).last?.values.last?.number == 40)
    }

    @Test func turnedOffNothingOffersStart() throws {
        for setting in [false, nil] {
            let workout = try #require(log(timesSets: setting).workout)
            #expect(!workout.offersStart(workout.sets[0]))
        }
    }

    @Test func startReachesTheIPhoneAndEndsARest() throws {
        var log = log()
        let ids = try sets(log).map(\.id)
        log.tick(ids[0], at: now)
        #expect(log.rest != nil)
        log.startClock(on: ids[1], at: now + 30)
        #expect(log.rest == nil)
        #expect(log.currentSetID == ids[1])
        #expect(updates(log).last?.timing?.startedAt == now + 30)
        #expect(updates(log).last?.isDone == false)
    }

    @Test func doneFillsTheFieldsAndGoesOnLikeATick() throws {
        var log = log(measures: true)
        let ids = try sets(log).map(\.id)
        log.startClock(on: ids[0], at: now)
        for second in stride(from: 0, to: 700, by: 10) { log.heard(120, at: now + TimeInterval(second)) }
        log.finishClock(at: now + 700)

        let done = try sets(log)[0]
        #expect(done.isDone)
        #expect(done.doneAt == now + 700)
        #expect(done.values.map(\.number) == [700, 5, 120], "the time, the distance as offered, the heart rate")
        #expect(log.currentSetID == ids[1])
        #expect(log.rest?.setID == ids[0])
        #expect(updates(log).last == done)
    }

    /// Last time's duration is offered, not planned: the clock has the say.
    @Test func withoutAPlanTheTimeOnTheClockIsTaken() throws {
        var log = log(planned: nil)
        let id = try sets(log)[0].id
        log.startClock(on: id, at: now)
        #expect(log.workout?.clockedSet?.timing?.plannedSeconds == nil)
        log.tick(id, at: now + 90)
        #expect(try sets(log)[0].values.first?.number == 90)
        #expect(try sets(log)[0].isDone)
    }

    @Test func aTickAloneIsAsItAlwaysWas() throws {
        var log = log(planned: nil)
        log.tick(try sets(log)[0].id, at: now + 90)
        let set = try sets(log)[0]
        #expect(set.timing == nil)
        #expect(set.values.map(\.number) == [480, 5, 150])
    }

    @Test func aTickElsewhereAsksAndItsRestWaits() throws {
        var log = log()
        let ids = try sets(log).map(\.id)
        log.startClock(on: ids[0], at: now)
        #expect(!log.asksAboutClock(at: now + 60))
        log.tick(ids[2], at: now + 60)
        #expect(try sets(log)[2].isDone)
        #expect(log.rest == nil)
        #expect(log.asksAboutClock(at: now + 60))

        var answered = log
        answered.finishClock(at: now + 70, after: 40)
        #expect(answered.rest?.setID == ids[2])
        #expect(try sets(answered)[0].values.first?.number == 40)
        #expect(!answered.asksAboutClock(at: now + 70))

        log.keepClockGoing(at: now + 70)
        #expect(log.rest == nil)
        #expect(log.currentSetID == ids[0])
        #expect(!log.asksAboutClock(at: now + 70))
        #expect(log.asksAboutClock(at: now + 900))
    }

    /// While the clock runs, an hour without a tick is no forgotten workout.
    @Test func theClockHasTheSayOnWhatIsForgotten() throws {
        var log = log(planned: 5_400)
        log.startClock(on: try sets(log)[0].id, at: now)
        log.touch(at: now)
        #expect(log.idleVerdict(at: now + 7_300) == .active)
        #expect(log.idleVerdict(at: now + 8_100 + 7_200) == .end)
        log.finishIdle(at: now + 8_100 + 7_200)
        #expect(log.workout == nil)
        #expect(updates(log).last?.values.first?.number == 5_400)
        #expect(log.lastEnding?.endedAt == now + 5_400)
    }

    @Test func aClockThatStandsStillLeavesItToTheWorkout() throws {
        var log = log()
        log.startClock(on: try sets(log)[0].id, at: now)
        log.pauseClock(at: now + 120)
        log.touch(at: now + 120)
        #expect(log.idleVerdict(at: now + 120 + 3_600) == .ask)
        log.finishIdle(at: now + 120 + 7_200)
        #expect(updates(log).last?.values.first?.number == 120)
        #expect(log.lastEnding?.endedAt == now + 120)
    }

    @Test func finishEndsTheClockAndDoesNotAskAboutIt() throws {
        var log = log()
        log.startClock(on: try sets(log)[0].id, at: now)
        #expect(log.openSetCount == 2)
        log.finish(openSets: .remove, at: now + 300)
        #expect(updates(log).last?.isDone == true)
        #expect(updates(log).last?.values.first?.number == 300)
        #expect(log.workout == nil)
    }

    /// Done twice in a row: the second tap says Not Done, the third brings
    /// all of it back.
    @Test func aSecondTapOnDoneCostsNoMeasurement() throws {
        var log = log(measures: true)
        let id = try sets(log)[0].id
        log.startClock(on: id, at: now)
        for second in stride(from: 0, to: 700, by: 10) { log.heard(120, at: now + TimeInterval(second)) }
        log.finishClock(at: now + 700)
        let done = try sets(log)[0]
        log.tick(id, at: now + 701)
        #expect(try sets(log)[0].isDone == false)
        log.tick(id, at: now + 700)
        #expect(try sets(log)[0] == done)
    }

    @Test func aCopyOfATimedSetHasNoClock() throws {
        var log = log()
        let bike = try #require(log.workout?.exercises.first)
        log.startClock(on: try sets(log)[1].id, at: now)
        log.addSet(to: bike.id)
        #expect(try sets(log).count { $0.timing != nil } == 1)
    }

    // MARK: - Between the two

    private func context(_ workout: WatchWorkout, applied: Int) -> WatchContext {
        WatchContext(weightUnitRawValue: "kg", templates: [], running: workout, watchWorkout: nil, applied: [workout.id: applied], measuresHeartRate: true)
    }

    @Test func aClockStartedOnTheIPhoneShowsHereInsteadOfTheRest() throws {
        var log = log()
        let ids = try sets(log).map(\.id)
        log.tick(ids[2], at: now)
        var workout = try #require(log.workout)
        workout.sets[1].clocked.start(at: now + 20)
        log.receive(context(workout, applied: 9), at: now + 20)
        #expect(log.rest == nil)
        #expect(log.currentSetID == ids[1])
        #expect(log.workout?.clockedSet?.id == ids[1])
    }

    /// The iPhone has no measurement until the end; the watch fills it in.
    @Test func doneOnTheIPhoneTheWatchFillsInTheHeartRate() throws {
        var log = log(measures: true)
        log.startClock(on: try sets(log)[0].id, at: now)
        for second in stride(from: 0, to: 300, by: 10) { log.heard(131, at: now + TimeInterval(second)) }
        var workout = try #require(log.workout)
        workout.sets[0].clocked.finish(at: now + 300)
        #expect(workout.sets[0].clocked.heartRate == nil)
        log.receive(context(workout, applied: 9), at: now + 301)
        #expect(log.pending.count == 1)
        #expect(updates(log).first?.clocked.heartRate == 131)

        // Taken in over there, there is nothing more to say.
        let told = try #require(log.workout)
        log.receive(context(told, applied: 10), at: now + 302)
        #expect(log.pending.isEmpty)
    }

    /// What was answered on the iPhone is not asked here any more.
    @Test func anAnswerOnTheIPhoneTakesTheQuestionAway() throws {
        var log = log()
        let ids = try sets(log).map(\.id)
        log.startClock(on: ids[0], at: now)
        log.tick(ids[2], at: now + 60)
        var workout = try #require(log.workout)
        workout.sets[0].clocked.finish(at: now + 90)
        log.receive(context(workout, applied: 9), at: now + 90)
        #expect(!log.asksAboutClock(at: now + 90))
    }

    @Test func aRunningClockSurvivesBeingKept() throws {
        var log = log()
        log.startClock(on: try sets(log)[0].id, at: now)
        log.pauseClock(at: now + 10)
        #expect(try JSONDecoder().decode(WatchLog.self, from: JSONEncoder().encode(log)) == log)
    }
}
