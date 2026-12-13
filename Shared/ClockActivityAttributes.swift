import ActivityKit
import Foundation

/// The clock of a set of cardio on the lock screen and in the Dynamic Island,
/// shared like `RestActivityAttributes`. It counts up by itself, so it only
/// changes when the clock is paused or goes on.
nonisolated struct ClockActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var exerciseName: String
        /// Where the clock would have started had it never stood still.
        var countsFrom: Date
        /// What it stands at while it is paused; nil while it runs.
        var pausedSeconds: Int?
        /// What it counts towards; nil without a plan.
        var plannedSeconds: Int?
    }
}
