import SwiftUI
import SwiftData

/// The banner while a workout is being trained, nothing otherwise. Every tab
/// shows the same one, so a workout left behind is never out of sight.
struct RunningWorkoutSlot: View {
    @Environment(\.modelContext) private var modelContext
    private let runningWorkout = RunningWorkoutCenter.shared
    let open: () -> Void

    var body: some View {
        if let running = runningWorkout.running, let session = workout(withID: running.sessionID) {
            RunningWorkoutBanner(name: session.name, startedAt: running.startedAt, rest: RestTimerCenter.shared.timer, clock: SetClockCenter.shared.clock, open: open)
        } else if let ended = runningWorkout.lastFinished, ended.automatically, !ended.noticeClosed, let session = workout(withID: ended.sessionID) {
            EndedWorkoutNotice(session: session, endedAt: ended.endedAt, canResume: runningWorkout.canResume(session.id))
        }
    }

    /// Looked up in the store rather than in a query, which has not always
    /// caught up with a workout just started.
    private func workout(withID id: UUID) -> WorkoutSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}

/// The workout being trained, at the top of a tab while it is left: its name,
/// its clock and the rest or the cardio running in it. A tap goes back in.
struct RunningWorkoutBanner: View {
    let name: String
    let startedAt: Date?
    let rest: RestTimer?
    let clock: SetClock?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.green, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(name.isEmpty ? "Workout" : name)
                        .font(.headline)
                        .lineLimit(1)
                    restLine
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let startedAt {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(startedAt, style: .timer)
                            .font(.title3.monospacedDigit().weight(.semibold))
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Workout time")
                        LiveHeartRateLabel()
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    // In large type the name gives way, not the numbers.
                    .layoutPriority(1)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .accessibilityHint("Goes back to the workout")
        .followsHeartRate()
    }

    private func countdown(_ intervals: IntervalStatus) -> Text {
        let start = intervals.countsFrom(at: .now)
        guard let end = clock?.timing.plannedEnd, start < end else { return Text(start, style: .timer) }
        return Text(timerInterval: start...end, countsDown: true)
    }

    /// The rest counts here as it does in the editor's bar, on the
    /// system's clock.
    @ViewBuilder private var restLine: some View {
        if let clock, let intervals = clock.intervals {
            if intervals.isPaused {
                Text("\(intervals.phase.name) paused · \(DurationFormat.text(forSeconds: intervals.secondsLeft(at: .now) ?? 0))")
            } else {
                Text("\(intervals.phase.name) · \(countdown(intervals))")
                    .monospacedDigit()
            }
        } else if let clock {
            if clock.timing.isPaused {
                Text("\(clock.exerciseName) paused · \(DurationFormat.text(forSeconds: Int(clock.timing.elapsed(at: .now))))")
            } else {
                Text("\(clock.exerciseName) · \(Text(clock.timing.countsFrom(at: .now), style: .timer))")
                    .monospacedDigit()
            }
        } else if let rest {
            if let paused = rest.pausedRemaining {
                Text("Rest paused · \(DurationFormat.text(forSeconds: Int(paused.rounded(.up))))")
            } else if rest.countsUp {
                Text("\(rest.kind.title) · \(Text(rest.startedAt, style: .timer))")
                    .monospacedDigit()
            } else {
                let start = rest.startedAt
                Text("Rest · \(Text(timerInterval: start...max(rest.endsAt, start.addingTimeInterval(1)), countsDown: true))")
                    .monospacedDigit()
            }
        } else {
            Text("In progress")
        }
    }
}

/// Says that a forgotten workout was finished, where its banner was, until it
/// is closed, taken up again or another one starts.
struct EndedWorkoutNotice: View {
    let session: WorkoutSession
    let endedAt: Date
    let canResume: Bool
    @Environment(\.resumeWorkout) private var resumeWorkout

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(session.name.isEmpty ? "Workout" : session.name) Finished")
                    .font(.headline)
                    .lineLimit(1)
                Text("Nothing changed for two hours, so it ended with your last set at \(endedAt.formatted(date: .omitted, time: .shortened)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if canResume {
                Button("Resume") { resumeWorkout(session) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
            }
            Button {
                RunningWorkoutCenter.shared.closeEndedNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }
}
