import Foundation

/// The heart rate of a workout, as the app keeps it: what a glance wants to
/// know, and a thinned course to draw. The same shape in the store, in a
/// backup and on the way from the watch.
nonisolated struct HeartRate: Codable, Hashable {
    /// Beats per minute, over the time measured.
    var average: Int
    /// The highest single reading, which the thinned values may not reach.
    var maximum: Int
    /// In order of time: one for each stretch without a longer gap.
    var parts: [HeartRatePart]

    /// Two measurements of one workout as one: it was taken up again, or the
    /// watch was restarted in it.
    func joined(with other: HeartRate) -> HeartRate {
        let (mine, theirs) = (measuredSeconds, other.measuredSeconds)
        let average = mine + theirs == 0
            ? self.average
            : Int((Double(self.average * mine + other.average * theirs) / Double(mine + theirs)).rounded())
        return HeartRate(
            average: average,
            maximum: max(maximum, other.maximum),
            parts: (parts + other.parts).sorted { $0.startedAt < $1.startedAt }
        )
    }

    private var measuredSeconds: Int {
        parts.reduce(0) { $0 + $1.values.count * $1.secondsPerValue }
    }
}

/// A stretch measured without a longer gap: each value the mean of the next
/// `secondsPerValue` seconds.
nonisolated struct HeartRatePart: Codable, Hashable {
    /// To the whole second, as a backup keeps it.
    var startedAt: Date
    var secondsPerValue: Int
    var values: [Int]
}

/// Thins what the watch reads, every few seconds, as it arrives.
nonisolated struct HeartRateRecorder: Codable, Equatable {
    /// Fine enough to see every set, coarse enough for years of workouts.
    static let secondsPerValue = 10
    /// So many values missing are a wrist turned or a strap loose, and carry
    /// the last one on; more are a gap, after which a new part begins.
    private static let bridgedValues = 6

    private struct Stretch: Codable, Equatable {
        var startedAt: Date
        var means: [Double]
        var peaks: [Double]
    }

    private var stretches: [Stretch] = []
    /// How many readings the last mean is of.
    private var readingsInLast = 0

    var isEmpty: Bool { stretches.isEmpty }

    mutating func add(_ beatsPerMinute: Double, at date: Date) {
        guard beatsPerMinute > 0 else { return }
        guard var last = stretches.last else { return begin(beatsPerMinute, at: date) }
        let slot = Int((date.timeIntervalSince(last.startedAt) / Double(Self.secondsPerValue)).rounded(.down))
        let current = last.means.count - 1
        if slot <= current {
            // One that comes late counts where the measurement stands.
            last.means[current] = (last.means[current] * Double(readingsInLast) + beatsPerMinute) / Double(readingsInLast + 1)
            last.peaks[current] = max(last.peaks[current], beatsPerMinute)
            readingsInLast += 1
        } else if slot - current - 1 <= Self.bridgedValues {
            for _ in 0..<(slot - current - 1) {
                last.means.append(last.means[current])
                last.peaks.append(last.means[current])
            }
            last.means.append(beatsPerMinute)
            last.peaks.append(beatsPerMinute)
            readingsInLast = 1
        } else {
            return begin(beatsPerMinute, at: date)
        }
        stretches[stretches.count - 1] = last
    }

    private mutating func begin(_ beatsPerMinute: Double, at date: Date) {
        let second = Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
        stretches.append(Stretch(startedAt: second, means: [beatsPerMinute], peaks: [beatsPerMinute]))
        readingsInLast = 1
    }

    /// What was measured up to `end`: a workout that was forgotten ended with
    /// its last set, and the evening after it is no part of it. Nil with
    /// nothing measured until then.
    func heartRate(until end: Date? = nil) -> HeartRate? {
        var means: [Double] = []
        var peak = 0.0
        let parts = stretches.compactMap { stretch -> HeartRatePart? in
            let count = end.map { end in
                min(stretch.means.count, Int((end.timeIntervalSince(stretch.startedAt) / Double(Self.secondsPerValue)).rounded(.up)))
            } ?? stretch.means.count
            guard count > 0 else { return nil }
            means += stretch.means.prefix(count)
            peak = max(peak, stretch.peaks.prefix(count).max() ?? 0)
            return HeartRatePart(
                startedAt: stretch.startedAt,
                secondsPerValue: Self.secondsPerValue,
                values: stretch.means.prefix(count).map { Int($0.rounded()) }
            )
        }
        guard !means.isEmpty else { return nil }
        return HeartRate(
            average: Int((means.reduce(0, +) / Double(means.count)).rounded()),
            maximum: Int(peak.rounded()),
            parts: parts
        )
    }
}

/// How a workout ended, for the measurement beside it: at `endedAt`, or nil
/// for one discarded, whose measurement goes with it.
nonisolated struct WorkoutEnding: Codable, Equatable {
    let workoutID: UUID
    let endedAt: Date?
}
