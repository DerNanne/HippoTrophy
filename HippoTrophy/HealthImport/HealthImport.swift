import Foundation

/// What a workout has from Apple Health. Copied once, never kept in step: this
/// says where it came from, and that it was brought in already.
nonisolated struct HealthImport: Codable, Hashable {
    /// Whether the workout is here because of it, rather than only its heart
    /// rate and calories.
    var createdWorkout: Bool
    /// The entries it was copied from. More than one where a workout was
    /// recorded in parts, or by two apps at once.
    var entries: [HealthImportEntry]

    /// `Imported from Apple Health · Ride Log`, for the workout's page.
    var text: String {
        var sources: [String] = []
        for entry in entries where !sources.contains(entry.source) { sources.append(entry.source) }
        let origin = createdWorkout ? "Imported from Apple Health" : "Includes data from Apple Health"
        return ([origin] + sources).joined(separator: " · ")
    }
}

nonisolated struct HealthImportEntry: Codable, Hashable {
    /// The entry's own id in Apple Health.
    var id: UUID
    /// What Apple calls it, an `HKWorkoutActivityType` raw value.
    var activity: Int
    /// Nil where nobody said.
    var isIndoor: Bool?
    /// The app that recorded it, or Apple Watch.
    var source: String
    /// To the whole second, as a backup keeps it.
    var startedAt: Date
    /// From its start to its end, pauses and all.
    var seconds: Int
    /// Whether the workout's heart rate and calories are from this one, or in
    /// part. Neither where they were measured here, or by another app at the
    /// same time.
    var gaveHeartRate: Bool
    var gaveEnergy: Bool

    var interval: DateInterval { DateInterval(start: startedAt, duration: TimeInterval(max(0, seconds))) }
}
