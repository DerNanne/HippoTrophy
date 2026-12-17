import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// What the app shows of what came from other devices, and of what it waits
/// for; and what Apple Health hears of it.
@MainActor
struct ServerCenterNoticeTests {
    typealias Phone = ServerCenterTests.Phone

    let server = FakeSyncHTTP()

    /// Two with the same data: what the first one had.
    private func pair(_ names: String...) async throws -> (Phone, Phone) {
        let (one, other) = (try Phone(), try Phone())
        for name in names { try one.addWorkout(name) }
        for phone in [one, other] { try await phone.connect(to: server) }
        #expect(one.center.notice == nil && other.center.notice == nil, "connecting is no news")
        return (one, other)
    }

    private func workout(_ name: String, on phone: Phone) throws -> WorkoutSession {
        try #require(try phone.context.fetch(FetchDescriptor<WorkoutSession>()).first { $0.name == name })
    }

    private func delete(_ names: String..., on phone: Phone) throws {
        for name in names { phone.context.delete(try workout(name, on: phone)) }
        try phone.context.save()
    }

    private func sync(_ phones: Phone...) async {
        for phone in phones { await phone.center.sync() }
    }

    // MARK: What came

    @Test func whatCameIsShownUntilItIsClosedAndCanBeLookedUpAfter() async throws {
        let (one, other) = try await pair("Morning")
        try workout("Morning", on: one).notes = "From there"
        await sync(one, other)
        #expect(one.center.notice == nil)
        #expect(other.center.notice?.items.count == 1 && other.center.notice?.isClosed == false)
        other.launch()
        await other.center.shown()
        #expect(other.center.notice?.isClosed == false)
        other.center.closeNotice()
        #expect(other.center.notice?.isClosed == true)
        other.launch()
        await other.center.shown()
        #expect(other.center.notice?.isClosed == true)
    }

    @Test func takenBackItGoesToTheOthersAtOnce() async throws {
        let (one, other) = try await pair("Morning", "Evening")
        try delete("Morning", on: one)
        await sync(one, other)
        #expect(try other.workouts == ["Evening"])
        await other.center.undo()
        #expect(other.center.notice == nil && other.center.undoProblem == nil)
        #expect(try other.workouts == ["Evening", "Morning"])
        await sync(one)
        #expect(try one.workouts == ["Evening", "Morning"])
        #expect(one.center.notice?.items.map(\.change) == [.added])
    }

    /// The store is changed all the same, and the others hear of it later.
    @Test func withoutANetworkItIsTakenBackHere() async throws {
        let (one, other) = try await pair("Morning")
        try delete("Morning", on: one)
        await sync(one, other)
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await other.center.undo()
        #expect(try other.workouts == ["Morning"] && other.center.undoProblem == nil)
        server.instead = { _ in nil }
        await sync(other, one)
        #expect(try one.workouts == ["Morning"])
    }

