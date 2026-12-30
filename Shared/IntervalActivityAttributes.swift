import ActivityKit
import SwiftUI

/// An interval training on the lock screen and in the Dynamic Island, shared
/// like `RestActivityAttributes`. The app may sleep through a change of phase,
/// so the next ones come along with their times, and each counts by itself.
nonisolated struct IntervalActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var exerciseName: String
        /// The phase running and the ones after it, as many as are shown.
        var phases: [Phase]
        /// What is left of the first one while it stands still; nil while it
        /// runs.
        var pausedSeconds: Int?
        /// When all of it is over; nil while it stands still, or with a phase
        /// without an end.
        var endsAt: Date?

        /// How many come along: this one and two to look forward to, and one
        /// more for when the first is over.
        static let phaseCount = 4
    }

    nonisolated struct Phase: Codable, Hashable {
        var name: String
        var hue: Hue
        /// `Round 2 of 6`.
        var round: String?
        var startsAt: Date
        /// Nil for a phase that goes on until it is skipped.
        var endsAt: Date?
        var seconds: Int?
    }

    /// The colors of the intensities, as `IntervalPhase.color` has them.
    nonisolated enum Hue: String, Codable, Hashable {
        case blue, green, yellow, orange, purple, gray

        var color: Color {
            switch self {
            case .blue: .blue
            case .green: .green
            case .yellow: .yellow
            case .orange: .orange
            case .purple: .purple
            case .gray: .gray
            }
        }
    }
}
