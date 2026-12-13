import Foundation

/// The calories of a workout, as Apple estimates them: what the training took,
/// and what the body would have used at rest in that time. Kept apart, because
/// a sum cannot be taken apart again. In whole kilocalories, the same shape in
/// the store, in a backup and on the way from the watch.
nonisolated struct BurnedEnergy: Codable, Hashable {
    var active: Int
    /// Nil where only the active part is known: reading the other was not
    /// allowed, or the app that recorded it never said.
    var resting: Int?

    var total: Int? { resting.map { active + $0 } }

    /// Of two stretches of one workout. A resting part known for one alone is
    /// none for the whole.
    func joined(with other: BurnedEnergy) -> BurnedEnergy {
        BurnedEnergy(active: active + other.active, resting: resting.flatMap { mine in other.resting.map { mine + $0 } })
    }

    /// `320 kcal active · 410 total`
    var text: String {
        let active = "\(self.active.formatted()) kcal active"
        return total.map { "\(active) · \($0.formatted()) total" } ?? active
    }
}

/// What the watch has counted over a workout, minute by minute, as it arrives.
nonisolated struct EnergyRecorder: Codable, Equatable {
    private struct Mark: Codable, Equatable {
        var at: Date
        var active: Double
        var resting: Double?
    }

    /// Close enough to say what it was when a forgotten workout ended.
    private static let secondsPerMark: TimeInterval = 60

    private var marks: [Mark] = []
    /// What was counted before the measurement began anew, from nothing.
    private var carried = Mark(at: .distantPast, active: 0)
    private var lastCount = 0.0

    /// The sums as the measurement has them so far.
    mutating func count(active: Double, resting: Double?, at date: Date) {
        if active < lastCount, let last = marks.last { carried = last }
        lastCount = active
        let mark = Mark(
            at: max(date, marks.last?.at ?? date),
            active: carried.active + active,
            resting: resting.map { (carried.resting ?? 0) + $0 } ?? carried.resting
        )
        // The last one moves along until it is a minute from the one before.
        if marks.count > 1, marks[marks.count - 1].at.timeIntervalSince(marks[marks.count - 2].at) < Self.secondsPerMark {
            marks[marks.count - 1] = mark
        } else {
            marks.append(mark)
        }
    }

    /// What had been burned by `end`. Nil with nothing counted until then.
    func energy(until end: Date? = nil) -> BurnedEnergy? {
        guard let last = marks.last else { return nil }
        var then = last
        if let end, end < last.at {
            guard let next = marks.firstIndex(where: { $0.at > end }), next > 0 else { return nil }
            let (before, after) = (marks[next - 1], marks[next])
            let share = end.timeIntervalSince(before.at) / after.at.timeIntervalSince(before.at)
            then.active = before.active + (after.active - before.active) * share
            then.resting = after.resting.map { (before.resting ?? 0) + ($0 - (before.resting ?? 0)) * share }
        }
        let energy = BurnedEnergy(active: Int(then.active.rounded()), resting: then.resting.map { Int($0.rounded()) })
        return energy.active > 0 || (energy.resting ?? 0) > 0 ? energy : nil
    }
}
