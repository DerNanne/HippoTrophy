import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The way there and back: what the iPhone reads out of the store for the
/// watch, and what it does with what comes back.
@MainActor
struct WatchPayloadTests {
    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func defaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "WatchPayloadTests-\(UUID())") ?? .standard
        return defaults
    }

    private func running() -> RunningWorkoutCenter {
        RunningWorkoutCenter(defaults: defaults())
    }

    @discardableResult
    private func addEntry(
        _ name: String,
        to session: WorkoutSession,
        in context: ModelContext,
        order: Int = 0,
        mode: UnilateralMode = .bilateral,
        sets: [(weight: Double?, reps: Double?, side: SetSide, done: Bool)]
    ) -> ExerciseEntry {
        let entry = ExerciseEntry(name: name, orderIndex: order, definitionID: UUID(), effortScale: .levels, session: session)
        entry.unilateralMode = mode
        context.insert(entry)
        session.exercises.append(entry)
        var numbers: [SetSide: Int] = [:]
        for planned in sets {
            numbers[planned.side, default: 0] += 1
            let set = SetEntry(setNumber: numbers[planned.side] ?? 1, sideRawValue: planned.side.rawValue, isDone: planned.done, exercise: entry)
            context.insert(set)
            entry.sets.append(set)
            for (index, field) in [("weight", FieldType.weight, planned.weight), ("reps", FieldType.reps, planned.reps)].enumerated() {
                let value = FieldValue(fieldKey: field.0, label: field.1.displayName, typeRawValue: field.1.rawValue, orderIndex: index, numberValue: field.2, set: set)
                context.insert(value)
                set.values.append(value)
            }
        }
        return entry
    }

    private func make(in context: ModelContext, running: RunningWorkout? = nil, defaults: UserDefaults? = nil) throws -> WatchContext {
        try WatchContextBuilder(context: context, defaults: defaults ?? self.defaults())
            .make(running: running, watchWorkoutID: nil, applied: [:])
    }

    private func template(in context: ModelContext, name: String = "Push") -> WorkoutSession {
        let template = WorkoutSession(name: name)
        template.isTemplate = true
        context.insert(template)
        return template
    }

    private func operations(_ context: ModelContext, _ running: RunningWorkoutCenter) -> WatchOperations {
        WatchOperations(context: context, running: running) { session in
            context.delete(session)
        }
    }

    private func sessions(in context: ModelContext) throws -> [WorkoutSession] {
        try context.fetch(FetchDescriptor<WorkoutSession>())
    }

    /// A template as the watch gets it, and the workout started from it there.
    private func startOnWatch(_ context: ModelContext, _ center: RunningWorkoutCenter, plan: (WorkoutSession) -> Void) throws -> (log: WatchLog, applied: [UUID: Int]) {
        let plannedTemplate = template(in: context)
        plan(plannedTemplate)
        try context.save()
        var log = WatchLog()
        log.receive(try make(in: context))
        log.start(try #require(log.templates.first), at: .now)
        let applied = try #require(operations(context, center).apply(log.pending, after: [:]))
        return (log, applied)
    }

    // MARK: - The kinds

    @Test func theMachineOfAnExerciseComesAlongByName() throws {
        let context = try context()
        let template = template(in: context)
        let press = addEntry("Press", to: template, in: context, sets: [(60, 8, .both, false)])
        addEntry("Curl", to: template, in: context, order: 1, sets: [(10, 12, .both, false)])
        let machine = Machine(name: "Machine 4")
        context.insert(machine)
        press.machine = machine
        let exercises = try #require(try make(in: context).templates.first).exercises
        #expect(exercises.map(\.machineName) == ["Machine 4", nil])
    }

    @Test func everyFieldTypeIsAKindOnTheWatch() {
        #expect(Set(FieldType.allCases.map(\.rawValue)) == Set(WatchFieldKind.allCases.map(\.rawValue)))
    }

    // MARK: - Reading

    @Test func theLayoutForRatingsFollowsTheSettingAndStartsAsAList() throws {
        let context = try context()
        let defaults = defaults()
        #expect(try make(in: context, defaults: defaults).effortLayout == .list)
        defaults.set(WatchEffortLayout.grid.rawValue, forKey: SettingsKey.watchEffortLayout)
        #expect(try make(in: context, defaults: defaults).effortLayout == .grid)
    }

    @Test func aContextSurvivesTheWayOver() throws {
        let context = try context()
        addEntry("Bench", to: template(in: context), in: context, sets: [(60, 8, .both, false)])
        let made = try make(in: context)
        #expect(try WatchWire.decode(WatchContext.self, from: WatchWire.encode(made)) == made)
    }

    /// As much as a heavy user can have should still pass what the application
    /// context takes. Apple documents no number; about 256 KB is what is
    /// reported, and this stays well below it.
    @Test func manyTemplatesStayWellInsideWhatTheContextTakes() throws {
        let context = try context()
        for number in 0..<30 {
            let session = template(in: context, name: "Template \(number)")
            for exercise in 0..<10 {
                addEntry("Exercise with a name \(exercise)", to: session, in: context, order: exercise, sets: Array(repeating: (60, 8, .both, false), count: 5))
            }
        }
        let data = try WatchWire.encode(try make(in: context))
        #expect(data.count < 150_000)
    }

    @Test func onlyTheTemplatesOnTheShelfGoOver() throws {
        let context = try context()
        _ = template(in: context, name: "Kept")
        let deleted = template(in: context, name: "Away")
        deleted.deletedAt = .now
        context.insert(WorkoutSession(name: "Trained"))

        #expect(try make(in: context).templates.map(\.name) == ["Kept"])
    }

    @Test func aFieldEmptyInTheTemplateOffersWhatTheLastTimeHad() throws {
        let context = try context()
        let trained = WorkoutSession(name: "Earlier", date: .now.addingTimeInterval(-86_400))
        context.insert(trained)
        addEntry("Bench", to: trained, in: context, sets: [(60, 8, .both, true), (65, 6, .both, true)])
        addEntry("Bench", to: template(in: context), in: context, sets: [(nil, nil, .both, false), (nil, nil, .both, false), (nil, nil, .both, false)])

        let sets = try #require(try make(in: context).templates.first?.sets)
        #expect(sets.map { $0.values[0].hint } == [60, 65, 65])
        #expect(sets.map { $0.values[1].hint } == [8, 6, 6])
        #expect(sets[0].values[0].number == nil)
    }

    /// Help is no weight to start from.
    @Test func aHintComesOnlyFromTheSameKind() throws {
        let context = try context()
        let trained = WorkoutSession(name: "Earlier", date: .now.addingTimeInterval(-86_400))
        context.insert(trained)
        let earlier = addEntry("Dip", to: trained, in: context, sets: [(30, 8, .both, true)])
        earlier.sets[0].values.first { $0.fieldKey == "weight" }?.type = .assistance
        addEntry("Dip", to: template(in: context), in: context, sets: [(nil, nil, .both, false)])

        let set = try #require(try make(in: context).templates.first?.sets.first)
        #expect(set.values.first { $0.fieldKey == "weight" }?.hint == nil)
        #expect(set.values.first { $0.fieldKey == "reps" }?.hint == 8)
    }

    @Test func aPlannedSetIsNoHint() throws {
        let context = try context()
        let trained = WorkoutSession(name: "Earlier", date: .now.addingTimeInterval(-86_400))
        context.insert(trained)
        addEntry("Bench", to: trained, in: context, sets: [(60, 8, .both, true), (200, 8, .both, false)])
        addEntry("Bench", to: template(in: context), in: context, sets: [(nil, nil, .both, false), (nil, nil, .both, false)])

        let sets = try #require(try make(in: context).templates.first?.sets)
        #expect(sets[1].values[0].hint == 60)
    }

    /// As the editor's guide has it: left and right take turns from the side
    /// the last time started with, the template saying nothing.
    @Test func aTemplateStartsWithTheSideOfTheLastTime() throws {
        let context = try context()
        let trained = WorkoutSession(name: "Earlier", date: .now.addingTimeInterval(-86_400))
        context.insert(trained)
        let earlier = addEntry("Row", to: trained, in: context, mode: .perSide, sets: [(30, 8, .right, true), (30, 8, .left, true)])
        earlier.startSideRawValue = ExerciseSide.right.rawValue
        addEntry("Row", to: template(in: context), in: context, mode: .perSide, sets: [(30, 8, .left, false), (30, 8, .right, false)])

        let made = try #require(try make(in: context).templates.first)
        #expect(made.sets.map(\.side) == [.right, .left])
        #expect(made.exercises[0].startSideRawValue == ExerciseSide.right.rawValue)
    }

    /// The order the guide on the iPhone goes by, superset positions included:
    /// A, B, A, A, B, whichever exercise the sets are stored with.
    @Test func aSupersetGoesOverInTheGuidesOrder() throws {
        let context = try context()
        let session = WorkoutSession(name: "Today")
        context.insert(session)
        let id = UUID()
        let a = addEntry("A", to: session, in: context, order: 0, sets: [(60, 8, .both, false), (60, 8, .both, false), (60, 8, .both, false)])
        let b = addEntry("B", to: session, in: context, order: 1, sets: [(40, 8, .both, false), (40, 8, .both, false)])
        a.supersetID = id
        b.supersetID = id
        for (set, position) in zip(a.sortedSets, [1, 3, 4]) { set.supersetPosition = position }
        for (set, position) in zip(b.sortedSets, [2, 5]) { set.supersetPosition = position }
        addEntry("C", to: session, in: context, order: 2, sets: [(20, 8, .both, false)])

        let made = try #require(try make(in: context, running: RunningWorkout(sessionID: session.id, startedAt: .now, usesUpID: nil)).running)
        #expect(made.sets.map(\.id) == WorkoutGuide.order(of: session.exercises).map(\.id))
        #expect(made.sets.prefix(5).map { $0.supersetPosition } == [1, 2, 3, 4, 5])
    }

    /// Reading must leave no trace: `trainingCopy` would have.
    @Test func readingATemplateAddsNothingToTheStore() throws {
        let context = try context()
        addEntry("Bench", to: template(in: context), in: context, sets: [(60, 8, .both, false)])
        try context.save()
        _ = try make(in: context)
        #expect(!context.hasChanges)
    }

    @Test func aRestFollowsTheSettingAndTheExercisesOwn() throws {
        let context = try context()
        let session = template(in: context)
        let own = addEntry("Bench", to: session, in: context, sets: [(60, 8, .both, false)])
        let definition = ExerciseDefinition(name: "Bench", orderIndex: 0)
        definition.restSeconds = 200
        context.insert(definition)
        own.definitionID = definition.id
        let defaults = defaults()
        defaults.set(45, forKey: SettingsKey.defaultRestSeconds)

        let made = try #require(try make(in: context, defaults: defaults).templates.first)
        #expect(made.defaultRestSeconds == 45)
        #expect(made.exercises[0].restSeconds == 200)
    }

    /// What a tick on the watch starts in the workout being trained: after a
    /// set with a rest of its own, after one without, and between two sides.
    private func restsOnTheWatch(_ defaults: UserDefaults, _ overrides: EditorSettingsOverrides) throws -> [Int?] {
        let context = try context()
        let session = WorkoutSession(name: "Today")
        context.insert(session)
        let own = addEntry("Bench", to: session, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)])
        let definition = ExerciseDefinition(name: "Bench", orderIndex: 0)
        definition.restSeconds = 200
        context.insert(definition)
        own.definitionID = definition.id
        addEntry("Curl", to: session, in: context, order: 1, sets: [(10, 12, .both, false), (10, 12, .both, false)])
        addEntry("Row", to: session, in: context, order: 2, mode: .perSide, sets: [(30, 8, .left, false), (30, 8, .right, false)])
        var running = RunningWorkout(sessionID: session.id, startedAt: .now, usesUpID: nil)
        running.editorOverrides = overrides
        var log = WatchLog()
        log.receive(try make(in: context, running: running, defaults: defaults))
        let sets = try #require(log.workout?.sets)
        return [0, 2, 4].map { index in
            log.tick(sets[index].id, at: .now)
            return log.rest?.totalSeconds
        }
    }

    /// As in the editor: with the timer off, or no ticks to start it, not even
    /// an exercise's own rest is timed. What the workout changed comes first.
    @Test(arguments: [
        (true, TickOff.automatic, EditorSettingsOverrides(), true),
        (false, .automatic, EditorSettingsOverrides(), false),
        (true, .never, EditorSettingsOverrides(), false),
        (true, .automatic, EditorSettingsOverrides(usesRestTimer: false), false),
        (true, .automatic, EditorSettingsOverrides(tickOff: .never), false),
        (false, .automatic, EditorSettingsOverrides(usesRestTimer: true), true),
        (true, .never, EditorSettingsOverrides(tickOff: .always), true),
    ])
    func theWatchRestsOnlyWhereTheIPhoneWould(usesRestTimer: Bool, tickOff: TickOff, changed: EditorSettingsOverrides, rests: Bool) throws {
        let defaults = defaults()
        defaults.set(usesRestTimer, forKey: SettingsKey.usesRestTimer)
        defaults.set(tickOff.rawValue, forKey: SettingsKey.tickOff)
        #expect(try restsOnTheWatch(defaults, changed) == (rests ? [200, 120, 30] : [nil, nil, nil]))
    }

    /// One started on the watch rests by what came with its template.
    @Test func aTemplateGoesOverWithoutRestsWhileTheTimerIsOff() throws {
        let context = try context()
        addEntry("Bench", to: template(in: context), in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)])
        let defaults = defaults()
        defaults.set(false, forKey: SettingsKey.usesRestTimer)
        var log = WatchLog()
        log.receive(try make(in: context, defaults: defaults))
        log.start(try #require(log.templates.first), at: .now)
        log.tick(try #require(log.currentSetID), at: .now)
        #expect(log.rest == nil)
    }

    @Test func aWorkoutRunningGoesOverWithItsClockAndItsSets() throws {
        let context = try context()
        let session = WorkoutSession(name: "Today")
        context.insert(session)
        addEntry("Bench", to: session, in: context, sets: [(60, 8, .both, true), (60, 8, .both, false)])
        let started = Date(timeIntervalSinceReferenceDate: 1000)

        let made = try make(in: context, running: RunningWorkout(sessionID: session.id, startedAt: started, usesUpID: nil))
        #expect(made.running?.id == session.id)
        #expect(made.running?.startedAt == started)
        #expect(made.running?.sets.map(\.isDone) == [true, false])
    }

    // MARK: - Carrying out

    @Test func aWorkoutStartedOnTheWatchIsInTheStoreAndRunning() throws {
        let context = try context()
        let center = running()
        let (log, _) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
        let workout = try #require(log.workout)

        let stored = try #require(try sessions(in: context).first { $0.id == workout.id })
        #expect(stored.isTemplate == false)
        #expect(stored.name == "Push")
        #expect(stored.exercises.count == 1)
        #expect(stored.exercises[0].sets.count == 2)
        #expect(Set(stored.exercises[0].sets.map(\.id)) == Set(workout.sets.map(\.id)))
        #expect(center.isRunning(workout.id))
    }

    /// One at a time on the iPhone: the one there stays the one being trained.
    @Test func aWorkoutStartedBesidesAnotherIsNotTheOneRunning() throws {
        let context = try context()
        let center = running()
        let other = UUID()
        center.start(other, at: .now, usesUpID: nil, initialSnapshot: nil)
        let (log, _) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }

        #expect(center.isRunning(other))
        #expect(try sessions(in: context).contains { $0.id == log.workout?.id })
    }

    @Test func aTickAndANumberFromTheWatchReachTheSet() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let set = try #require(log.workout?.sets.first)

        log.step("weight", of: set.id, by: 5, .crown)
        log.tick(set.id, at: .now)
        log.rate(set.id, .level(.hard))
        _ = try #require(operations(context, center).apply(log.pending, after: applied))
        applied = [:]

        let stored = try #require(try context.fetch(FetchDescriptor<SetEntry>()).first { $0.id == set.id })
        #expect(stored.isDone)
        #expect(stored.weightKg == 62.5)
        #expect(stored.reps == 8)
        #expect(stored.effortValue == 2)
    }

    /// Rated in the rest between the two sides, before the set is done: the
    /// rating reaches the set, which stays not done until its second tick.
    @Test func aRatingBetweenTheSidesReachesTheSet() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { template in
            let entry = addEntry("Row", to: template, in: context, mode: .oneSided, sets: [(30, 8, .both, false), (30, 8, .both, false)])
            entry.effortScale = .levels
        }
        let set = try #require(log.currentSet)
        log.tick(set.id, at: .now)
        #expect(log.rest?.kind == .betweenSides)
        log.rate(try #require(log.rest?.setID), .level(.hard))

        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        let stored = try #require(try context.fetch(FetchDescriptor<SetEntry>()).first { $0.id == set.id })
        #expect(stored.effortValue == Double(EffortLevel.hard.rawValue))
        #expect(stored.isDone == false)
    }

    @Test func aScaleSwitchedOnTheWatchReachesTheExerciseWithTheRatingSince() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { session in
            addEntry("Curl", to: session, in: context, sets: [(20, 10, .both, false), (20, 10, .both, false)])
        }
        let workout = try #require(log.workout)
        log.rate(workout.sets[0].id, .level(.hard))
        log.switchEffortScale(of: workout.exercises[0].id, to: .rir)
        log.rate(workout.sets[0].id, .rir(1))
        applied = try #require(operations(context, center).apply(log.pending, after: applied))

        let entry = try #require(try sessions(in: context).first { $0.id == workout.id }?.exercises.first)
        #expect(entry.effortScale == .rir)
        #expect(entry.sets.first { $0.id == workout.sets[0].id }?.effort == .rir(1))
        #expect(applied[workout.id] == log.pending.last?.seq)
    }

    /// The same lot arrives twice when a message and a queued transfer both
    /// make it; the second must change nothing.
    @Test func whatArrivesTwiceCountsOnce() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
        let exerciseID = try #require(log.workout?.exercises.first?.id)
        log.addSet(to: exerciseID)

        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        _ = try #require(operations(context, center).apply(log.pending, after: applied))
        #expect(try context.fetch(FetchDescriptor<SetEntry>()).filter { $0.exercise?.id == exerciseID }.count == 3)
    }

    @Test func anAddedSetArrivesWithItsIdAndNumber() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
        log.addSet(to: try #require(log.workout?.exercises.first?.id))
        let added = try #require(log.workout?.sets.last)

        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        let stored = try #require(try context.fetch(FetchDescriptor<SetEntry>()).first { $0.id == added.id })
        #expect(stored.setNumber == 3)
        #expect(stored.weightKg == 60)
        #expect(stored.isDone == false)
    }

    /// A set deleted on the iPhone meanwhile stays deleted; the watch's word on
    /// it goes unheard, and says nothing about that.
    @Test func dropsAnUpdateForASetGoneFromTheIPhoneWithoutSayingSo() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let set = try #require(log.workout?.sets.first)
        let stored = try #require(try context.fetch(FetchDescriptor<SetEntry>()).first { $0.id == set.id })
        stored.exercise?.deleteSet(stored, in: context)
        try context.save()

        log.tick(set.id, at: .now)
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        #expect(try !context.fetch(FetchDescriptor<SetEntry>()).contains { $0.id == set.id })
    }

    @Test func finishEndsTheWorkoutWithItsDuration() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let workout = try #require(log.workout)
        log.finish(openSets: .keep, at: try #require(workout.startedAt).addingTimeInterval(1800))

        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        let stored = try #require(try sessions(in: context).first { $0.id == workout.id })
        #expect(stored.durationSeconds == 1800)
        #expect(center.running == nil)
        #expect(stored.plannedSets.count == 1)
    }

    @Test func finishCountsOrRemovesTheOpenSetsAsAsked() throws {
        for (choice, sets, planned) in [(WatchOp.OpenSets.markDone, 2, 0), (.remove, 1, 0)] {
            let context = try context()
            let center = running()
            var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
            let workout = try #require(log.workout)
            log.tick(workout.sets[0].id, at: .now)
            log.finish(openSets: choice, at: .now)

            applied = try #require(operations(context, center).apply(log.pending, after: applied))
            let stored = try #require(try sessions(in: context).first { $0.id == workout.id })
            #expect(stored.exercises[0].sets.count == sets)
            #expect(stored.plannedSets.count == planned)
        }
    }

    /// A planned workout is used up by the workout started from it.
    @Test func finishUsesUpAPlannedWorkout() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { variant in
            variant.plannedFor = .now
            addEntry("Bench", to: variant, in: context, sets: [(60, 8, .both, false)])
        }
        log.finish(openSets: .keep, at: .now)
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        #expect(try sessions(in: context).filter(\.isTemplate).isEmpty)
    }

    /// Changed since the watch got its copy: what was trained is the old one,
    /// and the change stays.
    @Test(arguments: PlanChange.allCases) func finishLeavesAPlannedWorkoutChangedMeanwhile(change: PlanChange) throws {
        let context = try context()
        let center = running()
        let plan = template(in: context)
        plan.plannedFor = Calendar.current.startOfDay(for: .now)
        let entry = addEntry("Bench", to: plan, in: context, sets: [(60, 8, .both, false)])
        try context.save()
        var log = WatchLog()
        log.receive(try make(in: context))
        log.start(try #require(log.templates.first), at: .now)

        switch change {
        case .none: break
        case .thrownAway: plan.deletedAt = .now
        case .weight: entry.sets[0].value(of: .weight)?.numberValue = 70
        case .day: plan.plannedFor = Calendar.current.date(byAdding: .day, value: 1, to: try #require(plan.plannedFor))
        case .notes: plan.notes = "Go easy"
        case .exercise: addEntry("Row", to: plan, in: context, order: 1, sets: [(30, 8, .both, false)])
        }
        try context.save()
        log.finish(openSets: .keep, at: .now)
        _ = try #require(operations(context, center).apply(log.pending, after: [:]))

        #expect(try sessions(in: context).filter(\.isTemplate).map(\.id) == (change.isOfThePlan ? [plan.id] : []))
        #expect(try sessions(in: context).filter { !$0.isTemplate }.count == 1)
        #expect(center.running == nil)
    }

    enum PlanChange: CaseIterable {
        case none, thrownAway, weight, day, notes, exercise

        var isOfThePlan: Bool { self != .none && self != .thrownAway }
    }

    /// The mark says what is planned, and nothing of what else the watch is
    /// told with it: not a setting, nor the last time.
    @Test func aPlanReadsTheSameWhateverWasTrainedSince() throws {
        let context = try context()
        let plan = template(in: context)
        plan.plannedFor = Calendar.current.startOfDay(for: .now)
        addEntry("Bench", to: plan, in: context, sets: [(nil, 8, .both, false)])
        try context.save()
        let before = try #require(try make(in: context).templates.first)

        let trained = WorkoutSession(name: "Push", date: .now)
        context.insert(trained)
        let bench = addEntry("Bench", to: trained, in: context, sets: [(80, 8, .both, true)])
        bench.definitionID = plan.exercises[0].definitionID
        try context.save()
        let changed = defaults()
        changed.set(45, forKey: SettingsKey.defaultRestSeconds)
        let after = try #require(try make(in: context, defaults: changed).templates.first)
        #expect(before.usesUpMark != nil && after != before && after.usesUpMark == before.usesUpMark)
    }

    /// Only a planned workout is used up, so only it has a mark.
    @Test func aTemplateHasNoMark() throws {
        let context = try context()
        addEntry("Bench", to: template(in: context), in: context, sets: [(60, 8, .both, false)])
        #expect(try make(in: context).templates.first?.usesUpMark == nil)
    }

    /// A watch app from before there were marks sends none. The plan goes as
    /// it always did, even one changed meanwhile: nobody can tell.
    @Test func withoutAMarkAChangedPlanIsUsedUpWithoutSayingSo() throws {
        let context = try context()
        let center = running()
        let plan = template(in: context)
        plan.plannedFor = .now
        addEntry("Bench", to: plan, in: context, sets: [(60, 8, .both, false)])
        try context.save()
        var log = WatchLog()
        log.receive(try make(in: context))
        var old = try #require(log.templates.first)
        old.usesUpMark = nil
        log.start(old, at: .now)
        plan.notes = "Go easy"
        log.finish(openSets: .keep, at: .now)
        _ = try #require(operations(context, center).apply(log.pending, after: [:]))
        #expect(try sessions(in: context).filter(\.isTemplate).isEmpty)
    }

    /// A workout on the watch with one set of two done at `doneAt`, taken in
    /// here before it was forgotten.
    private func forgotten(_ context: ModelContext, _ center: RunningWorkoutCenter, after seconds: TimeInterval) throws -> (log: WatchLog, applied: [UUID: Int], workout: WatchWorkout, startedAt: Date) {
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
        let workout = try #require(log.workout)
        let startedAt = try #require(workout.startedAt)
        log.tick(workout.sets[0].id, at: startedAt + seconds)
        log.touch(at: startedAt + seconds)
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        center.touch(at: startedAt + seconds, onWatch: true)
        return (log, applied, workout, startedAt)
    }

    @Test func aWorkoutForgottenOnTheWatchEndsWithItsLastSet() throws {
        let context = try context()
        let center = running()
        var (log, applied, workout, startedAt) = try forgotten(context, center, after: 1200)
        log.finishIdle()
        applied = try #require(operations(context, center).apply(log.pending, after: applied))

        let stored = try #require(try sessions(in: context).first { $0.id == workout.id })
        #expect(stored.durationSeconds == 1200)
        #expect(stored.plannedSets.count == 1)
        #expect(center.running == nil)
        #expect(center.lastFinished?.automatically == true)
        #expect(center.lastFinished?.endedAt == startedAt + 1200)
    }

    /// Training went on over here while the watch lay still.
    @Test func aWorkoutGoneOnWithHereIsNotForgotten() throws {
        let context = try context()
        let center = running()
        var (log, applied, workout, startedAt) = try forgotten(context, center, after: 1200)
        center.touch(at: startedAt + 5000)
        log.finishIdle()
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        #expect(center.isRunning(workout.id))

        log.receive(try WatchContextBuilder(context: context, defaults: defaults()).make(running: center.running, watchWorkoutID: nil, applied: applied))
        #expect(log.workout?.id == workout.id)
    }

    @Test func aYesOnTheWatchTakesBackAnEndOverHere() throws {
        let context = try context()
        let center = running()
        var (log, applied, workout, startedAt) = try forgotten(context, center, after: 1200)
        center.finish(at: startedAt + 1200, automatically: true)
        log.goOn(at: startedAt + 6000)
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        #expect(center.isRunning(workout.id))
        #expect(center.running?.startedAt == startedAt)
    }

    /// Started on the watch, the clock runs here; done here, it is done there.
    @Test func aClockGoesFromOneDeviceToTheOther() throws {
        let context = try context()
        let store = defaults()
        let center = RunningWorkoutCenter(defaults: store)
        var (log, applied) = try startOnWatch(context, center) { template in
            let bike = addEntry("Bike", to: template, in: context, sets: [(nil, nil, .both, false)])
            let definition = ExerciseDefinition(name: "Bike", orderIndex: 0, categoryName: ExerciseCategory.cardio.name)
            context.insert(definition)
            bike.definitionID = definition.id
            for value in bike.sets.first?.sortedValues ?? [] {
                value.typeRawValue = (value.fieldKey == "weight" ? FieldType.time : .heartRate).rawValue
            }
        }
        let setID = try #require(log.workout?.sets.first?.id)
        let workoutID = try #require(log.workout?.id)
        let start = Date.now.addingTimeInterval(-600)
        log.startClock(on: setID, at: start)
        applied = try #require(operations(context, center).apply(log.pending, after: applied))

        let set = try #require(try context.fetch(FetchDescriptor<SetEntry>(predicate: #Predicate { $0.id == setID })).first)
        #expect(set.timing?.startedAt == start)
        #expect(!set.isDone)
        set.clocked.finish(at: start + 300)
        #expect(set.clocked.seconds == 300)

        // What the watch measured comes after, and fills the average in.
        let measured = HeartRate(average: 130, maximum: 130, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 130, count: 60))])
        let seq = (applied[workoutID] ?? 0) + 1
        _ = operations(context, center).apply([WatchOp(seq: seq, workoutID: workoutID, kind: .heartRate(measured))], after: applied)
        #expect(set.clocked.heartRate == 130)
        #expect(set.isDone)
    }

    @Test func aHeartRateFromTheWatchIsKeptAndASecondJoinsIt() throws {
        let context = try context()
        let center = running()
        let (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let workout = try #require(log.workout)
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func rate(_ value: Int, at date: Date) -> HeartRate {
            HeartRate(average: value, maximum: value + 10, parts: [HeartRatePart(startedAt: date, secondsPerValue: 10, values: [value, value])])
        }
        let seq = try #require(applied[workout.id])
        let ops = [rate(100, at: start), rate(140, at: start + 900)].enumerated().map {
            WatchOp(seq: seq + 1 + $0.offset, workoutID: workout.id, kind: .heartRate($0.element))
        }
        let after = try #require(operations(context, center).apply(ops, after: applied))
        // The same again changes nothing.
        _ = operations(context, center).apply(ops, after: after)

        let kept = try #require(try sessions(in: context).first { $0.id == workout.id }?.heartRate)
        #expect(kept.average == 120)
        #expect(kept.maximum == 150)
        #expect(kept.parts.map(\.startedAt) == [start, start + 900])
    }

    @Test func caloriesFromTheWatchAreKeptAndCountOnce() throws {
        let context = try context()
        let center = running()
        let (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let workout = try #require(log.workout)
        let seq = try #require(applied[workout.id])
        let ops = [BurnedEnergy(active: 200, resting: 50), BurnedEnergy(active: 100, resting: 20)].enumerated().map {
            WatchOp(seq: seq + 1 + $0.offset, workoutID: workout.id, kind: .energy($0.element))
        }
        let after = try #require(operations(context, center).apply(ops, after: applied))
        // The same again changes nothing.
        _ = operations(context, center).apply(ops, after: after)

        #expect(try sessions(in: context).first { $0.id == workout.id }?.energy == BurnedEnergy(active: 300, resting: 70))
    }

    @Test func theAnswerOnTheWatchIsTheSettingHere() throws {
        let context = try context()
        let store = defaults()
        var operations = operations(context, running())
        operations.defaults = store
        #expect(try make(in: context, defaults: store).measuresHeartRate == nil)
        _ = operations.apply([WatchOp(seq: 1, workoutID: UUID(), kind: .measureHeartRate(true))], after: [:])
        #expect(try make(in: context, defaults: store).measuresHeartRate == true)
        // Nobody said, and then it goes with the heart rate.
        #expect(try make(in: context, defaults: store).savesToHealth == nil)
        store.set(false, forKey: SettingsKey.savesToHealth)
        #expect(try make(in: context, defaults: store).savesToHealth == false)
    }

    @Test func discardTakesTheWorkoutAway() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false)]) }
        let workout = try #require(log.workout)
        log.discard()
        applied = try #require(operations(context, center).apply(log.pending, after: applied))
        try context.save()

        #expect(try !sessions(in: context).contains { $0.id == workout.id })
        #expect(center.running == nil)
    }

    /// The other way: what the iPhone says back is what the watch goes on with.
    @Test func theIPhonesAnswerAfterAStartLeavesTheWatchWhereItWas() throws {
        let context = try context()
        let center = running()
        var (log, applied) = try startOnWatch(context, center) { addEntry("Bench", to: $0, in: context, sets: [(60, 8, .both, false), (60, 8, .both, false)]) }
        let before = try #require(log.workout)
        log.receive(try WatchContextBuilder(context: context, defaults: defaults())
            .make(running: center.running, watchWorkoutID: before.id, applied: applied))
        applied = [:]

        #expect(log.pending.isEmpty)
        #expect(log.workout?.id == before.id)
        #expect(log.workout?.sets.map(\.id) == before.sets.map(\.id))
        #expect(log.iPhoneKnowsWorkout)
    }

    /// The same content twice is one word, or the system would hand it over
    /// again with every setting written.
    @Test func aWordKeepsItsMomentUntilItSaysSomethingElse() throws {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let kilograms = WatchContext(weightUnitRawValue: "kg", templates: [], running: nil, watchWorkout: nil, applied: [:])
        let first = kilograms.dated(now, after: nil)
        #expect(first.madeAt == now)
        #expect(kilograms.dated(now + 5, after: first) == first)
        #expect(first.withoutHistory.madeAt == now)
        var pounds = kilograms
        pounds.weightUnitRawValue = "lb"
        let second = pounds.dated(now + 6, after: first)
        #expect(second.madeAt == now + 6)
        // Back again it is a new word, and a clock set back makes it no older.
        let third = kilograms.dated(now - 3600, after: second)
        #expect(try #require(third.madeAt) > now + 6)
    }
}
