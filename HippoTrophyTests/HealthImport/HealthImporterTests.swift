import Foundation
import HealthKit
import SwiftData
import Testing
@testable import HippoTrophy

/// From the list to the store.
@MainActor
struct HealthImporterTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let context: ModelContext
    private let importer: HealthImporter

    init() throws {
        context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
        try CatalogSync.run(in: context, defaults: UserDefaults(suiteName: "HealthImporterTests-\(UUID().uuidString)")!)
        importer = HealthImporter(context: context)
    }

    private func found(
        _ type: HKWorkoutActivityType, indoor: Bool? = nil, after hours: Double = 0, minutes: Int = 50, kilometers: Double? = nil,
        source: String = "Apple Watch"
    ) -> HealthImportCandidate {
        let from = start + hours * 3600
        return HealthImportCandidate(
            id: UUID(), activityRawValue: Int(type.rawValue), isIndoor: indoor, source: source,
            start: from, end: from + TimeInterval(minutes * 60), trainedSeconds: minutes * 60,
            kilometers: kilometers, energy: BurnedEnergy(active: 300, resting: 60)
        )
    }

    private func bringIn(_ candidates: [HealthImportCandidate], beats: Int? = 128) throws -> HealthImporter.Outcome {
        let plan = HealthImportPlan(candidates: candidates, workouts: try importer.workouts(running: nil))
        let rates = beats.map { beats in
            Dictionary(uniqueKeysWithValues: candidates.map {
                ($0.id, HeartRate(average: beats, maximum: 150, parts: [HeartRatePart(startedAt: $0.start, secondsPerValue: 10, values: [beats])]))
            })
        } ?? [:]
        let outcome = try importer.carryOut(plan.batches(of: Set(plan.rows.map(\.id))), heartRates: rates)
        try context.save()
        return outcome
    }

    private func sessions() throws -> [WorkoutSession] {
        try context.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.date)]))
    }

    private func values(_ session: WorkoutSession) -> [String: Double?] {
        Dictionary(uniqueKeysWithValues: session.exercises.flatMap(\.sets).flatMap(\.values).map { ($0.label, $0.numberValue) })
    }

    @Test func aRideBecomesAWorkoutWithOneExercise() throws {
        #expect(try bringIn([found(.cycling, kilometers: 21.4567)]) == HealthImporter.Outcome(created: 1))
        let ride = try #require(try sessions().first)
        #expect(ride.name == "Cycling")
        #expect(ride.durationSeconds == 3000)
        #expect(ride.energy?.total == 360)
        #expect(ride.notes.isEmpty)
        #expect(ride.exercises.map(\.catalogKey) == ["cycling"])
        #expect(values(ride) == ["Duration": 3000, "Distance (km)": 21.46, "Heart Rate": 128])
        #expect(ride.exercises.first?.sets.map(\.isDone) == [true])
        #expect(ride.healthImport?.createdWorkout == true)
    }

    @Test func everyKindHasItsExercise() throws {
        _ = try bringIn([
            found(.cycling, indoor: true), found(.running, indoor: true, after: 2), found(.walking, after: 4), found(.yoga, after: 6),
        ])
        let sessions = try sessions()
        #expect(sessions.map(\.name) == ["Cycling", "Running", "Walking", "Yoga"])
        #expect(sessions.map { $0.exercises.first?.catalogKey } == ["exercise-bike", "treadmill", "walking", "yoga"])
        #expect(values(sessions[3]) == ["Duration": 3000, "Heart Rate": 128])
    }

    /// The bike logs more than Apple knows, and that stays empty.
    @Test func whatAppleDoesNotKnowStaysEmpty() throws {
        _ = try bringIn([found(.cycling, indoor: true)], beats: nil)
        let logged = values(try #require(try sessions().first))
        #expect(logged["Duration"] == 3000)
        #expect(logged.filter { $0.value != nil }.count == 1)
    }

    @Test func strengthTrainingComesWithNothingMadeUp() throws {
        _ = try bringIn([found(.traditionalStrengthTraining)])
        let session = try #require(try sessions().first)
        #expect(session.name == "Strength Training")
        #expect(session.exercises.isEmpty)
        #expect(session.heartRate?.average == 128)
    }

    @Test func aLoggedWorkoutKeepsAllThatWasLogged() throws {
        let push = WorkoutSession(name: "Push", date: start + 600, notes: "Heavy")
        context.insert(push)
        let entry = ExerciseEntry(name: "Bench", orderIndex: 0, definitionID: UUID(), effortScale: .off, session: push)
        context.insert(entry)
        push.exercises.append(entry)
        let set = SetEntry(setNumber: 1, exercise: entry)
        context.insert(set)
        entry.sets.append(set)
        try context.save()

        #expect(try bringIn([found(.traditionalStrengthTraining)]) == HealthImporter.Outcome(updated: 1))
        #expect(try sessions().count == 1)
        #expect(push.name == "Push")
        #expect(push.notes == "Heavy")
        #expect(push.date == start)
        #expect(push.durationSeconds == 3000)
        #expect(push.heartRate?.average == 128)
        #expect(push.exercises.map(\.name) == ["Bench"])
        #expect(push.exercises.first?.sets.count == 1)
        #expect(push.healthImport?.createdWorkout == false)
    }

    @Test func twoAppsMakeOneRide() throws {
        let watch = found(.cycling, kilometers: 20), app = found(.cycling, kilometers: 20.3, source: "Ride Log")
        let plan = HealthImportPlan(candidates: [watch, app], workouts: [])
        #expect(plan.rows.map { plan.otherSource(of: $0) }.contains("Ride Log"))
        #expect(try bringIn([watch, app]) == HealthImporter.Outcome(created: 1))
        let ride = try #require(try sessions().first)
        #expect(ride.healthImport?.entries.count == 2)
        #expect(ride.energy?.active == 300)
    }

    /// Time and distance belong together, so the longer distance of the other
    /// recording does not get in between.
    @Test func theDistanceComesFromTheRecordingTheTimeIsOf() throws {
        let longer = found(.cycling, minutes: 52, kilometers: 21.4)
        let shorter = found(.cycling, minutes: 51, kilometers: 21.9, source: "Ride Log")
        _ = try bringIn([shorter, longer])
        let ride = try #require(try sessions().first)
        #expect(ride.durationSeconds == 52 * 60)
        #expect(values(ride)["Distance (km)"] == 21.4)
    }

    /// Nothing is offered twice, until the workout is deleted here.
    @Test func importedOnceIsImported() throws {
        let ride = found(.cycling)
        _ = try bringIn([ride])
        #expect(try HealthImportPlan(candidates: [ride], workouts: importer.workouts(running: nil)).rows.isEmpty)
        try sessions().forEach(context.delete)
        try context.save()
        #expect(try HealthImportPlan(candidates: [ride], workouts: importer.workouts(running: nil)).rows.count == 1)
    }

    @Test func templatesAndTheWorkoutBeingTrainedAreLeftAlone() throws {
        let template = WorkoutSession(name: "Plan", date: start)
        template.isTemplate = true
        let running = WorkoutSession(name: "Now", date: start)
        context.insert(template)
        context.insert(running)
        try context.save()
        #expect(try importer.workouts(running: running.id).map(\.isRunning) == [true])
    }
}
