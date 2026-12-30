import SwiftUI
import WatchKit

/// An interval training on the wrist: what to do now, counting down large
/// enough for a glance from the saddle, and what comes next. It goes from
/// phase to phase by itself, with a tap at each change.
struct IntervalPage: View {
    let status: IntervalStatus
    private let store = WatchStore.shared

    /// The smallest watch has no room for the line about what comes next.
    private static let isSmall = WKInterfaceDevice.current().screenBounds.height < 200

    var body: some View {
        VStack(spacing: 2) {
            TimelineView(.periodic(from: status.countsFrom(at: .now), by: 1)) { context in
                countdown(status.at(context.date) ?? status, at: context.date)
            }
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                button(status.isPaused ? "play.fill" : "pause.fill", status.isPaused ? "Resume" : "Pause") {
                    status.isPaused ? $0.resumeClock(at: .now) : $0.pauseClock(at: .now)
                }
                button("stop.fill", "Stop") { $0.stopIntervals(at: .now) }
                button("forward.end.fill", "Skip") { $0.skipInterval(at: .now) }
            }
        }
    }

    private func countdown(_ status: IntervalStatus, at now: Date) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(status.phase.name)
                    .font(.headline)
                    .foregroundStyle(status.phase.color)
                    .layoutPriority(1)
                if let setting = status.phase.settingText {
                    Text(setting)
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 50)
            }
            .padding(.leading, 8)
            HStack(spacing: 4) {
                Text(status.isPaused ? "Paused" : status.roundText ?? "")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                HeartRateLine(isLarge: true, target: status.phase.target)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 8)
            Text(DurationFormat.text(forSeconds: status.secondsLeft(at: now) ?? status.secondsPassed(at: now)))
                .font(.system(size: Self.isSmall ? 52 : 64, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
                .minimumScaleFactor(0.5)
                .foregroundStyle(status.isPaused ? Color.secondary : status.phase.color)
                .padding(.vertical, -6)
                .layoutPriority(1)
            ProgressView(value: status.fraction(at: now))
                .tint(status.phase.color)
                .padding(.horizontal, 8)
            if !Self.isSmall {
                HStack {
                    Text(status.nextPhase.map { "Next: \($0.text)" } ?? "Last one")
                    Spacer(minLength: 4)
                    Text(DurationFormat.text(forSeconds: status.totalSecondsLeft(at: now)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .padding(.top, 4)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func button(_ symbol: String, _ title: String, _ change: @escaping (inout WatchLog) -> Void) -> some View {
        Button {
            store.update(change)
            WKInterfaceDevice.current().play(.click)
        } label: {
            Image(systemName: symbol)
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .accessibilityLabel(title)
    }
}

/// Before an interval training: what is planned, and Start. The plan is made on
/// the iPhone; a single phase can be changed from the list.
struct IntervalStartPage: View {
    let set: WatchSet
    private let store = WatchStore.shared

    private var phases: [IntervalPhase] {
        store.log.workout?.sets(of: set.exerciseID).compactMap { $0.intervalPhase?.planned(by: $0.timing) } ?? []
    }

    var body: some View {
        let plan = IntervalPlan(phases)
        let sets = store.log.workout?.sets(of: set.exerciseID) ?? []
        VStack(alignment: .leading, spacing: 4) {
            Text(store.log.workout?.exercise(of: set)?.name ?? "")
                .font(.footnote.weight(.semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .padding(.trailing, 50)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let plan {
                        HStack(alignment: .firstTextBaseline) {
                            Text(CountFormat.text(plan.rounds, "Round", "Rounds"))
                                .font(.headline)
                            Spacer(minLength: 2)
                            Text(DurationFormat.text(forSeconds: plan.totalSeconds))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("\(DurationFormat.text(forSeconds: plan.totalSeconds)) in all")
                        }
                        ForEach(Array(plan.block.enumerated()), id: \.offset) { _, step in
                            HStack(spacing: 5) {
                                Circle().fill(IntervalPhase.color(of: step.intensity)).frame(width: 7, height: 7)
                                Text(step.intensity)
                                Spacer(minLength: 2)
                                if let target = step.target {
                                    Text("\(Image(systemName: "heart")) \(target)")
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Target heart rate \(target)")
                                }
                                Text(DurationFormat.text(forSeconds: step.seconds)).monospacedDigit()
                            }
                            .font(.footnote)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                store.askForNotifications()
                store.update { $0.startClock(on: set.id, at: .now) }
                WKInterfaceDevice.current().play(.start)
            } label: {
                Label(sets.contains(where: \.isDone) ? "Go On" : "Start", systemImage: "play.fill")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .tint(.green)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
        }
        .padding(.horizontal, 4)
    }
}
