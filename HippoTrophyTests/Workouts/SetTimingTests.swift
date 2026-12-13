import Foundation
import Testing
@testable import HippoTrophy

/// The clock of a set: what it counts, when it asks, and what Done leaves in
/// the fields.
struct SetTimingTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func open(seconds: Int? = nil, heartRate: Int? = nil, logsHeartRate: Bool = true) -> TimedSet {
        TimedSet(timing: nil, isDone: false, doneAt: nil, seconds: seconds, heartRate: heartRate, logsHeartRate: logsHeartRate)
    }

    private func started(seconds: Int? = nil, heartRate: Int? = nil) -> TimedSet {
        var set = open(seconds: seconds, heartRate: heartRate)
        set.start(at: start)
        return set
    }

    /// 100 for the first ten minutes, 140 after them.
    private var measured: HeartRate {
        HeartRate(average: 120, maximum: 150, parts: [
            HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 100, count: 60) + Array(repeating: 140, count: 60))
        ])
    }

    // MARK: - Which exercises

    @Test(arguments: ExerciseCategory.allCases)
    func onlyWhatIsTrainedForATimeIsTimed(_ category: ExerciseCategory) {
        let isTimed = category == .cardio || category == .isometrics
        #expect(SetTiming.times(category: category.rawValue, fieldKinds: [FieldType.weight.rawValue, FieldType.time.rawValue]) == isTimed)
        #expect(SetTiming.times(category: category.rawValue, fieldKinds: [FieldType.heartRate.rawValue]) == isTimed)
        #expect(!SetTiming.times(category: category.rawValue, fieldKinds: [FieldType.weight.rawValue, FieldType.number.rawValue]), "nothing to fill")
    }

    @Test func withoutACategoryNothingIsTimed() {
        #expect(!SetTiming.times(category: nil, fieldKinds: [FieldType.time.rawValue]))
    }

    // MARK: - Two sides, one set

    @Test func theFirstSideLeavesTheSetOpenAndIsThePlanOfTheOther() {
        var set = started(seconds: 45)
        #expect(set.finish(at: start + 30, mode: .oneSided) == .oneSideDone)
        #expect(!set.isDone)
        #expect(set.doneAt == nil)
        #expect(set.timing == nil)
        #expect(set.seconds == 30)
        set.start(at: start + 60)
        #expect(set.timing?.plannedSeconds == 30)
    }

    @Test(arguments: [(20, 20), (50, 30)])
    func theSetSaysTheShorterOfTheTwo(second: Int, logged: Int) {
        var set = started(seconds: 45)
        set.finish(at: start + 30, mode: .oneSided)
        set.start(at: start + 60)
        #expect(set.finish(at: start + 60 + TimeInterval(second), tick: .oneSideDone, mode: .oneSided) == .done)
        #expect(set.isDone)
        #expect(set.seconds == logged)
        #expect(set.timing?.seconds == second)
    }

    @Test func cancelledTheOtherSideIsStillToDo() {
        var set = started(seconds: 45)
        set.finish(at: start + 30, mode: .oneSided)
        let before = set
        set.start(at: start + 60)
        set.cancel()
        #expect(set == before)
    }

    @Test func aSideOfASetLoggedLeftAndRightIsASetOfItsOwn() {
        var set = started(seconds: 45)
        #expect(set.finish(at: start + 50, mode: .perSide) == .done)
        #expect(set.seconds == 50)
    }

    // MARK: - Counting

    @Test func pausesDoNotCount() throws {
        var timing = SetTiming(startedAt: start)
        timing.pause(at: start + 60)
        #expect(timing.elapsed(at: start + 500) == 60)
        timing.resume(at: start + 100)
        #expect(timing.elapsed(at: start + 130) == 90)
        #expect(timing.countsFrom(at: start + 130) == start + 40)
        timing.end(at: start + 130)
        #expect(timing.seconds == 90)
        #expect(timing.elapsed(at: start + 9_000) == 90)
        #expect(timing.date(after: 90) == start + 130)
    }

    @Test func endedWhilePausedItWasOverAtThePause() {
        var timing = SetTiming(startedAt: start)
        timing.pause(at: start + 60)
        timing.end(at: start + 400)
        #expect(timing.seconds == 60)
        #expect(timing.date(after: 60) == start + 60)
        #expect(!timing.isPaused)
    }

    @Test func anAnswerIsNeverLongerThanTheClock() {
        var timing = SetTiming(startedAt: start, plannedSeconds: 600)
        timing.end(at: start + 900, after: 5_000)
        #expect(timing.seconds == 900)
    }

    /// Ended at a time before a pause, that pause is no part of it.
    @Test func aPauseAfterTheEndIsForgotten() {
        var timing = SetTiming(startedAt: start)
        timing.pause(at: start + 300)
        timing.resume(at: start + 400)
        timing.end(at: start + 1_000, after: 200)
        #expect(timing.pauses.isEmpty)
        #expect(timing.stretches(of: 200) == [DateInterval(start: start, duration: 200)])
    }

    // MARK: - Asking

    /// Half as long again as planned, and no sooner than five minutes past it.
    @Test(arguments: [(2, 7), (10, 15), (50, 75)])
    func itAsksLongPastThePlan(planned: Int, asks: Int) {
        let timing = SetTiming(startedAt: start, plannedSeconds: planned * 60)
        let at = start + TimeInterval(asks * 60)
        #expect(timing.asksAt == at)
        #expect(timing.verdict(at: at - 1) == .active)
        #expect(timing.verdict(at: at) == .ask)
        #expect(timing.verdict(at: at + 2 * 3600 - 1) == .ask)
        #expect(timing.verdict(at: at + 2 * 3600) == .end)
    }

    @Test func withoutAPlanItAsksAfterAnHour() {
        #expect(SetTiming(startedAt: start).asksAt == start + 3600)
        #expect(SetTiming(startedAt: start, plannedSeconds: 0).asksAt == start + 3600)
    }

    @Test func aPauseMovesTheQuestion() {
        var timing = SetTiming(startedAt: start, plannedSeconds: 600)
        timing.pause(at: start + 60)
        #expect(timing.asksAt == nil)
        #expect(timing.verdict(at: start + 100_000) == .active)
        timing.resume(at: start + 160)
        #expect(timing.asksAt == start + 1_000)
        #expect(timing.plannedEnd == start + 700)
    }

    @Test func keptGoingItAsksAgainAfterAnHour() {
        var timing = SetTiming(startedAt: start, plannedSeconds: 600)
        timing.keepGoing(at: start + 1_000)
        #expect(timing.asksAt == start + 1_000 + 3600)
        timing.keepGoing(at: start + 4_700)
        #expect(timing.asksAt == start + 4_700 + 3600)
    }

    /// Asked because another set was ticked, it still asks when it would have.
    @Test func keptGoingEarlyItAsksWhenItWouldHave() {
        var timing = SetTiming(startedAt: start, plannedSeconds: 600)
        timing.keepGoing(at: start + 100)
        #expect(timing.asksAt == start + 900)
    }

    // MARK: - Done

    @Test func doneTakesTheTimeAndTheHeartRateInPlaceOfThePlan() {
        var set = started(seconds: 480, heartRate: 150)
        #expect(set.seconds == 480 && set.heartRate == 150, "nothing changes until Done")
        set.finish(at: start + 600, measured: measured)
        #expect(set.isDone)
        #expect(set.doneAt == start + 600)
        #expect(set.seconds == 600)
        #expect(set.heartRate == 100)
        #expect(set.clock == nil)
    }

    @Test func whatWasTypedSinceStartStays() {
        var set = started(seconds: 480, heartRate: 150)
        set.seconds = 420
        set.heartRate = 133
        set.finish(at: start + 600, measured: measured)
        #expect(set.seconds == 420)
        #expect(set.heartRate == 133)
    }

    /// The answer to the question is the last word.
    @Test func aTimeGivenAsTheAnswerWinsOverAllOthers() {
        var set = started(seconds: 480)
        set.seconds = 420
        set.finish(at: start + 1_200, after: 300, measured: measured)
        #expect(set.seconds == 300)
        #expect(set.doneAt == start + 300)
        #expect(set.heartRate == 100)
    }

    /// A planned heart rate is no measurement: without one the field empties.
    @Test func withoutAMeasurementAPlannedHeartRateGoes() {
        var set = started(seconds: 480, heartRate: 150)
        set.finish(at: start + 600)
        #expect(set.seconds == 600)
        #expect(set.heartRate == nil)
    }

    @Test func cancelledTheSetIsAsItWas() {
        let before = open(seconds: 480, heartRate: 150)
        var set = before
        set.start(at: start)
        set.cancel()
        #expect(set == before)
    }

    /// A second tap on Done takes the tick back; a third brings it again, and
    /// what was trained is still there.
    @Test func aTickTakenBackKeepsWhatWasTrained() {
        var set = started(seconds: 480, heartRate: 150)
        set.finish(at: start + 600, measured: measured)
        let done = set
        set.tick(false, at: nil)
        #expect(!set.isDone && set.doneAt == nil)
        #expect(set.seconds == 600 && set.heartRate == 100)
        #expect(set.clock == nil)
        set.tick(true, at: start + 600, measured: measured)
        #expect(set == done)
    }

    @Test func startedOnceMoreThePlanIsThePlanOfBefore() {
        var set = started(seconds: 480, heartRate: 150)
        set.finish(at: start + 600, measured: measured)
        set.tick(false, at: nil)
        set.start(at: start + 700)
        #expect(set.clock?.plannedSeconds == 480)
        #expect(set.seconds == 480 && set.heartRate == 150)
        set.cancel()
        #expect(set == open(seconds: 480, heartRate: 150))
    }

    @Test func startedOnceMoreWithoutAPlanThereIsStillNone() {
        var set = started()
        set.finish(at: start + 600, measured: measured)
        set.tick(false, at: nil)
        set.start(at: start + 700)
        #expect(set.clock?.plannedSeconds == nil)
        #expect(set.seconds == nil && set.heartRate == nil)
    }

    @Test func aDurationTypedWhileTheTickWasOffIsTheNewPlan() {
        var set = started(seconds: 480)
        set.finish(at: start + 600, measured: measured)
        set.tick(false, at: nil)
        set.seconds = 900
        set.start(at: start + 700)
        #expect(set.clock?.plannedSeconds == 900)
    }

    @Test func aDurationCorrectedWhileTheTickWasOffTakesTheHeartRateAlong() {
        var set = started()
        set.finish(at: start + 1_200, measured: measured)
        set.tick(false, at: nil)
        set.seconds = 600
        set.tick(true, at: start + 1_300, measured: measured)
        #expect(set.heartRate == 100)
    }

    @Test func aDoneSetDoesNotStart() {
        var set = open()
        set.isDone = true
        set.start(at: start)
        #expect(set.timing == nil)
    }

    // MARK: - Nobody answers

    @Test func givenUpItTookAsLongAsPlanned() {
        var set = started(seconds: 600)
        set.giveUp(at: start + 900 + 7_200)
        #expect(set.isDone)
        #expect(set.seconds == 600)
        #expect(set.doneAt == start + 600)
    }

    @Test func givenUpWithoutAPlanItWasNotDone() {
        var set = started()
        set.giveUp(at: start + 3600 + 7_200)
        #expect(!set.isDone)
        #expect(set.timing == nil)
        #expect(set.seconds == nil)
    }

    @Test func givenUpWhilePausedItIsWhatWasTrained() {
        var set = started(seconds: 600)
        set.timing?.pause(at: start + 200)
        set.giveUp(at: start + 8_000)
        #expect(set.isDone)
        #expect(set.seconds == 200)
        #expect(set.doneAt == start + 200)
    }

    // MARK: - The heart rate

    /// Nine of ten minutes belong to nobody's bike once it was ten, not twenty.
    @Test func aCorrectedDurationTakesTheHeartRateAlong() {
        var set = started()
        set.finish(at: start + 1_200, measured: measured)
        #expect(set.heartRate == 120)
        set.seconds = 600
        set.measure(measured)
        #expect(set.heartRate == 100)
        set.seconds = 900
        set.measure(measured)
        #expect(set.heartRate == 113)
    }

    /// Done on the iPhone, the measurement comes later.
    @Test func aMeasurementThatComesLaterFillsTheEmptyField() {
        var set = started(heartRate: 150)
        set.finish(at: start + 600)
        set.measure(measured)
        #expect(set.heartRate == 100)
    }

    @Test func aHeartRateTypedInIsNotMeasuredOver() {
        var set = started()
        set.finish(at: start + 600, measured: measured)
        set.heartRate = 111
        set.seconds = 1_200
        set.measure(measured)
        #expect(set.heartRate == 111)
    }

    @Test func aHeartRateClearedStaysEmpty() {
        var set = started()
        set.finish(at: start + 600, measured: measured)
        set.heartRate = nil
        set.measure(measured)
        #expect(set.heartRate == nil)
    }

    /// Less than half of it measured says nothing about the whole.
    @Test func aPatchyMeasurementLeavesTheFieldEmpty() {
        let patchy = HeartRate(average: 100, maximum: 100, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 100, count: 29))])
        let half = HeartRate(average: 100, maximum: 100, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 100, count: 30))])
        var set = started()
        set.finish(at: start + 600, measured: patchy)
        #expect(set.isDone && set.heartRate == nil)
        set.measure(half)
        #expect(set.heartRate == 100)
    }

    /// A measurement of another part of the workout says nothing about this.
    @Test func aMeasurementOfAnotherTimeChangesNothing() {
        let later = HeartRate(average: 90, maximum: 90, parts: [HeartRatePart(startedAt: start + 5_000, secondsPerValue: 10, values: [90, 90])])
        var set = started()
        set.finish(at: start + 600, measured: measured)
        set.measure(later)
        #expect(set.heartRate == 100)
    }

    /// What was measured in a pause is no part of the exercise.
    @Test func aPauseIsLeftOutOfTheAverage() {
        var set = started()
        set.timing?.pause(at: start + 600)
        set.timing?.resume(at: start + 1_100)
        set.finish(at: start + 1_200, measured: measured)
        #expect(set.seconds == 700)
        // Ten minutes at 100 and a minute and forty seconds at 140.
        #expect(set.heartRate == 106)
    }

    @Test func withoutAFieldForItNothingIsWritten() {
        var set = open(logsHeartRate: false)
        set.start(at: start)
        set.finish(at: start + 600, measured: measured)
        #expect(set.heartRate == nil)
        #expect(set.timing?.heartRate == nil)
    }
}
