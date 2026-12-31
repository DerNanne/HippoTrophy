import Foundation

/// What kind of training a workout was, as Apple Health is told: one answer
/// for the whole workout, from what its exercises are filed under.
nonisolated enum WorkoutKind: String, Codable, CaseIterable {
    case strength
    case indoorCycling
    case mixedCardio
    case flexibility

    /// An exercise as far as this goes: an `ExerciseCategory` raw value, and
    /// the catalog's name for it.
    struct Exercise {
        var category: String?
        var catalogKey: String?
    }

    static let bikeKey = "exercise-bike"
    private static let bikeKeys: Set<String> = [bikeKey, "exercise-bike-intervals"]
    /// `ExerciseCategory.cardio` and `.isometrics`, whose exercises can be
    /// timed — see `SetTiming.times`.
    static let cardioCategory = "cardio"
    static let isometricsCategory = "isometrics"

    /// One kind where every exercise is of it, and strength otherwise: a bike
    /// to warm up makes no bike ride. A treadmill is walked or run on, and an
    /// own cardio exercise can be anything, so those stay mixed cardio.
    init(of exercises: [Exercise]) {
        if exercises.isEmpty {
            self = .strength
        } else if exercises.allSatisfy({ $0.catalogKey.map(Self.bikeKeys.contains) == true }) {
            self = .indoorCycling
        } else if exercises.allSatisfy({ $0.category == Self.cardioCategory }) {
            self = .mixedCardio
        } else if exercises.allSatisfy({ $0.category == "mobility" }) {
            self = .flexibility
        } else {
            self = .strength
        }
    }
}
