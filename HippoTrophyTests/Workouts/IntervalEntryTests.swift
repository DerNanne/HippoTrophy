import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Intervals in the store: the sets a plan comes to, what a copy takes along,
/// and what the rest of the app makes of them.
@MainActor
struct IntervalEntryTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let plan = IntervalPlan(
        warmUp: IntervalPlan.standardWarmUp, block: [.init(.hard, seconds: 30, setting: 9), .init(.easy, seconds: 90, setting: 4)], rounds: 2
    )

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func entry(_ key: String = "exercise-bike-intervals", in context: ModelContext, plan: IntervalPlan? = nil) throws -> (ExerciseEntry, ExerciseDefinition) {
        let definition = ExerciseDefinition.insert(try #require(Catalog.exercise(forKey: key)), orderIndex: 0, in: context)
        let session = WorkoutSession(date: start)
        context.insert(session)
        let entry = ExerciseEntry(name: definition.name, orderIndex: 0, definitionID: definition.id, effortScale: .off, catalogKey: key, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        entry.plan(plan ?? self.plan, definition: definition, in: context)
        return (entry, definition)
    }

    @Test(arguments: ["exercise-bike-intervals", "cycling-intervals", "treadmill-intervals", "running-intervals"])
    func aPlanBecomesSetsAndIsReadBack(_ key: String) throws {
        let (entry, definition) = try entry(key, in: try context(), plan: .standard)
        #expect(definition.trainsIntervals && entry.trainsIntervals)
        #expect(entry.sets.count == 12)
        #expect(entry.sets.allSatisfy { !$0.isDone })
        #expect(entry.plannedIntervals == .standard)
        #expect(entry.sortedSets.map(\.setNumber) == Array(1...12))
    }

    @Test func anotherPlanKeepsTheSetsThatStay() throws {
        let context = try context()
        let (entry, definition) = try entry(in: context)
        let ids = entry.sortedSets.map(\.id)
        var shorter = plan
        shorter.rounds = 1
        entry.plan(shorter, definition: definition, in: context)
        #expect(entry.sortedSets.map(\.id) == Array(ids.prefix(3)))
        #expect(entry.plannedIntervals == shorter)
        entry.plan(plan, definition: definition, in: context)
        #expect(entry.plannedIntervals == plan)
        #expect(entry.sortedSets.prefix(3).map(\.id) == Array(ids.prefix(3)))
    }

    @Test func theRunIsWrittenIntoTheSets() throws {
        let (entry, _) = try entry(in: try context())
        entry.intervalRun.start(now: start)
        #expect(!entry.canPlanIntervals)
        #expect(entry.session?.clockedSets.map(\.setNumber) == [1])
        entry.intervalRun.advance(to: start + 335)
        #expect(entry.doneSets.map(\.setNumber) == [1, 2])
        entry.intervalRun.stop(at: start + 340)
        #expect(entry.doneSets.map { $0.clocked.seconds } == [300, 30, 10])
        #expect(entry.session?.clockedSets.isEmpty == true)
        #expect(entry.intervalResult?.roundsText == "1 of 2 rounds")
        #expect(entry.intervalResult?.seconds == 340)
    }

    /// The phase cut short was meant to be 90 seconds, and last time's
    /// distance and heart rate are nothing to repeat.
    @Test func aCopyIsPlannedAsTheOriginalWas() throws {
        let context = try context()
        let (entry, _) = try entry(in: context)
        entry.intervalRun.start(now: start)
        entry.intervalRun.advance(to: start + 340)
        entry.intervalRun.skip(at: start + 340)
        entry.intervalRun.advance(to: start + 9_999)
        for set in entry.sets {
            set.values.first { $0.label == "Distance (km)" }?.numberValue = 0.4
            set.value(of: .heartRate)?.beatsPerMinute = 150
        }
        let session = try #require(entry.session)
        let copy = session.copy(dated: start + 86_400)
        context.insert(copy)
        let copied = try #require(copy.exercises.first)
        #expect(copied.plannedIntervals == plan)
        #expect(copied.sets.allSatisfy { !$0.isDone && $0.timing == nil })
        #expect(copied.sets.flatMap { $0.intervalDetails.dropFirst() }.filter { !$0.isEmpty }.isEmpty)
        #expect(entry.plannedIntervals == plan)
    }

    @Test(arguments: ["exercise-bike-intervals", "cycling-intervals", "treadmill-intervals", "running-intervals"])
    func aTargetIsPlannedAndCopied(_ key: String) throws {
        let context = try context()
        let aimed = IntervalPlan(warmUp: .init(.warmUp, seconds: 300, target: 110), block: [.init(.hard, seconds: 30, target: 165), .init(.easy, seconds: 90)], rounds: 2)
        let (entry, definition) = try entry(key, in: context, plan: aimed)
        #expect(entry.plannedIntervals == aimed)
        #expect(entry.sortedSets.map { $0.intervalDetailText(unit: .kilograms) } == ["Target 110 bpm", "Target 165 bpm", nil, "Target 165 bpm", nil])
        entry.intervalRun.start(now: start)
        entry.intervalRun.advance(to: start + 9_999)
        let copy = try #require(entry.session).copy(dated: start + 86_400)
        context.insert(copy)
        #expect(copy.exercises.first?.plannedIntervals == aimed)
        // Taken out again, nothing of it stays.
        entry.plan(.standard, definition: definition, in: context)
        #expect(entry.intervalPhases.allSatisfy { $0.target == nil })
    }

    /// The watch's average goes beside the target, and without a watch the
    /// target is still no heart rate.
    @Test func whatWasMeasuredStandsAgainstTheTarget() throws {
        let aimed = IntervalPlan(block: [.init(.hard, seconds: 60, setting: 9, target: 150), .init(.easy, seconds: 60, target: 120)], rounds: 1)
        let (entry, _) = try entry(in: try context(), plan: aimed)
        entry.intervalRun.start(now: start)
        let measured = HeartRate(average: 148, maximum: 148, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 148, count: 6))])
        entry.intervalRun.advance(to: start + 60, measured: measured)
        entry.intervalRun.advance(to: start + 120)
        #expect(entry.sortedSets.map { $0.clocked.heartRate } == [148, nil])
        #expect(entry.sortedSets.map { $0.intervalDetailText(unit: .kilograms) } == ["Level 9 · 148 of 150 bpm", "Target 120 bpm"])
        entry.sortedSets[1].value(of: .heartRate)?.beatsPerMinute = 118
        #expect(entry.sortedSets[1].intervalDetailText(unit: .kilograms) == "118 of 120 bpm")
        #expect(entry.plannedIntervals == aimed)
    }

    /// Ticked off by hand on the watch, an interval would take over what the
    /// last time had where its own plan says nothing.
    @Test func theWatchOffersNothingFromTheLastTime() throws {
        let context = try context()
        let (last, definition) = try entry(in: context)
        last.intervalRun.start(now: start)
        last.intervalRun.advance(to: start + 9_999)
        last.sets.forEach { set in set.values.first { $0.label == "Distance (km)" }?.numberValue = 0.4 }
        let session = WorkoutSession(date: start + 86_400)
        context.insert(session)
        let entry = ExerciseEntry(name: definition.name, orderIndex: 0, definitionID: definition.id, effortScale: .off, catalogKey: definition.catalogKey, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        entry.plan(.standard, definition: definition, in: context)
        try context.save()
        let defaults = try #require(UserDefaults(suiteName: "IntervalEntryTests-\(UUID())"))
        let center = RunningWorkoutCenter(defaults: defaults)
        center.start(session.id, at: start + 86_400, usesUpID: nil, initialSnapshot: nil)
        let made = try WatchContextBuilder(context: context, defaults: defaults).make(running: center.running, watchWorkoutID: nil, applied: [:])
        let sets = try #require(made.running?.sets)
        #expect(sets.count == 12)
        #expect(sets.flatMap(\.values).allSatisfy { $0.hint == nil })
    }

    @Test func lastTimeSaysTheRoundsAndNotTheCoolDown() throws {
        let (entry, _) = try entry(in: try context())
        entry.intervalRun.start(now: start)
        entry.intervalRun.advance(to: start + 9_999)
        #expect(LastPerformance(entry: entry)?.performance(unit: .kilograms) == "2 rounds of Hard 0:30, Easy 1:30 · Total 9:00")
        let past = try #require(WatchPastTime(entry: entry, unit: .kilograms))
        #expect(past.sets.map(\.load) == ["Warm-Up 5:00", "Hard 0:30", "Easy 1:30", "Hard 0:30", "Easy 1:30"])
        #expect(past.sets[1].details == "Round 1 · Level 9")
    }

    /// Without ticks a value counts as done. What was left of intervals broken
    /// off was planned by the app, not typed.
    @Test func withoutTicksTheRestOfABrokenOffTrainingIsNotDone() throws {
        let context = try context()
        let (entry, _) = try entry(in: context)
        let session = try #require(entry.session)
        entry.intervalRun.start(now: start)
        entry.intervalRun.stop(at: start + 310)
        TrainingEnd.settleWithoutTicks(session, in: context)
        #expect(entry.sortedSets.map(\.isDone) == [true, true, false, false, false])
    }

    @Test func withoutTicksIntervalsLoggedByHandAreDone() throws {
        let context = try context()
        let (entry, _) = try entry(in: context)
        TrainingEnd.settleWithoutTicks(try #require(entry.session), in: context)
        #expect(entry.sets.allSatisfy { $0.isDone })
    }

    @Test func finishEndsThePhaseOfTheMoment() throws {
        let (entry, _) = try entry(in: try context())
        entry.intervalRun.start(now: start)
        entry.session?.stopIntervals(at: start + 320)
        #expect(entry.doneSets.map { $0.clocked.seconds } == [300, 20])
    }

    /// The iPhone in the pocket and the watch on the wrist, each looking when it
    /// happens to, and something tapped now and then on either: whenever they
    /// talked, they are on the same phase.
    @Test(arguments: 0..<12) func bothDevicesStayOnTheSamePhase(seed: Int) async throws {
        var random = Seeded(state: UInt64(seed + 1))
        let context = try context()
        let (entry, _) = try entry(in: context, plan: IntervalPlan(block: plan.block, rounds: 3))
        let session = try #require(entry.session)
        try context.save()
        let center = RunningWorkoutCenter(defaults: try #require(UserDefaults(suiteName: "IntervalEntryTests-\(UUID())")))
        center.start(session.id, at: start, usesUpID: nil, initialSnapshot: nil)
        let builder = WatchContextBuilder(context: context, defaults: try #require(UserDefaults(suiteName: "IntervalEntryTests-\(UUID())")))
        let operations = WatchOperations(context: context, running: center) { _ in }
        var applied: [UUID: Int] = [:]
        var watch = WatchLog()

        func talk(at now: Date) throws {
            // The iPhone looks before it answers, as `WatchLink` has it.
            applied = try #require(operations.apply(watch.pending, after: applied))
            entry.intervalRun.advance(to: now)
            watch.receive(try builder.make(running: center.running, watchWorkoutID: nil, applied: applied), at: now)
        }

        entry.intervalRun.start(now: start)
        try talk(at: start)
        var now = start
        while now < start + 420 {
            now += Double.random(in: 1...45, using: &random)
            if Bool.random(using: &random) { watch.advanceIntervals(to: now) }
            if Bool.random(using: &random) { entry.intervalRun.advance(to: now) }
            switch Int.random(in: 0..<8, using: &random) {
            case 0: entry.intervalRun.skip(at: now); try talk(at: now + 0.3)
            case 1: watch.skipInterval(at: now); try talk(at: now + 0.3)
            case 2: entry.intervalRun.pause(at: now); try talk(at: now + 0.3); now += 20; entry.intervalRun.resume(at: now); try talk(at: now + 0.3)
            case 3: watch.pauseClock(at: now); try talk(at: now + 0.3); now += 20; watch.resumeClock(at: now); try talk(at: now + 0.3)
            case 4: try talk(at: now)
            default: continue
            }
            now += 0.3
            // Other tests wait for the main actor.
            await Task.yield()
            entry.intervalRun.advance(to: now)
            watch.advanceIntervals(to: now)
            #expect(watch.workout?.intervalRun(of: entry.id) == entry.intervalRun)
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }
}
