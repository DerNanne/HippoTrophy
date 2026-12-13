import Foundation

/// The clock of one set, from Start to Done: for cardio and isometrics, where
/// how long it took is the point and a tick says nothing about it. It stands
/// on the set itself, in the store as on the watch, so a clock started on one
/// device is the same one on the other and outlasts a quit app.
///
/// Optional throughout: a set only ticked off has none.
nonisolated struct SetTiming: Codable, Hashable {
    let startedAt: Date
    /// Stretches the clock stood still, over.
    private(set) var pauses: [DateInterval] = []
    /// Since when it stands still now.
    private(set) var pausedAt: Date?
    /// What the duration field said at Start: what the clock counts towards.
    private(set) var plannedSeconds: Int?
    /// What the heart rate field said at Start, to tell a value typed since.
    private(set) var plannedHeartRate: Int?
    /// The trained time at which to ask again, after "Keep Going".
    private(set) var asksAgainAtSeconds: Int?
    /// From Start to Done without the pauses; nil while the clock runs.
    private(set) var seconds: Int?
    /// The average the app wrote into the heart rate field, nil for none. As
    /// long as the field still says that, it follows a corrected duration;
    /// anything else was typed, and stays.
    fileprivate(set) var heartRate: Int?

    init(startedAt: Date, plannedSeconds: Int? = nil, plannedHeartRate: Int? = nil) {
        self.startedAt = startedAt
        self.plannedSeconds = plannedSeconds.flatMap { $0 > 0 ? $0 : nil }
        self.plannedHeartRate = plannedHeartRate
    }

    /// One that is over, as a backup has it.
    init(startedAt: Date, pauses: [DateInterval], seconds: Int, heartRate: Int?) {
        self.startedAt = startedAt
        self.pauses = pauses
        self.seconds = seconds
        self.heartRate = heartRate
    }

    /// What `ExerciseCategory` files under these is trained for a time, so its
    /// sets can be timed.
    private static let timedCategories: Set<String> = [WorkoutKind.cardioCategory, WorkoutKind.isometricsCategory]
    private static let filledKinds: Set<String> = ["time", "heartRate"]

    /// Whether the sets of an exercise offer Start: one trained for a time,
    /// with a field for the clock to fill. Category and kinds as raw values,
    /// which is how both devices have them.
    static func times(category: String?, fieldKinds: [String]) -> Bool {
        category.map(timedCategories.contains) == true && fieldKinds.contains(where: filledKinds.contains)
    }

    /// Not over yet, paused or not.
    var isRunning: Bool { seconds == nil }
    var isPaused: Bool { pausedAt != nil }

    /// The time trained until `now`, without the pauses.
    func elapsed(at now: Date) -> TimeInterval {
        if let seconds { return TimeInterval(seconds) }
        let end = pausedAt ?? now
        return max(0, end.timeIntervalSince(startedAt) - pauses.reduce(0) { $0 + $1.duration })
    }

    /// Where a clock that never stood still would have started, for a text
    /// that counts by itself.
    func countsFrom(at now: Date) -> Date {
        now.addingTimeInterval(-elapsed(at: now))
    }

    mutating func pause(at now: Date) {
        guard isRunning, pausedAt == nil else { return }
        pausedAt = max(now, startedAt)
    }

    mutating func resume(at now: Date) {
        guard isRunning, let pausedAt else { return }
        if now > pausedAt { pauses.append(DateInterval(start: pausedAt, end: now)) }
        self.pausedAt = nil
    }

    /// Ends the clock with `seconds` trained, or with all it counted. Never
    /// more than that.
    mutating func end(at now: Date, after seconds: Int? = nil) {
        guard isRunning else { return }
        let counted = Int(elapsed(at: now).rounded())
        let trained = min(max(0, seconds ?? counted), counted)
        self.seconds = trained
        pausedAt = nil
        asksAgainAtSeconds = nil
        let end = date(after: TimeInterval(trained))
        pauses.removeAll { $0.start >= end }
    }

    /// When `trained` seconds were reached, the pauses on the way included.
    func date(after trained: TimeInterval) -> Date {
        stretches(of: trained).last?.end ?? startedAt
    }

    /// The first `trained` seconds as they lay in the day, one stretch
    /// between each two pauses.
    func stretches(of trained: TimeInterval) -> [DateInterval] {
        var left = trained
        var from = startedAt
        var stretches: [DateInterval] = []
        for pause in pauses.sorted(by: { $0.start < $1.start }) where left > 0 {
            let length = min(left, pause.start.timeIntervalSince(from))
            if length > 0 { stretches.append(DateInterval(start: from, duration: length)) }
            left -= max(0, length)
            from = max(from, pause.end)
        }
        if left > 0 { stretches.append(DateInterval(start: from, duration: left)) }
        return stretches
    }

    // MARK: - Forgotten

    /// How long nobody answers before it is taken for forgotten.
    static let endsAfterAsking = WorkoutIdle.endsAfter
    private static let asksWithoutPlan = 60 * 60
    private static let asksAgainAfter = 60 * 60

    /// The trained time at which to ask whether it still goes on: half as
    /// long again as planned, and no sooner than five minutes past it.
    var asksAtSeconds: Int {
        asksAgainAtSeconds ?? plannedSeconds.map { max($0 + $0 / 2, $0 + 5 * 60) } ?? Self.asksWithoutPlan
    }

    /// When to ask; nil for a clock that stands still or is over.
    var asksAt: Date? {
        guard isRunning, !isPaused else { return nil }
        return date(after: TimeInterval(asksAtSeconds))
    }

    /// When the planned time is reached; nil without a plan, and for a clock
    /// that stands still or is over.
    var plannedEnd: Date? {
        guard isRunning, !isPaused, let plannedSeconds else { return nil }
        return date(after: TimeInterval(plannedSeconds))
    }

    /// What to make of a clock nobody stopped. One that stands still was not
    /// forgotten, and is left to what `WorkoutIdle` says of the workout.
    func verdict(at now: Date) -> WorkoutIdle.Verdict {
        guard let asksAt else { return .active }
        switch now.timeIntervalSince(asksAt) {
        case Self.endsAfterAsking...: return .end
        case 0...: return .ask
        default: return .active
        }
    }

    /// When the verdict changes next.
    func nextChange(after now: Date) -> Date? {
        guard let asksAt else { return nil }
        return [asksAt, asksAt.addingTimeInterval(Self.endsAfterAsking)].first { $0 > now }
    }

    mutating func keepGoing(at now: Date) {
        // Asked early, at a tick elsewhere, it still asks when it would have.
        let elapsed = Int(elapsed(at: now))
        guard isRunning, elapsed >= asksAtSeconds else { return }
        asksAgainAtSeconds = elapsed + Self.asksAgainAfter
    }
}

