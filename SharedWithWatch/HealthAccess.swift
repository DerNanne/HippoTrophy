import Foundation
import HealthKit

/// What HippoTrophy asks of Apple Health, the same on both devices, since an
/// answer given on one counts on the other: to save workouts, and to read
/// what the watch measures in them.
@MainActor
enum HealthAccess {
    static let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Whether a workout may be kept, without which the watch does not
    /// measure. Whether reading is allowed, Health never says: then there are
    /// simply no values.
    static var status: HKAuthorizationStatus {
        store.authorizationStatus(for: .workoutType())
    }

    /// Asks, if nobody was asked yet. True where a workout may be kept.
    static func request() async -> Bool {
        guard isAvailable else { return false }
        try? await store.requestAuthorization(
            toShare: [.workoutType()],
            read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        )
        return status == .sharingAuthorized
    }

    /// What Health is told a workout was.
    static func configuration(isCardio: Bool) -> HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = isCardio ? .mixedCardio : .traditionalStrengthTraining
        configuration.locationType = .indoor
        return configuration
    }
}
