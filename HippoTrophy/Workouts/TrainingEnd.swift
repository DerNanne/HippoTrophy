import Foundation
import SwiftData

/// The end of a workout outside the editor: from the watch, or by itself.
/// The editor has its own Finish, which also saves what was typed in it.
@MainActor
enum TrainingEnd {
    /// Ends a forgotten workout, by itself or as the answer to the question,
    /// with the time it took until `endedAt`. One taken up again and left
    /// alone since ends where it was taken up: its clock went on from there.
    static func finishForgotten(_ session: WorkoutSession, at endedAt: Date, automatically: Bool = true, running: RunningWorkoutCenter, in context: ModelContext) {
        guard let training = running.running, training.sessionID == session.id, let startedAt = training.startedAt else { return }
        session.clockedSets.forEach { $0.clocked.giveUp(at: .now) }
        let endedAt = max(endedAt, training.resumedAt ?? endedAt)
        session.durationSeconds = max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
        finish(session, at: endedAt, automatically: automatically, running: running, in: context)
    }

    /// When `session` ended by itself — see `WorkoutIdle.end`.
    static func end(of session: WorkoutSession, idleSince: Date) -> Date? {
        let done = session.exercises.flatMap(\.sets).filter(\.isDone)
        return WorkoutIdle.end(lastDoneAt: done.compactMap(\.doneAt).max(), anyDone: !done.isEmpty, idleSince: idleSince)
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
