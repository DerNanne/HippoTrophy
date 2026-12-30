import Foundation
import Testing
@testable import HippoTrophy

/// An interval training on the watch, and how it and the iPhone stay on the
/// same phase.
@MainActor
struct WatchIntervalTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let plan = IntervalPlan(block: [.init(.hard, seconds: 30, setting: 8), .init(.easy, seconds: 90, setting: 3)], rounds: 2)

    private func value(_ key: Int, _ label: String, _ kind: WatchFieldKind, _ number: Double? = nil, text: String? = nil) -> WatchValue {
        WatchValue(fieldKey: "f\(key)", label: label, kindRawValue: kind.rawValue, orderIndex: key - 1, text: text, number: number, hint: kind == .number ? 7 : nil)
    }

    /// Two rounds of 30 and 90 seconds on the bike, then one of curls.
    private func log(startedHere: Bool = true, timesSets: Bool = false) throws -> WatchLog {
        func exercise(_ name: String, _ category: ExerciseCategory) -> WatchExercise {
            WatchExercise(id: UUID(), name: name, orderIndex: 0, definitionID: UUID(), catalogKey: nil, instructions: "", supersetID: nil, modeRawValue: UnilateralMode.bilateral.rawValue, effortScale: .off, assistanceRawValue: Assistance.unassisted.rawValue, startSideRawValue: nil, machineID: nil, tracksSets: true, restSeconds: nil, categoryRawValue: category.rawValue)
        }
        func set(_ number: Int, _ exercise: WatchExercise, _ values: [WatchValue]) -> WatchSet {
            WatchSet(id: UUID(), exerciseID: exercise.id, setNumber: number, sideRawValue: SetSide.both.rawValue, sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: values)
        }
        let bike = exercise("Bike Intervals", .cardio)
        let curl = exercise("Curl", .strength)
        let phases = plan.phases.enumerated().map { index, phase in
            set(index + 1, bike, [
                value(1, "Round", .number, phase.round.map(Double.init)), value(2, "Intensity", .text, text: phase.intensity),
                value(3, "Duration", .time, phase.seconds.map(Double.init)), value(4, "Distance (km)", .number),
                value(5, "Level", .number, phase.setting), value(6, "Heart Rate", .heartRate)
            ])
        }
        let template = WatchWorkout(id: UUID(), name: "Both", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, timesSets: timesSets, exercises: [bike, curl], sets: phases + [set(1, curl, [value(1, "Weight", .weight, 20)])])
        var log = WatchLog()
        if startedHere {
            log.start(template, at: now)
        } else {
            var workout = template
            workout.startedAt = now
            log.receive(context(workout, applied: 0), at: now)
        }
        return log
    }

    private func context(_ workout: WatchWorkout, applied: Int) -> WatchContext {
        WatchContext(weightUnitRawValue: "kg", templates: [], running: workout, watchWorkout: nil, applied: [workout.id: applied], measuresHeartRate: true)
    }

    private func started(startedHere: Bool = true) throws -> WatchLog {
        var log = try log(startedHere: startedHere)
        log.startClock(on: try sets(log)[0].id, at: now)
        log.touch(at: now, here: startedHere)
        return log
    }

    private func sets(_ log: WatchLog) throws -> [WatchSet] { try #require(log.workout?.sets) }

    private func updates(_ log: WatchLog) -> [WatchSet] {
        log.pending.compactMap { if case .update(let set) = $0.kind { set } else { nil } }
    }

    @Test func intervalsOfferStartWhateverTheSettingSays() throws {
        let workout = try #require(try log(timesSets: false).workout)
        #expect(workout.sets.map(workout.offersStart) == [true, true, true, true, false])
    }

    @Test func thePhasesFollowEachOtherAndNoRestComes() throws {
        var log = try started()
        let ids = try sets(log).map(\.id)
        #expect(log.advanceIntervals(to: now + 29) == nil)
        #expect(log.advanceIntervals(to: now + 30)?.name == "Hard")
        #expect(log.currentSetID == ids[1])
        #expect(log.workout?.intervals(at: now + 30)?.phase.text == "Easy 1:30")
        log.advanceIntervals(to: now + 240)
        #expect(log.rest == nil)
        #expect(log.workout?.clockedSet == nil)
        #expect(log.currentSetID == ids[4], "on to the curls")
        #expect(try sets(log).map(\.isDone) == [true, true, true, true, false])
    }

    /// Last time's distance was not ridden again.
    @Test func whatWasNotMeasuredIsNotMadeUp() throws {
        var log = try started()
        log.advanceIntervals(to: now + 30)
        #expect(try sets(log)[0].values.map(\.number) == [1, nil, 30, nil, 8, nil])
    }

    @Test func aTickByHandStartsNoRest() throws {
        var log = try log()
        log.tick(try sets(log)[0].id, at: now)
        #expect(try sets(log)[0].isDone)
        #expect(log.rest == nil)
    }

    /// A set of curls in between: the intervals go on and stay on screen.
    @Test func aTickElsewhereDoesNotAsk() throws {
        var log = try started()
        let ids = try sets(log).map(\.id)
        log.tick(ids[4], at: now + 10)
        #expect(!log.asksAboutClock(at: now + 10))
        #expect(log.rest == nil)
        #expect(log.currentSetID == ids[0])
    }

    @Test func aPhaseLookedAtMeanwhileStaysOnScreen() throws {
        var log = try started()
        let ids = try sets(log).map(\.id)
        log.select(ids[4])
        log.advanceIntervals(to: now + 30)
        #expect(log.currentSetID == ids[4])
    }

    // MARK: - What the iPhone hears

    /// The iPhone works a change out for itself. Told of what the watch
    /// concludes, it would lose what was done on it since.
    @Test func aPhaseThatEndsByItselfIsNotSent() throws {
        var log = try started()
        let before = log.pending
        log.advanceIntervals(to: now + 125)
        #expect(log.pending == before)
    }

    @Test func somethingDoneHereBringsAllOfItAlong() throws {
        var log = try started()
        log.advanceIntervals(to: now + 125)
        log.skipInterval(at: now + 130)
        let sets = try sets(log)
        #expect(Set(updates(log).map(\.id)) == Set(sets.prefix(4).map(\.id)))
        #expect(updates(log).allSatisfy { update in sets.contains(update) })
        #expect(sets.prefix(4).map(\.isDone) == [true, true, true, false])
        #expect(sets[2].clocked.seconds == 10)
    }

    @Test func trainedHereTheEndIsSentByItself() throws {
        var log = try started()
        log.advanceIntervals(to: now + 500)
        #expect(updates(log).count == 4)
        #expect(updates(log).allSatisfy { $0.isDone })
    }

    @Test func trainedOnTheIPhoneTheEndIsItsOwnToFind() throws {
        var log = try started(startedHere: false)
        let before = log.pending
        log.advanceIntervals(to: now + 500)
        #expect(log.pending == before)
        // Finished here, nothing may be missing.
        log.finish(openSets: .keep, at: now + 600)
        #expect(updates(log).count == 4)
    }

    /// The wrist was down while a phase was skipped on the iPhone.
    @Test func whatWasDoneOnTheIPhoneStandsAgainstWhatTheWatchConcluded() throws {
        var log = try started(startedHere: false)
        var workout = try #require(log.workout)
        let bike = workout.sets[0].exerciseID
        var run = workout.intervalRun(of: bike)
        run.skip(at: now + 10)
        for (index, phase) in run.phases.enumerated() { workout.sets[index].clocked = phase }

        log.advanceIntervals(to: now + 95)
        #expect(log.workout?.intervals(at: now + 95)?.phase.name == "Easy")
        log.receive(context(workout, applied: 9), at: now + 101)
        #expect(log.workout?.intervals(at: now + 101)?.phase.name == "Hard")
        #expect(log.workout?.intervals(at: now + 101)?.secondsLeft(at: now + 101) == 29)
        #expect(log.pending.isEmpty)
        #expect(try sets(log)[0].clocked.seconds == 10)
    }

    /// The iPhone's word may be minutes old, from before it was put away.
    @Test func anOldWordFromTheIPhoneIsBroughtUpToDate() throws {
        var log = try started(startedHere: false)
        let old = try #require(log.workout)
        log.advanceIntervals(to: now + 125)
        let here = log
        log.receive(context(old, applied: 9), at: now + 126)
        #expect(try sets(log) == sets(here))
        #expect(log.currentSetID == here.currentSetID)
    }

    /// The watch app opened again reads the application context, which an answer
    /// has long overtaken. Taken for a change on the iPhone it cost the signals
    /// of the whole training: the watch took them back, and the iPhone went on
    /// leaving them to the watch.
    @Test func aWordFromBeforeStartDoesNotTakeTheSignalsAway() throws {
        var log = try log()
        var old = context(try #require(log.workout), applied: 1)
        old.madeAt = now - 5
        old.measuresHeartRate = nil
        log.receive(old, at: now)
        log.startClock(on: try sets(log)[0].id, at: now + 1)
        log.touch(at: now + 1)
        var answer = context(try #require(log.workout), applied: 99)
        answer.madeAt = now + 2
        log.receive(answer, isAnswer: true, at: now + 2)
        #expect(log.pending.isEmpty && log.lastActivityHere == true)
        log.advanceIntervals(to: now + 40)

        let before = log
        log.receive(old, at: now + 41)
        #expect(log == before)
        #expect(log.lastActivityHere == true)
        #expect(log.workout?.intervals(at: now + 41)?.phase.name == "Easy")
        #expect(!log.asksAboutHeartRate, "answered is answered")
    }

    /// A heart rate is nothing anybody did, and must not move the signals from
    /// the iPhone to the watch.
    @Test func aHeartRateFilledInIsMarkedAsOne() throws {
        var log = try started(startedHere: false)
        for second in stride(from: 0, to: 60, by: 5) { log.heard(140, at: now + TimeInterval(second)) }
        var workout = try #require(log.workout)
        var run = workout.intervalRun(of: workout.sets[0].exerciseID)
        run.advance(to: now + 31)
        for (index, phase) in run.phases.enumerated() { workout.sets[index].clocked = phase }
        log.receive(context(workout, applied: 9), at: now + 32)
        #expect(updates(log).map(\.clocked.heartRate) == [140])
        #expect(log.pending.allSatisfy { $0.isMeasurement == true })

        log.skipInterval(at: now + 40)
        #expect(log.pending.contains { $0.isMeasurement != true })
    }

    /// Asleep for hours, it neither asks nor takes the time as trained.
    @Test func sleptThroughItEndsWhenItEnded() throws {
        var log = try started()
        log.advanceIntervals(to: now + 9_000)
        #expect(log.lastActivityAt == now + 240)
        #expect(log.idleVerdict(at: now + 9_000) == .end)
        log.finishIdle(at: now + 9_000)
        #expect(log.lastEnding?.endedAt == now + 240)
    }

    @Test func finishKeepsThePhaseThatRuns() throws {
        var log = try started()
        log.finish(openSets: .keep, at: now + 50)
        #expect(updates(log).map(\.isDone) == [true, true])
        #expect(updates(log).last?.clocked.seconds == 20)
    }

    @Test func pausedAndResumedHereItMovesTheRest() throws {
        var log = try started()
        log.pauseClock(at: now + 40)
        log.advanceIntervals(to: now + 400)
        #expect(log.workout?.intervals(at: now + 400)?.secondsLeft(at: now + 400) == 80)
        log.resumeClock(at: now + 400)
        log.advanceIntervals(to: now + 480)
        #expect(log.workout?.intervals(at: now + 480)?.phase.round == 2)
    }

    /// Kept on disk in the middle, it knows what it still has to say.
    @Test func whatWasConcludedOutlastsARestart() throws {
        var log = try started()
        log.advanceIntervals(to: now + 125)
        var again = try JSONDecoder().decode(WatchLog.self, from: JSONEncoder().encode(log))
        #expect(again == log)
        again.stopIntervals(at: now + 126)
        #expect(updates(again).count == 3)
    }
}
