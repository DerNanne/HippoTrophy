import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// One run after another, against the server in memory: what each of them
/// brings here and there, and what it does when something is in the way.
/// What holds whatever happens is in `SyncRunRandomTests`.
@MainActor
struct SyncRunTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    /// Two devices that hold the same: what the first one had.
    private func pair(_ prepare: (Device) throws -> Void = { _ in }) async throws -> (Device, Device) {
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        try prepare(one)
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        one.line.forgetRequests()
        other.line.forgetRequests()
        one.forgetReports()
        other.forgetReports()
        clock.advance()
        return (one, other)
    }

    private func expectSame(_ one: Device, _ other: Device, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let found = try DocumentApplierTests.differences(one.read(), other.read())
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))", sourceLocation: sourceLocation)
    }

    // MARK: The first time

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

    // MARK: One run after another

    @Test func aChangeReachesTheOtherDevice() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"

        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)

        #expect(try other.workouts[0].notes == "Slept badly")
        #expect(other.told.map(\.serverChanged) == [["workouts/\(try SyncID(one.workouts[0].id))"]])
        #expect(one.told.isEmpty, "nothing came here")
        #expect(server.revision == 2)
    }

    @Test func changesToDifferentRecordsMeet() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try one.workouts[0].notes = "Slept badly"
        try other.gyms[0].name = "South"

        for device in [one, other, one] { #expect(try await device.run.run() == .synced) }

        try expectSame(one, other)
        #expect(try one.gyms[0].name == "South")
        #expect(try one.workouts[0].notes == "Slept badly")
    }

    /// Of two changes to one record the later one stands, whoever comes to
    /// the server first.
    @Test(arguments: [true, false]) func theLaterOfTwoChangesStands(laterOneFirst: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Earlier"
        try one.run.stamp()
        clock.advance()
        try other.workouts[0].notes = "Later"
        try other.run.stamp()
        clock.advance()

        for device in laterOneFirst ? [other, one, other] : [one, other, one] { #expect(try await device.run.run() == .synced) }

        try expectSame(one, other)
        #expect(try one.workouts[0].notes == "Later")
        let conflict = DocumentMerge.Report.Conflict(record: "workouts/\(try SyncID(one.workouts[0].id))", winner: laterOneFirst ? .server : .own)
        #expect((laterOneFirst ? one : other).told.flatMap(\.conflicts) == [conflict])
    }

    @Test func withoutAChangeThereIsOneQuestionAndNoRevision() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addMachine("Leg Press", photo: 1) }
        for device in [one, other, one, other] {
            clock.advance()
            #expect(try await device.run.run() == .synced)
        }
        #expect(server.revision == 1)
        #expect(one.line.requests == [.fetch, .fetch])
        #expect(one.told.isEmpty && other.told.isEmpty)
    }

    @Test func aChangeTakenBackIsNone() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].name = "Evening"
        try one.run.stamp()
        #expect(try one.files.anchor()?.pending.count == 1)
        try one.workouts[0].name = "Morning"

        #expect(try await one.run.run() == .synced)
        #expect(server.revision == 1)
    }

    /// A new build brings a new catalog: that goes up once.
    @Test func aNewerBuildWritesItsCatalogOnce() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        one.build += 1
        try one.restart()
        for device in [one, other, one, other] { #expect(try await device.run.run() == .synced) }
        #expect(server.revision == 2)
        #expect(try server.content()?.catalog.writtenByBuild == one.build)
    }

    @Test func aPhotoTheServerHasIsNotSentAgain() async throws {
        let (one, _) = try await pair { $0.addMachine("Leg Press", photo: 1) }
        one.addMachine("Chest Press", photo: 1)
        one.addMachine("Row", photo: 2)
        #expect(try await one.run.run() == .synced)
        #expect(one.line.requests == [.fetch, .photos, .putPhoto(Device.hash(ofPhoto: 2)), .write])
    }

    /// The server names the photos it lacks, also one it once had.
    @Test func aPhotoTheServerLostIsSentAgain() async throws {
        let (one, _) = try await pair { $0.addMachine("Leg Press", photo: 1); try $0.addWorkout("Morning") }
        server.lose(photo: Device.hash(ofPhoto: 1))
        try one.workouts[0].notes = "Slept badly"
        #expect(try await one.run.run() == .synced)
        #expect(one.line.requests == [.fetch, .write, .putPhoto(Device.hash(ofPhoto: 1)), .write])
        #expect(server.storedPhotos.count == 1)
    }

    // MARK: Somebody else writes meanwhile

    @Test func whoComesSecondMergesAndWritesAgain() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try one.workouts[0].notes = "Slept badly"
        // The other's change arrives between this one's question and its write.
        let earlier = try #require(server.document)
        try other.gyms[0].name = "South"
        #expect(try await other.run.run() == .synced)
        let content = try #require(server.document)
        server.restore(earlier, revision: 1, asNewSet: false)
        var written = false
        one.line.before = { [server] in
            guard $0 == .write, !written else { return }
            written = true
            server.overwrite(with: content)
        }
        #expect(try await one.run.run() == .synced)
        #expect(one.line.requests.filter { $0 == .write }.count == 2)
        #expect(try server.content()?.gyms.values.map(\.name) == ["South"])
        #expect(try server.content()?.workouts.values.map(\.notes) == ["Slept badly"])
    }

    /// Someone who keeps writing: three rounds at once, then with a pause
    /// before each, and an end.
    @Test func whoNeverGetsToWriteTriesAgainLater() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"
        var number = 0
        one.line.before = { [server] in
            guard $0 == .write, var content = try server.content() else { return }
            number += 1
            content.gyms[SyncID(UUID())] = SyncDocument.Gym(name: "Gym \(number)", machines: [])
            try server.overwrite(with: content)
        }
        #expect(try await one.run.run() == .later)
        #expect(number == 6)
        #expect(one.pauses == 3)

        one.line.before = { _ in }
        #expect(try await one.run.run() == .synced)
        #expect(try server.content()?.workouts.values.map(\.notes) == ["Slept badly"])
        #expect(try one.gyms.count == 6)
    }

    /// The user goes on while a run waits for the server. What was changed
    /// during the fetch goes up with it, what was changed during the write
    /// with the next one; none of it is lost or undone.
    @Test func whatIsChangedDuringARunIsNotLost() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try other.gyms[0].name = "South"
        #expect(try await other.run.run() == .synced)
        try one.workouts[0].notes = "First"
        one.line.before = { [unowned one] in
            if $0 == .fetch { try one.workouts[0].notes = "During the fetch" }
            if $0 == .write {
                try one.workouts[0].notes = "During the write"
                try one.run.stamp()
            }
        }
        #expect(try await one.run.run() == .synced)
        #expect(try server.content()?.workouts.values.map(\.notes) == ["During the fetch"])
        #expect(try one.workouts[0].notes == "During the write")

        one.line.before = { _ in }
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
        #expect(try other.workouts[0].notes == "During the write")
        #expect(try other.gyms[0].name == "South")
    }

    @Test func twoRunsAtOnceAreOne() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        async let first = one.run.run()
        async let second = one.run.run()
        let outcomes = try await [first, second]
        #expect(outcomes.contains(.synced) && outcomes.contains(.alreadyRunning))
        #expect(try await one.run.run() == .synced)
    }

    // MARK: A workout is being trained

    @Test func whileTrainingNothingIsLookedAtOrAsked() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        let before = try one.files.anchor()
        one.isTraining = true
        try one.workouts[0].notes = "Half a workout"

        try one.run.stamp()
        #expect(try await one.run.run() == .resting)

        #expect(try one.files.anchor() == before)
        #expect(one.line.requests.isEmpty)
        one.isTraining = false
        #expect(try await one.run.run() == .synced)
        #expect(server.revision == 2)
    }

    /// Started during the fetch: what came is left for the next run.
    @Test func aWorkoutStartedDuringTheFetchIsLeftAlone() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try other.workouts[0].notes = "Slept badly"
        #expect(try await other.run.run() == .synced)
        one.line.after = { [unowned one] _ in one.isTraining = true }

        #expect(try await one.run.run() == .resting)
        #expect(try one.workouts[0].notes == "")

        one.line.after = { _ in }
        one.isTraining = false
        #expect(try await one.run.run() == .synced)
        #expect(try one.workouts[0].notes == "Slept badly")
    }

    /// Started while a photo goes up: the document stays here.
    @Test func aWorkoutStartedBeforeTheWriteHoldsItBack() async throws {
        let (one, _) = try await pair()
        one.addMachine("Leg Press", photo: 1)
        one.line.after = { [unowned one] in if case .putPhoto = $0 { one.isTraining = true } }
        #expect(try await one.run.run() == .resting)
        #expect(!one.line.requests.contains(.write))
        one.isTraining = false
        #expect(try await one.run.run() == .synced)
        #expect(try server.content()?.machines.count == 1)
    }

    // MARK: A lot would go

    private func many(_ device: Device) throws {
        for number in 1...6 { try device.addWorkout("Workout \(number)") }
        for number in 1...30 { device.addGym("Gym \(number)") }
    }

    @Test func deletingALotHereWaitsForAYesBeforeItReachesTheServer() async throws {
        let (one, other) = try await pair(many)
        let gone = try one.workouts.prefix(4).map { SyncRecord(.workouts, SyncID($0.id)) }
        for workout in try one.workouts.prefix(4) { one.context.delete(workout) }

        let deletions = DeletionBrake.Deletions(onServer: Set(gone))
        #expect(try await one.run.run() == .needsConfirmation(deletions))
        #expect(try await one.run.run() == .needsConfirmation(deletions))
        #expect(server.revision == 1)

        try one.run.confirm(deletions)
        try one.restart()
        #expect(try await one.run.run() == .synced)
        #expect(server.revision == 2)
        #expect(try one.files.anchor()?.confirmed == DeletionBrake.Deletions())

        // The other device asks for itself.
        let here = DeletionBrake.Deletions(here: Set(gone))
        #expect(try await other.run.run() == .needsConfirmation(here))
        #expect(try other.workouts.count == 6)
        try other.run.confirm(here)
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
    }

    /// The yes was to those that were shown.
    @Test func aYesDoesNotCoverWhatIsDeletedAfterIt() async throws {
        let (one, _) = try await pair(many)
        for gym in try one.gyms.prefix(21) { one.context.delete(gym) }
        guard case .needsConfirmation(let shown) = try await one.run.run() else {
            Issue.record("did not stop")
            return
        }
        #expect(shown.onServer.count == 21)
        try one.run.confirm(shown)
        for workout in try one.workouts { one.context.delete(workout) }
        guard case .needsConfirmation(let more) = try await one.run.run() else {
            Issue.record("did not stop")
            return
        }
        #expect(more.onServer.count == 27)
        #expect(server.revision == 1)
    }

    // MARK: The server is not what it was

    @Test func anotherSetOfDataIsTheUsersToChoose() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        let earlier = try #require(server.document)
        try one.workouts[0].notes = "Slept badly"
        #expect(try await one.run.run() == .synced)
        server.restore(earlier, revision: 7)

        #expect(try await one.run.run() == .needsChoice)
        #expect(try one.workouts[0].notes == "Slept badly")
        #expect(try await one.run.run(choosing: .device) == .synced)
        #expect(try server.content()?.workouts.values.map(\.notes) == ["Slept badly"])
        #expect(try one.files.anchor()?.datasetId == server.datasetId)
    }

    /// The same without a new id: the file itself was put back by hand.
    @Test func anEarlierCopyPutBackIsNotTakenForTheServersChange() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        let earlier = try #require(server.document)
        try one.workouts[0].notes = "Slept badly"
        #expect(try await one.run.run() == .synced)
        server.restore(earlier, revision: 1, asNewSet: false)

        #expect(try await one.run.run() == .needsChoice)
        #expect(try one.workouts[0].notes == "Slept badly")
    }

    /// A copy put back that is what this device knows: nothing to choose.
    @Test func theSameDocumentInAnotherSetGoesOn() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        server.restore(try #require(server.document), revision: server.revision)
        try one.workouts[0].notes = "Slept badly"

        #expect(try await one.run.run() == .synced)
        #expect(server.revision == 2)
        #expect(try one.files.anchor()?.datasetId == server.datasetId)
    }

    @Test func aNewerFormatAsksForAnUpdateAndLeavesAllAsItIs() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        let before = try one.read()
        server.overwrite(with: Data(#"{"syncFormat":4,"something":"new"}"#.utf8))
        #expect(try await one.run.run() == .needsUpdate)
        #expect(try one.read() == before)
        #expect(server.revision == 2)
    }

    /// Nobody writes a document that cannot be read: an error, not a reason
    /// to write over it.
    @Test func aDocumentThatCannotBeReadIsLeftThere() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        server.overwrite(with: Data("<html>".utf8))
        try one.workouts[0].notes = "Slept badly"
        await #expect(throws: SyncDocument.ReadError.unreadable) { try await one.run.run() }
        #expect(server.document == Data("<html>".utf8))
    }

    @Test func aBusyServerIsForLater() async throws {
        let (one, _) = try await pair()
        one.line.before = { _ in throw SyncServerError.busy(after: 5) }
        #expect(try await one.run.run() == .later)
    }

    @Test func aPhotoThatIsNotTheOneNamedIsNotTaken() async throws {
        let (one, other) = try await pair()
        one.addMachine("Leg Press", photo: 1)
        #expect(try await one.run.run() == .synced)
        let before = try other.read()
        other.line.photoInstead = Device.photo(2)
        await #expect(throws: SyncRun.Problem.wrongPhoto(Device.hash(ofPhoto: 1))) { try await other.run.run() }
        #expect(try other.read() == before)
        other.line.photoInstead = nil
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
    }

    // MARK: What stays out of the store

    @Test func withoutHealthDataMeasurementsAreLeftAloneOnBothSides() async throws {
        let (one, other) = try await pair {
            let workout = try $0.addWorkout("Morning")
            $0.measure(workout, average: 120)
        }
        // The other has its own measurement, and is not to say so.
        other.withHealthData = false
        let evening = try other.addWorkout("Evening")
        other.measure(evening, average: 140)
        try other.workouts.first { $0.name == "Morning" }?.notes = "Slept badly"
        #expect(try await other.run.run() == .synced)
        #expect(try server.content()?.measurements.values.map { $0.heartRate?.average } == [120])

        // What changes there does not come here …
        #expect(try await one.run.run() == .synced)
        one.measure(try #require(try one.workouts.first { $0.name == "Morning" }), average: 125)
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        #expect(try other.workouts.first { $0.name == "Morning" }?.heartRate?.average == 120)
        let revision = server.revision
        #expect(try await other.run.run() == .synced)
        #expect(server.revision == revision)

        // … until it may, and then the other way, too.
        other.withHealthData = true
        #expect(try await other.run.run() == .synced)
        #expect(try await one.run.run() == .synced)
        try expectSame(one, other)
        #expect(try Set(one.workouts.map { $0.heartRate?.average }) == [125, 140])
    }

    /// A workout deleted on a device without health data takes what was
    /// measured with it.
    @Test func aWorkoutDeletedWithoutHealthDataIsGoneAltogether() async throws {
        let (one, other) = try await pair {
            $0.measure(try $0.addWorkout("Morning"), average: 120)
            try $0.addWorkout("Evening")
        }
        other.withHealthData = false
        try other.context.delete(#require(try other.workouts.first { $0.name == "Morning" }))
        #expect(try await other.run.run() == .synced)
        #expect(try server.content()?.measurements.isEmpty == true)
        #expect(try await one.run.run() == .synced)
        try expectSame(one, other)
    }

    /// An exercise of a newer catalog: its setting waits, is not lost, and
    /// goes into the store with the update.
    @Test func aSettingOfAnUnknownExerciseWaitsForTheCatalog() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        var content = try #require(try server.content())
        content.catalogSettings["hover-press"] = SyncDocument.CatalogSetting(restSeconds: 75, photo: nil)
        try server.overwrite(with: content)

        for device in [one, other, one] { #expect(try await device.run.run() == .synced) }
        #expect(server.revision == 2)
        try one.workouts[0].notes = "Slept badly"
        #expect(try await one.run.run() == .synced)
        #expect(try server.content()?.catalogSettings["hover-press"]?.restSeconds == 75)

        let exercise = ExerciseDefinition(name: "Hover Press", orderIndex: 9999, catalogKey: "hover-press")
        one.context.insert(exercise)
        #expect(try await one.run.run() == .synced)
        #expect(exercise.restSeconds == 75)
        #expect(server.revision == 3)
    }

    // MARK: Broken off

    /// The answer to a write got lost: the next run finds its own document
    /// there, and writes none.
    @Test func aLostAnswerMakesNoSecondRevision() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"
        one.line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } }
        await #expect(throws: URLError.self) { try await one.run.run() }
        #expect(server.revision == 2)

        one.line.after = { _ in }
        #expect(try await one.run.run() == .synced)
        #expect(server.revision == 2)
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
        #expect(one.told.isEmpty)
    }

    /// What was sent and then undone before anybody heard whether it got
    /// there: the server has it, and it is this device's to take back.
    @Test(arguments: [true, false]) func whatIsTakenBackAfterALostAnswerStaysTakenBack(othersWrite: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        let evening = try one.addWorkout("Evening")
        try one.workouts.first { $0.name == "Morning" }?.notes = "Slept badly"
        let north = try #require(one.gyms.first)
        let id = north.id
        one.context.delete(north)
        one.line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } }
        await #expect(throws: URLError.self) { try await one.run.run() }
        one.line.after = { _ in }
        clock.advance()

        one.context.delete(evening)
        try one.workouts[0].notes = ""
        one.addGym("North", id: id)
        try one.run.stamp()
        #expect(try one.files.anchor()?.pending.isEmpty == true, "as the server last said it")
        if othersWrite {
            #expect(try await other.run.run() == .synced)
            other.addMachine("Leg Press")
            #expect(try await other.run.run() == .synced)
        }

        for device in [one, other, one] { #expect(try await device.run.run() == .synced) }
        try expectSame(one, other)
        #expect(try one.workouts.map(\.name) == ["Morning"])
        #expect(try one.workouts.map(\.notes) == [""])
        #expect(try one.gyms.map(\.name) == ["North"])
        #expect(try one.machines.count == (othersWrite ? 1 : 0))
    }

    /// Half a photo, left by whatever: it comes again.
    @Test func aPhotoSpoiltOnTheDeviceIsFetchedAgain() async throws {
        let (one, other) = try await pair()
        one.addMachine("Leg Press", photo: 1)
        #expect(try await one.run.run() == .synced)
        try other.files.keepPhoto(Data("spoilt".utf8), hash: Device.hash(ofPhoto: 1))
        #expect(try await other.run.run() == .synced)
        try expectSame(one, other)
        #expect(other.files.photo(Device.hash(ofPhoto: 1)) == nil, "it is in the store now")
    }

    /// No room to save what came. It stays in the context, and goes in with
    /// the next thing the user does; nobody loses anything, whether the app
    /// goes on or is quit.
    @Test(arguments: [true, false]) func aSaveThatFailsLosesNothing(goesOn: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); try $0.addWorkout("Evening"); $0.addGym("North") }
        for workout in try one.workouts { workout.notes = "From one" }
        one.context.delete(try #require(one.gyms.first))
        one.addMachine("Leg Press", photo: 1)
        #expect(try await one.run.run() == .synced)

        other.after = { [unowned other] in if $0 == .wroteStore { other.isFull = true } }
        await #expect(throws: Device.Full.self) { try await other.run.run() }
        await #expect(throws: Device.Full.self) { try await other.run.run() }
        #expect(try other.files.incoming() == nil)
        other.after = { _ in }
        clock.advance()
        if goesOn {
            other.isFull = false
            try other.workouts[0].notes += ", and the other"
        } else {
            try other.restart()
            #expect(try other.gyms.count == 1, "never saved")
        }

        for device in [other, one, other] { #expect(try await device.run.run() == .synced) }
        try expectSame(one, other)
        #expect(try one.gyms.isEmpty && one.machines.count == 1)
        #expect(try Set(one.workouts.map(\.notes)) == (goesOn ? ["From one", "From one, and the other"] : ["From one"]))
        #expect(server.revision == (goesOn ? 3 : 2))
    }

    /// An update in between reads the catalog under another build. That says
    /// nothing about whether the run got to the store.
    @Test(arguments: [SyncRun.Step.keptIncoming, .savedStore]) func anUpdateAfterABrokenRunDoesNotConfuseIt(at step: SyncRun.Step) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try other.workouts[0].notes = "Slept badly"
        #expect(try await other.run.run() == .synced)
        one.after = { if $0 == step { throw Device.Quit() } }
        await #expect(throws: Device.Quit.self) { try await one.run.run() }

        one.build += 1
        try one.restart()
        #expect(try one.workouts[0].notes == "Slept badly", "finished before anything else")
        #expect(try one.files.incoming() == nil)
        #expect(one.told.map(\.serverChanged.count) == [1])
        #expect(try await one.run.run() == .synced)
        #expect(try server.content()?.workouts.values.map(\.notes) == ["Slept badly"])
    }
}
