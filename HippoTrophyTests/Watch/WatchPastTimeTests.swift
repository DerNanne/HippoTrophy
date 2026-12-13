import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The last times of an exercise as the watch shows them: which ones go over,
/// and how a set is written out.
@MainActor
struct WatchPastTimeTests {
    private typealias Field = (type: FieldType, label: String, number: Double?)

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    @discardableResult
    private func addSet(_ fields: [Field], number: Int = 1, side: SetSide = .both, isDone: Bool = true, effort: Double? = nil, to entry: ExerciseEntry, in context: ModelContext) -> SetEntry {
        let set = SetEntry(setNumber: number, sideRawValue: side.rawValue, isDone: isDone, exercise: entry)
        set.effortValue = effort
        context.insert(set)
        entry.sets.append(set)
        for (index, field) in fields.enumerated() {
            let value = FieldValue(fieldKey: "f\(index)", label: field.label, typeRawValue: field.type.rawValue, orderIndex: index, numberValue: field.number, set: set)
            context.insert(value)
            set.values.append(value)
        }
        return set
    }

    private func lift(_ weight: Double?, _ reps: Double?) -> [Field] {
        [(.weight, "Weight", weight), (.reps, "Reps", reps)]
    }

    private func addEntry(_ name: String, to session: WorkoutSession, in context: ModelContext, scale: EffortScale = .levels) -> ExerciseEntry {
        let entry = ExerciseEntry(name: name, orderIndex: 0, definitionID: UUID(), effortScale: scale, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        return entry
    }

    private func workout(daysAgo: Double, in context: ModelContext) -> WorkoutSession {
        let session = WorkoutSession(name: "Earlier", date: .now.addingTimeInterval(-daysAgo * 86_400))
        context.insert(session)
        return session
    }

    /// The exercise in a template, so that the watch knows it.
    private func plan(_ name: String, in context: ModelContext) -> ExerciseEntry {
        let template = WorkoutSession(name: "Push")
        template.isTemplate = true
        context.insert(template)
        let entry = addEntry(name, to: template, in: context)
        addSet(lift(nil, nil), isDone: false, to: entry, in: context)
        return entry
    }

    private func make(in context: ModelContext, running: RunningWorkout? = nil, watchWorkoutID: UUID? = nil) throws -> WatchContext {
        let defaults = UserDefaults(suiteName: "WatchPastTimeTests-\(UUID())") ?? .standard
        return try WatchContextBuilder(context: context, defaults: defaults).make(running: running, watchWorkoutID: watchWorkoutID, applied: [:])
    }

    private func written(_ fields: [Field]) throws -> WatchPastSet? {
        let context = try context()
        let set = addSet(fields, to: addEntry("Any", to: workout(daysAgo: 1, in: context), in: context), in: context)
        return WatchPastSet(set: set, unit: .kilograms)
    }

    // MARK: - Which times

    @Test func theLastTenTimesGoOverNewestFirst() throws {
        let context = try context()
        for day in 1...12 {
            addSet(lift(Double(100 - day), 8), to: addEntry("Bench", to: workout(daysAgo: Double(day), in: context), in: context), in: context)
        }
        let planned = plan("bench ", in: context)

        let times = try #require(try make(in: context).history?[planned.definitionID])
        #expect(times.count == 10)
        #expect(times.compactMap(\.sets.first?.load) == (1...10).map { "\(100 - $0) kg" })
    }

    @Test func onlySetsDoneCountAndATimeWithoutAnyIsLeftOut() throws {
        let context = try context()
        let trained = addEntry("Bench", to: workout(daysAgo: 2, in: context), in: context)
        addSet(lift(60, 8), to: trained, in: context)
        addSet(lift(200, 8), number: 2, isDone: false, to: trained, in: context)
        addSet(lift(80, 8), isDone: false, to: addEntry("Bench", to: workout(daysAgo: 1, in: context), in: context), in: context)
        addEntry("Bench", to: workout(daysAgo: 3, in: context), in: context).notes = "Skipped, shoulder"
        let planned = plan("Bench", in: context)

        let times = try #require(try make(in: context).history?[planned.definitionID])
        #expect(times.map { $0.sets.map(\.load) } == [["60 kg"]])
    }

    @Test func anExerciseNeverTrainedHasNoHistory() throws {
        let context = try context()
        let planned = plan("Bench", in: context)
        let history = try #require(try make(in: context).history)
        #expect(history[planned.definitionID] == nil)
    }

    /// Neither of two workouts going on at once is an earlier time.
    @Test func aWorkoutGoingOnIsNotItsOwnHistory() throws {
        let context = try context()
        let here = workout(daysAgo: 0, in: context)
        let there = workout(daysAgo: 0, in: context)
        for session in [here, there] {
            addSet(lift(100, 8), to: addEntry("Bench", to: session, in: context), in: context)
        }
        addSet(lift(60, 8), to: addEntry("Bench", to: workout(daysAgo: 2, in: context), in: context), in: context)
        try context.save()

        let made = try make(in: context, running: RunningWorkout(sessionID: here.id, startedAt: .now, usesUpID: nil), watchWorkoutID: there.id)
        let exercise = try #require(made.watchWorkout?.exercises.first)
        #expect(made.history?[exercise.definitionID]?.map { $0.sets.map(\.load) } == [["60 kg"]])
    }

    /// The ratings go over with the scale they were given on, whatever the
    /// exercise is rated on now.
    @Test func everyTimeKeepsItsOwnScale() throws {
        let context = try context()
        addSet(lift(60, 8), effort: 2, to: addEntry("Bench", to: workout(daysAgo: 2, in: context), in: context, scale: .rir), in: context)
        addSet(lift(60, 8), effort: 0, to: addEntry("Bench", to: workout(daysAgo: 1, in: context), in: context), in: context)
        let planned = plan("Bench", in: context)

        let times = try #require(try make(in: context).history?[planned.definitionID])
        #expect(times.map { $0.effortScale.effort(storedAs: $0.sets[0].effortValue) } == [.level(.easy), .rir(2)])
    }

    @Test func leftAndRightTakeTurnsAsTheyWereTrained() throws {
        let context = try context()
        let entry = addEntry("Curl", to: workout(daysAgo: 1, in: context), in: context)
        entry.unilateralMode = .perSide
        entry.startSideRawValue = ExerciseSide.right.rawValue
        for number in 1...2 {
            addSet(lift(10, 12), number: number, side: .left, to: entry, in: context)
            addSet(lift(12.5, 12), number: number, side: .right, to: entry, in: context)
        }
        #expect(WatchPastTime(entry: entry, unit: .kilograms)?.sets.map(\.side) == [.right, .left, .right, .left])
    }

    // MARK: - How a set is written

    @Test func aSetReadsAsItsWeightAndReps() throws {
        #expect(try written(lift(60, 8)) == WatchPastSet(load: "60 kg", count: "8 reps"))
        #expect(try written(lift(60, 1)) == WatchPastSet(load: "60 kg", count: "1 rep"))
        #expect(try written(lift(60, nil)) == WatchPastSet(load: "60 kg"))
    }

    @Test func noWeightIsADashWhetherLeftEmptyOrZero() throws {
        #expect(try written(lift(nil, 15)) == WatchPastSet(load: "—", count: "15 reps"))
        #expect(try written(lift(0, 15)) == WatchPastSet(load: "—", count: "15 reps"))
        #expect(try written([(.reps, "Reps", 15)]) == WatchPastSet(load: "—", count: "15 reps"))
    }

    @Test func helpStandsInThePlaceOfTheWeight() throws {
        #expect(try written([(.assistance, "Assist", 20), (.reps, "Reps", 8)]) == WatchPastSet(load: "20 kg assist", count: "8 reps"))
    }

    @Test func aHoldCountsItsTimeAndARideBeginsWithIt() throws {
        #expect(try written([(.weight, "Weight", 20), (.time, "Duration", 45)]) == WatchPastSet(load: "20 kg", count: "0:45"))
        #expect(try written([(.time, "Duration", 600), (.number, "Level", 4), (.heartRate, "Heart Rate", 132)])
            == WatchPastSet(load: "10:00", details: "Level 4 · 132 bpm"))
    }

