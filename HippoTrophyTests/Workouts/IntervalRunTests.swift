import Foundation
import Testing
@testable import HippoTrophy

/// The course of an interval training: which phase is on when, and what
/// pausing, skipping and stopping make of it.
struct IntervalRunTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    /// 5:00 warm-up, two rounds of 30 and 90 seconds, 5:00 cool-down.
    private let plan = IntervalPlan(warmUp: IntervalPlan.standardWarmUp, block: IntervalPlan.standard.block, rounds: 2, coolDown: IntervalPlan.standardCoolDown)

    private func planned(_ plan: IntervalPlan? = nil) -> IntervalRun {
        IntervalRun((plan ?? self.plan).phases.map {
            TimedSet(timing: nil, isDone: false, doneAt: nil, seconds: $0.seconds, heartRate: nil, logsHeartRate: true)
        })
    }

    private func started() -> IntervalRun {
        var run = planned()
        run.start(now: start)
        return run
    }

    private func status(_ run: IntervalRun, after seconds: TimeInterval) -> IntervalStatus? {
        IntervalStatus(phases: plan.phases, run: run, at: start + seconds)
    }

    // MARK: - From phase to phase

    @Test(arguments: [(0, 0), (299, 0), (300, 1), (329, 1), (330, 2), (419, 2), (420, 3), (450, 4), (540, 5), (839, 5)])
    func theClockIsOnThePhaseOfTheMoment(after seconds: TimeInterval, phase: Int) {
        var run = started()
        run.advance(to: start + seconds)
        #expect(run.current == phase)
        #expect(run.phases.map(\.isDone) == (0..<6).map { $0 < phase })
    }

    @Test func atTheEndEverythingIsDoneWithTheTimesItTook() {
        var run = started()
        run.advance(to: start + 840)
        #expect(run.current == nil)
        #expect(run.next == nil)
        #expect(run.phases.allSatisfy { $0.isDone })
        #expect(run.phases.map(\.seconds) == [300, 30, 90, 30, 90, 300])
        #expect(run.phases.map(\.doneAt) == [300, 330, 420, 450, 540, 840].map { start + $0 })
    }

    /// What makes both devices agree without a word: how often anybody looked
    /// changes nothing.
    @Test func itMakesNoDifferenceWhoLooksWhen() {
        var once = started()
        once.advance(to: start + 700.4)
        var often = started()
        for second in stride(from: 0.0, through: 700.4, by: 0.7) { often.advance(to: start + second) }
        often.advance(to: start + 700.4)
        #expect(once == often)
    }

    @Test func advancingSaysWhatItTouched() {
        var run = started()
        #expect(run.advance(to: start + 299) == [])
        #expect(run.advance(to: start + 331) == [0, 1, 2])
        #expect(run.advance(to: start + 9_999) == [2, 3, 4, 5])
        #expect(run.advance(to: start + 10_000) == [])
    }

    @Test func aPhaseWithoutAnEndWaitsForASkip() {
        var run = planned(IntervalPlan(block: [.init(.hard, seconds: 30), .init(.easy, seconds: 0)], rounds: 2))
        run.start(now: start)
        run.advance(to: start + 1_000)
        #expect(run.current == 1)
        run.skip(at: start + 1_000)
        #expect(run.current == 2)
        #expect(run.phases[1].seconds == 970)
    }

    /// The watch measured 150 the whole time.
    @Test func everyPhaseGetsItsHeartRate() {
        let measured = HeartRate(average: 150, maximum: 150, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 150, count: 60))])
        var run = started()
        run.advance(to: start + 450, measured: measured)
        #expect(run.phases.map(\.heartRate) == [150, 150, 150, 150, nil, nil])
    }

    // MARK: - Pause

    @Test func aPauseMovesEverythingAfterIt() {
        var run = started()
        run.pause(at: start + 310)
        #expect(run.isPaused)
        run.advance(to: start + 5_000)
        #expect(run.current == 1)
        run.resume(at: start + 910)
        run.advance(to: start + 929)
        #expect(run.current == 1)
        run.advance(to: start + 930)
        #expect(run.current == 2)
        #expect(run.phases[1].seconds == 30)
        #expect(run.phases[1].doneAt == start + 930)
    }

    /// Nobody had looked since the change, and then somebody taps Pause.
    @Test func aPauseStopsThePhaseOfTheMomentAndNotTheOneLastSeen() {
        var run = started()
        run.pause(at: start + 340)
        #expect(run.current == 2)
        #expect(run.phases[2].timing?.elapsed(at: start + 999) == 10)
    }

    // MARK: - Skip

    @Test func skippedThePhaseKeepsWhatWasTrained() {
        var run = started()
        run.skip(at: start + 100)
        #expect(run.phases[0].isDone && run.phases[0].seconds == 100)
        #expect(run.current == 1)
        run.advance(to: start + 130)
        #expect(run.current == 2)
    }

    @Test func skippedWithinTheFirstSecondItStaysToDo() {
        var run = started()
        run.skip(at: start + 0.4)
        #expect(!run.phases[0].isDone && run.phases[0].timing == nil && run.phases[0].seconds == 300)
        #expect(run.current == 1)
        // And the training does not come back to it.
        run.advance(to: start + 9_999)
        #expect(run.current == nil)
        #expect(run.phases.map(\.isDone) == [false, true, true, true, true, true])
    }

    @Test func skippedWhilePausedTheNextOneWaitsToo() {
        var run = started()
        run.pause(at: start + 100)
        run.skip(at: start + 200)
        #expect(run.phases[0].seconds == 100)
        #expect(run.current == 1 && run.isPaused)
        run.resume(at: start + 300)
        run.advance(to: start + 329)
        #expect(run.current == 1)
        run.advance(to: start + 330)
        #expect(run.current == 2)
    }

    @Test func skippingTheLastPhaseIsTheEnd() {
        var run = started()
        run.advance(to: start + 600)
        run.skip(at: start + 600)
        #expect(run.current == nil)
        #expect(run.phases[5].seconds == 60)
    }

    // MARK: - Stop

    @Test func stoppedWhatWasTrainedStaysAndTheRestIsStillPlanned() {
        var run = started()
        run.stop(at: start + 340)
        #expect(run.current == nil)
        #expect(run.phases.map(\.isDone) == [true, true, true, false, false, false])
        #expect(run.phases.map(\.seconds) == [300, 30, 10, 30, 90, 300])
        #expect(run.phases[3...].allSatisfy { $0.timing == nil })
        run.advance(to: start + 9_999)
        #expect(run.phases.filter(\.isDone).count == 3)
    }

    @Test func startedAgainItGoesOnWithTheNextPhase() {
        var run = started()
        run.stop(at: start + 340)
        #expect(run.next == 3)
        run.start(now: start + 600)
        #expect(run.current == 3)
        run.advance(to: start + 630)
        #expect(run.current == 4)
    }

    /// Ticked off by hand before, it is not trained a second time.
    @Test func aPhaseDoneAlreadyIsPassedOver() {
        var run = planned()
        run.start(now: start)
        var phases = run.phases
        phases[1].tick(true, at: start)
        run = IntervalRun(phases)
        run.advance(to: start + 300)
        #expect(run.current == 2)
    }

    @Test func withAClockRunningStartDoesNothing() {
        var run = started()
        let before = run
        run.start(at: 3, now: start + 5)
        #expect(run == before)
    }

    // MARK: - What it shows

    @Test(arguments: [(0.0, 300), (0.5, 300), (1.0, 299), (299.0, 1), (299.9, 1), (300.0, 30), (329.5, 1), (330.0, 90)])
    func theCountdownSaysTheWholeTimeFirstAndOneLast(after seconds: TimeInterval, left: Int) throws {
        let status = try #require(status(started(), after: seconds))
        #expect(status.secondsLeft(at: start + seconds) == left)
    }

    @Test func itKnowsTheRoundWhatIsNextAndWhatIsLeft() throws {
        let warmUp = try #require(status(started(), after: 10))
        #expect(warmUp.roundText == nil)
        #expect(warmUp.nextPhase?.text == "Hard 0:30")
        #expect(warmUp.totalSecondsLeft(at: start + 10) == 830)

        let second = try #require(status(started(), after: 425))
        #expect(second.phase.text == "Hard 0:30")
        #expect(second.roundText == "Round 2 of 2")
        #expect(second.fraction(at: start + 435) == 0.5)

        #expect(try #require(status(started(), after: 600)).nextPhase == nil)
        #expect(status(started(), after: 840) == nil)
        #expect(status(planned(), after: 0) == nil)
    }

    @Test func pausedItStandsStill() throws {
        var run = started()
        run.pause(at: start + 310)
        let status = try #require(status(run, after: 5_000))
        #expect(status.isPaused)
        #expect(status.secondsLeft(at: start + 6_000) == 20)
        #expect(status.timeline(at: start + 6_000).isEmpty)
    }

    // MARK: - Signals

    @Test func aSignalComesWithEveryChangeAndAtTheEnd() throws {
        let status = try #require(status(started(), after: 10))
        let signals = IntervalSignal.upcoming(status, exerciseName: "Bike", at: start + 10)
        #expect(signals.map(\.at) == [300, 330, 420, 450, 540, 840].map { start + $0 })
        #expect(signals.map(\.sound) == [.harder, .easier, .harder, .easier, .easier, .finished])
        #expect(signals.map(\.title) == ["Hard 0:30", "Easy 1:30", "Hard 0:30", "Easy 1:30", "Cool-Down 5:00", "Intervals Done"])
        #expect(signals[2].body == "Round 2 of 2 · Bike")
        #expect(signals[4].body == "Bike")
    }

    @Test func aSignalSaysWhatToAimFor() throws {
        let plan = IntervalPlan(block: [.init(.easy, seconds: 60), .init(.hard, seconds: 30, target: 165)], rounds: 1)
        var run = planned(plan)
        run.start(now: start)
        let signals = IntervalSignal.upcoming(try #require(IntervalStatus(phases: plan.phases, run: run, at: start)), exerciseName: "Bike", at: start)
        #expect(signals.first?.body == "Target 165 bpm · Round 1 of 1 · Bike")
    }

    /// Asked again they are the same to the last bit, or every one of them
    /// would be taken back and set anew.
    @Test func theSignalsStayTheSameWhateverTheMoment() throws {
        var run = started()
        let early = IntervalSignal.upcoming(try #require(status(run, after: 1.234)), exerciseName: "Bike", at: start + 1.234)
        run.advance(to: start + 431.7)
        let late = IntervalSignal.upcoming(try #require(status(run, after: 431.7)), exerciseName: "Bike", at: start + 431.7)
        #expect(Array(early.suffix(3)) == late)
    }

    @Test func pausedThereIsNoSignal() throws {
        var run = started()
        run.pause(at: start + 10)
        #expect(IntervalSignal.upcoming(try #require(status(run, after: 10)), exerciseName: "Bike", at: start + 10).isEmpty)
    }

    @Test(arguments: [
        ("Easy", "Medium", IntervalSignal.Sound.harder), ("Medium", "All Out", .harder), ("All Out", "Hard", .easier),
        ("Warm-Up", "Easy", .easier), ("Hard", "Hard", .harder), ("Sprint", "Easy", .harder)
    ])
    func theSoundSaysWhichWayItGoes(from: String, to: String, sound: IntervalSignal.Sound) {
        #expect(IntervalSignal.sound(from: IntervalPhase(intensity: from), to: IntervalPhase(intensity: to)) == sound)
    }

    @MainActor
    @Test func everySoundIsInTheApp() {
        for sound in IntervalSignal.Sound.allCases {
            #expect(Bundle.main.url(forResource: IntervalSounds.fileName(sound), withExtension: nil) != nil)
        }
    }

    // MARK: - The lock screen

    @MainActor
    @Test func theLockScreenGetsTheNextPhasesAlong() throws {
        let running = try #require(status(started(), after: 335))
        let state = IntervalActivity.state(of: running, exerciseName: "Bike", at: start + 335)
        #expect(state.phases.map(\.name) == ["Easy", "Hard", "Easy", "Cool-Down"])
        #expect(state.phases.map(\.round) == [1, 2, 2, nil])
        #expect(state.phases.first?.endsAt == start + 420)
        #expect(state.phases[1].startsAt == start + 420)
        #expect(state.endsAt == start + 840)
        #expect(state == IntervalActivity.state(of: running, exerciseName: "Bike", at: start + 336.3))

        var paused = started()
        paused.pause(at: start + 335)
        let still = IntervalActivity.state(of: try #require(status(paused, after: 335)), exerciseName: "Bike", at: start + 335)
        #expect(still.pausedSeconds == 85)
        #expect(still.endsAt == nil)
        #expect(still.staleDate == nil)
        #expect(still.display(at: start + 9_999) == .phase(still.phases[0], next: [still.phases[1]]), "it stands still, and nothing is over")
        #expect(still.roundText(of: still.phases[0]) == "Round 1 of 2")
    }

    @MainActor private func shown(_ plan: IntervalPlan, after seconds: TimeInterval) throws -> IntervalActivityAttributes.ContentState {
        var run = planned(plan)
        run.start(now: start)
        let status = try #require(IntervalStatus(phases: plan.phases, run: run, at: start + seconds))
        return IntervalActivity.state(of: status, exerciseName: "Bike", at: start + seconds)
    }

    /// What the app leaves behind when it falls asleep stands there for
    /// minutes. No single phase may, as it would be over long before.
    @Test @MainActor func asleepTheLockScreenShowsNoPhaseThatWouldStandStill() throws {
        let long = try shown(IntervalPlan(block: IntervalPlan.standard.block, rounds: 6), after: 10)
        #expect(long.display(at: start + 10) == .overview(Array(long.phases[0...5])))
        #expect(long.phases[0...5].map(\.round) == [1, 1, 2, 2, 3, 3])
        #expect(long.endsAt == start + 720)
        // Drawn anew once those are over, it shows the next ones.
        #expect(long.staleDate == start + 360)
        #expect(long.display(at: start + 360) == .overview(Array(long.phases[6...11])))
        // Later than asked for, as the system does, it is no less true.
        #expect(long.display(at: start + 400) == .overview(Array(long.phases[7...11])))
        #expect(long.display(at: start + 720) == .done)
    }

    /// Nothing comes after these that they would stand in the way of.
    @Test @MainActor func theLastPhaseAndOneWithoutAnEndAreLarge() throws {
        let short = try shown(IntervalPlan(block: IntervalPlan.standard.block, rounds: 1), after: 10)
        #expect(short.display(at: start + 10) == .overview(short.phases))
        #expect(short.display(at: start + 30) == .phase(short.phases[1], next: []))
        let open = try shown(IntervalPlan(block: [.init(.hard, seconds: 30), .init(.easy, seconds: 0)], rounds: 2), after: 10)
        #expect(open.phases.count == 2)
        #expect(open.endsAt == nil)
        #expect(open.staleDate == start + 30)
        #expect(open.display(at: start + 10) == .overview(open.phases))
        #expect(open.display(at: start + 9_999) == .phase(open.phases[1], next: []))
    }

    /// The system takes 4 KB for an activity, and drops an update beyond.
    @Test @MainActor func theLongestTrainingFitsIntoAnActivity() throws {
        let step = IntervalPlan.Step(.allOut, seconds: 3599)
        let plan = IntervalPlan(warmUp: IntervalPlan.standardWarmUp, block: Array(repeating: step, count: IntervalPlan.maxSteps), rounds: 50)
        let data = try JSONEncoder().encode(try shown(plan, after: 400))
        #expect(data.count < 3500, "\(data.count)")
    }
}
