import Foundation
import HealthKit
import SwiftData
import Testing
@testable import HippoTrophy

/// The import page without its view.
@MainActor
struct HealthImportModelTests {
    private final class FakeReader: HealthReader {
        var found: [HealthImportCandidate] = []
        var fails = false
        var rates: [UUID: HeartRate] = [:]

        struct Locked: Error {}

        func askToRead() async {}
        func workouts() async throws -> [HealthImportCandidate] {
            if fails { throw Locked() }
            return found
        }
        func heartRate(of id: UUID) async throws -> HeartRate? {
            if fails { throw Locked() }
            return rates[id]
        }
    }

    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let reader = FakeReader()
    private let model: HealthImportModel
    private let context: ModelContext

    init() throws {
        model = HealthImportModel(reader: reader)
        context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
    }

    private func found(_ type: HKWorkoutActivityType, day: Double) -> HealthImportCandidate {
        let from = start + day * 86400
        return HealthImportCandidate(
            id: UUID(), activityRawValue: Int(type.rawValue), source: "Apple Watch",
            start: from, end: from + 3000, trainedSeconds: 3000
        )
    }

    @Test func whatIsPickedUnderOneFilterStaysUnderAnother() async {
        let ride = found(.cycling, day: 1), strength = found(.traditionalStrengthTraining, day: 2), swim = found(.swimming, day: 3)
        reader.found = [ride, strength, swim]
        await model.load(into: context, runningID: nil)
        #expect(model.phase == .ready)
        model.toggleAll()
        #expect(model.picked == [ride.id])
        #expect(model.isAllPicked)
        model.filter = .activity(.strength)
        #expect(!model.isAllPicked)
        model.toggleAll()
        #expect(model.picked == [ride.id, strength.id])
        model.toggleAll()
        #expect(model.picked == [ride.id])
        model.toggle(swim.id)
        #expect(model.picked == [ride.id])
    }

    @Test func whatWasImportedLeavesTheList() async throws {
        let ride = found(.cycling, day: 1), walk = found(.walking, day: 2)
        reader.found = [ride, walk]
        reader.rates[ride.id] = HeartRate(average: 130, maximum: 150, parts: [])
        await model.load(into: context, runningID: nil)
        model.toggle(ride.id)
        await model.importPicked(into: context, runningID: nil)
        #expect(model.phase == .ready)
        #expect(model.outcome == HealthImporter.Outcome(created: 1))
        #expect(model.plan.rows.map(\.id) == [walk.id])
        #expect(model.picked.isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSession>()).map(\.heartRate?.average) == [130])
    }

    @Test func aLockedHealthIsSaid() async {
        reader.fails = true
        await model.load(into: context, runningID: nil)
        guard case .failed = model.phase else { Issue.record("says nothing"); return }
    }

    /// Locked halfway, it is all or nothing: a workout brought in without its
    /// heart rate would never get it.
    @Test func lockedMeanwhileNothingIsImported() async throws {
        let ride = found(.cycling, day: 1)
        reader.found = [ride]
        await model.load(into: context, runningID: nil)
        model.toggle(ride.id)
        reader.fails = true
        await model.importPicked(into: context, runningID: nil)
        guard case .failed = model.phase else { Issue.record("says nothing"); return }
        #expect(try context.fetch(FetchDescriptor<WorkoutSession>()).isEmpty)
    }

    @Test func theOutcomeInWords() {
        #expect(HealthImporter.Outcome(created: 1, updated: 2).text == "1 workout added, 2 workouts updated.")
        #expect(HealthImporter.Outcome(created: 3).text == "3 workouts added.")
    }
}