/// A set as its clock sees it: its tick and the two fields the clock fills,
/// as plain values. `SetEntry`, `WatchSet` and a backup's set each read and
/// write one, so the rules stand here once.
nonisolated struct TimedSet: Equatable {
    var timing: SetTiming?
    var isDone: Bool
    var doneAt: Date?
    /// What the duration field says; nil when empty, or with no such field.
    var seconds: Int?
    /// What the heart rate field says, likewise.
    var heartRate: Int?
    var logsHeartRate: Bool

    /// The clock running on the set, paused or not.
    var clock: SetTiming? {
        guard !isDone, let timing, timing.isRunning else { return nil }
        return timing
    }

    /// The fields say what is planned. Started once more after the tick was
    /// taken back, that is the plan of before, not the time trained then.
    mutating func start(at now: Date) {
        guard !isDone, clock == nil else { return }
        if let last = timing {
            if seconds == last.seconds { seconds = last.plannedSeconds }
            if heartRate == last.heartRate { heartRate = last.plannedHeartRate }
        }
        timing = SetTiming(startedAt: now, plannedSeconds: seconds, plannedHeartRate: heartRate)
    }

    /// As before Start: the fields were not touched.
    mutating func cancel() {
        guard clock != nil else { return }
        timing = nil
    }

    /// Done: what the clock counted and the watch measured take the place of
    /// what was planned. What was typed since Start stays. `answer` is the time
    /// given to the question whether it still goes on, which is the last word.
    ///
    /// `tick` and `mode` say whether a side is still to come, as with a tap on
    /// the tick: after the first of two the set stays open and its time is the
    /// plan of the other side. The set says one time for both, which is the
    /// shorter: so long both were held. Without them the set is over either
    /// way, as with a workout that ends. Returns where the tick stands now.
    @discardableResult
    mutating func finish(at now: Date, after answer: Int? = nil, measured: HeartRate? = nil, tick: SetTick = .open, mode: UnilateralMode = .bilateral) -> SetTick {
        guard var timing = clock else { return tick }
        timing.end(at: now, after: answer)
        if let trained = timing.seconds, answer != nil || seconds == timing.plannedSeconds {
            let otherSide = tick == .oneSideDone && answer == nil ? timing.plannedSeconds : nil
            seconds = min(trained, otherSide ?? trained)
        }
        let next = tick.tapped(mode: mode)
        guard next == .done else {
            self.timing = nil
            return next
        }
        // The plan is no measurement: without one the field is empty.
        if heartRate == timing.plannedHeartRate { heartRate = nil }
        self.timing = timing
        isDone = true
        doneAt = timing.date(after: TimeInterval(timing.seconds ?? 0))
        measure(measured)
        return next
    }

    /// Nobody answered: it took as long as planned, which is what the field
    /// says. Without a plan nobody knows, and it was not done.
    mutating func giveUp(at now: Date) {
        guard let timing = clock else { return }
        if timing.isPaused {
            finish(at: now)
        } else if let planned = seconds ?? timing.plannedSeconds {
            finish(at: now, after: planned)
        } else {
            cancel()
        }
    }

    /// The tick taken back, or set again. What was trained stays in the
    /// fields either way, like everything else in a set: a second tap on Done
    /// must not cost a measurement. Only `start` goes back to the plan.
    mutating func tick(_ done: Bool, at time: Date?, measured: HeartRate? = nil) {
        guard done != isDone else { return }
        isDone = done
        doneAt = done ? time : nil
        // The duration may have been corrected while the set was open.
        measure(measured)
    }

    /// Writes the average over the time trained into the heart rate field,
    /// from the start on and as long as the duration field says. Called when
    /// there is more to measure with and when the duration was corrected. A
    /// value typed in stays, and so does one whose measurement is not here.
    mutating func measure(_ measured: HeartRate?) {
        guard isDone, logsHeartRate, var timing, let trained = timing.seconds, heartRate == timing.heartRate, let measured else { return }
        switch measured.average(over: timing.stretches(of: TimeInterval(seconds ?? trained))) {
        case .nothing: return
        case .tooLittle: timing.heartRate = nil
        case .beats(let average): timing.heartRate = average
        }
        heartRate = timing.heartRate
        self.timing = timing
    }
}

