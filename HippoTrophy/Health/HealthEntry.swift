import Foundation

/// A workout as it stands in Apple Health, or should: its kind and when it
/// was. What was lifted has no place there.
nonisolated struct HealthEntry: Codable, Equatable {
    var kind: WorkoutKind
    private(set) var start: Date
    private(set) var end: Date
    /// The gaps of a workout that was finished and taken up again.
    private(set) var pauses: [DateInterval]

    /// So far two times may lie apart and still be the same: the watch starts
    /// measuring a few seconds after the workout began.
    static let tolerance: TimeInterval = 30

    /// A workout ends with its last training, so a pause at the end is none.
    init(kind: WorkoutKind, start: Date, end: Date, pauses: [DateInterval] = []) {
        self.kind = kind
        self.start = start
        var end = max(start, end)
        var kept: [DateInterval] = []
        for pause in pauses.sorted() where pause.start > start && pause.start < end && pause.duration > 0 {
            if pause.end >= end {
                end = pause.start
            } else {
                kept.append(pause)
            }
        }
        self.end = end
        self.pauses = kept
    }

    /// How long was trained.
    var seconds: TimeInterval {
        pauses.reduce(end.timeIntervalSince(start)) { $0 - $1.duration }
    }

    /// Whether the other says the same, as closely as it matters.
    func matches(_ other: HealthEntry) -> Bool {
        func near(_ a: TimeInterval, _ b: TimeInterval) -> Bool { abs(a - b) <= Self.tolerance }
        return kind == other.kind
            && near(start.timeIntervalSince1970, other.start.timeIntervalSince1970)
            && near(end.timeIntervalSince1970, other.end.timeIntervalSince1970)
            && near(seconds, other.seconds)
    }

    /// The entry after its workout was changed. Moved to another time it
    /// keeps its pauses; with another duration nobody knows where they were.
    func following(kind: WorkoutKind, date: Date, seconds newSeconds: TimeInterval?) -> HealthEntry {
        if let newSeconds, abs(newSeconds - seconds) > Self.tolerance {
            return HealthEntry(kind: kind, start: date, end: date.addingTimeInterval(newSeconds))
        }
        let moved = date.timeIntervalSince(start)
        guard abs(moved) > Self.tolerance else { return HealthEntry(kind: kind, start: start, end: end, pauses: pauses) }
        return HealthEntry(
            kind: kind, start: date, end: end.addingTimeInterval(moved),
            pauses: pauses.map { DateInterval(start: $0.start.addingTimeInterval(moved), duration: $0.duration) }
        )
    }

    /// The stretches trained, between the pauses.
    var stretches: [DateInterval] {
        let starts = [start] + pauses.map(\.end)
        let ends = pauses.map(\.start) + [end]
        return zip(starts, ends).map { DateInterval(start: $0, end: max($0, $1)) }
    }
}

/// An entry found in Apple Health, with what is needed to save it anew.
nonisolated struct StoredHealthEntry: Equatable {
    var workoutID: UUID
    var entry: HealthEntry
    /// Health keeps the highest.
    var version: Int
    /// Whether the watch measured in it.
    var isMeasured: Bool
}
