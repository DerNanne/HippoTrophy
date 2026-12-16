import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The user's no to a lot of deletions, and a device set up from another
/// one's backup.
@MainActor
struct SyncRunRefusalTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    /// Six workouts, one of them measured, on both.
    private func pair() async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock) { device in
            for number in 1...6 { try device.addWorkout("Workout \(number)") }
            device.measure(try device.workouts[0], average: 120)
            for number in 1...30 { device.addGym("Gym \(number)") }
        }
    }

    private func question(_ device: Device, sourceLocation: SourceLocation = #_sourceLocation) async throws -> DeletionBrake.Deletions {
        guard case .needsConfirmation(let question) = try await device.run.run() else {
            Issue.record("did not stop", sourceLocation: sourceLocation)
            return DeletionBrake.Deletions()
        }
        return question
    }

    @Test(arguments: [false, true]) func aNoBringsBackWhatWasDeletedHere(isQuit: Bool) async throws {
        let (one, other) = try await pair()
        let before = try one.read()
        let kept = try #require(try one.workouts.last)
        for workout in try one.workouts.prefix(4) { one.context.delete(workout) }
        kept.notes = "Slept badly"

        let question = try await question(one)
        #expect(question.onServer.count == 4 && question.here.isEmpty)
        try one.run.refuse(question)
        if isQuit { try one.restart() }
        #expect(try await one.run.run() == .synced)

        #expect(try one.workouts.count == 6)
        #expect(try one.read().measurements == before.measurements)
        #expect(server.revision == 2, "what else was changed goes up")
        #expect(try await other.run.run() == .synced)
        #expect(try other.workouts.count == 6)
        try Device.expectSame(one, other)
        #expect(try other.workouts.last?.notes == "Slept badly")
    }

    @Test func aNoToThemAndNothingElseIsNoRevision() async throws {
        let (one, _) = try await pair()
        let before = try one.read()
        for workout in try one.workouts { one.context.delete(workout) }
        try one.run.refuse(try await question(one))
        #expect(try await one.run.run() == .synced)
        #expect(try one.read() == before)
        #expect(server.revision == 1)
    }

    @Test(arguments: [false, true]) func aNoKeepsWhatWasDeletedElsewhere(changes: Bool) async throws {
        let (one, other) = try await pair()
        let before = try one.read()
        for workout in try other.workouts.prefix(4) { other.context.delete(workout) }
        try other.run.confirm(try await question(other))
        #expect(try await other.run.run() == .synced)
        clock.advance()

        let question = try await question(one)
        #expect(question.here.count == 4 && question.onServer.isEmpty)
        try one.run.refuse(question)
        if changes { try one.workouts[0].notes = "Slept badly" }
        try one.restart()
        if changes { try one.workouts[1].notes = "Slept well" }
        #expect(try await one.run.run() == .synced)

        #expect(try one.workouts.count == 6)
        #expect(try one.read().measurements == before.measurements)
        #expect(try await other.run.run() == .synced)
        #expect(try other.workouts.count == 6)
        try Device.expectSame(one, other)
        if changes { #expect(try other.workouts[1].notes == "Slept well") }
    }

    /// The other one deleted a gym, and meant it.
    @Test func theFewThatGoOnTheOtherSideAreNobodysQuestion() async throws {
        let (one, other) = try await pair()
        let gym = try #require(try other.gyms.first)
        let gone = SyncRecord(.gyms, SyncID(gym.id))
        other.context.delete(gym)
        #expect(try await other.run.run() == .synced)
        clock.advance()

        for workout in try one.workouts { one.context.delete(workout) }
        let question = try await question(one)
        #expect(question.onServer.count == 6 && question.here.isEmpty)
        try one.run.refuse(question)
        #expect(try await one.run.run() == .synced)
        #expect(try one.workouts.count == 6)
        #expect(try !one.read().holds(gone))
    }

    /// The server's own change to one of them is the one that stands.
    @Test func whatComesBackIsAsTheServerHasItByNow() async throws {
        let (one, other) = try await pair()
        for workout in try one.workouts { one.context.delete(workout) }
        let question = try await question(one)
        try other.workouts[0].notes = "From the other"
        #expect(try await other.run.run() == .synced)
        try one.run.refuse(question)
        #expect(try await one.run.run() == .synced)
        #expect(try one.workouts.map(\.notes).filter { !$0.isEmpty } == ["From the other"])
        try Device.expectSame(one, other)
    }

    /// What was sent and never answered is on the server all the same, and
    /// deleted there like the rest.
    @Test(arguments: [false, true]) func aNoAlsoHoldsForWhatThisDeviceNeverHeardArrived(isFirst: Bool) async throws {
        let one: Device
        if isFirst {
            one = try Device(on: server, clock: clock)
            for number in 1...6 { try one.addWorkout("Workout \(number)") }
        } else {
            (one, _) = try await pair()
            try one.addWorkout("Evening")
        }
        try one.workouts[0].notes = "Slept badly"
        try await one.runLosingTheAnswer()
        clock.advance()
        let before = try one.read()
        for workout in try one.workouts { one.context.delete(workout) }

        let question = try await question(one)
        #expect(question.onServer.count == before.workouts.count)
        guard case .deletions(_, _, let list) = one.run.question else {
            Issue.record("asks nothing")
            return
        }
        #expect(list.count == before.workouts.count, "each of them by name")
        try one.run.refuse(question)
        #expect(one.run.question == nil)
        #expect(try await one.run.run() == .synced)
        let kept = try one.read()
        #expect(kept.workouts == before.workouts && kept.measurements == before.measurements)
        #expect(try server.content()?.workouts == before.workouts)
    }

    /// The gym is a record, and which gym a workout was at is in the workout:
    /// that was changed, and not deleted.
    @Test func aGymThatComesBackIsNoLongerTheOneOfItsWorkouts() async throws {
        let (one, _) = try await Device.pair(on: server, clock: clock) { device in
            for number in 1...6 { device.addGym("Gym \(number)") }
            try device.addWorkout("Morning").gym = device.gyms[0]
        }
        for gym in try one.gyms { one.context.delete(gym) }
        try one.run.refuse(try await question(one))
        #expect(try await one.run.run() == .synced)
        #expect(try one.gyms.count == 6)
        #expect(try one.workouts[0].gym == nil)
    }

    // MARK: Set up from a backup

    /// The old iPhone stays in use, and the new one has all of its files.
    @Test func aDeviceFromTheBackupOfAnotherIsAnother() async throws {
        let one = try Device(on: server, clock: clock)
        try one.addWorkout("Morning")
        #expect(try await one.run.run() == .synced)
        let new = try Device(fromBackupOf: one)
        #expect(try await new.run.run() == .synced)
        #expect(server.revision == 1, "another name alone is no news")
        clock.advance()

        // The old one's answer gets lost, and the new one writes after it.
        let evening = try one.addWorkout("Evening")
        try await one.runLosingTheAnswer()
        try new.addWorkout("Noon")
        #expect(try await new.run.run() == .synced)
        #expect(try new.workouts.count == 3)
        #expect(try server.content()?.writes.count == 2)

        one.context.delete(evening)
        #expect(try await one.run.run() == .synced)
        #expect(try await new.run.run() == .synced)
        #expect(try one.workouts.map(\.name).sorted() == ["Morning", "Noon"], "what was deleted does not come back")
        try Device.expectSame(one, new)
    }

    @Test func theNewOneDoesNotTakeTheOldOnesWriteForItsOwn() async throws {
        let one = try Device(on: server, clock: clock)
        try one.addWorkout("Morning")
        #expect(try await one.run.run() == .synced)
        try one.addWorkout("Evening")
        try await one.runLosingTheAnswer()
        #expect(try one.files.anchor()?.sent.count == 1)

        let new = try Device(fromBackupOf: one)
        try new.run.stamp()
        let anchor = try #require(try new.files.anchor())
        #expect(try anchor.sent.isEmpty && anchor.device != one.files.anchor()?.device)
        #expect(try await new.run.run() == .synced)
        #expect(try await one.run.run() == .synced)
        #expect(try new.workouts.count == 2)
        try Device.expectSame(one, new)
        #expect(server.revision == 2)
    }
}
