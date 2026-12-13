import Foundation

/// What deleting workouts takes with it, said the same way wherever a workout
/// goes: swiped away in the list, or discarded while it is being trained.
nonisolated enum WorkoutDeletion {
    /// "3 logged sets are deleted with it. This cannot be undone."
    /// `inHealth` counts those in Apple Health too. Deleting asks about them,
    /// with a button for each answer; discarding takes the entry along and
    /// says so, with `takesHealthAlong`.
    static func message(setCount: Int, workoutCount: Int = 1, inHealth: Int = 0, takesHealthAlong: Bool = false) -> String {
        let owner = workoutCount == 1 ? "it" : "them"
        let logged = switch setCount {
        case 0: "Nothing was logged in \(owner)."
        case 1: "1 logged set is deleted with \(owner)."
        default: "\(setCount) logged sets are deleted with \(owner)."
        }
        let health = switch inHealth {
        case 0: ""
        case _ where takesHealthAlong: " Its entry in Apple Health goes too."
        case workoutCount: workoutCount == 1 ? " It is also in Apple Health." : " They are also in Apple Health."
        case 1: " 1 of them is also in Apple Health."
        default: " \(inHealth) of them are also in Apple Health."
        }
        return "\(logged) This cannot be undone.\(health)"
    }
}
