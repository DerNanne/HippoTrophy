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

    /// One kind where every exercise is of it, and strength otherwise: a bike
    /// to warm up makes no bike ride. A treadmill is walked or run on, and an
    /// own cardio exercise can be anything, so those stay mixed cardio.
    init(of exercises: [Exercise]) {
        if exercises.isEmpty {
            self = .strength
        } else if exercises.allSatisfy({ $0.catalogKey == Self.bikeKey }) {
            self = .indoorCycling
        } else if exercises.allSatisfy({ $0.category == "cardio" }) {
            self = .mixedCardio
        } else if exercises.allSatisfy({ $0.category == "mobility" }) {
            self = .flexibility
        } else {
            self = .strength
        }
    }
}
