import ActivityKit
import SwiftUI
import WidgetKit

/// An interval training as the lock screen and the Dynamic Island show it: the
/// phases side by side, each with a countdown and a bar of its own that begin
/// when its time comes, and what is left of it all. Nothing here waits for the
/// app; see `ContentState.Display`.
struct IntervalLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IntervalActivityAttributes.self) { context in
            LockScreenIntervals(state: context.state, display: context.state.display(at: .now))
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let display = context.state.display(at: .now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(display.title)
                            .font(.headline)
                            .foregroundStyle(display.color)
                        if case .phase(let phase, _) = display, let round = context.state.roundText(of: phase) {
                            Text(round)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Clear of the island's round corners, here and below.
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    MainCount(state: context.state, display: display)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(display.color)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    switch display {
                    case .phase(_, let next): if !next.isEmpty { Upcoming(phases: next, endsAt: context.state.endsAt) }
                    // Two rows are what fits.
                    case .overview(let phases):
                        PhaseGrid(phases: Array(phases.prefix(4)))
                            .padding(.horizontal, 6)
                            .padding(.bottom, 6)
                    case .done: EmptyView()
                    }
                }
            } compactLeading: {
                Image(systemName: display.symbol(isPaused: context.state.pausedSeconds != nil))
                    .foregroundStyle(display.color)
            } compactTrailing: {
                MainCount(state: context.state, display: display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(display.color)
                    .frame(maxWidth: 44)
            } minimal: {
                MainCount(state: context.state, display: display, alignment: .center)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(display.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

private extension IntervalActivityAttributes.ContentState.Display {
    var title: String {
        switch self {
        case .phase(let phase, _): phase.name
        case .overview: "Intervals"
        case .done: "Intervals Done"
        }
    }

    var color: Color {
        switch self {
        case .phase(let phase, _): phase.hue.color
        // No phase's color: it is about all of them.
        case .overview: .white
        case .done: .green
        }
    }

    /// The flag stands for the end of it all, which is what counts down then.
    func symbol(isPaused: Bool) -> String {
        if isPaused { return "pause.circle" }
        if case .overview = self { return "flag.checkered" }
        return "repeat"
    }
}

/// The one large number: what is left of the phase, or of the whole training.
private struct MainCount: View {
    let state: IntervalActivityAttributes.ContentState
    let display: IntervalActivityAttributes.ContentState.Display
    var alignment: TextAlignment = .trailing

    var body: some View {
        switch display {
        case .phase(let phase, _): Countdown(phase: phase, pausedSeconds: state.pausedSeconds, alignment: alignment)
        case .overview:
            if let endsAt = state.endsAt {
                Text(timerInterval: min(.now, endsAt)...endsAt, countsDown: true)
                    .multilineTextAlignment(alignment)
            }
        case .done: Countdown(phase: nil, pausedSeconds: nil, alignment: alignment)
        }
    }
}

private struct LockScreenIntervals: View {
    let state: IntervalActivityAttributes.ContentState
    let display: IntervalActivityAttributes.ContentState.Display

    var body: some View {
        switch display {
        case .phase(let phase, let next):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    title([state.pausedSeconds == nil ? nil : "Paused", state.roundText(of: phase), state.exerciseName].compactMap(\.self).joined(separator: " · "))
                    Spacer(minLength: 8)
                    // A counting text takes all the room it is offered.
                    MainCount(state: state, display: display)
                        .font(.system(size: 40, weight: .semibold).monospacedDigit())
                        .frame(maxWidth: 130, alignment: .trailing)
                }
                if state.pausedSeconds == nil { PhaseBar(phase: phase) }
                // With nothing to come, what is left is the number above.
                if !next.isEmpty { Upcoming(phases: next, endsAt: state.endsAt) }
            }
        case .overview(let phases):
            // The lock screen gives an activity 160 points, and cuts off the
            // rest.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(state.exerciseName)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if state.endsAt != nil {
                        Image(systemName: "flag.checkered")
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Left of the whole training")
                        MainCount(state: state, display: display)
                            .monospacedDigit()
                            .frame(maxWidth: 72)
                    }
                }
                .font(.headline)
                PhaseGrid(phases: phases)
            }
        case .done: title(state.exerciseName)
        }
    }

    private func title(_ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(display.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(display.color)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// How far a phase is, by the system's clock: empty until it begins, full once
/// it is over.
private struct PhaseBar: View {
    let phase: IntervalActivityAttributes.Phase

    var body: some View {
        if let end = phase.endsAt, phase.startsAt < end {
            ProgressView(timerInterval: phase.startsAt...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(phase.hue.color)
        }
    }
}

/// The phase running and the ones to come, two to a line, so that a round of two
/// is a line. The one whose bar moves is the one running.
private struct PhaseGrid: View {
    let phases: [IntervalActivityAttributes.Phase]

    var body: some View {
        Grid(horizontalSpacing: 18, verticalSpacing: 7) {
            ForEach(Array(stride(from: 0, to: phases.count, by: 2)), id: \.self) { row in
                GridRow {
                    cell(phases[row])
                    if row + 1 < phases.count { cell(phases[row + 1]) } else { Color.clear.frame(height: 1) }
                }
            }
        }
    }

    private func cell(_ phase: IntervalActivityAttributes.Phase) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                if let round = phase.round {
                    Text("\(round)").foregroundStyle(.secondary)
                }
                Text(phase.name)
                Spacer(minLength: 2)
                // Without an end it has not begun yet, and says nothing so far.
                if phase.endsAt != nil {
                    Countdown(phase: phase, pausedSeconds: nil)
                        .fontWeight(.semibold)
                        .frame(maxWidth: 52)
                }
            }
            .font(.subheadline.monospacedDigit())
            .lineLimit(1)
            PhaseBar(phase: phase)
        }
        .accessibilityElement(children: .combine)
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
