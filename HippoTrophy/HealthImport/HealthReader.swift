import Foundation
import HealthKit

/// Where workouts are found: Apple Health, or what a test puts in its place.
protocol HealthReader {
    /// Asks to read, if nobody was asked yet. What the answer was, Health
    /// never says: refused, there is simply nothing to find.
    func askToRead() async
    /// Every workout there but those this app saved, heart rates aside.
    func workouts() async throws -> [HealthImportCandidate]
    /// Nil where none was recorded. Throws where that cannot be told: the
    /// iPhone was locked meanwhile, and Health with it.
    func heartRate(of id: UUID) async throws -> HeartRate?
}

/// Apple Health. Reads only.
final class AppleHealthReader: HealthReader {
    private var found: [UUID: HKWorkout] = [:]

    private static let distanceTypes = [HKQuantityType(.distanceCycling), HKQuantityType(.distanceWalkingRunning)]
    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())

    func askToRead() async {
        let types = [HKObjectType.workoutType()] + HealthAccess.measuredTypes + Self.distanceTypes as [HKObjectType]
        try? await HealthAccess.store.requestAuthorization(toShare: [], read: Set(types))
    }

    func workouts() async throws -> [HealthImportCandidate] {
        let query = HKSampleQueryDescriptor(predicates: [.workout()], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        let workouts = try await query.result(for: HealthAccess.store).filter { !Self.isOwn($0) }
        found = Dictionary(workouts.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        return workouts.map(Self.candidate)
    }

    /// The readings tied to the workout; where the app that recorded it tied
    /// none, those of the time it took. From one device, which read the most:
    /// a watch and a strap would count every beat twice.
    func heartRate(of id: UUID) async throws -> HeartRate? {
        guard let workout = found[id] else { return nil }
        let tied = try await readings(HKQuery.predicateForObjects(from: workout))
        let readings = tied.isEmpty
            ? try await readings(HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate, options: .strictStartDate))
            : tied
        guard let most = Dictionary(grouping: readings, by: \.source).values.max(by: { $0.count < $1.count }) else { return nil }
        var recorder = HeartRateRecorder()
        for reading in most.sorted(by: { $0.date < $1.date }) { recorder.add(reading.beats, at: reading.date) }
        return recorder.heartRate()
    }

    private struct Reading {
        var beats: Double
        var date: Date
        var source: String
    }

    /// One by one, though Health keeps many of them packed in a series.
    private func readings(_ predicate: NSPredicate) async throws -> [Reading] {
        let query = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: predicate),
            options: [.includeSample, .orderByQuantitySampleStartDate]
        )
        var readings: [Reading] = []
        var source = ""
        for try await result in query.results(for: HealthAccess.store) {
            // Named with the first of a series only.
            if let sample = result.sample { source = sample.sourceRevision.source.bundleIdentifier }
            readings.append(Reading(beats: result.quantity.doubleValue(for: Self.beatsPerMinute), date: result.dateInterval.start, source: source))
        }
        return readings
    }

    private static func isOwn(_ workout: HKWorkout) -> Bool {
        guard let own = Bundle.main.bundleIdentifier else { return false }
        let source = workout.sourceRevision.source.bundleIdentifier
        return source == own || source.hasPrefix("\(own).")
    }

    private static func candidate(_ workout: HKWorkout) -> HealthImportCandidate {
        func sum(_ type: HKQuantityType, _ unit: HKUnit) -> Double? {
            workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit)
        }
        let active = sum(HKQuantityType(.activeEnergyBurned), .kilocalorie())
        return HealthImportCandidate(
            id: workout.uuid,
            activityRawValue: Int(workout.workoutActivityType.rawValue),
            isIndoor: workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool,
            source: HealthSource.name(
                bundleID: workout.sourceRevision.source.bundleIdentifier,
                productType: workout.sourceRevision.productType,
                name: workout.sourceRevision.source.name
            ),
            start: workout.startDate,
            end: workout.endDate,
            trainedSeconds: Int(workout.duration.rounded()),
            kilometers: distanceTypes.compactMap { sum($0, .meterUnit(with: .kilo)) }.max(),
            energy: active.map { active in
                BurnedEnergy(active: Int(active.rounded()), resting: sum(HKQuantityType(.basalEnergyBurned), .kilocalorie()).map { Int($0.rounded()) })
            }
        )
    }
}

/// What the app calls where a workout came from. Apple's own recordings go by
/// the name of the device, which is the owner's and says who they are.
nonisolated enum HealthSource {
    static func name(bundleID: String, productType: String?, name: String) -> String {
        guard bundleID.lowercased().hasPrefix("com.apple.") else { return name }
        if bundleID == "com.apple.Health" { return "Health App" }
        if productType?.hasPrefix("Watch") == true { return "Apple Watch" }
        if productType?.hasPrefix("iPhone") == true { return "iPhone" }
        return "Apple Health"
    }
}
