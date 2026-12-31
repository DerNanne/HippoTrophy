import ActivityKit
import SwiftUI

/// An interval training on the lock screen and in the Dynamic Island, shared
/// like `RestActivityAttributes`. The app may sleep through a change of phase,
/// so the next ones come along with their times, and each counts by itself.
nonisolated struct IntervalActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        var exerciseName: String
        /// The phase running and the ones after it, as many as come along.
        var phases: [Phase]
        var rounds: Int
        /// What is left of the first one while it stands still; nil while it
        /// runs.
        var pausedSeconds: Int?
        /// When all of it is over; nil while it stands still, or with a phase
        /// without an end.
        var endsAt: Date?

        /// How many the lock screen has room for, and as many again for when
        /// those are over.
        static let shownCount = 6
        static let phaseCount = 2 * shownCount

        /// What there is to read. The app may sleep through every change, and
        /// the system draws anew by itself only once, at the stale date, and
        /// not within two minutes of the last update, whatever that date says.
        /// So what the app leaves behind has to stay true for minutes: one
        /// phase large would stand at 0:00 from the next change on. All of them
        /// count side by side instead, below what is left of the whole training.
        enum Display: Equatable {
            /// One phase, large, and the ones after it: nothing will change by
            /// itself, or nothing comes after it.
            case phase(Phase, next: [Phase])
            case overview([Phase])
            case done
        }

        func display(at now: Date) -> Display {
            if pausedSeconds != nil, let still = phases.first { return .phase(still, next: Array(phases.dropFirst())) }
            let left = phases.filter { phase in phase.endsAt.map { $0 > now } ?? true }
            guard let current = left.first else { return .done }
            return left.count == 1 || current.endsAt == nil ? .phase(current, next: []) : .overview(Array(left.prefix(Self.shownCount)))
        }

        /// When to draw anew: once everything shown is over.
        var staleDate: Date? {
            pausedSeconds == nil ? phases.prefix(Self.shownCount).last { $0.endsAt != nil }?.endsAt : nil
        }

        /// `Round 2 of 6`; nil outside the rounds.
        func roundText(of phase: Phase) -> String? {
            phase.round.map { "Round \($0) of \(rounds)" }
        }
    }

    nonisolated struct Phase: Codable, Hashable {
        var name: String
        var hue: Hue
        var round: Int?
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
