import SwiftUI
import WatchKit

/// The set the clock runs on: the time, what was planned and the heart rate,
/// large enough for a glance from a treadmill, and the ways to stop it.
struct ClockPage: View {
    let set: WatchSet
    let timing: SetTiming
    private let store = WatchStore.shared

    private var exercise: WatchExercise? { store.log.workout?.exercise(of: set) }

    private var doneTitle: String {
        SetTick(isDone: set.isDone, oneSideDone: store.log.oneSideDone.contains(set.id), mode: exercise?.mode ?? .bilateral)
            .title(side: set.side, mode: exercise?.mode ?? .bilateral)
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(exercise?.name ?? "")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 8)
                .padding(.trailing, 50)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            TimelineView(.periodic(from: timing.startedAt, by: 1)) { context in
                let elapsed = Int(timing.elapsed(at: context.date))
                VStack(spacing: 2) {
                    Text(DurationFormat.text(forSeconds: elapsed))
                        .font(.system(size: 46, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(timing.isPaused ? Color.secondary : .green)
                    if let planned = timing.plannedSeconds {
                        ProgressView(value: min(1, Double(elapsed) / Double(planned)))
                            .tint(.green)
                            .padding(.horizontal, 12)
                    }
                    HStack(spacing: 8) {
                        if timing.isPaused {
                            Text("Paused")
                        } else if let planned = timing.plannedSeconds {
                            Text("of \(DurationFormat.text(forSeconds: planned))")
                        }
                        HeartRateLine(isLarge: true)
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Button {
                    store.update { timing.isPaused ? $0.resumeClock(at: .now) : $0.pauseClock(at: .now) }
                } label: {
                    Image(systemName: timing.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity, minHeight: 26)
                }
                .accessibilityLabel(timing.isPaused ? "Resume" : "Pause")
                Button {
                    store.update { $0.cancelClock() }
                } label: {
                    Text("Cancel")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 26)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .buttonBorderShape(.roundedRectangle(radius: 10))
            Button {
                store.update { $0.finishClock(at: .now) }
                WKInterfaceDevice.current().play(.success)
            } label: {
                Label(doneTitle, systemImage: "checkmark")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .tint(.green)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
        }
    }
}

/// Set Time…, the answer to the question whether the clock still goes on: the
/// planned time to begin with, turned by the crown, and never more than the
/// clock has counted.
struct ClockTimePage: View {
    let timing: SetTiming
    let onDone: (Int) -> Void

    @State private var notches: Double
    @FocusState private var crownIsHere: Bool
    private let start: Int

    init(timing: SetTiming, onDone: @escaping (Int) -> Void) {
        self.timing = timing
        self.onDone = onDone
        let elapsed = Int(timing.elapsed(at: .now))
        start = min(timing.plannedSeconds ?? elapsed, elapsed)
        _notches = State(initialValue: 0)
    }

    /// Quarters of a minute from where it began.
    private var seconds: Int {
        min(Int(timing.elapsed(at: .now)), max(0, start + Int(notches) * 15))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text("How long was it?")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(DurationFormat.text(forSeconds: seconds))
                .font(.system(size: 42, weight: .semibold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundStyle(.green)
            HStack(spacing: 4) {
                Button { move(by: -1) } label: { Image(systemName: "minus").frame(maxWidth: .infinity) }
                    .accessibilityLabel("15 seconds less")
                Button { move(by: 1) } label: { Image(systemName: "plus").frame(maxWidth: .infinity) }
                    .accessibilityLabel("15 seconds more")
            }
            .controlSize(.small)
            Button("Done") { onDone(seconds) }
                .tint(.green)
                .buttonStyle(.borderedProminent)
        }
        .focusable()
        .focused($crownIsHere)
        .digitalCrownRotation(detent: $notches, from: lowest, through: highest, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onAppear { crownIsHere = true }
    }

    private var lowest: Double { -Double(start / 15 + 1) }
    private var highest: Double { Double((Int(timing.elapsed(at: .now)) - start) / 15 + 1) }

    private func move(by steps: Double) {
        notches = min(highest, max(lowest, notches + steps))
    }
}
