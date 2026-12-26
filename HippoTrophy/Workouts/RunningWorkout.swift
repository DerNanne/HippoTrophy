import Foundation
import Observation

/// The workout being trained: what the editor needs to go on with it after
/// it was left — for the start screen, or by a quit app. The workout itself
/// is in the store from its start on; this is what is not in the workout.
struct RunningWorkout: Codable, Equatable {
    let sessionID: UUID
    /// When the training began, for the clock. Nil once the workout's date
    /// was moved by hand: it is being logged afterwards, not timed.
    var startedAt: Date?
    // Builds up to 24 also kept whether Finish asked to keep a template.
    // Finish no longer asks; a workout carried over from such a build
    // decodes as it is, the flag left unread.
    /// The planned workout the workout was started from, which Finish uses up.
    let usesUpID: UUID?
    /// What this workout changed about the editor. Optional so a workout
    /// carried over from a build without it still decodes.
    var editorOverrides: EditorSettingsOverrides?
    /// When something last changed in it, on either device, and whether that
    /// was the watch. Optional for the same reason as the overrides.
    var lastActivityAt: Date?
    var lastActivityOnWatch: Bool?
    /// When it was taken up again after it had ended. The clock's start was
    /// moved then, so no end lies before this.
    var resumedAt: Date?
    /// The gaps between its ends and its being taken up again, for an entry
    /// in Apple Health that is as long as the training was.
    var pauses: [DateInterval]?
    /// True for one started without a plan, from neither a template nor
    /// another workout; see `TickOff`.
    var startedEmpty: Bool?
}

/// The workout finished last, as long as it is the last: what Resume needs
/// to go on with it.
struct FinishedWorkout: Codable, Equatable {
    let sessionID: UUID
    /// The clock's start, for a workout taken up again because it never
    /// stopped — see `RunningWorkoutCenter.revive`.
    let startedAt: Date
    /// When the training was over: at Finish, or with the last set of a
    /// workout that ended by itself.
    let endedAt: Date
    /// Whether it ended by itself, which the start screen says once.
    let automatically: Bool
    /// The notice about that was closed.
    var noticeClosed = false
    /// See `RunningWorkout.pauses`.
    var pauses: [DateInterval]?
    /// See `RunningWorkout.startedEmpty`.
    var startedEmpty: Bool?

    /// Resume is for a Finish tapped by mistake or a workout that ended too
    /// early, not for yesterday's: on the same day, or past midnight while
    /// it is still the same evening.
    func canResume(at now: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(endedAt, inSameDayAs: now) || now.timeIntervalSince(endedAt) < 3 * 60 * 60
    }
}

/// The one workout being trained, for the whole app: one at a time, kept
/// across launches. Leaving the editor goes on with it; only Finish and
/// Discard end it.
@MainActor
@Observable
final class RunningWorkoutCenter {
    static let shared = RunningWorkoutCenter(defaults: .standard)

    /// The workout running, nil when none is.
    private(set) var running: RunningWorkout? {
        didSet {
            persist()
            onChange?()
        }
    }

    /// The workout finished last, nil once another started.
    private(set) var lastFinished: FinishedWorkout? {
        didSet { persistLastFinished() }
    }

    /// How the last workouts ended, for a watch still measuring in one: kept
    /// or discarded.
    private(set) var endings: [WorkoutEnding] {
        didSet { defaults.set(try? JSONEncoder().encode(endings), forKey: Self.endingsKey) }
    }

    /// Told of every change of `running`: `IdleWorkoutCenter`, which waits
    /// for nothing to change any more.
    @ObservationIgnored var onChange: (() -> Void)?

    /// What the workout looked like at its start, so Discard can tell
    /// whether anything would be lost. Not kept across launches: after one,
    /// Discard always asks.
    @ObservationIgnored private(set) var initialSnapshot: WorkoutSnapshot?

    @ObservationIgnored private let defaults: UserDefaults
    /// Not a `SettingsKey`: this is state, not a setting, and a backup has
    /// no business carrying it.
    static let defaultsKey = "runningWorkout"
    static let lastFinishedKey = "lastFinishedWorkout"
    static let endingsKey = "endedWorkouts"
    private static let rememberedEndings = 5

