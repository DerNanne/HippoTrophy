import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

@MainActor
struct WorkoutIdleTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let hour: TimeInterval = 3600

    @Test func itAsksAfterAnHourAndEndsAfterTwo() {
        #expect(WorkoutIdle.verdict(idleSince: start, at: start + hour - 1) == .active)
        #expect(WorkoutIdle.verdict(idleSince: start, at: start + hour) == .ask)
        #expect(WorkoutIdle.verdict(idleSince: start, at: start + 2 * hour) == .end)
    }

    @Test func theNextLookIsWhenTheVerdictChanges() {
        #expect(WorkoutIdle.nextChange(idleSince: start, after: start + 10) == start + hour)
        #expect(WorkoutIdle.nextChange(idleSince: start, after: start + hour) == start + 2 * hour)
        #expect(WorkoutIdle.nextChange(idleSince: start, after: start + 2 * hour) == nil)
    }

    @Test func itEndsWithTheLastSetAndNotAtAllWithNothingDone() {
        #expect(WorkoutIdle.end(lastDoneAt: start, anyDone: true, idleSince: start + 5) == start)
        #expect(WorkoutIdle.end(lastDoneAt: nil, anyDone: true, idleSince: start + 5) == start + 5)
        #expect(WorkoutIdle.end(lastDoneAt: nil, anyDone: false, idleSince: start + 5) == nil)
    }

    // MARK: - Carried out

    private func training(doneAt: Date?) throws -> (context: ModelContext, center: RunningWorkoutCenter, session: WorkoutSession) {
        let context = ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let session = WorkoutSession(name: "Push", date: start)
        context.insert(session)
        let entry = ExerciseEntry(name: "Bench", orderIndex: 0, definitionID: UUID(), effortScale: .levels, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        for (number, done) in [(1, doneAt), (2, nil)] {
            let set = SetEntry(setNumber: number, sideRawValue: SetSide.both.rawValue, isDone: done != nil, doneAt: done, exercise: entry)
            context.insert(set)
            entry.sets.append(set)
        }
        let center = RunningWorkoutCenter(defaults: try #require(UserDefaults(suiteName: "WorkoutIdleTests-\(UUID())")))
        center.start(session.id, at: start, usesUpID: nil, initialSnapshot: nil)
        return (context, center, session)
    }

    @Test func theDurationIsUntilTheLastSet() throws {
        let (context, center, session) = try training(doneAt: start + 1500)
        let end = try #require(TrainingEnd.end(of: session, idleSince: start + 1600))
        TrainingEnd.finishForgotten(session, at: end, running: center, in: context)
        #expect(session.durationSeconds == 1500)
        #expect(session.plannedSets.count == 1)
        #expect(center.lastFinished?.endedAt == start + 1500)
        #expect(center.lastFinished?.automatically == true)
    }

    /// Nothing was done since Resume, so it took as long as it had taken.
    @Test func resumedAndLeftAloneItKeepsItsDuration() throws {
        let (context, center, session) = try training(doneAt: start + 1500)
        session.durationSeconds = 1800
        center.finish(at: start + 1800)
        center.resume(session.id, after: 1800, at: start + 9000)
        let end = try #require(TrainingEnd.end(of: session, idleSince: start + 9000))
        TrainingEnd.finishForgotten(session, at: end, running: center, in: context)
        #expect(session.durationSeconds == 1800)
        #expect(center.lastFinished?.endedAt == start + 9000)
    }
}
