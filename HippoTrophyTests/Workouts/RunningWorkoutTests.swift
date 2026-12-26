import Foundation
import Testing
@testable import HippoTrophy

@MainActor
struct RunningWorkoutTests {
    private let defaults: UserDefaults

    init() {
        let suite = "RunningWorkoutTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func start(_ center: RunningWorkoutCenter, _ id: UUID = UUID(), usesUpID: UUID? = nil) -> UUID {
        center.start(id, at: Date(timeIntervalSinceReferenceDate: 1000), usesUpID: usesUpID, initialSnapshot: nil)
        return id
    }

    @Test func nothingRunsAtFirst() {
        #expect(RunningWorkoutCenter(defaults: defaults).running == nil)
    }

    /// A quit app comes back to the workout, with its clock where it was.
    @Test func aWorkoutRunsOnAfterALaunch() {
        let variant = UUID()
        let id = start(RunningWorkoutCenter(defaults: defaults), usesUpID: variant)

        let relaunched = RunningWorkoutCenter(defaults: defaults)
        #expect(relaunched.running == RunningWorkout(
            sessionID: id,
            startedAt: Date(timeIntervalSinceReferenceDate: 1000),
            usesUpID: variant,
            lastActivityAt: Date(timeIntervalSinceReferenceDate: 1000),
            lastActivityOnWatch: false
        ))
        #expect(relaunched.isRunning(id))
        #expect(!relaunched.isRunning(UUID()))
    }

    /// A workout left running in a build that still asked about a template
    /// at Finish carries the flag along; this build reads it as it is.
    @Test func aWorkoutFromABuildThatAskedAboutATemplateRunsOn() throws {
        let id = UUID()
        let stored = #"{"sessionID":"\#(id.uuidString)","startedAt":1000,"asksToKeepTemplate":true}"#
        defaults.set(Data(stored.utf8), forKey: RunningWorkoutCenter.defaultsKey)

        let relaunched = RunningWorkoutCenter(defaults: defaults)
        #expect(relaunched.running == RunningWorkout(sessionID: id, startedAt: Date(timeIntervalSinceReferenceDate: 1000), usesUpID: nil))
    }

    @Test func finishedItIsGoneForTheNextLaunchToo() {
        let center = RunningWorkoutCenter(defaults: defaults)
        _ = start(center)
        center.end()

        #expect(center.running == nil)
        #expect(RunningWorkoutCenter(defaults: defaults).running == nil)
    }

    /// A date set by hand means the workout is logged afterwards; the clock
    /// stays stopped after a launch too.
    @Test func aStoppedClockStaysStopped() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let id = start(center)
        center.stopClock(of: id)

        let relaunched = RunningWorkoutCenter(defaults: defaults)
        #expect(relaunched.isRunning(id))
        #expect(relaunched.running?.startedAt == nil)
    }

    /// One from the history is corrected while another is being trained.
    @Test func theDateOfAnotherWorkoutLeavesTheClockRunning() {
        let center = RunningWorkoutCenter(defaults: defaults)
        _ = start(center)
        center.stopClock(of: UUID())
        #expect(center.running?.startedAt == Date(timeIntervalSinceReferenceDate: 1000))
    }

    @Test func aWorkoutNoLongerThereIsForgotten() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let id = start(center)

        center.forgetIfGone { $0 == id }
        #expect(center.isRunning(id))

        center.forgetIfGone { _ in false }
        #expect(center.running == nil)
        #expect(RunningWorkoutCenter(defaults: defaults).running == nil)
    }

    /// The start is only known to the launch that saw it: after another,
    /// Discard has nothing to compare with and asks.
    @Test func theStartIsNotKeptAcrossLaunches() throws {
        let center = RunningWorkoutCenter(defaults: defaults)
        center.start(UUID(), at: .now, usesUpID: nil, initialSnapshot: WorkoutSnapshot(session: WorkoutSession()))
        #expect(center.initialSnapshot != nil)
        #expect(RunningWorkoutCenter(defaults: defaults).initialSnapshot == nil)
    }

    // MARK: - Resume

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: 1000 + seconds) }

    /// The gap between Finish and Resume is no training.
    @Test func aResumedClockGoesOnFromHowLongItTook() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let id = start(center)
        center.finish(at: at(3000))
        #expect(center.running == nil)

        center.resume(id, after: 3000, at: at(4000))
        #expect(center.running?.startedAt == at(1000))
        #expect(center.running?.resumedAt == at(4000))
        #expect(center.lastFinished == nil)
    }

    /// It began hours ago by its clock, but nobody forgot it: whoever hears
    /// of the change must not find it idle, not even for a moment.
    @Test func aLongWorkoutTakenUpAgainIsNeverIdle() {
        let center = RunningWorkoutCenter(defaults: defaults)
        var heard: [Date?] = []
        center.onChange = { if let running = center.running { heard.append(running.lastActivityAt) } }

        let resumed = start(center)
        center.finish(at: at(9000))
        heard = []
        center.resume(resumed, after: 9000, at: at(9100))
        #expect(heard == [at(9100)])

        let revived = start(center)
        center.finish(at: at(3000), automatically: true)
        heard = []
        center.revive(revived, trainedOnAt: at(9000))
        #expect(heard == [at(9000)])
    }

    /// The entry in Apple Health spans the whole evening, without the gaps.
    @Test func everyGapBeforeAResumeIsKept() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let id = start(center)
        center.finish(at: at(1200))
        #expect(center.lastFinished?.pauses == nil)
        center.resume(id, after: 1200, at: at(1800))
        center.finish(at: at(2400))
        center.resume(id, after: 1800, at: at(2500))
        let gaps = [DateInterval(start: at(1200), end: at(1800)), DateInterval(start: at(2400), end: at(2500))]
        #expect(center.running?.pauses == gaps)
        center.finish(at: at(3000), automatically: true)
        #expect(center.lastFinished?.pauses == gaps)
        center.revive(id, trainedOnAt: at(3100))
        #expect(center.running?.pauses == gaps)
    }

    @Test func resumeOutlastsALaunch() {
        let id = start(RunningWorkoutCenter(defaults: defaults))
        RunningWorkoutCenter(defaults: defaults).finish(at: at(3000))
        #expect(RunningWorkoutCenter(defaults: defaults).canResume(id, at: at(3100)))
    }

    @Test func onlyTheWorkoutFinishedLastCanBeResumed() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let first = start(center)
        center.finish(at: at(100))
        let second = start(center)
        #expect(!center.canResume(first, at: at(200)))
        center.finish(at: at(300))
        #expect(!center.canResume(first, at: at(400)))
        #expect(center.canResume(second, at: at(400)))
    }

    @Test func aDiscardedWorkoutOrOneLoggedAfterwardsIsNotOfferedAgain() {
        let center = RunningWorkoutCenter(defaults: defaults)
        _ = start(center)
        center.end()
        #expect(center.lastFinished == nil)

        let logged = start(center)
        center.stopClock(of: logged)
        center.finish(at: at(100))
        #expect(center.lastFinished == nil)
    }

    @Test func yesterdaysWorkoutStaysFinishedButMidnightEndsNoEvening() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 23, minute: 30)))
        let finished = FinishedWorkout(sessionID: UUID(), startedAt: evening, endedAt: evening, automatically: false)
        #expect(finished.canResume(at: evening.addingTimeInterval(3600), calendar: calendar))
        #expect(!finished.canResume(at: evening.addingTimeInterval(8 * 3600), calendar: calendar))
    }

    /// The watch trained on out of reach: its later set undoes an end nobody
    /// asked for, and only that.
    @Test func aLaterSetRevivesAWorkoutThatEndedByItself() {
        let center = RunningWorkoutCenter(defaults: defaults)
        let id = start(center)
        center.finish(at: at(3000), automatically: true)
        center.revive(id, trainedOnAt: at(2000))
        #expect(center.running == nil)
        center.revive(id, trainedOnAt: at(5000))
        #expect(center.running?.startedAt == at(0))
        #expect(center.running?.lastActivityAt == at(5000))

        center.finish(at: at(6000))
        center.revive(id, trainedOnAt: at(7000))
        #expect(center.running == nil)
    }

    @Test func aDeletedWorkoutIsNotOfferedAgain() {
        let center = RunningWorkoutCenter(defaults: defaults)
        _ = start(center)
        center.finish(at: at(100), automatically: true)
        center.forgetIfGone { _ in false }
        #expect(center.lastFinished == nil)
    }

    @Test func somethingUnreadableIsNothingRunning() {
        defaults.set(Data("not json".utf8), forKey: RunningWorkoutCenter.defaultsKey)
        #expect(RunningWorkoutCenter(defaults: defaults).running == nil)
    }
}