nonisolated extension HeartRate {
    enum Average: Equatable {
        /// Nothing at all was measured then.
        case nothing
        /// Less than half of it was: no average to speak of.
        case tooLittle
        case beats(Int)
    }

    /// The average over `stretches`, from the thinned values.
    func average(over stretches: [DateInterval]) -> Average {
        let length = stretches.reduce(0) { $0 + $1.duration }
        guard length > 0 else { return .nothing }
        var covered = 0.0
        var sum = 0.0
        for part in parts {
            let each = TimeInterval(part.secondsPerValue)
            for stretch in stretches {
                let first = max(0, Int((stretch.start.timeIntervalSince(part.startedAt) / each).rounded(.down)))
                let last = min(part.values.count, Int((stretch.end.timeIntervalSince(part.startedAt) / each).rounded(.up)))
                guard first < last else { continue }
                for index in first..<last {
                    let from = part.startedAt.addingTimeInterval(Double(index) * each)
                    let overlap = min(stretch.end, from.addingTimeInterval(each)).timeIntervalSince(max(stretch.start, from))
                    guard overlap > 0 else { continue }
                    covered += overlap
                    sum += overlap * Double(part.values[index])
                }
            }
        }
        guard covered > 0 else { return .nothing }
        return covered * 2 < length ? .tooLittle : .beats(Int((sum / covered).rounded()))
    }
}