    @Test func zeroRepsAtNoWeightIsNoSet() throws {
        #expect(try written(lift(0, 0)) == nil)
    }

    // MARK: - On the watch

    /// What did not fit stays away, and the watch keeps what it had.
    @Test func aContextWithoutHistoryLeavesTheOneOnTheWatch() throws {
        let context = try context()
        addSet(lift(60, 8), to: addEntry("Bench", to: workout(daysAgo: 1, in: context), in: context), in: context)
        _ = plan("Bench", in: context)
        let made = try make(in: context)
        var log = WatchLog()
        log.receive(made)
        log.receive(made.withoutHistory)
        let exercise = try #require(log.templates.first?.exercises.first)
        #expect(log.pastTimes(of: exercise).count == 1)
    }

    /// Ten times of fifty exercises in many templates, five sets each, pass
    /// what the application context takes; see `WatchPayloadTests`.
    @Test func aLongHistoryStaysInsideWhatTheContextTakes() throws {
        let context = try context()
        for exercise in 0..<50 {
            for day in 1...12 {
                let entry = addEntry("Exercise with a name \(exercise)", to: workout(daysAgo: Double(day * 3 + exercise % 3), in: context), in: context)
                for number in 1...5 {
                    addSet(lift(Double(20 + (exercise * 7 + day * 3 + number) % 90), Double(5 + (day + number) % 8)), number: number, effort: Double((day + number) % 3), to: entry, in: context)
                }
            }
            _ = plan("Exercise with a name \(exercise)", in: context)
        }
        let made = try make(in: context)
        #expect(made.history?.count == 50)
        #expect(try WatchWire.encode(made).count < 150_000)
    }
}
