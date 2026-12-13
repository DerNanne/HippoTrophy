import Foundation

/// A workout found in Apple Health, as the list shows it. Its heart rate is
/// read only once it is imported.
nonisolated struct HealthImportCandidate: Identifiable, Hashable {
    var id: UUID
    /// An `HKWorkoutActivityType` raw value.
    var activityRawValue: Int
    var isIndoor: Bool?
    var source: String
    var start: Date
    var end: Date
    /// Without the pauses.
    var trainedSeconds: Int
    var kilometers: Double?
    var energy: BurnedEnergy?

    var activity: HealthActivity { HealthActivity(activityRawValue) }
    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }

    /// What the workout keeps of where it came from.
    func entry(gaveHeartRate: Bool = false, gaveEnergy: Bool = false) -> HealthImportEntry {
        let second = Date(timeIntervalSinceReferenceDate: start.timeIntervalSinceReferenceDate.rounded(.down))
        return HealthImportEntry(
            id: id, activity: activityRawValue, isIndoor: isIndoor, source: source,
            startedAt: second, seconds: Int(interval.duration.rounded()),
            gaveHeartRate: gaveHeartRate, gaveEnergy: gaveEnergy
        )
    }
}

/// A workout already here, as far as it matters for what belongs to it.
nonisolated struct HealthImportWorkout: Identifiable, Hashable {
    var id: UUID
    var name: String
    var date: Date
    var durationSeconds: Int?
    var kind: WorkoutKind
    var hasHeartRate = false
    var hasEnergy = false
    /// Being trained right now: nothing goes to it until it is finished.
    var isRunning = false
    var entries: [HealthImportEntry] = []

    /// Nil for one not timed, which has only a point in time, and that may
    /// have been typed in.
    var interval: DateInterval? {
        durationSeconds.map { DateInterval(start: date, duration: TimeInterval(max(0, $0))) }
    }

    /// Whether there is anything it would take from a recording of this time.
    /// What was measured here nothing is added to, and what was imported only
    /// what came before or after.
    func takesAnything(from time: DateInterval) -> Bool {
        func takes(_ has: Bool, _ gave: KeyPath<HealthImportEntry, Bool>) -> Bool {
            guard has else { return true }
            let times = entries.filter { $0[keyPath: gave] }.map(\.interval)
            return !times.isEmpty && !times.contains { HealthImportPlan.sharedTime(of: $0, and: time) != nil }
        }
        return durationSeconds == nil || takes(hasHeartRate, \.gaveHeartRate) || takes(hasEnergy, \.gaveEnergy)
    }
}