    init(defaults: UserDefaults) {
        self.defaults = defaults
        running = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(RunningWorkout.self, from: $0) }
        lastFinished = defaults.data(forKey: Self.lastFinishedKey)
            .flatMap { try? JSONDecoder().decode(FinishedWorkout.self, from: $0) }
        endings = defaults.data(forKey: Self.endingsKey)
            .flatMap { try? JSONDecoder().decode([WorkoutEnding].self, from: $0) } ?? []
    }

    /// Whether `sessionID` is the workout being trained.
    func isRunning(_ sessionID: UUID) -> Bool {
        running?.sessionID == sessionID
    }

    /// The time a set ticked off at `now` gets: now, while its workout is
    /// being trained against the clock, and none for one logged afterwards.
    func tickTime(in sessionID: UUID?, at now: Date = .now) -> Date? {
        guard let running, running.sessionID == sessionID, running.startedAt != nil else { return nil }
        return now
    }

    func start(_ sessionID: UUID, at date: Date, usesUpID: UUID?, startedEmpty: Bool = false, initialSnapshot: WorkoutSnapshot?) {
        begin(RunningWorkout(sessionID: sessionID, startedAt: date, usesUpID: usesUpID, lastActivityAt: date, lastActivityOnWatch: false, startedEmpty: startedEmpty ? true : nil))
        self.initialSnapshot = initialSnapshot
    }

    /// Set whole, in one go: whoever listens decides at once whether it looks
    /// forgotten, and one taken up again began hours ago.
    private func begin(_ workout: RunningWorkout) {
        lastFinished = nil
        running = workout
        initialSnapshot = nil
    }

    /// The editor's settings were changed for this workout.
    func setEditorOverrides(_ overrides: EditorSettingsOverrides) {
        running?.editorOverrides = overrides.isEmpty ? nil : overrides
    }

    /// A workout's date was set by hand: the one running is logged from here
    /// on, no longer timed. Another's date, from the history, stops nothing.
    func stopClock(of sessionID: UUID) {
        guard isRunning(sessionID) else { return }
        running?.startedAt = nil
    }

    /// Something changed in the workout, or the user said it goes on.
    func touch(at now: Date = .now, onWatch: Bool = false) {
        guard var changed = running else { return }
        changed.lastActivityAt = now
        changed.lastActivityOnWatch = onWatch
        running = changed
    }

    /// Finished, at `endedAt`: from here on it can be taken up again. One not
    /// timed is logged rather than trained, and just ends.
    func finish(at endedAt: Date, automatically: Bool = false) {
        guard let finished = running else { return }
        stop(ending: endedAt)
        guard let startedAt = finished.startedAt else { return }
        lastFinished = FinishedWorkout(
            sessionID: finished.sessionID, startedAt: startedAt, endedAt: endedAt, automatically: automatically,
            pauses: finished.pauses, startedEmpty: finished.startedEmpty
        )
    }

    func canResume(_ sessionID: UUID, at now: Date = .now) -> Bool {
        running == nil && lastFinished?.sessionID == sessionID && lastFinished?.canResume(at: now) == true
    }

    /// Goes on with the workout finished last. The clock goes on from how
    /// long it took: the gap was no training.
    func resume(_ sessionID: UUID, after durationSeconds: Int?, at now: Date = .now) {
        guard canResume(sessionID, at: now), let lastFinished else { return }
        let gap = DateInterval(start: min(lastFinished.endedAt, now), end: now)
        begin(RunningWorkout(
            sessionID: sessionID, startedAt: now.addingTimeInterval(-TimeInterval(durationSeconds ?? 0)), usesUpID: nil,
            lastActivityAt: now, lastActivityOnWatch: false, resumedAt: now, pauses: (lastFinished.pauses ?? []) + [gap],
            startedEmpty: lastFinished.startedEmpty
        ))
    }

    /// Takes back an end nobody asked for, because the training went on:
    /// the watch was out of reach and has a later set, or a later yes. Its clock never stopped.
    func revive(_ sessionID: UUID, trainedOnAt date: Date) {
        guard running == nil, let lastFinished, lastFinished.sessionID == sessionID,
              lastFinished.automatically, date > lastFinished.endedAt
        else { return }
        begin(RunningWorkout(
            sessionID: sessionID, startedAt: lastFinished.startedAt, usesUpID: nil, lastActivityAt: date, lastActivityOnWatch: true,
            pauses: lastFinished.pauses, startedEmpty: lastFinished.startedEmpty
        ))
    }

    func closeEndedNotice() {
        lastFinished?.noticeClosed = true
    }

    /// Discarded, or gone: what was measured in it goes too.
    func end() {
        stop(ending: nil)
    }

    private func stop(ending: Date?) {
        guard let running else { return }
        endings = Array((endings + [WorkoutEnding(workoutID: running.sessionID, endedAt: ending)]).suffix(Self.rememberedEndings))
        self.running = nil
        initialSnapshot = nil
    }

    /// Forgets a workout that is no longer there — deleted, or gone with a
    /// restored backup. `exists` says whether a workout with an id is.
    func forgetIfGone(exists: (UUID) -> Bool) {
        if let lastFinished, !exists(lastFinished.sessionID) { self.lastFinished = nil }
        guard let running, !exists(running.sessionID) else { return }
        end()
    }

    private func persistLastFinished() {
        if let lastFinished, let data = try? JSONEncoder().encode(lastFinished) {
            defaults.set(data, forKey: Self.lastFinishedKey)
        } else {
            defaults.removeObject(forKey: Self.lastFinishedKey)
        }
    }

    private func persist() {
        if let running, let data = try? JSONEncoder().encode(running) {
            defaults.set(data, forKey: Self.defaultsKey)
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }
}
