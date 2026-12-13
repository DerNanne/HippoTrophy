import Foundation
import HealthKit

/// What HippoTrophy asks of Apple Health, the same on both devices, since an
/// answer given on one counts on the other: to save workouts, and, where the
/// watch measures, to read what it measured and to tie it to them.
@MainActor
enum HealthAccess {
    static let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// What the watch measures in a workout.
    static let measuredTypes = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.basalEnergyBurned)]

    /// Whether a workout may be kept, without which the watch does not
    /// measure. Whether reading is allowed, Health never says: then there are
    /// simply no values.
    static var status: HKAuthorizationStatus {
        store.authorizationStatus(for: .workoutType())
    }

    /// Asks, if nobody was asked yet. True where a workout may be kept.
    /// Someone who does not measure is asked for workouts alone. The right to
    /// write what is measured is for a workout saved anew after a change:
    /// without it, its heart rate and calories could not come along.
    static func request(measuring: Bool) async -> Bool {
        guard isAvailable else { return false }
        let measured = measuring ? measuredTypes : []
        try? await store.requestAuthorization(
            toShare: Set([HKObjectType.workoutType()] + measured as [HKSampleType]),
            read: Set(measured)
        )
        return status == .sharingAuthorized
    }

    #if os(iOS)
    /// Asks again where an update measures more than was asked for, for
    /// someone who measures already. Nothing happens where all is answered.
    static func requestWhatIsNew() async {
        guard isAvailable, status == .sharingAuthorized else { return }
        let shared = Set([HKObjectType.workoutType()] + measuredTypes as [HKSampleType])
        guard (try? await store.statusForAuthorizationRequest(toShare: shared, read: Set(measuredTypes))) == .shouldRequest else { return }
        _ = await request(measuring: true)
    }
    #endif

    /// What Health is told a workout was.
    static func configuration(for kind: WorkoutKind) -> HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = kind.activityType
        configuration.locationType = .indoor
        return configuration
    }

    /// Says whose entry it is. Of two with one identifier Health keeps the
    /// one with the higher version, whichever device wrote it.
    static func metadata(of workoutID: UUID, version: Int) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: workoutID.uuidString, HKMetadataKeySyncVersion: version]
    }
}

nonisolated extension WorkoutKind {
    var activityType: HKWorkoutActivityType {
        switch self {
        case .strength: .traditionalStrengthTraining
        case .indoorCycling: .cycling
        case .mixedCardio: .mixedCardio
        case .flexibility: .flexibility
        }
    }

    init?(_ activityType: HKWorkoutActivityType) {
        guard let kind = Self.allCases.first(where: { $0.activityType == activityType }) else { return nil }
        self = kind
    }
}
