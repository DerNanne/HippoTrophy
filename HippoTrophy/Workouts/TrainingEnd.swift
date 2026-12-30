import Foundation
import SwiftData

/// The end of a workout outside the editor: from the watch, or by itself.
/// The editor has its own Finish, which also saves what was typed in it.
@MainActor
enum TrainingEnd {
    /// Ends a forgotten workout, by itself or as the answer to the question,
    /// with the time it took until `endedAt`. One taken up again and left
    /// alone since ends where it was taken up: its clock went on from there.
    static func finishForgotten(_ session: WorkoutSession, at endedAt: Date, automatically: Bool = true, running: RunningWorkoutCenter, defaults: UserDefaults = .standard, in context: ModelContext) {
        guard let training = running.running, training.sessionID == session.id, let startedAt = training.startedAt else { return }
        session.clockedSets.forEach { $0.clocked.giveUp(at: .now) }
        // Ended by itself, a plan's values say nothing of what was trained.
        if automatically ? training.countsEnteredSets(defaults: defaults) : !training.ticksSets(defaults: defaults) {
            settleWithoutTicks(session, in: context)
        }
        let endedAt = max(endedAt, training.resumedAt ?? endedAt)
        session.durationSeconds = max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
        finish(session, at: endedAt, automatically: automatically, running: running, in: context)
    }

    /// When `session` ended by itself — see `WorkoutIdle.end`.
    /// `countsEntered` is `RunningWorkout.countsEnteredSets`.
    static func end(of session: WorkoutSession, idleSince: Date, countsEntered: Bool = false) -> Date? {
        let done = session.exercises.flatMap(\.sets).filter { $0.isDone || countsEntered && $0.hasValues && $0.exercise?.trainsIntervals != true }
        return WorkoutIdle.end(lastDoneAt: done.compactMap(\.doneAt).max(), anyDone: !done.isEmpty, idleSince: idleSince)
    }

    /// What becomes of the open sets of a workout without ticks: one with a
    /// value in it was done, an empty one goes. An exercise logged once per
    /// workout keeps its only row, which can not be added again.
    static func settleWithoutTicks(_ session: WorkoutSession, in context: ModelContext) {
        let definitions = (try? context.fetch(FetchDescriptor<ExerciseDefinition>())) ?? []
        for set in session.plannedSets {
            guard let entry = set.exercise else { continue }
            // Broken off, the rest of the intervals was not done, tick or not.
            if entry.trainsIntervals, entry.intervalRun.wasStarted { continue }
            if set.hasValues || !entry.tracksSets(among: definitions) {
                // No time: it was done at some point, not now.
                set.setDone(true, at: nil)
            } else {
                delete(set, from: entry, of: session, in: context)
            }
        }
    }

    /// Takes a set out, and closes the gap in its superset or its side.
    static func delete(_ set: SetEntry, from entry: ExerciseEntry, of session: WorkoutSession, in context: ModelContext) {
        let pair = entry.supersetID.flatMap { id in
            SupersetPair(session.exercises.filter { $0.supersetID == id })
        }
        if let pair {
            pair.deleteSet(set, in: context)
        } else {
            entry.deleteSet(set, in: context)
        }
    }

    /// Ends the training of `session` if it is the one running, and uses up
    /// the planned workout it was started from. Not saved: the caller saves. One
    /// trained besides it just keeps what it was given.
    static func finish(_ session: WorkoutSession, at endedAt: Date, automatically: Bool = false, running: RunningWorkoutCenter, in context: ModelContext) {
        guard running.isRunning(session.id) else { return }
        if let usesUpID = running.running?.usesUpID {
            let usesUp = try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == usesUpID })).first
            if let usesUp { TemplateShelf.remove(usesUp, in: context) }
        }
        stopTimers()
        let pauses = running.running?.pauses ?? []
        running.finish(at: endedAt, automatically: automatically)
        HealthKeeper.shared.finished(session, at: endedAt, pauses: pauses)
    }

    static func stopTimers() {
        RestTimerCenter.shared.stop()
        OneSideTicks.shared.removeAll()
    }
}