/// What becomes of each workout found in Apple Health: one that went on here
/// at the same time gets its heart rate and calories, any other becomes a
/// workout of its own. Proposes only; the user changes it and picks what is
/// imported at all.
nonisolated struct HealthImportPlan: Equatable {
    enum Destination: Hashable {
        case newWorkout
        case workout(UUID, Match)
    }

    enum Match: Hashable {
        /// Both were at the same time.
        case time
        /// The kind agrees and the day, or a part of the time: worth a second
        /// look.
        case guess
        /// The user said so.
        case chosen
    }

    struct Row: Identifiable, Hashable {
        var candidate: HealthImportCandidate
        /// Nil for a kind there is no exercise for.
        var destination: Destination?

        var id: UUID { candidate.id }
        /// Strength training nobody logged here comes in with nothing in it.
        var bringsNothingLogged: Bool { candidate.activity == .strength && destination == .newWorkout }
    }

    /// What the list is narrowed to.
    enum Filter: Hashable {
        case all
        case activity(HealthActivity)
        /// Every kind there is no exercise for.
        case unsupported

        func includes(_ activity: HealthActivity) -> Bool {
            switch self {
            case .all: true
            case .activity(let wanted): activity == wanted
            case .unsupported: !activity.isSupported
            }
        }
    }

    /// Newest first.
    private(set) var rows: [Row]
    private var workouts: [UUID: HealthImportWorkout]

    init(candidates: [HealthImportCandidate], workouts: [HealthImportWorkout], calendar: Calendar = .current) {
        let known = workouts.flatMap(\.entries)
        // What went on since the running workout began is its own, and
        // offered once that is finished.
        let runningSince = workouts.filter(\.isRunning).map(\.date).min() ?? .distantFuture
        let workouts = workouts.filter { !$0.isRunning }
        rows = candidates
            .filter { candidate in candidate.end <= runningSince && !known.contains { Self.isSame($0, candidate.entry()) } }
            .sorted { $0.start > $1.start }
            .map { Row(candidate: $0, destination: Self.destination(of: $0, among: workouts, calendar: calendar)) }
        self.workouts = Dictionary(workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func workout(_ id: UUID) -> HealthImportWorkout? { workouts[id] }

    /// Where else a row could go: what was trained within a day of it, the
    /// nearest first.
    func choices(for candidate: HealthImportCandidate) -> [HealthImportWorkout] {
        let day: TimeInterval = 24 * 60 * 60
        return workouts.values
            .filter { Self.distance(from: $0, to: candidate.interval) <= day }
            .sorted { (Self.distance(from: $0, to: candidate.interval), $0.id.uuidString) < (Self.distance(from: $1, to: candidate.interval), $1.id.uuidString) }
    }

    /// Whether importing a row changes anything: not for a kind there is no
    /// exercise for, nor where the workout has all of it already.
    func bringsSomething(_ row: Row) -> Bool {
        switch row.destination {
        case nil: false
        case .newWorkout: true
        case .workout(let id, _): workouts[id]?.takesAnything(from: row.candidate.interval) ?? false
        }
    }

    mutating func send(_ id: UUID, to destination: Destination) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].destination != nil else { return }
        rows[index].destination = destination
    }

    // MARK: - Filtering and picking

    /// The filters that show anything, the kind there is most of first.
    var filters: [Filter] {
        let counts = Dictionary(grouping: rows.map(\.candidate.activity).filter(\.isSupported), by: \.self).mapValues(\.count)
        let kinds = counts.keys.sorted { (counts[$1]!, $0.title) < (counts[$0]!, $1.title) }
        return [.all] + kinds.map(Filter.activity) + (rows.contains { $0.destination == nil } ? [.unsupported] : [])
    }

    func rows(in filter: Filter) -> [Row] {
        rows.filter { filter.includes($0.candidate.activity) }
    }

    /// What "Select All" picks of the rows shown. Strength training that would
    /// come in empty only where the list is narrowed to it: then it is meant.
    func selectable(in filter: Filter) -> Set<UUID> {
        Set(rows(in: filter).filter { row in
            bringsSomething(row) && (!row.bringsNothingLogged || filter == .activity(.strength))
        }.map(\.id))
    }

    struct Month: Identifiable, Equatable {
        /// Its first day.
        var id: Date
        var rows: [Row]
    }

    func months(in filter: Filter, calendar: Calendar = .current) -> [Month] {
        rows(in: filter).reduce(into: []) { months, row in
            let start = calendar.dateInterval(of: .month, for: row.candidate.start)?.start ?? row.candidate.start
            if months.last?.id == start {
                months[months.count - 1].rows.append(row)
            } else {
                months.append(Month(id: start, rows: [row]))
            }
        }
    }

    // MARK: - Carrying out

    /// What becomes one workout: recordings for a workout that is here, or for
    /// one that will be.
    struct Batch: Equatable {
        /// Nil for a new workout.
        var workoutID: UUID?
        var candidates: [HealthImportCandidate]
    }

    /// The rows picked, brought together. A ride two apps recorded at once is
    /// one ride.
    func batches(of picked: Set<UUID>) -> [Batch] {
        var batches: [Batch] = []
        for row in rows.reversed() where picked.contains(row.id) {
            switch row.destination {
            case nil:
                continue
            case .workout(let id, _):
                if let index = batches.firstIndex(where: { $0.workoutID == id }) {
                    batches[index].candidates.append(row.candidate)
                } else {
                    batches.append(Batch(workoutID: id, candidates: [row.candidate]))
                }
            case .newWorkout:
                if let index = batches.firstIndex(where: { batch in
                    batch.workoutID == nil && batch.candidates.contains { Self.isTwin($0, row.candidate) }
                }) {
                    batches[index].candidates.append(row.candidate)
                } else {
                    batches.append(Batch(workoutID: nil, candidates: [row.candidate]))
                }
            }
        }
        return batches
    }

    /// The app that recorded the same new workout too, so the list can say
    /// that both make one.
    func otherSource(of row: Row) -> String? {
        guard row.destination == .newWorkout else { return nil }
        return rows.first { other in
            other.id != row.id && other.destination == .newWorkout && Self.isTwin(other.candidate, row.candidate)
        }?.candidate.source
    }

    private static func isTwin(_ a: HealthImportCandidate, _ b: HealthImportCandidate) -> Bool {
        a.activity == b.activity && sharedTime(of: a.interval, and: b.interval) != nil
    }

    // MARK: - What belongs together

    private static func destination(
        of candidate: HealthImportCandidate, among workouts: [HealthImportWorkout], calendar: Calendar
    ) -> Destination? {
        guard candidate.activity.isSupported else { return nil }
        let shared = workouts.compactMap { workout in
            workout.interval.flatMap { sharedTime(of: $0, and: candidate.interval) }.map { (id: workout.id, seconds: $0) }
        }
        if let best = shared.max(by: { $0.seconds < $1.seconds }) { return .workout(best.id, .time) }

        // A timed one that shares only a part of the time may still be it; one
        // nobody timed is it when near enough, or may be it on the same day.
        let nearest = workouts
            .filter { candidate.activity.fits($0.kind) }
            .map { (workout: $0, distance: distance(from: $0, to: candidate.interval)) }
            .filter { workout, distance in
                workout.interval.map { ($0.intersection(with: candidate.interval)?.duration ?? 0) > 0 }
                    ?? (distance <= untimedTolerance || calendar.isDate(workout.date, inSameDayAs: candidate.start))
            }
            .min { $0.distance < $1.distance }
        guard let nearest else { return .newWorkout }
        let isSure = nearest.workout.interval == nil && nearest.distance <= untimedTolerance
        return .workout(nearest.workout.id, isSure ? .time : .guess)
    }

    /// How far the time of a workout nobody timed may lie from the recording
    /// to be taken for the same: it is when somebody opened the app.
    private static let untimedTolerance: TimeInterval = 15 * 60

    /// The time two stretches share, where it is at least half of the shorter:
    /// less is one thing after the other.
    static func sharedTime(of a: DateInterval, and b: DateInterval) -> TimeInterval? {
        guard let shared = a.intersection(with: b)?.duration, shared > 0,
              shared >= min(a.duration, b.duration) / 2
        else { return nil }
        return shared
    }

    private static func distance(from workout: HealthImportWorkout, to interval: DateInterval) -> TimeInterval {
        let own = workout.interval ?? DateInterval(start: workout.date, duration: 0)
        if own.intersects(interval) { return 0 }
        return own.end < interval.start ? interval.start.timeIntervalSince(own.end) : own.start.timeIntervalSince(interval.end)
    }

    /// By the id, and by when it was for the same entry under another one:
    /// Health on a new iPhone need not keep them.
    private static func isSame(_ a: HealthImportEntry, _ b: HealthImportEntry) -> Bool {
        a.id == b.id || (
            a.activity == b.activity && a.source == b.source
                && abs(a.startedAt.timeIntervalSince(b.startedAt)) <= 1 && abs(a.seconds - b.seconds) <= 1
        )
    }
}
