import Foundation

/// An interval training on the clock: the phases of an exercise in order, each
/// a set with a clock of its own, and the rule that the next begins at the
/// moment the one before has had its time.
///
/// That moment follows from the clock on the set, not from when anybody
/// looks. So `advance` gives the same phases whenever it is asked, on the
/// iPhone and on the watch, after a minute asleep or at the change itself, and
/// neither device has to tell the other that a phase is over.
nonisolated struct IntervalRun: Equatable {
    private(set) var phases: [TimedSet]

    init(_ phases: [TimedSet]) {
        self.phases = phases
    }

    /// The phase the clock is on, paused or not; nil when none runs.
    var current: Int? { phases.firstIndex { $0.clock != nil } }

    /// Where Start begins: the first phase still to do after the last one
    /// done, so a training broken off goes on where it was.
    var next: Int? {
        let start = (phases.lastIndex(where: \.isDone) ?? -1) + 1
        return phases[start...].firstIndex { !$0.isDone }
    }

    var isPaused: Bool { current.flatMap { phases[$0].clock?.isPaused } ?? false }

    /// Whether any phase was ever on the clock.
    var wasStarted: Bool { phases.contains { $0.timing != nil } }

    /// Begins with the phase at `index`, or where `next` says.
    mutating func start(at index: Int? = nil, now: Date) {
        guard current == nil, let index = index ?? next, phases.indices.contains(index) else { return }
        phases[index].start(at: now)
    }

    /// Ends every phase that had its time by `now`, each at the moment it did,
    /// and starts the next in the same moment. Returns the phases it touched.
    @discardableResult
    mutating func advance(to now: Date, measured: HeartRate? = nil) -> [Int] {
        var touched: [Int] = []
        while let index = current, let end = phases[index].clock?.plannedEnd, end <= now {
            phases[index].finish(at: end, measured: measured)
            touched.append(index)
            begin(after: index, at: end)
        }
        if let current, !touched.isEmpty { touched.append(current) }
        return touched
    }

    mutating func pause(at now: Date, measured: HeartRate? = nil) {
        advance(to: now, measured: measured)
        if let current { phases[current].timing?.pause(at: now) }
    }

    mutating func resume(at now: Date) {
        if let current { phases[current].timing?.resume(at: now) }
    }

    /// On to the next phase now. What was trained of this one is kept, and one
    /// that had not lasted a second yet stays to do. Skipped while paused, the
    /// next one waits as well.
    mutating func skip(at now: Date, measured: HeartRate? = nil) {
        advance(to: now, measured: measured)
        guard let index = current else { return }
        let wasPaused = isPaused
        end(index, at: now, measured: measured)
        begin(after: index, at: now)
        if wasPaused, let current { phases[current].timing?.pause(at: now) }
    }

    /// The end before the end: what was trained is kept, the rest stays as
    /// planned.
    mutating func stop(at now: Date, measured: HeartRate? = nil) {
        advance(to: now, measured: measured)
        if let index = current { end(index, at: now, measured: measured) }
    }

    private mutating func end(_ index: Int, at now: Date, measured: HeartRate?) {
        guard let clock = phases[index].clock else { return }
        if clock.elapsed(at: now) < 1 {
            phases[index].cancel()
        } else {
            phases[index].finish(at: now, measured: measured)
        }
    }

    private mutating func begin(after index: Int, at date: Date) {
        guard let next = phases[(index + 1)...].firstIndex(where: { !$0.isDone }) else { return }
        phases[next].start(at: date)
    }
}

/// Where an interval training stands at a moment, as every place shows it: the
/// editor's bar, the lock screen, the banner, the watch.
nonisolated struct IntervalStatus: Equatable {
    /// The phases with the times they really take: planned, but for one whose
    /// clock started with another time in its field.
    let phases: [IntervalPhase]
    let run: IntervalRun
    /// The one running, or the last one once it is over.
    let index: Int

    /// Nil while nothing runs at `now`: not started, stopped or over.
    init?(phases: [IntervalPhase], run: IntervalRun, at now: Date) {
        var run = run
        run.advance(to: now)
        guard let index = run.current, phases.count == run.phases.count else { return nil }
        self.phases = phases
        self.run = run
        self.index = index
    }

    /// Later, with nobody touching anything; nil once it is over by then.
    func at(_ now: Date) -> IntervalStatus? {
        IntervalStatus(phases: phases, run: run, at: now)
    }

    var phase: IntervalPhase { phases[index] }
    var isPaused: Bool { run.isPaused }
    private var clock: SetTiming? { run.phases[index].clock }

    /// The phase after this one that is still to do.
    var nextPhase: IntervalPhase? {
        run.phases[(index + 1)...].firstIndex { !$0.isDone }.map { phases[$0] }
    }

    var rounds: Int { Set(phases.compactMap(\.round)).count }

    /// `Round 2 of 6`; nil outside the rounds.
    var roundText: String? {
        phase.round.map { "Round \($0) of \(rounds)" }
    }

    /// What the phase counts down from; nil for one without an end.
    var plannedSeconds: Int? { clock?.plannedSeconds }

    /// What the countdown says: the whole time in the first second and 1 in
    /// the last. Nil for a phase without an end.
    func secondsLeft(at now: Date) -> Int? {
        guard let clock, let planned = clock.plannedSeconds else { return nil }
        // A view asks on the second, where the difference can be a hair over.
        return max(0, Int((TimeInterval(planned) - clock.elapsed(at: now) - 0.01).rounded(.up)))
    }

    func secondsPassed(at now: Date) -> Int {
        Int((clock?.elapsed(at: now) ?? 0) + 0.01)
    }

    /// The share of the phase that is over.
    func fraction(at now: Date) -> Double {
        guard let clock, let planned = clock.plannedSeconds else { return 1 }
        return min(1, clock.elapsed(at: now) / TimeInterval(planned))
    }

    /// Left of the whole training, as far as it has an end.
    func totalSecondsLeft(at now: Date) -> Int {
        let later = run.phases.indices.filter { $0 > index && !run.phases[$0].isDone }.reduce(0) { $0 + (phases[$1].seconds ?? 0) }
        return (secondsLeft(at: now) ?? 0) + later
    }

    /// Where a text that counts by itself begins, so its seconds change with
    /// the phase's.
    func countsFrom(at now: Date) -> Date {
        clock?.countsFrom(at: now) ?? now
    }

    /// The phases still to come with the moments they begin and end, the
    /// running one first. Up to one without an end; none while it stands
    /// still.
    func timeline(at now: Date) -> [(phase: IntervalPhase, start: Date, end: Date?)] {
        guard let clock, !clock.isPaused else { return [] }
        var start = countsFrom(at: now)
        var timeline: [(phase: IntervalPhase, start: Date, end: Date?)] = []
        for later in run.phases.indices where later == index || (later > index && !run.phases[later].isDone) {
            let end = later == index ? clock.plannedEnd : phases[later].seconds.map { start.addingTimeInterval(TimeInterval($0)) }
            timeline.append((phases[later], start, end))
            guard let end else { break }
            start = end
        }
        return timeline
    }
}
