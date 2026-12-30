import SwiftUI

/// An interval training at the bottom of the workout editor, where the clock
/// of a set is otherwise: what to do now and for how long, large enough to
/// read from the saddle, what comes next, and pause, skip and stop. It goes
/// from phase to phase by itself.
struct IntervalBar: View {
    let status: IntervalStatus
    let exerciseName: String
    let onPause: () -> Void
    let onResume: () -> Void
    let onSkip: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.periodic(from: status.countsFrom(at: .now), by: 1)) { context in
                // Past the change, before the store has caught up with it, the
                // next phase shows already.
                countdown(status.at(context.date) ?? status, at: context.date)
            }
            HStack(spacing: 10) {
                Button(action: status.isPaused ? onResume : onPause) {
                    Label(status.isPaused ? "Resume" : "Pause", systemImage: status.isPaused ? "play.fill" : "pause.fill")
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity)
                }
                Button(action: onStop) {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .accessibilityHint("Ends the intervals and keeps what was trained")
                Button(action: onSkip) {
                    Text("Skip").frame(maxWidth: .infinity)
                }
                .accessibilityHint("Goes on to the next interval")
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
        }
        .tint(status.phase.color)
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Intervals")
        .keepsScreenOn(while: !status.isPaused)
    }

    private func countdown(_ status: IntervalStatus, at now: Date) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.phase.name)
                        .font(.title.weight(.bold))
                        .foregroundStyle(status.phase.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text([status.isPaused ? "Paused" : nil, status.roundText, status.phase.settingText, status.roundText == nil ? exerciseName : nil].compactMap(\.self).joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let target = status.phase.target {
                        TargetHeartRateLabel(target: target)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                Spacer(minLength: 8)
                Text(DurationFormat.text(forSeconds: status.secondsLeft(at: now) ?? status.secondsPassed(at: now)))
                    .font(.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
            ProgressView(value: status.fraction(at: now))
                .tint(status.phase.color)
            HStack {
                Text(status.nextPhase.map { "Next: \([$0.text, $0.settingText].compactMap(\.self).joined(separator: " · "))" } ?? "Last one")
                Spacer(minLength: 8)
                Text("\(DurationFormat.text(forSeconds: status.totalSecondsLeft(at: now))) left")
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

/// The heart rate to train at, and beside it the one there is, as long as the
/// watch sends it: `142 of 150 bpm`.
private struct TargetHeartRateLabel: View {
    let target: Int
    private let live = LiveHeartRateCenter.shared

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: live.beatsPerMinute == nil ? "heart" : "heart.fill")
                .imageScale(.small)
                .foregroundStyle(.red)
            Text(live.beatsPerMinute.map { "\($0) of \(target) bpm" } ?? "Target \(target) bpm")
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live.beatsPerMinute.map { "Heart rate \($0), target \(target)" } ?? "Target heart rate \(target)")
    }
}

/// Keeps the screen from going dark while something on it is to be read from
/// a distance and nobody touches it.
private struct KeepsScreenOn: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isOn, initial: true) { _, isOn in UIApplication.shared.isIdleTimerDisabled = isOn }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    func keepsScreenOn(while isOn: Bool) -> some View {
        modifier(KeepsScreenOn(isOn: isOn))
    }
}
