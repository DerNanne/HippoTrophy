import Foundation

/// A workout found in Apple Health with all that was read of it.
nonisolated struct HealthImportFind: Hashable {
    var candidate: HealthImportCandidate
    var heartRate: HeartRate?

    /// How many of the measurements it has.
    private var content: Int {
        (heartRate == nil ? 0 : 1) + (candidate.energy == nil ? 0 : 1)
    }

    /// The fuller recording first, then the longer: what there is twice comes
    /// from the first that has it.
    static func fullestFirst(_ finds: [HealthImportFind]) -> [HealthImportFind] {
        finds.sorted { ($0.content, $0.candidate.trainedSeconds) > ($1.content, $1.candidate.trainedSeconds) }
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
    /// same time one counts, or every beat and every calorie would be there
    /// twice.
    func adding(_ finds: [HealthImportFind], creating: Bool) -> HealthImportMeasurement {
        var result = self
        let known = healthImport?.entries ?? []
        // Nil where it was measured here, which nothing is added to.
        var heartRateTimes = heartRate == nil ? [] : Self.times(of: known.filter(\.gaveHeartRate))
        var energyTimes = energy == nil ? [] : Self.times(of: known.filter(\.gaveEnergy))
        var trainedTimes: [DateInterval] = []
        var entries = known

        for find in HealthImportFind.fullestFirst(finds) {
            let time = find.candidate.interval
            var entry = find.candidate.entry()
            if let found = find.heartRate, let taken = heartRateTimes, !taken.contains(where: { Self.overlap($0, time) }) {
                result.heartRate = result.heartRate?.joined(with: found) ?? found
                heartRateTimes = taken + [time]
                entry.gaveHeartRate = true
            }
            if let found = find.candidate.energy, let taken = energyTimes, !taken.contains(where: { Self.overlap($0, time) }) {
                result.energy = result.energy?.joined(with: found) ?? found
                energyTimes = taken + [time]
                entry.gaveEnergy = true
            }
            if durationSeconds == nil, !trainedTimes.contains(where: { Self.overlap($0, time) }) {
                result.durationSeconds = (result.durationSeconds ?? 0) + find.candidate.trainedSeconds
                trainedTimes.append(time)
            }
            entries.append(entry)
        }
        entries.sort { $0.startedAt < $1.startedAt }
        if durationSeconds == nil, !finds.isEmpty { result.date = entries.first { !known.contains($0) }?.startedAt }
        result.healthImport = HealthImport(createdWorkout: healthImport?.createdWorkout ?? creating, entries: entries)
        return result
    }

    private static func times(of entries: [HealthImportEntry]) -> [DateInterval]? {
        entries.isEmpty ? nil : entries.map(\.interval)
    }

    private static func overlap(_ a: DateInterval, _ b: DateInterval) -> Bool {
        HealthImportPlan.sharedTime(of: a, and: b) != nil
    }
}
