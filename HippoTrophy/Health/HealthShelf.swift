import Foundation
import HealthKit

/// Where entries are kept: Apple Health, or what a test puts in its place.
protocol HealthShelf {
    /// Whether entries may be looked up and saved.
    var isOpen: Bool { get }
    /// The entries of these workouts. Throws where nobody may look right now:
    /// the iPhone is locked.
    func entries(of ids: Set<UUID>) async throws -> [StoredHealthEntry]
    func save(_ entry: HealthEntry, of id: UUID, version: Int, isMeasured: Bool) async throws
    func remove(_ ids: Set<UUID>) async throws
    /// Calls back whenever workouts in Health changed, by the watch's entry
    /// arriving for one.
    func watch(_ changed: @escaping () -> Void)
}

/// Apple Health. An app sees and deletes what it saved itself without being
/// allowed to read anything, and what the watch app saved counts as its own.
final class AppleHealthShelf: HealthShelf {
    private var observer: HKObserverQuery?

    var isOpen: Bool { HealthAccess.isAvailable && HealthAccess.status == .sharingAuthorized }

    func entries(of ids: Set<UUID>) async throws -> [StoredHealthEntry] {
        try await workouts(of: ids).compactMap { workout in
            guard let id = Self.workoutID(of: workout), let version = workout.metadata?[HKMetadataKeySyncVersion] as? Int else { return nil }
            return StoredHealthEntry(
                workoutID: id,
                entry: HealthEntry(
                    kind: WorkoutKind(workout.workoutActivityType) ?? .strength,
                    start: workout.startDate, end: workout.endDate, pauses: Self.pauses(of: workout)
                ),
                version: version,
                isMeasured: Self.isFromWatch(workout) || workout.statistics(for: HKQuantityType(.heartRate)) != nil
            )
        }
    }

    /// Replaces the entry before it, which Health does by the version. What
    /// the watch measured is tied to the new one, as far as it may be.
    func save(_ entry: HealthEntry, of id: UUID, version: Int, isMeasured: Bool) async throws {
        let builder = HKWorkoutBuilder(healthStore: HealthAccess.store, configuration: HealthAccess.configuration(for: entry.kind), device: nil)
        do {
            try await builder.beginCollection(at: entry.start)
            try await builder.addMetadata(HealthAccess.metadata(of: id, version: version))
            let events = entry.pauses.flatMap { pause in
                [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil),
                 HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil)]
            }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }
            if isMeasured {
                for samples in await measured(in: entry) where !samples.isEmpty {
                    // Not allowed or refused: the entry is right without too.
                    try? await builder.addSamples(samples)
                }
            }
            try await builder.endCollection(at: entry.end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    func remove(_ ids: Set<UUID>) async throws {
        let found = try await workouts(of: ids)
        guard !found.isEmpty else { return }
        try await HealthAccess.store.delete(found)
    }

    func watch(_ changed: @escaping () -> Void) {
        guard observer == nil, isOpen else { return }
        let query = HKObserverQuery(sampleType: .workoutType(), predicate: nil) { _, completed, error in
            completed()
            guard error == nil else { return }
            Task { @MainActor in changed() }
        }
        observer = query
        HealthAccess.store.execute(query)
    }

    private func workouts(of ids: Set<UUID>) async throws -> [HKWorkout] {
        guard !ids.isEmpty else { return [] }
        // By the key alone: a list of every workout deleted at once would
        // make a predicate as long.
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier))],
            sortDescriptors: []
        )
        return try await query.result(for: HealthAccess.store).filter { workout in
            Self.workoutID(of: workout).map(ids.contains) ?? false
        }
    }

    /// The watch's own readings during the training, one list for each type.
    /// From one watch only: an iPhone counts calories besides.
    private func measured(in entry: HealthEntry) async -> [[HKSample]] {
        var lists: [[HKSample]] = []
        for type in HealthAccess.measuredTypes where HealthAccess.store.authorizationStatus(for: type) == .sharingAuthorized {
            var list: [HKSample] = []
            for stretch in entry.stretches {
                let query = HKSampleQueryDescriptor(
                    predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForSamples(
                        withStart: stretch.start, end: stretch.end, options: [.strictStartDate, .strictEndDate]
                    ))],
                    sortDescriptors: [SortDescriptor(\.startDate)]
                )
                list += (try? await query.result(for: HealthAccess.store)) ?? []
            }
            let fromWatch = list.filter(Self.isFromWatch)
            let source = fromWatch.first?.sourceRevision.source
            lists.append(fromWatch.filter { $0.sourceRevision.source == source })
        }
        return lists
    }

    private static func isFromWatch(_ sample: HKSample) -> Bool {
        sample.sourceRevision.productType?.hasPrefix("Watch") ?? false
    }

    private static func workoutID(of workout: HKWorkout) -> UUID? {
        (workout.metadata?[HKMetadataKeySyncIdentifier] as? String).flatMap(UUID.init(uuidString:))
    }

    private static func pauses(of workout: HKWorkout) -> [DateInterval] {
        var pauses: [DateInterval] = []
        var since: Date?
        for event in workout.workoutEvents ?? [] {
            switch event.type {
            case .pause:
                since = since ?? event.dateInterval.start
            case .resume:
                if let start = since, event.dateInterval.start > start {
                    pauses.append(DateInterval(start: start, end: event.dateInterval.start))
                }
                since = nil
            default:
                break
            }
        }
        return pauses
    }
}
