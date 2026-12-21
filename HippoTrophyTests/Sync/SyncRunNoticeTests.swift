import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The notice of what a run brought, on devices with a store: that it is
/// there after the app was quit, and that what is taken back gets to the
/// store, with its photos, and from there to everybody else. What it says is
/// in `SyncNoticeTests`.
@MainActor
struct SyncRunNoticeTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    private func pair(_ prepare: (Device) throws -> Void = { _ in }) async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock, prepare)
    }

    private func sync(_ devices: Device..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for device in devices {
            #expect(try await device.run.run() == .synced, sourceLocation: sourceLocation)
            clock.advance()
        }
    }

    private func expectSame(_ device: Device, _ before: SyncDocument, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let found = try DocumentApplierTests.differences(device.read(), before)
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))", sourceLocation: sourceLocation)
    }

    /// Everything a device can do to what there is, and a little more.
    private func prepare(_ device: Device) throws {
        let north = device.addGym("North")
        let press = device.addMachine("Leg Press", photo: 1)
        north.machines = [press]
        let curl = try device.addExercise("Curl")
        curl.setPhoto(Device.photo(2), in: device.context)
        let morning = try device.addWorkout("Morning", of: curl)
        morning.gym = north
        morning.exercises[0].machine = press
        device.measure(morning, average: 120)
        try device.addWorkout("Evening")
        try device.addTemplate("Push")
        try device.addTemplate("Pull")
    }

    private func changeEverything(_ device: Device) throws {
        for workout in try device.workouts { workout.gym = nil; workout.exercises.forEach { $0.machine = nil } }
        try device.gyms.forEach(device.context.delete)
        try device.machines.forEach(device.context.delete)
        try device.ownExercises[0].setPhoto(Device.photo(3), in: device.context)
        try device.rename(device.ownExercises[0], "Biceps Curl")
        device.context.delete(try #require(device.workouts.first { $0.name == "Morning" }))
        try device.workouts[0].notes = "From there"
        device.context.delete(try #require(device.templates.first { $0.name == "Push" }))
        device.addGym("South")
        try device.save()
    }

    // MARK: Taking it back

    @Test func takingBackAllPutsTheStoreBackAndReachesTheOthers() async throws {
        let (one, other) = try await pair(prepare)
        let before = try other.read()
        try changeEverything(one)
        try await sync(one, other)
        #expect(try other.read() != before)
        #expect(other.run.notice?.items.isEmpty == false && one.run.notice == nil)

        other.line.forgetRequests()
        let undo = try await other.run.undo()
        #expect(undo?.overtaken == [])
        #expect(other.line.requests.isEmpty, "the photos were kept")
        try expectSame(other, before)
        #expect(other.run.notice == nil)

        clock.advance()
        try await sync(other, one)
        try Device.expectSame(one, other)
        try expectSame(one, before)
        #expect(try one.machines[0].storedPhoto?.data == Device.photo(1))
        #expect(try one.ownExercises[0].storedPhoto?.data == Device.photo(2))
    }

    @Test func oneThingAloneComesBackAlone() async throws {
        let (one, other) = try await pair(prepare)
        try changeEverything(one)
        try await sync(one, other)
        let evening = SyncRecord(.workouts, SyncID(try #require(try other.workouts.first).id))
        _ = try await other.run.undo(evening)
        #expect(try other.workouts.map(\.notes) == [""])
        #expect(other.run.notice?.items.contains { $0.id == evening } == false)
        try await sync(other, one)
        try Device.expectSame(one, other)
        #expect(try one.workouts.map(\.notes) == [""] && one.gyms.map(\.name) == ["South"])
    }

    /// A lot that came, and that the user wants gone again: the question was
    /// answered when they said so.
    @Test func whatIsTakenBackIsNotAskedAboutOnceMore() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        for number in 1...30 { try one.addWorkout("W\(number)") }
        try await sync(one, other)
        #expect(try other.workouts.count == 31)
        _ = try await other.run.undo()
        try await sync(other)
        #expect(try server.content()?.workouts.count == 1)
    }

    /// The photo of the version that did not stand is only on the server.
    @Test(arguments: [true, false]) func thePhotoOfTheOtherVersionIsFetched(isReached: Bool) async throws {
        let (one, other) = try await pair { $0.addMachine("Leg Press", photo: 1) }
        try one.machines[0].setPhoto(Device.photo(2), in: one.context)
        try await sync(one)
        try other.machines[0].setPhoto(Device.photo(3), in: other.context)
        try await sync(other)
        let press = SyncRecord(.machines, SyncID(try other.machines[0].id))
        #expect(other.run.notice?.items.map(\.remark) == [.clashed(stands: .own)])
        if isReached {
            _ = try await other.run.undo(press)
            #expect(try other.machines[0].storedPhoto?.data == Device.photo(2))
            _ = try await other.run.undo(press)
            #expect(try other.machines[0].storedPhoto?.data == Device.photo(3))
        } else {
            other.line.before = { _ in throw URLError(.notConnectedToInternet) }
            await #expect(throws: URLError.self) { try await other.run.undo(press) }
            #expect(try other.machines[0].storedPhoto?.data == Device.photo(3))
            #expect(other.run.notice?.items.map(\.id) == [press])
        }
    }

    /// What is given up may be nowhere else: chosen here since, and never
    /// sent.
    @Test func thePhotoGivenUpIsKeptForTheWayBack() async throws {
        let (one, other) = try await pair { $0.addMachine("Leg Press", photo: 1) }
        try other.machines[0].setPhoto(Device.photo(3), in: other.context)
        clock.advance()
        try one.machines[0].setPhoto(Device.photo(2), in: one.context)
        try other.run.stamp()
        clock.advance()
        try await sync(one, other)
        let press = SyncRecord(.machines, SyncID(try other.machines[0].id))
        #expect(other.run.notice?.items.map(\.remark) == [.clashed(stands: .server)])
        try other.machines[0].setPhoto(Device.photo(4), in: other.context)
        try other.save()
        other.line.before = { _ in throw URLError(.notConnectedToInternet) }
        for number in [3, 4, 3] {
            _ = try await other.run.undo(press, evenIfChanged: true)
            #expect(try other.machines[0].storedPhoto?.data == Device.photo(number))
        }
    }

    /// The user goes on while a photo is on its way.
    @Test func afterAPhotoItLooksAgainWhetherThisIsTheTime() async throws {
        let (one, other) = try await pair { $0.addMachine("Leg Press", photo: 1) }
        try one.machines[0].setPhoto(Device.photo(2), in: one.context)
        try await sync(one)
        try other.machines[0].setPhoto(Device.photo(3), in: other.context)
        try await sync(other)
        struct NotNow: Error {}
        var isFree = true
        other.line.after = { _ in isFree = false }
        let press = SyncRecord(.machines, SyncID(try other.machines[0].id))
        await #expect(throws: NotNow.self) { try await other.run.undo(press) { if !isFree { throw NotNow() } } }
        #expect(try other.machines[0].storedPhoto?.data == Device.photo(3))
        #expect(other.run.notice?.items.map(\.id) == [press])
    }

    /// What comes back may be one with what was made here since: then the
    /// others hear where the one went that is no more.
    @Test(arguments: [true, false]) func whatComesBackAsOneWithAnotherTellsTheOthers(oldOneStays: Bool) async throws {
        let ids = (1...2).map { UUID(uuidString: "00000000-0000-4000-8000-00000000000\($0)")! }
        let (old, new) = oldOneStays ? (ids[0], ids[1]) : (ids[1], ids[0])
        let (one, other) = try await pair { $0.addGym("North", id: old) }
        try one.context.delete(one.gyms[0])
        try one.save()
        try await sync(one, other)
        other.addGym("north", id: new)
        try other.save()
        _ = try await other.run.undo()
        let folded = try #require(try other.files.anchor()?.own.redirects.gyms)
        #expect(try other.gyms.map(\.id) == [ids[0]] && folded == [SyncID(ids[1]): SyncID(ids[0])])
        try await sync(other, one)
        #expect(try server.content()?.redirects.gyms == folded && one.gyms.map(\.id) == [ids[0]])
    }

    @Test func thereIsNothingToTakeBackWithoutANotice() async throws {
        let (one, _) = try await pair { try $0.addWorkout("Morning") }
        #expect(try await one.run.undo() == nil)
        #expect(try await one.run.undo(SyncRecord(.workouts, "x")) == nil)
    }

    /// Without health data the store holds what was measured here, and the
    /// sync leaves it alone, also where it takes something back.
    @Test func whatWasMeasuredHereStaysWhereTheSyncMayNotSeeIt() async throws {
        let (one, other) = try await pair { $0.measure(try $0.addWorkout("Morning"), average: 120) }
        other.withHealthData = false
        try one.workouts[0].notes = "From there"
        one.measure(try one.workouts[0], average: 140)
        try await sync(one, other)
        _ = try await other.run.undo()
        #expect(try other.workouts[0].notes == "" && other.workouts[0].heartRate?.average == 120)
        try await sync(other, one)
        #expect(try one.workouts[0].heartRate?.average == 140)
    }

    /// It went with its workout, and nobody else has it.
    @Test func whatWasMeasuredHereComesBackWithItsWorkout() async throws {
        let (one, other) = try await pair { $0.measure(try $0.addWorkout("Morning"), average: 120) }
        other.withHealthData = false
        other.measure(try other.workouts[0], average: 150)
        try other.save()
        one.context.delete(try one.workouts[0])
        try await sync(one, other)
        #expect(try other.workouts.isEmpty)
        try other.restart()
        _ = try await other.run.undo()
        #expect(try other.workouts[0].heartRate?.average == 150 && other.run.notice == nil)
        try await sync(other)
        #expect(try server.content()?.measurements.isEmpty == true, "and still goes nowhere")
    }

    // MARK: The next life

    @Test func theNoticeIsThereAfterTheAppWasQuit() async throws {
        let (one, other) = try await pair(prepare)
        let before = try other.read()
        try changeEverything(one)
        try await sync(one, other)
        let notice = other.run.notice
        try other.restart()
        #expect(notice != nil && other.run.notice == notice)
        _ = try await other.run.undo()
        try expectSame(other, before)
        try other.restart()
        #expect(other.run.notice == nil)
    }

    @Test func closedItStaysClosedAndCanBeTakenBack() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "From there"
        try await sync(one, other)
        try other.run.closeNotice()
        try other.restart()
        #expect(other.run.notice?.isClosed == true)
        _ = try await other.run.undo()
        #expect(try other.workouts[0].notes == "")
    }

    /// Wherever the run that brought it was broken off.
    @Test(arguments: SyncRun.Step.allCases) func aRunBrokenOffIsToldAllTheSame(at step: SyncRun.Step) async throws {
        let (one, other) = try await pair(prepare)
        let before = try other.read()
        try changeEverything(one)
        try await sync(one)
        other.after = { if $0 == step { throw Device.Quit() } }
        do { _ = try await other.run.run() } catch is Device.Quit {}
        try other.restart()
        try await sync(other)
        #expect(other.run.notice?.items.isEmpty == false)
        _ = try await other.run.undo()
        try expectSame(other, before)
    }

    /// Quit after the notice was written and before the news was dropped:
    /// told once more at the next start, it is the same notice.
    @Test func newsToldTwiceIsInTheNoticeOnce() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        try one.workouts[0].notes = "From there"
        try await sync(one)
        let (news, aside) = (other.files.folder.appending(path: "news.json"), other.files.folder.appending(path: "news-aside.json"))
        other.after = { if $0 == .keptAnchor { try FileManager.default.copyItem(at: news, to: aside) } }
        try await sync(other)
        try other.run.closeNotice()
        let notice = other.run.notice
        try FileManager.default.moveItem(at: aside, to: news)
        try other.restart()
        #expect(other.run.notice == notice && notice?.isClosed == true && !other.files.hasNews)
    }

    /// Quit right after the store was saved: a change made here like any
    /// other.
    @Test func takenBackAndQuitBeforeItWasNoted() async throws {
        let (one, other) = try await pair(prepare)
        let before = try other.read()
        try changeEverything(one)
        try await sync(one, other)
        try other.lockFiles(true)
        await #expect(throws: (any Error).self) { try await other.run.undo() }
        try other.lockFiles(false)
        try other.restart()
        try expectSame(other, before)
        try await sync(other, one)
        try expectSame(one, before)
    }

    /// An older build's, or half a file: the sync goes on without it.
    @Test func aNoticeNobodyCanReadIsNone() async throws {
        let (one, other) = try await pair { try $0.addWorkout("Morning") }
        for name in ["news.json", "notice.json"] {
            try Data(#"{"version":1,"turn":"x"}"#.utf8).write(to: other.files.folder.appending(path: name))
        }
        try other.restart()
        #expect(other.run.notice == nil && !other.files.hasNews)
        try one.workouts[0].notes = "From there"
        try await sync(one, other)
        #expect(other.run.notice?.items.count == 1)
    }

    /// A photo is kept only as long as it can be put back.
    @Test func photosGoWithTheNotice() async throws {
        let (one, other) = try await pair { $0.addMachine("Leg Press", photo: 1); $0.addMachine("Row", photo: 2) }
        try one.machines.forEach(one.context.delete)
        try await sync(one, other)
        func isKept(_ number: Int) -> Bool { other.files.photo(Device.hash(ofPhoto: number), on: .replaced) != nil }
        #expect(isKept(1) && isKept(2))
        let press = try #require(other.run.notice?.items.first { $0.label.name == "Leg Press" })
        _ = try await other.run.undo(press.id)
        #expect(!isKept(1) && isKept(2))
        _ = try await other.run.undo()
        #expect(!isKept(2))
        #expect(try other.machines.compactMap { $0.storedPhoto?.data } .count == 2)
    }
}
