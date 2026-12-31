import ActivityKit
import SwiftUI
import WidgetKit

/// An interval training as the lock screen and the Dynamic Island show it: the
/// phase running counts down, and the next ones stand below it with countdowns
/// of their own, which begin when their time comes. Nothing here waits for the
/// app: past the first change the activity is stale, and shows the second
/// phase as the one running.
struct IntervalLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IntervalActivityAttributes.self) { context in
            LockScreenIntervals(state: context.state, current: context.state.current(isStale: context.isStale))
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let current = context.state.current(isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(current?.name ?? "Done")
                            .font(.headline)
                            .foregroundStyle(current?.hue.color ?? .green)
                        if let round = current?.round {
                            Text(round)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(phase: current, pausedSeconds: context.state.pausedSeconds)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(current?.hue.color ?? .green)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Upcoming(phases: context.state.after(current), endsAt: context.state.endsAt)
                }
            } compactLeading: {
                Image(systemName: context.state.pausedSeconds == nil ? "repeat" : "pause.circle")
                    .foregroundStyle(current?.hue.color ?? .green)
            } compactTrailing: {
                Countdown(phase: current, pausedSeconds: context.state.pausedSeconds)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(current?.hue.color ?? .green)
                    .frame(maxWidth: 44)
            } minimal: {
                Countdown(phase: current, pausedSeconds: context.state.pausedSeconds, alignment: .center)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(current?.hue.color ?? .green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

private extension IntervalActivityAttributes.ContentState {
    /// Stale, the first one is over. Nil once the last one is.
    func current(isStale: Bool) -> IntervalActivityAttributes.Phase? {
        guard isStale, pausedSeconds == nil else { return phases.first }
        return phases.dropFirst().first
    }

    func after(_ current: IntervalActivityAttributes.Phase?) -> [IntervalActivityAttributes.Phase] {
        guard let current, let index = phases.firstIndex(of: current) else { return [] }
        return Array(phases[(index + 1)...].prefix(2))
    }
}

private struct LockScreenIntervals: View {
    let state: IntervalActivityAttributes.ContentState
    let current: IntervalActivityAttributes.Phase?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(current?.name ?? "Intervals Done")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(current?.hue.color ?? .green)
                    Text([state.pausedSeconds == nil ? nil : "Paused", current?.round, state.exerciseName].compactMap(\.self).joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if current != nil {
                    // A counting text takes all the room it is offered.
                    Countdown(phase: current, pausedSeconds: state.pausedSeconds)
                        .font(.system(size: 40, weight: .semibold).monospacedDigit())
                        .frame(maxWidth: 130)
                }
            }
            if state.pausedSeconds == nil, let start = current?.startsAt, let end = current?.endsAt, start < end {
                ProgressView(timerInterval: start...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(current?.hue.color)
            }
            Upcoming(phases: state.after(current), endsAt: state.endsAt)
        }
    }
}

/// What comes next, each with its own countdown, which stands at its whole
/// time until it begins, and what is left of it all.
private struct Upcoming: View {
    let phases: [IntervalActivityAttributes.Phase]
    let endsAt: Date?

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(phases.enumerated()), id: \.offset) { _, phase in
                HStack(spacing: 4) {
                    Circle().fill(phase.hue.color).frame(width: 7, height: 7)
                    Text(phase.name)
                    Countdown(phase: phase, pausedSeconds: phase.endsAt == nil ? phase.seconds : nil, alignment: .leading)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 40, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            if let endsAt {
                HStack(spacing: 4) {
                    Image(systemName: "flag.checkered")
                    Text(timerInterval: min(.now, endsAt)...endsAt, countsDown: true)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 52)
                }
                .foregroundStyle(.secondary)
            }
        }
        .font(.footnote.monospacedDigit())
        .lineLimit(1)
    }
}

/// Counts itself down; a phase without an end counts up.
private struct Countdown: View {
    let phase: IntervalActivityAttributes.Phase?
    let pausedSeconds: Int?
    var alignment: TextAlignment = .trailing

    var body: some View {
        Group {
            if let pausedSeconds {
                Text(Duration.seconds(pausedSeconds).formatted(.time(pattern: .minuteSecond)))
            } else if let phase, let end = phase.endsAt, phase.startsAt < end {
                // The system says a second more than there is until it begins.
                Text(timerInterval: min(phase.startsAt.addingTimeInterval(0.9), end)...end, countsDown: true)
            } else if let phase {
                Text(timerInterval: phase.startsAt...phase.startsAt.addingTimeInterval(24 * 3600), countsDown: false)
            } else {
                Image(systemName: "checkmark")
            }
        }
        .multilineTextAlignment(alignment)
    }
}