    /// The photo of the version that did not stand is only there.
    @Test func whereItCannotBeTakenBackItSaysWhy() async throws {
        let (one, other) = (try Phone(), try Phone())
        try one.addMachineWithPhoto()
        for phone in [one, other] { try await phone.connect(to: server) }
        func machine(on phone: Phone) throws -> Machine { try #require(try phone.context.fetch(FetchDescriptor<Machine>()).first) }
        try machine(on: one).setPhoto(SyncTestDevice.photo(2), in: one.context)
        try machine(on: other).setPhoto(SyncTestDevice.photo(3), in: other.context)
        other.now += 60
        await sync(one, other)
        let item = try #require(other.center.notice?.items.first)
        #expect(item.remark == .clashed(stands: .own))
        server.instead = { _ in throw URLError(.notConnectedToInternet) }
        await other.center.undo(item.id)
        #expect(other.center.undoProblem != nil && other.center.notice?.items == [item])
        server.instead = { _ in nil }
        await other.center.undo(item.id)
        #expect(other.center.undoProblem == nil)
        #expect(try machine(on: other).storedPhoto?.data == SyncTestDevice.photo(2))
    }

    /// Left, the page writes the name it was opened with over what came back.
    @Test func underAPageThatWritesBackNothingIsTakenBack() async throws {
        let (one, other) = try await pair("Morning")
        try delete("Morning", on: one)
        await sync(one, other)
        other.isHeld = true
        await other.center.undo()
        #expect(try other.workouts.isEmpty && other.center.undoProblem == .pageIsOpen)
        other.isHeld = false
        await other.center.undo()
        #expect(try other.workouts == ["Morning"] && other.center.undoProblem == nil)
    }

    @Test func duringAWorkoutNothingIsTakenBack() async throws {
        let (one, other) = try await pair("Morning")
        try delete("Morning", on: one)
        await sync(one, other)
        other.isTraining = true
        await other.center.undo()
        #expect(try other.workouts.isEmpty && other.center.notice != nil && other.center.undoProblem == .workoutRuns)
        other.center.closeNotice()
        #expect(other.center.undoProblem == nil)
    }

    /// Both write into the store, each from what it read there.
    @Test func itWaitsForTheRunThatIsGoingOn() async throws {
        let (one, other) = try await pair("Morning", "Evening")
        try delete("Morning", on: one)
        await sync(one, other)
        try delete("Evening", on: one)
        await sync(one)
        let run = Task { await other.center.sync() }
        while !other.center.isSyncing { await Task.yield() }
        await other.center.undo()
        await run.value
        #expect(try other.workouts == ["Evening", "Morning"], "what that run brought is part of it")
        #expect(!other.center.isSyncing)
    }

    @Test func disconnectedNothingIsLeftOfIt() async throws {
        let (one, other) = try await pair("Morning")
        try delete("Morning", on: one)
        await sync(one, other)
        await other.center.disconnect()
        #expect(other.center.notice == nil)
        await other.center.undo()
        #expect(try other.workouts.isEmpty)
        other.launch()
        await other.center.shown()
        #expect(other.center.notice == nil)
    }

    /// The run after it may have to wait, and has not read anything yet.
    @Test func signedInAgainItIsStillThere() async throws {
        let (one, other) = try await pair("Morning")
        try delete("Morning", on: one)
        await sync(one, other)
        server.change(password: "another")
        await sync(other)
        #expect(await other.center.signInAgain(password: "another") == nil)
        other.isTraining = true
        await sync(other)
        #expect(other.center.notice?.items.count == 1)
    }

    // MARK: What it waits for

    @Test func aQuestionIsSaidUntilItIsClosedOrAnswered() async throws {
        let names = (1...6).map { "W\($0)" }
        let (one, other) = (try Phone(), try Phone())
        for name in names { try one.addWorkout(name) }
        for phone in [one, other] { try await phone.connect(to: server) }
        #expect(other.center.reminder == nil)
        for name in names.prefix(4) { try delete(name, on: one) }
        await sync(one)
        #expect(one.center.reminder?.hasPrefix("A lot would be deleted") == true)
        one.center.closeReminder()
        #expect(one.center.reminder == nil && one.center.waitsForUser)
        await sync(one)
        #expect(one.center.reminder == nil, "the same question")
        // More has gone since: another question.
        try delete("W5", on: one)
        await sync(one)
        #expect(one.center.reminder != nil)
        guard case .deletions(let deletions, _, _) = one.center.question else {
            Issue.record("did not ask")
            return
        }
        await one.center.answer(deletions, deletes: true)
        #expect(one.center.reminder == nil)
    }

    @Test func thatItIsSignedOutIsSaid() async throws {
        let (_, other) = try await pair("Morning")
        server.change(password: "another")
        await sync(other)
        #expect(other.center.reminder?.contains("Sign in again") == true)
        other.center.closeReminder()
        #expect(other.center.reminder == nil)
        other.launch()
        await other.center.shown()
        #expect(other.center.reminder != nil, "said again with the next launch")
        other.center.closeReminder()
        #expect(await other.center.signInAgain(password: "another") == nil)
        #expect(other.center.reminder == nil)

        // Closed the last time, not for good.
        server.change(password: "a third")
        await sync(other)
        #expect(other.center.reminder != nil)
    }

    @Test func bothHavingDataIsSaid() async throws {
        let (one, other) = (try Phone(), try Phone())
        try one.addWorkout("Morning")
        try other.addWorkout("Evening")
        for phone in [one, other] { try await phone.connect(to: server) }
        #expect(one.center.reminder == nil)
        #expect(other.center.reminder?.contains("both have data") == true)
    }

    // MARK: Apple Health

    /// Both phones have the workout in their Apple Health, an hour long.
    private func pairInHealth() async throws -> (Phone, Phone, UUID) {
        let (one, other) = (try Phone(), try Phone())
        try one.addWorkout("Morning")
        let morning = try workout("Morning", on: one)
        morning.durationSeconds = 3600
        try one.context.save()
        for phone in [one, other] {
            try await phone.connect(to: server)
            let entry = HealthEntry(kind: morning.kind(), start: morning.date, end: morning.date.addingTimeInterval(3600))
            phone.shelf.arrive(StoredHealthEntry(workoutID: morning.id, entry: entry, version: 1, isMeasured: false))
        }
        return (one, other, morning.id)
    }

    @Test func theEntryGoesAlongWithAChangeFromAnotherDevice() async throws {
        let (one, other, id) = try await pairInHealth()
        try workout("Morning", on: one).durationSeconds = 1800
        await sync(one, other)
        await other.health.settled()
        #expect(other.shelf.held[id]?.entry.seconds == 1800)
        await other.center.undo()
        await other.health.settled()
        #expect(other.shelf.held[id]?.entry.seconds == 3600)
    }

    /// A second iPhone does not put workouts into Apple Health it did not
    /// train.
    @Test func whatCameIsNotPutIntoAppleHealth() async throws {
        let (one, other, _) = try await pairInHealth()
        try one.addWorkout("Evening")
        let evening = try workout("Evening", on: one)
        evening.durationSeconds = 1800
        await sync(one, other)
        evening.notes = "Changed"
        evening.durationSeconds = 2400
        await sync(one, other)
        await other.health.settled()
        #expect(try other.workouts.count == 2 && other.shelf.held[evening.id] == nil)
    }

    @Test func whatWasDeletedElsewhereLeavesAppleHealthOnlyWhenTheUserSaysSo() async throws {
        let (one, other, id) = try await pairInHealth()
        try delete("Morning", on: one)
        await sync(one, other)
        await other.health.settled()
        #expect(other.center.notice?.leftInHealth == [SyncID(id)] && other.shelf.held[id] != nil)
        other.launch()
        await other.center.shown()
        #expect(other.center.notice?.leftInHealth == [SyncID(id)])
        other.center.removeFromHealth()
        await other.health.settled()
        #expect(other.center.notice?.leftInHealth == [] && other.shelf.held[id] == nil)

        // Taken back, it is in Apple Health again.
        await other.center.undo()
        await other.health.settled()
        #expect(try other.workouts == ["Morning"])
        #expect(other.shelf.held[id]?.entry.seconds == 3600)
    }

    /// Taken back over there, it is nobody's question any more; least of all
    /// may the answer take out the entry of a workout that is there.
    @Test func aWorkoutThatIsBackKeepsItsEntry() async throws {
        let (one, other, id) = try await pairInHealth()
        try one.addWorkout("Evening")
        await sync(one, other)
        try delete("Morning", on: one)
        await sync(one, other)
        #expect(other.center.notice?.leftInHealth == [SyncID(id)])
        try one.addWorkout("Noon")
        await one.center.sync()
        // As a backup brought in would do it.
        let again = WorkoutSession(name: "Morning", date: Date(timeIntervalSinceReferenceDate: 800_000_000))
        again.id = id
        again.durationSeconds = 3600
        other.context.insert(again)
        try other.context.save()
        other.center.removeFromHealth()
        await other.health.settled()
        #expect(other.shelf.held[id] != nil && other.center.notice?.leftInHealth == [] && other.center.notice?.removedFromHealth == [])
    }

    /// While the iPhone is locked nobody knows whether there is an entry.
    @Test func whereNobodyCanLookItIsAskedLater() async throws {
        let (one, other, id) = try await pairInHealth()
        try delete("Morning", on: one)
        await sync(one)
        other.shelf.isLocked = true
        await sync(other)
        #expect(other.center.notice?.leftInHealth == [])
        other.launch()
        await sync(other)
        #expect(other.center.notice?.leftInHealth == [])
        other.center.closeNotice()
        other.shelf.isLocked = false
        await sync(other)
        #expect(other.center.notice?.leftInHealth == [SyncID(id)])
        #expect(other.center.notice?.isClosed == false, "nobody saw the question yet")
        other.center.closeNotice()
        await sync(other)
        #expect(other.center.notice?.isClosed == true)
    }

    /// The app is ended while it sends what it has, long after the store was
    /// saved.
    @Test func whatAppleHealthDidNotHearOfItHearsInTheNextLife() async throws {
        let (one, other, id) = try await pairInHealth()
        try one.addWorkout("Evening")
        await sync(one, other)
        try workout("Morning", on: one).durationSeconds = 1800
        await sync(one)
        try other.addWorkout("Noon")
        server.instead = { [unowned other] request in
            // From here on the old life is over.
            if request.httpMethod == "PUT" { other.launch(); throw URLError(.networkConnectionLost) }
            return nil
        }
        let old = other.center!
        Task { await old.sync() }
        while other.center === old { await Task.yield() }
        server.instead = { _ in nil }
        #expect(other.shelf.held[id]?.entry.seconds == 3600)
        await sync(other)
        await other.health.settled()
        #expect(other.shelf.held[id]?.entry.seconds == 1800)
    }

    /// The end of the app came between the store and Apple Health.
    @Test func whatARunBrokenOffBroughtIsToldWithTheNext() async throws {
        let (one, other, id) = try await pairInHealth()
        try delete("Morning", on: one)
        await sync(one, other)
        let files = SyncFiles(folder: other.folder)
        let anchor = try #require(try files.anchor())
        // As it is where the app was quit before the news was told.
        var news = SyncNews(turn: anchor.turn, report: DocumentMerge.Report())
        news.other.note(SyncRecord(.workouts, SyncID(id)), from: { var document = SyncDocument(); document.workouts[SyncID(id)] = SyncDocument.Workout(name: "Morning", date: .now, notes: "", exercises: []); return document }())
        news.stands.note(SyncRecord(.workouts, SyncID(id)), from: SyncDocument())
        news.labels[SyncRecord(.workouts, SyncID(id))] = SyncLabel(name: "Morning", date: .now)
        try files.dropNotice()
        try files.keep(news)
        other.launch()
        await other.center.shown()
        #expect(other.center.notice?.items.count == 1 && other.center.notice?.leftInHealth == [])
        await sync(other)
        #expect(other.center.notice?.leftInHealth == [SyncID(id)])
    }
}
