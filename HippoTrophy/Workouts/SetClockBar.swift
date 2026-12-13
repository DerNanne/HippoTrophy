import SwiftUI

/// The clock of a set, at the bottom of the workout editor where a rest is
/// otherwise: what it counts beside what was planned, a bar that fills, and
/// pause, cancel and done. Past the plan it goes on.
struct SetClockBar: View {
    let clock: SetClock
    let onPause: () -> Void
    let onResume: () -> Void
    let onCancel: () -> Void
    let onDone: () -> Void

    private var timing: SetTiming { clock.timing }
    private var caption: String {
        [clock.exerciseName, clock.side.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 8) {
            TimelineView(.periodic(from: timing.startedAt, by: 1)) { context in
                let elapsed = Int(timing.elapsed(at: context.date))
                VStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(timing.isPaused ? "Paused" : "Training", systemImage: timing.isPaused ? "pause.circle" : "stopwatch")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.tint)
                            if !caption.isEmpty {
                                Text(caption)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(DurationFormat.text(forSeconds: elapsed))
                            .font(.title.monospacedDigit().weight(.semibold))
                            .contentTransition(.numericText())
                        if let planned = timing.plannedSeconds {
                            Text("of \(DurationFormat.text(forSeconds: planned))")
                                .font(.title3.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let planned = timing.plannedSeconds {
                        ProgressView(value: min(1, Double(elapsed) / Double(planned)))
                    }
                }
            }

            HStack(spacing: 10) {
                Button(action: timing.isPaused ? onResume : onPause) {
                    Label(timing.isPaused ? "Resume" : "Pause", systemImage: timing.isPaused ? "play.fill" : "pause.fill")
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity)
                }
                Button(action: onCancel) {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .accessibilityHint("Stops the clock and leaves the set as it was")
                Button(action: onDone) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Ticks the set off with the time on the clock")
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
        }
        .tint(.green)
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clock")
    }
}

/// The clock under the set it runs on, like the rest under the set it follows.
struct SetClockInlineBar: View {
    let timing: SetTiming

    var body: some View {
        TimelineView(.periodic(from: timing.startedAt, by: 1)) { context in
            let elapsed = Int(timing.elapsed(at: context.date))
            let fraction = timing.plannedSeconds.map { min(1, Double(elapsed) / Double($0)) } ?? 1
            Capsule()
                .fill(.green.opacity(0.25))
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.green)
                            .frame(width: proxy.size.width * fraction)
                            .animation(.linear(duration: 1), value: fraction)
                    }
                }
                .overlay {
                    Label {
                        Text(DurationFormat.text(forSeconds: elapsed) + (timing.plannedSeconds.map { " of \(DurationFormat.text(forSeconds: $0))" } ?? ""))
                    } icon: {
                        Image(systemName: timing.isPaused ? "pause.fill" : "stopwatch")
                    }
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1)
                }
                .frame(height: 26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(timing.isPaused ? "Clock, paused" : "Clock")
                .accessibilityValue(DurationFormat.text(forSeconds: elapsed))
        }
    }
}

/// What the rows need for Start, handed down by the editor: which exercises
/// can be timed, none where nothing is being trained.
struct ClockStart {
    var exerciseIDs: Set<UUID> = []
    var start: (SetEntry) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var clockStart = ClockStart()
}

/// The question whether a clock still goes on, over whatever is on screen.
struct SetClockQuestion: ViewModifier {
    private let center = SetClockCenter.shared

    func body(content: Content) -> some View {
        content
            .alert(
                "\(center.clock?.exerciseName ?? "Exercise"): Still Going?",
                isPresented: Binding(get: { center.isAsking && !center.picksTime }, set: { _ in })
            ) {
                Button("Keep Going") { center.keepGoing() }
                Button("Done Now") { center.finish() }
                Button("Set Time…") { center.picksTime = true }
            } message: {
                Text(center.question(at: .now))
            }
            .sheet(isPresented: Binding(get: { center.picksTime }, set: { center.picksTime = $0 })) {
                DurationPickerSheet(
                    title: "How Long Was It?",
                    totalSeconds: Binding(get: { center.suggestedSeconds }, set: { center.finish(after: $0) }),
                    limit: center.elapsedSeconds
                )
                .presentationDetents([.height(380)])
            }
    }
}
