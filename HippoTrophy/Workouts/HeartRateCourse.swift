import Foundation

/// Where the points of a heart-rate curve go: minutes trained from left to
/// right, one line for each stretch measured.
nonisolated enum HeartRateCourse {
    struct Point: Equatable, Identifiable {
        /// Minutes since the measurement began, long breaks left out.
        let minute: Double
        let beatsPerMinute: Int
        /// Which line it belongs to; between two lines nothing was measured.
        let line: Int

        var id: Double { minute }
    }

    /// A gap longer than this was no part of the training — the workout was
    /// taken up again later — and is drawn as `break`: at its true length it
    /// would leave the curve a sliver on either side.
    private static let longestGap: TimeInterval = 10 * 60
    private static let shownBreak: TimeInterval = 60

    static func points(of heartRate: HeartRate) -> [Point] {
        var points: [Point] = []
        var elapsed: TimeInterval = 0
        var lastEnd: Date?
        for (line, part) in heartRate.parts.enumerated() {
            if let lastEnd {
                let gap = max(0, part.startedAt.timeIntervalSince(lastEnd))
                elapsed += gap > longestGap ? shownBreak : gap
            }
            for (index, value) in part.values.enumerated() {
                let seconds = elapsed + TimeInterval(index * part.secondsPerValue)
                points.append(Point(minute: seconds / 60, beatsPerMinute: value, line: line))
            }
            let length = TimeInterval(part.values.count * part.secondsPerValue)
            elapsed += length
            lastEnd = part.startedAt.addingTimeInterval(length)
        }
        return points
    }

    /// The range the curve is drawn in: around what was measured, in tens. A
    /// heart rate from zero up would be a flat line near the top.
    static func range(of heartRate: HeartRate) -> ClosedRange<Int> {
        let values = heartRate.parts.flatMap(\.values)
        let low = (values.min() ?? 60) / 10 * 10
        let high = (max(values.max() ?? 100, heartRate.maximum) + 9) / 10 * 10
        return max(0, low - 10)...max(high, low + 20)
    }

    /// The minutes named below the curve: whole ones, five at most, so that
    /// none stands there twice.
    static func marks(upTo minutes: Double) -> [Int] {
        let last = Int(minutes)
        let step = [1, 2, 5, 10, 15, 20, 30, 60].first { last / $0 < 5 } ?? (last / 4 + 1)
        return Array(stride(from: 0, through: last, by: step))
    }
}
