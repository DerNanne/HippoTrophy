import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// A device and a server that have never met: who gives what to whom, and
/// when the user is asked.
@MainActor
struct SyncRunFirstTimeTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    private func pair(_ prepare: (Device) throws -> Void = { _ in }) async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock, prepare)
    }

    private func expectSame(_ one: Device, _ other: Device, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Device.expectSame(one, other, sourceLocation: sourceLocation)
    }

    @Test func theFirstDeviceGivesTheServerWhatItHas() async throws {
        let device = try Device(on: server, clock: clock)
        try device.addWorkout("Morning")
        device.addMachine("Leg Press", photo: 1)

        #expect(try await device.run.run() == .synced)

        #expect(server.revision == 1)
        let content = try #require(try server.content())
        #expect(try content.records(differingFrom: device.read()).isEmpty)
        #expect(content.stamps.workouts.values.allSatisfy { $0 == clock.now })
        #expect(content.stamps.workouts.count == 1)
        #expect(server.storedPhotos == [Device.hash(ofPhoto: 1): Device.photo(1)])
    }

    @Test func anEmptyDeviceTakesWhatTheServerHas() async throws {
        let (one, other) = try await pair {
            try $0.addWorkout("Morning")
            $0.addMachine("Leg Press", photo: 1)
        }
        try expectSame(one, other)
        #expect(try other.machines.first?.photo?.data == Device.photo(1))
        #expect(server.revision == 1, "taking it gives the server nothing new")
    }

    @Test func aServerWithNothingOfTheUsersGetsWhatTheDeviceHas() async throws {
        let (one, _) = try await pair()
        #expect(server.revision == 1)
        let third = try Device(on: server, clock: clock)
        try third.addWorkout("Morning")

        #expect(try await third.run.run() == .synced)
        #expect(try await one.run.run() == .synced)
        try expectSame(one, third)
        #expect(try one.workouts.count == 1)
    }

    private func twoWithData() async throws -> (Device, Device) {
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        try one.addWorkout("Morning")
        one.addGym("North")
        #expect(try await one.run.run() == .synced)
        clock.advance()
        for number in 1...7 { try other.addWorkout("Evening \(number)") }
        return (one, other)
    }

    @Test func whereBothHaveDataNothingHappensUntilTheUserChooses() async throws {
        let (_, other) = try await twoWithData()
        let (before, kept) = (try other.read(), server.document)

        #expect(try await other.run.run() == .needsChoice)
        #expect(try await other.run.run() == .needsChoice)
        #expect(try other.read() == before)
        #expect(server.document == kept)
        #expect(try other.files.anchor() == nil)
    }

    /// The choice is the confirmation: the brake does not ask again.
    @Test func theServersDataTakeThePlaceOfTheDevices() async throws {
        let (one, other) = try await twoWithData()

        #expect(try await other.run.run(choosing: .server) == .synced)

        try expectSame(one, other)
        #expect(try other.workouts.map(\.name) == ["Morning"])
        #expect(server.revision == 1)
    }

    @Test func theDevicesDataTakeThePlaceOfTheServers() async throws {
        let (one, other) = try await twoWithData()
        let before = try other.read()

        #expect(try await other.run.run(choosing: .device) == .synced)

        #expect(try other.read() == before)
        #expect(server.revision == 2)
        #expect(try await one.run.run() == .synced)
        try expectSame(one, other)
        #expect(try server.content()?.records(differingFrom: before).isEmpty == true)
    }

    /// The choice is a yes to what it deletes, on either side, and to
    /// nothing after that.
    @Test(arguments: [SyncAnchor.Choice.server, .device], [true, false])
    func theYesOfAChoiceIsForThatChoiceAlone(choice: SyncAnchor.Choice, losesAnswer: Bool) async throws {
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        for number in 1...30 { try one.addWorkout("Morning \(number)") }
        for number in 1...30 { try other.addWorkout("Evening \(number)") }
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .needsChoice)
        if losesAnswer && choice == .device {
            other.line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } }
            await #expect(throws: URLError.self) { try await other.run.run(choosing: choice) }
            other.line.after = { _ in }
            #expect(try await other.run.run() == .synced)
        } else {
            #expect(try await other.run.run(choosing: choice) == .synced)
        }
        #expect(try Set(other.workouts.map { String($0.name.prefix(7)) }) == [choice == .server ? "Morning" : "Evening"])
        #expect(try server.content()?.workouts.count == 30)
        #expect(try other.files.anchor()?.confirmed == DeletionBrake.Deletions())

        // Days later something goes wrong.
        for workout in try other.workouts { other.context.delete(workout) }
        guard case .needsConfirmation = try await other.run.run() else { Issue.record("nobody asked"); return }
        #expect(try server.content()?.workouts.count == 30)
    }

    /// The same data on both sides, so that nothing is written: the yes is
    /// used up all the same.
    @Test func aChoiceThatChangesNothingLeavesNoYes() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        server.restore(try #require(server.document), revision: 9)
        #expect(try await one.run.run() == .needsChoice)
        #expect(try await one.run.run(choosing: .device) == .synced)
        #expect(server.revision == 9)
        #expect(try one.files.anchor()?.confirmed == DeletionBrake.Deletions())
    }

    /// A device set up from an old copy of itself still has a gym, a machine
    /// and an exercise that went into others since, which may be gone by now.
    /// Its data stand, as it has them, under the ids they went to.
    @Test(arguments: [false, true]) func whatWentElsewhereSinceGoesThereForTheDevicesData(isGone: Bool) async throws {
        let one = try Device(on: server, clock: clock)
        let workout = try one.addWorkout("Morning")
        let (gym, press, curl) = (one.addGym("Home"), one.addMachine("Leg Press", photo: 1), try one.addExercise("Curl"))
        gym.machines = [press]
        curl.restSeconds = 120
        curl.setPhoto(Device.photo(2), in: one.context)
        workout.gym = gym
        try one.addEntry(of: curl, to: workout, reps: [5])
        workout.exercises.last?.machine = press
        try one.save()
        let before = try one.read()

        var there = SyncDocument()
        let (newGym, newPress, newCurl) = (SyncID(UUID()), SyncID(UUID()), SyncID(UUID()))
        if !isGone {
            there.gyms[newGym] = SyncDocument.Gym(name: "Elsewhere", machines: [])
            there.machines[newPress] = SyncDocument.Machine(name: "Press", photo: nil)
            there.exercises[newCurl] = before.exercises[SyncID(curl.id)]
            there.exercises[newCurl]?.restSeconds = nil
            there.exercises[newCurl]?.photo = nil
        }
        there.redirects.gyms[SyncID(gym.id)] = newGym
        there.redirects.machines[SyncID(press.id)] = newPress
        there.redirects.exercises[SyncID(curl.id)] = SyncDocument.ExerciseRedirect(into: .own(newCurl), fields: [])
        there.workouts[SyncID(UUID())] = before.workouts.values.first.map {
            var workout = $0
            (workout.gym, workout.exercises) = (nil, [])
            return workout
        }
        try server.overwrite(with: there)

        #expect(try await one.run.run(choosing: .device) == .synced)
        #expect(try one.workouts.map(\.name) == ["Morning"])
        #expect(try one.workouts[0].gym?.id == newGym.uuid)
        #expect(try one.gyms.map(\.id) == [newGym.uuid] && one.gyms.map(\.name) == ["Home"])
        #expect(try one.gyms[0].machines.map(\.id) == [newPress.uuid])
        #expect(try one.machines.map(\.name) == ["Leg Press"] && one.machines.map { $0.photo?.data } == [Device.photo(1)])
        #expect(try one.ownExercises.map(\.id) == [newCurl.uuid] && one.ownExercises.map(\.restSeconds) == [120])
        #expect(try one.ownExercises.map { $0.photo?.data } == [Device.photo(2)])
        let entry = try one.read().workouts.values.first?.exercises.last
        #expect(entry?.exercise == .own(newCurl) && entry?.machine == newPress)
        #expect(try server.content()?.records(differingFrom: one.read()).isEmpty == true)
    }

    /// The server's document has an entry nobody knows the name of, so it
    /// cannot be merged. That is no choice made: the next run asks again.
    @Test func aChoiceThatCannotBeCarriedOutIsNone() async throws {
        let (one, other) = try await twoWithData()
        var broken = try #require(try server.content())
        let id = try #require(broken.workouts.keys.sorted().first)
        let whole = broken
        broken.workouts[id]?.exercises[0].exercise = .own(SyncID(UUID()))
        broken.workouts[id]?.exercises[0].name = nil
        try server.overwrite(with: broken)
        let before = try other.read()
        await #expect(throws: DocumentMerge.Problem.self) { try await other.run.run(choosing: .server) }
        #expect(try other.files.anchor() == nil)
        #expect(try other.read() == before)

        try server.overwrite(with: whole)
        #expect(try await other.run.run() == .needsChoice)
        #expect(try await other.run.run(choosing: .server) == .synced)
        #expect(try await one.run.run() == .synced)
        try expectSame(one, other)
    }

    /// The choice stands, whatever happens to the run it was made for.
    @Test func aChoiceIsNotAskedForAgainWhenTheRunIsBrokenOff() async throws {
        let (one, other) = try await twoWithData()
        one.addMachine("Leg Press", photo: 1)
        #expect(try await one.run.run() == .synced)
        other.line.before = { if case .photo = $0 { throw URLError(.timedOut) } }

        await #expect(throws: URLError.self) { try await other.run.run(choosing: .server) }
        #expect(try other.workouts.count == 7, "not touched before all photos are there")

        other.line.before = { _ in }
        try other.restart()
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
    }

    /// The first document got lost on the way, and another device was
    /// quicker.
    @Test func whoComesSecondToAnEmptyServerIsAsked() async throws {
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        try one.addWorkout("Morning")
        try other.addWorkout("Evening")
        one.line.before = { if $0 == .write { throw URLError(.timedOut) } }
        await #expect(throws: URLError.self) { try await one.run.run() }
        one.line.before = { _ in }
        #expect(try await other.run.run() == .synced)

        #expect(try await one.run.run() == .needsChoice)
        #expect(try one.workouts.map(\.name) == ["Morning"])
    }

    /// The same, but it was the answer that got lost.
    @Test func aFirstDocumentWithoutAnAnswerIsStillOnesOwn() async throws {
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        try one.addWorkout("Morning")
        one.line.after = { if $0 == .write { throw URLError(.timedOut) } }
        await #expect(throws: URLError.self) { try await one.run.run() }
        one.line.after = { _ in }
        #expect(try await other.run.run() == .synced)
        other.addGym("North")
        #expect(try await other.run.run() == .synced)

        #expect(try await one.run.run() == .synced)
        try expectSame(one, other)
        #expect(server.revision == 2)
    }
}
