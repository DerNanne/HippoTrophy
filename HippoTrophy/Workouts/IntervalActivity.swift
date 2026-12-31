import ActivityKit
import Foundation

/// Keeps the Live Activity of an interval training: begun, brought up to date
/// at every change the app is awake for, and ended.
@MainActor
final class IntervalActivity {
    private var activity: Activity<IntervalActivityAttributes>?
    private var shown: IntervalActivityAttributes.ContentState?
    private var hasLookedForLeftovers = false

    func show(_ clock: SetClock, at now: Date) {
        guard let status = clock.intervals else { return end() }
        let state = Self.state(of: status, exerciseName: clock.exerciseName, at: now)
        guard state != shown else { return }
        // Stale from the change on: the next phase is then the one shown.
        let content = ActivityContent(state: state, staleDate: state.pausedSeconds == nil ? state.phases.first?.endsAt : nil)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            shown = state
            Task { await activity.update(content) }
            return
        }
        // Only the open app may begin one, as with `ClockActivityAttributes`.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        activity = try? Activity.request(attributes: IntervalActivityAttributes(), content: content)
        shown = activity == nil ? nil : state
    }

    func end() {
        guard activity != nil || !hasLookedForLeftovers else { return }
        hasLookedForLeftovers = true
        let ending = activity
        activity = nil
        shown = nil
        Task {
            await ending?.end(nil, dismissalPolicy: .immediate)
            // One left behind by a run of the app that did not get to end it.
            for leftover in Activity<IntervalActivityAttributes>.activities where leftover.id != activity?.id {
                await leftover.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    static func state(of status: IntervalStatus, exerciseName: String, at now: Date) -> IntervalActivityAttributes.ContentState {
        func phase(_ phase: IntervalPhase, _ start: Date, _ end: Date?) -> IntervalActivityAttributes.Phase {
            IntervalActivityAttributes.Phase(
                name: phase.name, hue: hue(of: phase), round: phase.round.map { "Round \($0) of \(status.rounds)" },
                startsAt: start, endsAt: end, seconds: phase.seconds
            )
        }
        let timeline = status.timeline(at: now)
        guard !timeline.isEmpty else {
            // Without moments, as nobody knows when it goes on.
            let still = [status.phase, status.nextPhase].compactMap(\.self).map { phase($0, .distantPast, nil) }
            return .init(exerciseName: exerciseName, phases: still, pausedSeconds: status.secondsLeft(at: now) ?? status.secondsPassed(at: now), endsAt: nil)
        }
        return .init(
            exerciseName: exerciseName,
            phases: timeline.prefix(IntervalActivityAttributes.ContentState.phaseCount).map { entry in
                // Rounded, so that asking twice says the same.
                phase(entry.phase, Date(timeIntervalSinceReferenceDate: entry.start.timeIntervalSinceReferenceDate.rounded()), entry.end)
            },
            pausedSeconds: nil,
            endsAt: timeline.last?.end
        )
    }

    private static func hue(of phase: IntervalPhase) -> IntervalActivityAttributes.Hue {
        switch phase.level {
        case .warmUp, .coolDown: .blue
        case .easy: .green
        case .medium: .yellow
        case .hard: .orange
        case .allOut: .purple
        case nil: .gray
        }
    }
}
