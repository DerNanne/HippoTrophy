import Foundation

/// What this app measured in a workout and the web app at most shows, but
/// never sends back: the time each set was done, how it was timed, the heart rate,
/// the calories, and what came from Apple Health. The sync format leaves it
/// out on purpose — nobody edits a measurement — but a workout changed in the
/// web app is written anew, and what was measured must not go with the old
/// one.
///
/// Kept beside the workout as it was when this was read, so a changed one can
/// be laid against it.
struct WorkoutMeasurements: Equatable {
    private let workout: SyncWorkout
    /// The time of each set, entry by entry, as `workout` has them.
    private let doneAt: [[Date?]]
    /// How each set was timed, likewise.
    private let timings: [[TimingRecord?]]
    private let heartRate: HeartRate?
    private let energy: BurnedEnergy?
    private let healthImport: HealthImport?

    init(_ record: WorkoutRecord) {
        workout = SyncWorkout(record)
        doneAt = record.exercises.map { $0.sets.map(\.doneAt) }
        timings = record.exercises.map { $0.sets.map(\.timing) }
        heartRate = record.heartRate
        energy = record.energy
        healthImport = record.healthImport
    }

    /// `changed` with what was measured put back: each set that is still done
    /// gets the time of the set it was. A duration corrected in the web app
    /// takes its heart rate along, as it does here.
    func restored(to changed: WorkoutRecord) -> WorkoutRecord {
        var result = changed
        result.heartRate = heartRate
        result.energy = energy
        result.healthImport = healthImport
        for (index, source) in Self.entries(of: workout.exercises, in: changed.exercises.map(SyncEntry.init)) {
            for side in SetSide.allCases.map(\.rawValue) {
                let old = workout.exercises[source].sets.indices.filter { workout.exercises[source].sets[$0].side == side }
                let new = result.exercises[index].sets.indices.filter { result.exercises[index].sets[$0].side == side }
                let pairs = Self.pairs(
                    old: old.map { workout.exercises[source].sets[$0] },
                    new: new.map { SyncSet(changed.exercises[index].sets[$0]) }
                )
                for pair in pairs where result.exercises[index].sets[new[pair.new]].done {
                    var set = result.exercises[index].sets[new[pair.new]]
                    set.doneAt = doneAt[source][old[pair.old]]
                    set.timing = timings[source][old[pair.old]]
                    if set.timing != nil { set.clocked.measure(heartRate) }
                    result.exercises[index].sets[new[pair.new]] = set
                }
            }
        }
        return result
    }

    /// Which entry each one was: the same exercise, or else — renamed or
    /// merged into another meanwhile — the one in its place.
    private static func entries(of old: [SyncEntry], in new: [SyncEntry]) -> [(index: Int, source: Int)] {
        var free = Set(old.indices)
        var sources: [Int: Int] = [:]
        for (index, entry) in new.enumerated() {
            let identity = entry.record.identity
            if let source = old.indices.first(where: { free.contains($0) && old[$0].record.identity == identity }) {
                sources[index] = source
                free.remove(source)
            }
        }
        for index in new.indices where sources[index] == nil && free.contains(index) {
            sources[index] = index
            free.remove(index)
        }
        return sources.sorted { $0.key < $1.key }.map { (index: $0.key, source: $0.value) }
    }

    /// Which set each one was: those unchanged hold their place — the first
    /// of several alike, so a copy added behind them is the new one — and
    /// between them a changed one is the next that changed.
    private static func pairs(old: [SyncSet], new: [SyncSet]) -> [(old: Int, new: Int)] {
        // How many sets stay unchanged from `o` and `n` on, at best.
        var alike = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for o in old.indices.reversed() {
            for n in new.indices.reversed() {
                alike[o][n] = old[o] == new[n] ? alike[o + 1][n + 1] + 1 : max(alike[o + 1][n], alike[o][n + 1])
            }
        }
        var pairs: [(old: Int, new: Int)] = []
        var (o, n) = (0, 0)
        while o < old.count, n < new.count {
            if old[o] == new[n] || alike[o + 1][n + 1] == alike[o][n] {
                pairs.append((o, n))
                o += 1
                n += 1
            } else if alike[o + 1][n] == alike[o][n] {
                o += 1
            } else {
                n += 1
            }
        }
        return pairs
    }
}
