import ActivityKit
import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// The clock running on a set, as everything that shows it needs it:
/// which set, what of, and the timing itself.
struct SetClock: Equatable {
    let setID: UUID
    let exerciseName: String
    /// Left or right, for a set that is one of them.
    var side: SetSide = .both
    let timing: SetTiming
    /// The interval training the set is a phase of; nil for any other set.
    var intervals: IntervalStatus?
}

/// The one clock running in the workout being trained, and everything outside
/// the set that has to know of it: the bar, the lock screen, the notification
/// at the planned time and the question whether it still goes on. `SetTiming`
/// and `TimedSet` decide; this carries it out.
///
/// The clock itself stands on the set, in the store. This only reads it there
/// after every change, so it makes no difference whether the iPhone started
/// it, the watch, or an earlier launch.
///
/// In an interval training the clock goes from one set to the next by itself.
/// `IntervalRun` says when; this writes it down whenever it looks, and hands
/// the signals over ahead of time, for a phone that sleeps through them.
@MainActor
@Observable
final class SetClockCenter {
    static let shared = SetClockCenter()

    /// The clock running, paused or not; nil when none is.
    private(set) var clock: SetClock?
    /// Whether the app asks if it still goes on.
    private(set) var isAsking = false
    /// "Set Time…" was chosen, and the time is being picked.
    var picksTime = false
    /// Counts the planned times reached with the app open, for a buzz.
    private(set) var reachedCount = 0
    /// Counts the clocks ended here, so the editor goes on from each.
    private(set) var endedCount = 0
    /// The set whose clock ended last, and the one to rest after: that set, or
    /// the one whose tick asked; nil for none.
    private(set) var lastEnded: (setID: UUID, restAfter: UUID?)?

    /// The set ticked off while the clock of another ran.
    @ObservationIgnored private var askedByTickOn: UUID?
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activity: Activity<ClockActivityAttributes>?
    @ObservationIgnored private var shown: ClockActivityAttributes.ContentState?
    @ObservationIgnored private let running = RunningWorkoutCenter.shared
    @ObservationIgnored private let signals = IntervalSignalSchedule(sound: IntervalSounds.notificationSound)
    @ObservationIgnored private let intervalActivity = IntervalActivity()

    nonisolated static let questionID = "set-clock-question"
    nonisolated static let plannedID = "set-clock-planned"
    nonisolated static let categoryID = "set-clock"
    nonisolated static let keepGoingAction = "clock-keep-going"
    nonisolated static let doneAction = "clock-done"
    nonisolated static let setTimeAction = "clock-set-time"

