import Foundation

/// A workout found in Apple Health with all that was read of it.
nonisolated struct HealthImportFind: Hashable {
    var candidate: HealthImportCandidate
    var heartRate: HeartRate?

    /// How many of the measurements it has.
    private var content: Int {
        (heartRate == nil ? 0 : 1) + (candidate.energy == nil ? 0 : 1)
    }

    /// The order they count in: the fuller one first, then the longer. One
    /// that has only a part of what another has comes last, however full it
    /// is: ten minutes are not the ride.
    static func inOrder(_ finds: [HealthImportFind]) -> [HealthImportFind] {
        func rank(_ find: HealthImportFind) -> (Int, Int, Int) {
            let isPart = finds.contains { other in
                HealthImportPlan.sharedTime(of: other.candidate.interval, and: find.candidate.interval) != nil
                    && Double(find.candidate.trainedSeconds) < 0.8 * Double(other.candidate.trainedSeconds)
            }
            return (isPart ? 0 : 1, find.content, find.candidate.trainedSeconds)
        }
        return finds.map { (find: $0, rank: rank($0)) }.sorted { $0.rank > $1.rank }.map(\.find)
    }

    /// The ones with something to give that count: of two at the same time
    /// the first, or every beat and every calorie would be there twice. None
    /// at a time already taken, and none at all where `taken` is nil.
    static func counting(
        _ ordered: [HealthImportFind], besides taken: [DateInterval]? = [], where has: (HealthImportFind) -> Bool
    ) -> [HealthImportFind] {
        guard var taken else { return [] }
        return ordered.filter { find in
            let time = find.candidate.interval
            guard has(find), !taken.contains(where: { HealthImportPlan.sharedTime(of: $0, and: time) != nil }) else { return false }
            taken.append(time)
            return true
        }
    }

    /// How far it went: stretches one after the other add up.
    static func kilometers(of finds: [HealthImportFind]) -> Double? {
        let stretches = counting(inOrder(finds)) { $0.candidate.kilometers != nil }.compactMap(\.candidate.kilometers)
        return stretches.isEmpty ? nil : (stretches.reduce(0, +) * 100).rounded() / 100
    }
}

/// What a workout says about itself beside its exercises: the part the import
/// may fill in.
nonisolated struct HealthImportMeasurement: Equatable {
    /// Nil for a workout not here yet.
    var date: Date?
    var durationSeconds: Int?
    var heartRate: HeartRate?
    var energy: BurnedEnergy?
    var healthImport: HealthImport?

    /// This workout with what was found for it. Whatever was measured here
    /// stays as it is. Recordings one after the other add up; of two at the
    /// same time one counts.
    func adding(_ finds: [HealthImportFind], creating: Bool) -> HealthImportMeasurement {
        var result = self
        let known = healthImport?.entries ?? []
        let ordered = HealthImportFind.inOrder(finds)

        // Nil where it was measured here, which nothing is added to.
        let beating = HealthImportFind.counting(
            ordered, besides: heartRate == nil ? [] : Self.times(of: known.filter(\.gaveHeartRate))
        ) { $0.heartRate != nil }
        for found in beating.compactMap(\.heartRate) { result.heartRate = result.heartRate?.joined(with: found) ?? found }

        let burning = HealthImportFind.counting(
            ordered, besides: energy == nil ? [] : Self.times(of: known.filter(\.gaveEnergy))
        ) { $0.candidate.energy != nil }
        for found in burning.compactMap(\.candidate.energy) { result.energy = result.energy?.joined(with: found) ?? found }

        let entries = (known + finds.map { find in
            find.candidate.entry(
                gaveHeartRate: beating.contains { $0.candidate.id == find.candidate.id },
                gaveEnergy: burning.contains { $0.candidate.id == find.candidate.id }
            )
        }).sorted { $0.startedAt < $1.startedAt }
        if durationSeconds == nil, !finds.isEmpty {
            result.durationSeconds = HealthImportFind.counting(ordered) { _ in true }.reduce(0) { $0 + $1.candidate.trainedSeconds }
            result.date = entries.first { !known.contains($0) }?.startedAt
        }
        result.healthImport = HealthImport(createdWorkout: healthImport?.createdWorkout ?? creating, entries: entries)
        return result
    }

    private static func times(of entries: [HealthImportEntry]) -> [DateInterval]? {
        entries.isEmpty ? nil : entries.map(\.interval)
    }
}
