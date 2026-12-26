import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

@MainActor
struct TickOffTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test(arguments: [
        (TickOff.automatic, true, true, true), (.automatic, true, false, true),
        (.automatic, false, true, true), (.automatic, false, false, false),
        (.always, false, false, true), (.always, true, true, true),
        (.never, true, true, false), (.never, false, false, false),
    ])
    func whichWorkoutsHaveTicks(tickOff: TickOff, isPlanned: Bool, usesRestTimer: Bool, ticks: Bool) {
        #expect(tickOff.ticksSets(isPlanned: isPlanned, usesRestTimer: usesRestTimer) == ticks)
    }

    @Test func withoutTicksNothingRestsAndNothingGuides() {
        let settings = EditorSettings(
            collapseOtherExercises: false, showLastPerformance: true, showExerciseTexts: true, startWithOneSet: false,
            guideThroughWorkout: true, usesRestTimer: true, tickOff: .never, timesSets: true,
            defaultRestSeconds: 120, betweenSidesRestSeconds: 30, effortScale: .levels, sideLayout: .tabs
        )
        #expect(settings.inEffect(ticksSets: true) == settings)
        let without = settings.inEffect(ticksSets: false)
        #expect(without.restAfterSet(exercise: 90) == nil)
        #expect(!without.guideThroughWorkout)
        #expect(without.timesSets)
    }

    // MARK: - The workout being trained

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "TickOffTests-\(UUID())"))
    }

    @Test func settingsHoldUntilTheWorkoutChangesThem() throws {
        let defaults = try defaults()
        var running = RunningWorkout(sessionID: UUID(), startedAt: start, usesUpID: nil, startedEmpty: true)
        #expect(running.ticksSets(defaults: defaults))
        defaults.set(false, forKey: SettingsKey.usesRestTimer)
        #expect(!running.ticksSets(defaults: defaults))
        #expect(running.countsEnteredSets(defaults: defaults))
        running.editorOverrides = EditorSettingsOverrides(tickOff: .always)
        #expect(running.ticksSets(defaults: defaults))
        #expect(!running.countsEnteredSets(defaults: defaults))
    }

    /// One carried over from a build that did not keep how it began.
    @Test func withoutKnowingItCountsAsPlanned() throws {
        let defaults = try defaults()
        defaults.set(false, forKey: SettingsKey.usesRestTimer)
        var running = RunningWorkout(sessionID: UUID(), startedAt: start, usesUpID: nil)
        #expect(running.ticksSets(defaults: defaults))
        running.editorOverrides = EditorSettingsOverrides(tickOff: .never)
        #expect(!running.ticksSets(defaults: defaults))
        #expect(!running.countsEnteredSets(defaults: defaults))
    }

    @Test func takenUpAgainItStillBeganEmpty() throws {
        let center = RunningWorkoutCenter(defaults: try defaults())
        let id = UUID()
        center.start(id, at: start, usesUpID: nil, startedEmpty: true, initialSnapshot: nil)
        center.finish(at: start + 60)
        center.resume(id, after: 60, at: start + 120)
        #expect(center.running?.startedEmpty == true)
    }

    // MARK: - Ending

    /// Two sets, the first with a value, neither ticked.
    private func training(startedEmpty: Bool) throws -> (context: ModelContext, center: RunningWorkoutCenter, session: WorkoutSession, defaults: UserDefaults) {
        let context = ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let session = WorkoutSession(name: "Push", date: start)
        context.insert(session)
        let entry = ExerciseEntry(name: "Bench", orderIndex: 0, definitionID: UUID(), effortScale: .levels, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        for (number, reps) in [(1, 8.0), (2, nil)] {
            let set = SetEntry(setNumber: number, sideRawValue: SetSide.both.rawValue, isDone: false, exercise: entry)
            context.insert(set)
            entry.sets.append(set)
            let value = FieldValue(fieldKey: "reps", label: "Reps", typeRawValue: FieldType.reps.rawValue, orderIndex: 0, numberValue: reps, set: set)
            context.insert(value)
            set.values.append(value)
        }
        let defaults = try defaults()
        defaults.set(TickOff.never.rawValue, forKey: SettingsKey.tickOff)
        let center = RunningWorkoutCenter(defaults: defaults)
        center.start(session.id, at: start, usesUpID: nil, startedEmpty: startedEmpty, initialSnapshot: nil)
        return (context, center, session, defaults)
    }

    @Test func aSetWithAValueCountsAndAnEmptyOneGoes() throws {
        let (context, _, session, _) = try training(startedEmpty: true)
        TrainingEnd.settleWithoutTicks(session, in: context)
        #expect(session.plannedSets.isEmpty)
        #expect(session.setCount == 1)
        #expect(session.exercises.first?.sets.count == 1)
    }

    /// A set of the partner stays when the empty one beside it goes.
    @Test func inASupersetOnlyTheEmptySetGoes() throws {
        let (context, _, session, _) = try training(startedEmpty: true)
        let supersetID = UUID()
        let partner = ExerciseEntry(name: "Row", orderIndex: 1, definitionID: UUID(), effortScale: .levels, session: session)
        context.insert(partner)
        session.exercises.append(partner)
        session.exercises.forEach { $0.supersetID = supersetID }
        for number in 1...2 {
            let set = SetEntry(setNumber: number, sideRawValue: SetSide.both.rawValue, isDone: false, exercise: partner)
            context.insert(set)
            partner.sets.append(set)
            let value = FieldValue(fieldKey: "reps", label: "Reps", typeRawValue: FieldType.reps.rawValue, orderIndex: 0, numberValue: 10, set: set)
            context.insert(value)
            set.values.append(value)
        }
        try #require(SupersetPair(session.exercises)).interleaveExisting()
        TrainingEnd.settleWithoutTicks(session, in: context)
        #expect(partner.sets.count == 2)
        #expect(session.setCount == 3)
    }

    @Test func forgottenItCountsWhatWasEntered() throws {
        let (context, center, session, defaults) = try training(startedEmpty: true)
        let counts = try #require(center.running).countsEnteredSets(defaults: defaults)
        let end = try #require(TrainingEnd.end(of: session, idleSince: start + 900, countsEntered: counts))
        #expect(end == start + 900)
        TrainingEnd.finishForgotten(session, at: end, running: center, defaults: defaults, in: context)
        #expect(session.setCount == 1)
        #expect(session.durationSeconds == 900)
    }

    /// The values may all be the plan's: nobody said it was trained.
    @Test func aForgottenPlanStaysOpenUntilSomeoneSaysFinish() throws {
        let (context, center, session, defaults) = try training(startedEmpty: false)
        let counts = try #require(center.running).countsEnteredSets(defaults: defaults)
        #expect(TrainingEnd.end(of: session, idleSince: start + 900, countsEntered: counts) == nil)
        TrainingEnd.finishForgotten(session, at: start + 900, automatically: false, running: center, defaults: defaults, in: context)
        #expect(session.setCount == 1)
    }

    // MARK: - The watch

    @Test func theWatchSeesWhatWasEnteredAsDone() throws {
        let (context, center, _, defaults) = try training(startedEmpty: true)
        let made = try WatchContextBuilder(context: context, defaults: defaults).make(running: center.running, watchWorkoutID: nil, applied: [:])
        #expect(made.running?.sets.map(\.isDone) == [true, false])
    }

    @Test func theWatchStillHasAPlanToGoThrough() throws {
        let (context, center, _, defaults) = try training(startedEmpty: false)
        let made = try WatchContextBuilder(context: context, defaults: defaults).make(running: center.running, watchWorkoutID: nil, applied: [:])
        #expect(made.running?.sets.map(\.isDone) == [false, false])
    }
}
