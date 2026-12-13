import ActivityKit
import SwiftUI
import WidgetKit

/// The clock of a set of cardio as the lock screen and the Dynamic Island show
/// it: counting up beside what was planned, and on past it until Done.
struct ClockLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClockActivityAttributes.self) { context in
            LockScreenClock(state: context.state)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.title, systemImage: context.state.symbolName)
                        .font(.headline)
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountUp(state: context.state)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.exerciseName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        TowardsPlan(state: context.state)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.symbolName)
                    .foregroundStyle(.green)
            } compactTrailing: {
                CountUp(state: context.state)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.green)
                    .frame(maxWidth: 52)
            } minimal: {
                CountUp(state: context.state, alignment: .center)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

private extension ClockActivityAttributes.ContentState {
    var title: String { pausedSeconds == nil ? "Training" : "Paused" }
    var symbolName: String { pausedSeconds == nil ? "stopwatch" : "pause.circle" }
}

private struct LockScreenClock: View {
    let state: ClockActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(state.title, systemImage: state.symbolName)
                        .font(.headline)
                    Text(state.exerciseName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    CountUp(state: state)
                        .font(.system(size: 40, weight: .semibold).monospacedDigit())
                    if let planned = state.plannedSeconds {
                        Text("of \(Duration.seconds(planned).formatted(.time(pattern: planned < 3600 ? .minuteSecond : .hourMinuteSecond)))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            TowardsPlan(state: state)
        }
    }
}

private struct CountUp: View {
    let state: ClockActivityAttributes.ContentState
    var alignment: TextAlignment = .trailing

    var body: some View {
        if let paused = state.pausedSeconds {
            Text(Duration.seconds(paused).formatted(.time(pattern: paused < 3600 ? .minuteSecond : .hourMinuteSecond)))
                .multilineTextAlignment(alignment)
        } else {
            // A day is longer than any clock here runs before it gives up.
            Text(timerInterval: state.countsFrom...state.countsFrom.addingTimeInterval(24 * 3600), countsDown: false)
                .multilineTextAlignment(alignment)
        }
    }
}

/// How far it is to the planned time, full from then on. Nothing without one.
private struct TowardsPlan: View {
    let state: ClockActivityAttributes.ContentState

    var body: some View {
        if let planned = state.plannedSeconds {
            Group {
                if let paused = state.pausedSeconds {
                    ProgressView(value: min(1, Double(paused) / Double(max(1, planned))))
                } else {
                    ProgressView(timerInterval: state.countsFrom...state.countsFrom.addingTimeInterval(Double(max(1, planned))), countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                }
            }
            .tint(.green)
        }
    }
}
