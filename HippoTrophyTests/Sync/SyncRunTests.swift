import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// One run after another, against the server in memory: what each of them
/// brings here and there, and what it does when something is in the way.
/// The first of all is in `SyncRunFirstTimeTests`, what becomes of one that
/// does not get to its end in `SyncRunBrokenOffTests`, and what holds
/// whatever happens in `SyncRunRandomTests`.
@MainActor
struct SyncRunTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    private func pair(_ prepare: (Device) throws -> Void = { _ in }) async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock, prepare)
    }

    private func expectSame(_ one: Device, _ other: Device, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try Device.expectSame(one, other, sourceLocation: sourceLocation)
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
}
