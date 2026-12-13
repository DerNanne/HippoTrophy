import Foundation
import HealthKit

/// What Apple Health says a workout was, as far as the import goes: the kinds
/// it can bring in, and the rest, which is only shown.
nonisolated enum HealthActivity: Hashable {
    case cycling
    case walking
    case running
    case yoga
    case strength
    /// An `HKWorkoutActivityType` raw value there is no exercise for yet.
    case other(Int)

    init(_ rawValue: Int) {
        self = switch UInt(exactly: rawValue).flatMap(HKWorkoutActivityType.init) {
        case .cycling: .cycling
        case .walking: .walking
        case .running: .running
        case .yoga: .yoga
        case .traditionalStrengthTraining, .functionalStrengthTraining: .strength
        default: .other(rawValue)
        }
    }

    var isSupported: Bool {
        if case .other = self { false } else { true }
    }

    /// What a workout brought in is called, and the filter.
    var title: String {
        switch self {
        case .cycling: "Cycling"
        case .walking: "Walking"
        case .running: "Running"
        case .yoga: "Yoga"
        case .strength: "Strength Training"
        case .other(let rawValue): Self.otherTitle(rawValue)
        }
    }

    var symbolName: String {
        switch self {
        case .cycling: "figure.outdoor.cycle"
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .yoga: "figure.yoga"
        case .strength: "figure.strengthtraining.traditional"
        case .other: "figure.mixed.cardio"
        }
    }

    /// The catalog exercise a workout of this kind is brought in with. Strength
    /// has none: Apple knows neither exercises nor sets, and nothing is made
    /// up. Indoors only where somebody said so.
    func catalogKey(isIndoor: Bool?) -> String? {
        switch self {
        case .cycling: isIndoor == true ? WorkoutKind.bikeKey : "cycling"
        case .walking: isIndoor == true ? "treadmill" : "walking"
        case .running: isIndoor == true ? "treadmill" : "running"
        case .yoga: "yoga"
        case .strength, .other: nil
        }
    }

    /// Whether a workout logged here can be this training, going by what it
    /// was. Asked where the times alone do not say it.
    func fits(_ kind: WorkoutKind) -> Bool {
        switch self {
        case .cycling: kind == .indoorCycling || kind == .mixedCardio
        case .walking, .running: kind == .mixedCardio
        case .yoga: kind == .flexibility
        case .strength: kind == .strength
        case .other: false
        }
    }

    private static func otherTitle(_ rawValue: Int) -> String {
        switch UInt(exactly: rawValue).flatMap(HKWorkoutActivityType.init) {
        case .hiking: "Hiking"
        case .swimming: "Swimming"
        case .rowing: "Rowing"
        case .elliptical: "Elliptical"
        case .stairClimbing, .stairs: "Stairs"
        case .coreTraining: "Core Training"
        case .pilates: "Pilates"
        case .flexibility: "Flexibility"
        case .mindAndBody: "Mind and Body"
        case .highIntensityIntervalTraining: "High Intensity Intervals"
        case .mixedCardio: "Mixed Cardio"
        case .crossTraining: "Cross Training"
        case .jumpRope: "Jump Rope"
        case .cooldown: "Cooldown"
        case .climbing: "Climbing"
        case .boxing, .kickboxing: "Boxing"
        case .martialArts: "Martial Arts"
        case .cardioDance, .socialDance, .barre: "Dance"
        case .soccer: "Soccer"
        case .basketball: "Basketball"
        case .volleyball: "Volleyball"
        case .tennis: "Tennis"
        case .tableTennis: "Table Tennis"
        case .badminton: "Badminton"
        case .golf: "Golf"
        case .downhillSkiing, .crossCountrySkiing: "Skiing"
        case .snowboarding: "Snowboarding"
        case .skatingSports: "Skating"
        case .paddleSports: "Paddling"
        case .surfingSports: "Surfing"
        default: "Other Workout"
        }
    }
}
