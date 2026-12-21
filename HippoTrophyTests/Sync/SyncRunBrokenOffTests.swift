import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Runs that do not get to their end: an answer gets lost, a save fails, the
/// app is quit — and the user and the other device go on all the same.
@MainActor
struct SyncRunBrokenOffTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    private func pair(_ prepare: (Device) throws -> Void = { _ in }) async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock, prepare)
    }

    private func sync(_ devices: Device..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for device in devices {
            #expect(try await device.run.run() == .synced, sourceLocation: sourceLocation)
        }
    }

    // MARK: A lost answer

    /// The next run finds its own document there, and writes none.
    @Test func aLostAnswerMakesNoSecondRevision() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"
        try await one.runLosingTheAnswer()
        #expect(server.revision == 2)

        try await sync(one)
        #expect(server.revision == 2)
        try await sync(other)
        try Device.expectSame(one, other)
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
        try await one.runLosingTheAnswer()
        clock.advance()

        one.context.delete(evening)
        try one.workouts[0].notes = ""
        one.addGym("North", id: id)
        try one.run.stamp()
        #expect(try one.files.anchor()?.pending.isEmpty == true, "as the server last said it")
        if othersWrite {
            try await sync(other)
            other.addMachine("Leg Press")
            try await sync(other)
        }

        try await sync(one, other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.name) == ["Morning"])
        #expect(try one.workouts.map(\.notes) == [""])
        #expect(try one.gyms.map(\.name) == ["North"])
        #expect(try one.machines.count == (othersWrite ? 1 : 0))
    }

    /// Another device got what was sent and undid it. That was done to what
    /// this one had sent, though this one never heard that it got there.
    @Test func whatAnotherUndoesAfterALostAnswerStaysUndone() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"
        try one.addWorkout("Evening")
        try await one.runLosingTheAnswer()
        clock.advance()
        try await sync(other)
        other.context.delete(try #require(other.workouts.first { $0.name == "Evening" }))
        try other.workouts.first { $0.name == "Morning" }?.notes = ""
        try await sync(other)

        try await sync(one, other)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.name) == ["Morning"])
        #expect(try one.workouts.map(\.notes) == [""])
    }

    /// The other one's clock is behind. Its change came after all the same:
    /// it was made to what this device had sent.
    @Test(arguments: [false, true]) func aClockBehindUndoesNothing(losesAnswer: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        clock.advance(600)
        try one.workouts[0].notes = "First"
        if losesAnswer { try await one.runLosingTheAnswer() } else { try await sync(one) }
        clock.advance(-120)
        try await sync(other)
        try other.workouts[0].notes = "First, and second"
        try await sync(other)
        clock.advance(300)

        try await sync(one, other)
        try Device.expectSame(one, other)
        #expect(try one.workouts[0].notes == "First, and second")
    }

    /// Given up here, on its way still: it gets there when this device has
    /// other news already, just before that.
    @Test func aWriteThatArrivesLateIsKnownAsThisDevices() async throws {
        let (one, other) = try await pair()
        let evening = try one.addWorkout("Evening")
        one.line.before = { if $0 == .write { throw URLError(.timedOut) } }
        await #expect(throws: URLError.self) { try await one.run.run() }
        let late = try #require(try one.files.anchor()?.own)
        one.context.delete(evening)
        one.addGym("North")
        var isThere = false
        one.line.before = { [server] in
            guard $0 == .write, !isThere else { return }
            isThere = true
            try server.overwrite(with: late)
        }

        try await sync(one, other)
        #expect(isThere)
        try Device.expectSame(one, other)
        #expect(try one.workouts.isEmpty)
        #expect(try one.gyms.count == 1)
    }

    /// Three writes nobody answered; one of them gets there late, whichever,
    /// and the other device goes on with it, or takes something back.
    @Test(arguments: [1, 2, 3], [false, true]) func anyOfSeveralUnansweredWritesMayArrive(which: Int, undoes: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        func morning(_ device: Device) throws -> WorkoutSession { try #require(try device.workouts.first { $0.name == "Morning" }) }
        one.line.before = { if $0 == .write { throw URLError(.timedOut) } }
        var late: [SyncDocument] = []
        for (number, notes) in ["A", "B", "C"].enumerated() {
            try morning(one).notes = notes
            if number == 0 { try one.addWorkout("Evening") }
            if number == 1 { one.context.delete(try #require(one.workouts.first { $0.name == "Evening" })) }
            if number == 2 { one.addGym("North") }
            await #expect(throws: URLError.self) { try await one.run.run() }
            late.append(try #require(try one.files.anchor()?.own))
            clock.advance()
        }
        try server.overwrite(with: late[which - 1])
        try await sync(other)
        other.addMachine("Leg Press")
        if undoes { try morning(other).notes = "" }
        try await sync(other)
        clock.advance()

        one.line.before = { _ in }
        try await sync(one, other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.name) == ["Morning"])
        #expect(try one.workouts.map(\.notes) == [undoes ? "" : "C"])
        #expect(try one.gyms.count == 1 && one.machines.count == 1)
    }

    // MARK: Photos

    /// Two machines of one name are made one, and so are two exercises. The
    /// photo goes to the one that stays, and only this device has it.
    @Test func aPhotoNobodySentYetGoesWithWhatItWasOn() async throws {
        var random = SyncTestRandom(seed: 1)
        let ids = (0..<4).map { _ in random.uuid() }.sorted { SyncID($0) < SyncID($1) }
        let (one, other) = try await pair()
        one.addMachine("Leg Press", id: ids[0])
        try one.addExercise("Curl", id: ids[1])
        try await sync(one)
        other.addMachine("Leg Press", id: ids[2], photo: 8)
        try other.addExercise("Curl", id: ids[3]).setPhoto(Device.photo(9), in: other.context)

        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.machines.map { $0.photo?.data } == [Device.photo(8)])
        #expect(try one.ownExercises.map { $0.photo?.data } == [Device.photo(9)])
    }

    /// Half a photo, left by whatever: it comes again.
    @Test func aPhotoSpoiltOnTheDeviceIsFetchedAgain() async throws {
        let (one, other) = try await pair()
        one.addMachine("Leg Press", photo: 1)
        try await sync(one)
        try other.files.keepPhoto(Data("spoilt".utf8), hash: Device.hash(ofPhoto: 1), on: .coming)
        try await sync(other)
        try Device.expectSame(one, other)
        #expect(other.files.photo(Device.hash(ofPhoto: 1), on: .coming) == nil, "it is in the store now")
    }

    @Test func photosWaitOnceAWorkoutHasBegun() async throws {
        let (one, other) = try await pair()
        for number in 1...5 { one.addMachine("Machine \(number)", photo: number) }
        one.line.before = { [unowned one] in if case .putPhoto = $0 { one.isTraining = true } }
        #expect(try await one.run.run() == .resting)
        #expect(server.storedPhotos.count == 1)
        one.line.before = { _ in }
        one.isTraining = false
        try await sync(one)

        other.line.before = { [unowned other] in if case .photo = $0 { other.isTraining = true } }
        #expect(try await other.run.run() == .resting)
        let asked = other.line.requests.filter { if case .photo = $0 { true } else { false } }
        #expect(asked.count == 1)
        other.line.before = { _ in }
        other.isTraining = false
        try await sync(other)
        try Device.expectSame(one, other)
    }

    // MARK: The first download

    /// A new device, and a workout on it before everything has come.
    @Test(arguments: [true, false]) func whatIsMadeDuringTheFirstDownloadStays(breaksOff: Bool) async throws {
        let one = try Device(on: server, clock: clock)
        for number in 1...30 { try one.addWorkout("Workout \(number)") }
        one.addMachine("Leg Press", photo: 1)
        try await sync(one)

        let new = try Device(on: server, clock: clock)
        new.line.before = { [unowned new] in
            guard case .photo = $0 else { return }
            if breaksOff { throw URLError(.timedOut) }
            try new.addWorkout("On the new one")
        }
        if breaksOff {
            await #expect(throws: URLError.self) { try await new.run.run() }
            try new.addWorkout("On the new one")
            new.line.before = { _ in }
        }
        try await sync(new, one)
        try Device.expectSame(one, new)
        #expect(try one.workouts.count == 31)
    }

    // MARK: A save that fails

    /// No room to save what came. It stays in the context, and goes in with
    /// the next thing the user does; nobody loses anything, whether the app
    /// goes on or is quit.
    @Test(arguments: [true, false]) func aSaveThatFailsLosesNothing(goesOn: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); try $0.addWorkout("Evening"); $0.addGym("North") }
        for workout in try one.workouts { workout.notes = "From one" }
        one.context.delete(try #require(one.gyms.first))
        one.addMachine("Leg Press", photo: 1)
        try await sync(one)

        other.after = { [unowned other] in if $0 == .wroteStore { other.isFull = true } }
        await #expect(throws: Device.Full.self) { try await other.run.run() }
        await #expect(throws: Device.Full.self) { try await other.run.run() }
        other.after = { _ in }
        clock.advance()
        if goesOn {
            other.isFull = false
            try other.workouts[0].notes += ", and the other"
        } else {
            try other.restart()
        }

        try await sync(other, one, other)
        try Device.expectSame(one, other)
        #expect(try one.gyms.isEmpty && one.machines.count == 1)
        #expect(try Set(one.workouts.map(\.notes)) == (goesOn ? ["From one", "From one, and the other"] : ["From one"]))
        #expect(server.revision == (goesOn ? 3 : 2))
        #expect(try other.files.next() == nil)
    }

    /// What came and could not be saved is still the other one's, not a
    /// change made here — or it would win over what the other does next.
    @Test(arguments: [true, false]) func whatCameAndWasSavedLateIsNoChangeMadeHere(deletes: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "First"
        let evening = try one.addWorkout("Evening")
        try await sync(one)
        other.after = { [unowned other] in if $0 == .wroteStore { other.isFull = true } }
        await #expect(throws: Device.Full.self) { try await other.run.run() }
        other.after = { _ in }
        other.isFull = false
        clock.advance()

        if deletes { one.context.delete(evening) } else { evening.notes = "Second" }
        try await sync(one)
        clock.advance()
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.notes).sorted() == (deletes ? ["First"] : ["First", "Second"]))
        #expect(server.revision == 3)
    }

    private func failToSave(_ device: Device) async throws {
        device.after = { [unowned device] in if $0 == .wroteStore { device.isFull = true } }
        await #expect(throws: Device.Full.self) { try await device.run.run() }
        device.after = { _ in }
        device.isFull = false
        clock.advance()
    }

    /// The app rolls back where a save of its own fails, and what the sync
    /// could not save goes with it. Nobody undid it.
    @Test func aRollbackAfterASaveThatFailedUndoesNothing() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try one.workouts[0].notes = "From one"
        one.context.delete(try #require(one.gyms.first))
        try one.addWorkout("Evening")
        try await sync(one)
        try await failToSave(other)
        other.context.rollback()

        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.name).sorted() == ["Evening", "Morning"])
        #expect(try one.workouts.map(\.notes).sorted() == ["", "From one"])
        #expect(try one.gyms.isEmpty)
        #expect(server.revision == 2)
        #expect(other.told.map(\.serverCreated.count) == [1], "told once")
    }

    /// Gone for good would be better, but it cannot be told from one that a
    /// rollback took away.
    @Test func whatIsDeletedAfterASaveThatFailedComesOnceMore() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.addWorkout("Evening")
        try one.workouts.first { $0.name == "Morning" }?.notes = "From one"
        try await sync(one)
        try await failToSave(other)
        other.context.delete(try #require(other.workouts.first { $0.name == "Evening" }))
        try await sync(other)
        #expect(try other.workouts.count == 2)
        other.context.delete(try #require(other.workouts.first { $0.name == "Evening" }))
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.name) == ["Morning"])
    }

    enum Break: CaseIterable {
        case none, quitsBeforeTheStore, quitsAfterIt, cannotSave
    }

    private func run(_ device: Device, _ breaks: Break) async throws {
        switch breaks {
        case .none: try await sync(device)
        case .cannotSave: try await failToSave(device)
        case .quitsBeforeTheStore, .quitsAfterIt:
            device.after = { if $0 == (breaks == .quitsAfterIt ? .savedStore : .keptNext) { throw Device.Quit() } }
            await #expect(throws: Device.Quit.self) { try await device.run.run() }
            device.after = { _ in }
        }
    }

    /// Two lefts, and a right beside the second: the other store numbers the
    /// sides each for itself, and reads them in another order.
    private func addWithAGap(_ device: Device) throws {
        let workout = try device.addWorkout("Morning", reps: [])
        let entry = try #require(workout.exercises.first)
        for (number, side) in [(1, "left"), (2, "left"), (2, "right")] {
            device.context.insert(SetEntry(setNumber: number, sideRawValue: side, exercise: entry))
        }
    }

    /// What the store spells its own way is no change, wherever the run that
    /// brought it was broken off: not written back, and not in the way of
    /// what others do next.
    @Test(arguments: Break.allCases, [true, false]) func anotherSpellingIsNoChange(breaks: Break, othersGoOn: Bool) async throws {
        let (one, other) = try await pair()
        try addWithAGap(one)
        try await sync(one)
        let before = try #require(try server.content())
        try await run(other, breaks)
        clock.advance()
        if othersGoOn {
            try one.workouts[0].notes = "Slept badly"
            try await sync(one)
            clock.advance()
        }
        if breaks == .quitsBeforeTheStore || breaks == .quitsAfterIt { try other.restart() }
        try await sync(other)
        #expect(try other.read().workouts.values.map(\.exercises) != before.workouts.values.map(\.exercises), "or this tests nothing")
        try await sync(one)
        #expect(try server.content()?.workouts.values.map(\.exercises) == before.workouts.values.map(\.exercises))
        #expect(try one.workouts[0].notes == (othersGoOn ? "Slept badly" : ""))
        #expect(server.revision == (othersGoOn ? 3 : 2))
    }

    /// And what came that way is taken back as it came: how the store spells
    /// it is no change of the user's since.
    @Test func whatTheStoreSpellsItsOwnWayCanBeTakenBack() async throws {
        let (one, other) = try await pair()
        try addWithAGap(one)
        try await sync(one, other)
        let item = try #require(other.run.notice?.items.first)
        #expect(item.change == .added && !item.isOvertaken)
        let undo = try #require(try await other.run.undo(item.id))
        #expect(undo.overtaken.isEmpty)
        #expect(try other.workouts.isEmpty)
    }

    /// An own exercise of the other's that is the catalog's here is not in
    /// what the store reads as. That does not delete it.
    @Test(arguments: Break.allCases) func anExerciseTheCatalogHasHereStaysTheOthers(breaks: Break) async throws {
        let (one, other) = try await pair()
        let id = UUID()
        let adopted = ExerciseDefinition(name: "Hover Press", orderIndex: 9999, catalogKey: "hover-press")
        adopted.id = id
        other.context.insert(adopted)
        try await sync(other)
        try one.addExercise("Hover Press", id: id)
        try one.addWorkout("Morning")
        try await sync(one)
        try await run(other, breaks)
        if breaks == .quitsBeforeTheStore || breaks == .quitsAfterIt { try other.restart() }
        try await sync(other, one)
        #expect(try server.content()?.exercises.count == 1)
        #expect(try one.ownExercises.count == 1)
    }

    /// The run was to make two gyms one, and did not get to it; until the
    /// next one a workout is added at the one that goes.
    @Test func aWorkoutAtAGymThatIsFoldedLaterKeepsIt() async throws {
        var random = SyncTestRandom(seed: 2)
        let ids = (0..<2).map { _ in random.uuid() }.sorted { SyncID($0) < SyncID($1) }
        let (one, other) = try await pair()
        one.addGym("Home", id: ids[0])
        try await sync(one)
        let gym = other.addGym("Home", id: ids[1])
        try other.addWorkout("Morning").gym = gym
        try await run(other, .quitsBeforeTheStore)
        try other.lockFiles(true)
        #expect(throws: (any Error).self) { try other.restart() }
        try other.lockFiles(false)
        clock.advance()
        try other.addWorkout("Evening").gym = try #require(other.gyms.first)
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.gyms.count == 1)
        #expect(try one.workouts.map { $0.gym?.name } == ["Home", "Home"])
    }

    /// The run did not get to the store, and before anybody looked the user
    /// deleted the very gym the other one had. So part of what was to come
    /// is there; the rest still has to, also after another restart.
    @Test func whatHasNotComeYetIsRememberedAcrossARestart() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try one.workouts[0].notes = "From one"
        one.context.delete(try #require(one.gyms.first))
        try await sync(one)
        try await run(other, .quitsBeforeTheStore)
        try other.lockFiles(true)
        #expect(throws: (any Error).self) { try other.restart() }
        try other.lockFiles(false)
        clock.advance()
        other.context.delete(try #require(other.gyms.first))
        try other.run.stamp()
        #expect(try other.files.anchor()?.withheld.map(\.kind) == [.workouts])

        try other.restart()
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.notes) == ["From one"])
        #expect(try one.gyms.isEmpty)
        #expect(server.revision == 2)
    }

    /// The server has it, and the anchor that says so could not be written.
    /// The next run writes it, though nothing else has changed.
    @Test func anAnchorThatCouldNotBeWrittenIsWrittenLater() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "Slept badly"
        one.after = { [unowned one] in if $0 == .sentDocument { try one.lockFiles(true) } }
        await #expect(throws: (any Error).self) { try await one.run.run() }
        one.after = { _ in }
        try one.lockFiles(false)
        #expect(try one.files.anchor()?.etag?.hasPrefix("1-") == true)
        try await sync(one)
        #expect(try one.files.anchor()?.etag?.hasPrefix("2-") == true)
        #expect(server.revision == 2)
    }

    /// The store has what came, the anchor could not be written. What the
    /// user then does to the same records is the user's.
    @Test(arguments: [true, false]) func whatIsDoneBeforeTheAnchorIsWrittenStands(isQuit: Bool) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); $0.addGym("North") }
        try one.workouts[0].notes = "From one"
        one.addGym("South")
        try await sync(one)
        other.after = { [unowned other] in if $0 == .savedStore { try other.lockFiles(true) } }
        await #expect(throws: POSIXError.self) { try await other.run.run() }
        other.after = { _ in }
        try other.lockFiles(false)
        clock.advance()

        try other.workouts[0].notes += ", and the other"
        // After a restart nobody can tell that from one that had not come.
        if !isQuit { other.context.delete(try #require(other.gyms.first { $0.name == "South" })) }
        other.addMachine("Leg Press")
        try other.save()
        if isQuit { try other.restart() }
        try other.run.stamp()
        #expect(try other.files.next() == nil)
        #expect(try other.files.anchor()?.reading == other.read(), "written now")
        #expect(try other.workouts[0].notes == "From one, and the other")

        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts[0].notes == "From one, and the other")
        #expect(try one.gyms.map(\.name).sorted() == (isQuit ? ["North", "South"] : ["North"]))
        #expect(try one.machines.count == 1)
    }

    /// What was begun cannot be looked into at launch, and the app goes on:
    /// the next run does it, around what the user did meanwhile.
    @Test(arguments: [SyncRun.Step.keptNext, .savedStore]) func aRecoveryThatFailsIsMadeUpFor(brokenOffAt step: SyncRun.Step) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning"); try $0.addWorkout("Evening"); $0.addGym("North") }
        for workout in try one.workouts { workout.notes = "From one" }
        one.context.delete(try #require(one.gyms.first))
        try await sync(one)
        other.after = { if $0 == step { throw Device.Quit() } }
        await #expect(throws: Device.Quit.self) { try await other.run.run() }
        try other.lockFiles(true)
        #expect(throws: (any Error).self) { try other.restart() }
        try other.lockFiles(false)
        clock.advance()

        try other.workouts[0].notes = "From the other"
        other.addMachine("Leg Press")
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.notes).sorted() == ["From one", "From the other"])
        #expect(try one.gyms.isEmpty && one.machines.count == 1)
    }

    /// An update in between reads the catalog under another build. That says
    /// nothing about whether the run got to the store.
    @Test(arguments: [SyncRun.Step.keptNext, .savedStore]) func anUpdateAfterABrokenRunDoesNotConfuseIt(at step: SyncRun.Step) async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try other.workouts[0].notes = "Slept badly"
        try await sync(other)
        one.after = { if $0 == step { throw Device.Quit() } }
        await #expect(throws: Device.Quit.self) { try await one.run.run() }

        one.build += 1
        try one.restart()
        #expect(try one.files.next() == nil)
        try await sync(one)
        #expect(try one.workouts[0].notes == "Slept badly")
        #expect(one.told.map(\.serverChanged.count) == [1], "told once, whenever that was")
        #expect(try server.content()?.workouts.values.map(\.notes) == ["Slept badly"])
    }
}