    static var notificationCategory: UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryID,
            actions: [
                UNNotificationAction(identifier: keepGoingAction, title: "Keep Going"),
                UNNotificationAction(identifier: doneAction, title: "Done Now"),
                UNNotificationAction(identifier: setTimeAction, title: "Set Time…", options: .foreground),
            ],
            intentIdentifiers: []
        )
    }

    func start(with container: ModelContainer) {
        self.container = container
    }

    // MARK: - The clock

    func start(on set: SetEntry) {
        guard clock == nil else { return }
        // One at a time: the clock takes the place of a rest still running.
        RestTimerCenter.shared.stop()
        if let exercise = set.exercise, exercise.trainsIntervals {
            let index = exercise.sortedSets.firstIndex { $0.id == set.id }
            exercise.intervalRun.start(at: index, now: .now)
            save()
            // Signals handed over before the answer would be lost.
            Task {
                await RestTimerCenter.shared.askForNotifications()
                refresh()
            }
            return
        }
        RestTimerCenter.shared.askForNotificationsOnce()
        set.clocked.start(at: .now)
        save()
    }

    func pause() { change { $0.timing?.pause(at: .now) } }
    func resume() { change { $0.timing?.resume(at: .now) } }

    /// As before Start.
    func cancel() { change { $0.clocked.cancel() } }

    /// Done, or the question answered with Done Now or a time.
    func finish(after seconds: Int? = nil) {
        guard let set = clockedSet else { return }
        if set.exercise?.trainsIntervals == true { return skipInterval() }
        // With the app just woken by an answer, the watch's measurement is not
        // here; it fills the heart rate in as soon as it hears of this.
        let mode = set.exercise?.unilateralMode ?? .bilateral
        let tick = SetTick(isDone: set.isDone, oneSideDone: OneSideTicks.shared.contains(set.id), mode: mode)
        let next = set.clocked.finish(at: .now, after: seconds, measured: nil, tick: tick, mode: mode)
        OneSideTicks.shared.set(set.id, oneSideDone: next == .oneSideDone)
        // One that was over long ago is rested from by now.
        lastEnded = (set.id, askedByTickOn ?? (seconds == nil ? set.id : nil))
        picksTime = false
        save()
        endedCount += 1
    }

    /// Finish on the whole workout ends the clock with it. No rest follows.
    func finishWithWorkout(_ session: WorkoutSession, at now: Date) {
        session.stopIntervals(at: now)
        session.clockedSets.forEach { $0.clocked.finish(at: now) }
    }

    // MARK: - Intervals

    /// On to the next phase now.
    func skipInterval() { changeRun { $0.skip(at: .now, measured: $1) } }

    /// The end of the training before its last phase: what was trained stays.
    func stopIntervals() { changeRun { $0.stop(at: .now, measured: $1) } }

    private func changeRun(_ change: (inout IntervalRun, HeartRate?) -> Void) {
        guard let set = clockedSet, let exercise = set.exercise else { return }
        change(&exercise.intervalRun, exercise.session?.heartRate)
        save()
        if clockedSet == nil { intervalsEnded(with: set) }
    }

    /// No rest follows: a cool-down is one, and a training broken off goes on
    /// when it is started again.
    private func intervalsEnded(with last: SetEntry) {
        lastEnded = (last.id, nil)
        endedCount += 1
    }

    /// Writes down the phases that are over by now. Nobody did anything, so it
    /// does not count as a sign of life, or move the signals to this device.
    private func advanceIntervals(at now: Date) {
        guard let set = clockedSet, let exercise = set.exercise, exercise.trainsIntervals else { return }
        var run = exercise.intervalRun
        let touched = run.advance(to: now, measured: exercise.session?.heartRate)
        guard !touched.isEmpty else { return }
        let before = running.running
        exercise.intervalRun = run
        try? container?.mainContext.save()
        let last = touched.compactMap { run.phases[$0].doneAt }.max()
        running.touch(at: [before?.lastActivityAt, last].compactMap(\.self).max() ?? now, onWatch: before?.lastActivityOnWatch ?? false)
        if UIApplication.shared.applicationState != .background, let last, now.timeIntervalSince(last) < 2 {
            let phases = exercise.intervalPhases
            let done = touched.last { run.phases[$0].isDone } ?? 0
            IntervalSounds.play(IntervalSignal.sound(from: phases[done], to: run.current.map { phases[$0] }))
        }
        if run.current == nil { intervalsEnded(with: set) }
    }

    // MARK: - The question

    /// Another set was ticked off while the clock runs: asked right away. The
    /// rest after that set waits for the answer.
    func ask(becauseOfTickOn setID: UUID) {
        askedByTickOn = setID
        isAsking = true
    }

    func keepGoing() {
        askedByTickOn = nil
        isAsking = false
        change { $0.timing?.keepGoing(at: .now) }
    }

    /// Set Time…, from the notification: the app opens with the wheels.
    func pickTime() {
        picksTime = clock != nil
    }

    /// What the picker starts with: the plan, or else all that was counted.
    var suggestedSeconds: Int {
        guard let timing = clock?.timing else { return 0 }
        return min(timing.plannedSeconds ?? .max, elapsedSeconds)
    }

    var elapsedSeconds: Int {
        clock.map { Int($0.timing.elapsed(at: .now).rounded()) } ?? 0
    }

    /// `15:00 on the clock, 10:00 planned.`
    func question(at now: Date) -> String {
        guard let timing = clock?.timing else { return "" }
        return Self.question(elapsed: Int(timing.elapsed(at: now)), planned: timing.plannedSeconds)
    }

    private static func question(elapsed: Int, planned: Int?) -> String {
        let counted = "\(DurationFormat.text(forSeconds: elapsed)) on the clock"
        return (planned.map { "\(counted), \(DurationFormat.text(forSeconds: $0)) planned." } ?? "\(counted).")
    }

    // MARK: - Following the store

    private var session: WorkoutSession? {
        guard let container, let id = running.running?.sessionID, running.running?.startedAt != nil else { return nil }
        return try? container.mainContext.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first
    }

    private var clockedSet: SetEntry? {
        session?.clockedSets.min { ($0.timing?.startedAt ?? .distantFuture) < ($1.timing?.startedAt ?? .distantFuture) }
    }

    private func change(_ edit: (SetEntry) -> Void) {
        guard let set = clockedSet else { return }
        edit(set)
        save()
    }

    /// The save is what everything else follows: `IdleWorkoutCenter` and the
    /// watch hear of it, and this through them.
    private func save() {
        try? container?.mainContext.save()
        refresh()
    }

    /// Reads the clock anew and sets everything that follows from it. Called
    /// with every change of the workout being trained.
    func refresh(at now: Date = .now) {
        advanceIntervals(at: now)
        task?.cancel()
        let found = clockedSet.flatMap { set in
            set.timing.map { timing in
                let exercise = set.exercise
                let intervals = exercise.flatMap { $0.trainsIntervals ? IntervalStatus(phases: $0.intervalPhases, run: $0.intervalRun, at: now) : nil }
                return SetClock(setID: set.id, exerciseName: exercise?.name ?? "", side: set.side, timing: timing, intervals: intervals)
            }
        }
        // Started on the watch: the rest here gives way as well.
        if let found, found.setID != clock?.setID { RestTimerCenter.shared.stop() }
        if clock != found { clock = found }
        guard let clock else { return clear() }

        let verdict = clock.timing.verdict(at: now)
        if verdict == .end {
            isAsking = false
            picksTime = false
            giveUp(at: now)
            return
        }
        let asks = askedByTickOn != nil || verdict == .ask
        if isAsking != asks { isAsking = asks }
        schedule(clock, at: now)
        showActivity(for: clock, at: now)
        intervalActivity.show(clock, at: now)

        let reached = clock.timing.plannedEnd.flatMap { $0 > now ? $0 : nil }
        guard let next = [reached, clock.timing.nextChange(after: now)].compactMap({ $0 }).min() else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
            guard !Task.isCancelled, let self else { return }
            if next == reached, clock.intervals == nil { self.reachedCount += 1 }
            self.refresh()
        }
    }

    private func clear() {
        askedByTickOn = nil
        if isAsking { isAsking = false }
        if picksTime { picksTime = false }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.questionID, Self.plannedID])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.questionID])
        signals.set([], at: .now)
        endActivity()
        intervalActivity.end()
    }

    /// Nobody answered for two hours: the planned time is taken, and the
    /// workout ends as a forgotten one does, with its last set.
    private func giveUp(at now: Date) {
        session?.clockedSets.forEach { $0.clocked.giveUp(at: now) }
        clock = nil
        clear()
        IdleWorkoutCenter.shared.endForgotten()
    }

    // MARK: - Notifications

    /// From the device the last change was made on, as with a forgotten
    /// workout: the iPhone's reach the wrist besides.
    private func schedule(_ clock: SetClock, at now: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.questionID, Self.plannedID])
        let isHere = running.running?.lastActivityOnWatch != true
        signals.set(isHere ? clock.intervals.map { IntervalSignal.upcoming($0, exerciseName: clock.exerciseName, at: now) } ?? [] : [], at: now)
        guard isHere else { return }
        if clock.intervals == nil, let planned = clock.timing.plannedSeconds, let at = clock.timing.plannedEnd, at > now {
            let content = UNMutableNotificationContent()
            content.title = "\(DurationFormat.text(forSeconds: planned)) Reached"
            content.body = "\(clock.exerciseName) goes on until you tap Done."
            content.sound = .default
            center.add(request(Self.plannedID, content, at: at, now: now))
        }
        // An interval with an end needs no question: the next one follows, and
        // the app may sleep through all of them.
        if clock.intervals == nil || clock.timing.plannedEnd == nil, let at = clock.timing.asksAt, at > now {
            let content = UNMutableNotificationContent()
            content.title = "\(clock.exerciseName): Still Going?"
            content.body = Self.question(elapsed: clock.timing.asksAtSeconds, planned: clock.timing.plannedSeconds)
            content.sound = .default
            content.categoryIdentifier = Self.categoryID
            center.add(request(Self.questionID, content, at: at, now: now))
        }
    }

    private func request(_ id: String, _ content: UNNotificationContent, at date: Date, now: Date) -> UNNotificationRequest {
        UNNotificationRequest(
            identifier: id, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        )
    }

    // MARK: - Live Activity

    private func showActivity(for clock: SetClock, at now: Date) {
        guard clock.intervals == nil else { return endActivity() }
        let timing = clock.timing
        // Rounded, so that asking twice says the same.
        let from = Date(timeIntervalSinceReferenceDate: timing.countsFrom(at: now).timeIntervalSinceReferenceDate.rounded())
        let state = ClockActivityAttributes.ContentState(
            exerciseName: clock.exerciseName,
            countsFrom: timing.isPaused ? timing.startedAt : from,
            pausedSeconds: timing.isPaused ? Int(timing.elapsed(at: now)) : nil,
            plannedSeconds: timing.plannedSeconds
        )
        guard state != shown else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity, activity.activityState.takesUpdates {
            shown = state
            Task { await activity.update(content) }
            return
        }
        // Only the open app may begin one: a clock started on the watch shows
        // once the app is opened.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        endActivity()
        activity = try? Activity.request(attributes: ClockActivityAttributes(), content: content)
        shown = activity == nil ? nil : state
    }

    private func endActivity() {
        let ending = activity
        activity = nil
        shown = nil
        Task {
            await ending?.end(nil, dismissalPolicy: .immediate)
            // One left behind by a run of the app that did not get to end it.
            for leftover in Activity<ClockActivityAttributes>.activities where leftover.id != activity?.id {
                await leftover.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
