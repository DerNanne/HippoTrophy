import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Whether the store has to be read at all. Wrongly not read, a change made
/// here would not be found.
@MainActor
struct StoreMarkTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()

    private func mark(
        _ device: Device, build: Int = 40, calendar: Calendar? = nil, withHealthData: Bool = true
    ) throws -> StoreMark {
        try #require(try StoreMark(device.context, build: build, calendar: calendar ?? WebExport.calendar, withHealthData: withHealthData))
    }

    @Test func everySaveMovesIt() throws {
        let device = try Device(on: server, clock: clock)
        let workout = try device.addWorkout("Morning")
        try device.save()
        var last = try mark(device)
        #expect(try mark(device) == last)
        try device.save()
        #expect(try mark(device) == last, "there was nothing to save")

        for change in [
            { workout.name = "Evening" }, { workout.exercises[0].sets[0].values[0].numberValue = 3 },
            { device.context.delete(workout.exercises[0].sets[0]) }, { device.context.delete(workout) },
        ] {
            change()
            try device.save()
            #expect(try mark(device) != last)
            last = try mark(device)
        }
    }

    /// A backup brought in, the watch: not everything is written by the
    /// context the sync looks into.
    @Test func aSaveInAnotherContextMovesItToo() throws {
        let device = try Device(on: server, clock: clock)
        let before = try mark(device)
        let other = ModelContext(device.context.container)
        other.insert(Gym(name: "North"))
        try other.save()
        #expect(try mark(device) != before)
    }

    @Test func itIsTheSameInTheNextLifeAndInItsFile() throws {
        let device = try Device(on: server, clock: clock)
        device.addGym("North")
        try device.save()
        let before = try mark(device)
        try device.restart()
        #expect(try mark(device) == before)
        #expect(try SyncDocument.decoder.decode(StoreMark.self, from: SyncDocument.encoder.encode(before)) == before)
    }

    @Test func readInAnotherWayItIsAnother() throws {
        let device = try Device(on: server, clock: clock)
        var elsewhere = WebExport.calendar
        elsewhere.timeZone = try #require(TimeZone(secondsFromGMT: 11 * 3600))
        let mark = try mark(device)
        #expect(try self.mark(device, build: 41) != mark)
        #expect(try self.mark(device, calendar: elsewhere) != mark)
        #expect(try self.mark(device, withHealthData: false) != mark)
    }

    // MARK: In a run

    /// The anchor is told another reading, for what happens to be seen: read
    /// again, the store would differ from it.
    private func plantAReading(on device: Device) throws {
        var anchor = try #require(try device.files.anchor())
        #expect(anchor.mark != nil)
        anchor.reading.gyms = [:]
        try device.files.keep(anchor)
        try device.restart()
    }

    @Test func aStoreNobodyChangedIsNotReadAgain() async throws {
        let device = try Device(on: server, clock: clock)
        device.addGym("North")
        #expect(try await device.run.run() == .synced)
        try plantAReading(on: device)
        #expect(try await device.run.run() == .synced)
        #expect(server.revision == 1)
        #expect(try device.files.anchor()?.reading.gyms.isEmpty == true)

        try device.addWorkout("Morning")
        #expect(try await device.run.run() == .synced)
        #expect(try device.files.anchor()?.reading.gyms.count == 1)
    }

    /// The mark is of the store once it is saved, so it has to be another
    /// one than before — and what is done next is found all the same.
    @Test func afterWhatCameInItIsNotReadAgainEither() async throws {
        let (one, other) = try await Device.pair(on: server, clock: clock) { $0.addGym("North") }
        try one.gyms[0].name = "South"
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        try other.run.stamp()
        #expect(try other.files.anchor()?.mark == StoreMark(other.context, build: other.build, calendar: WebExport.calendar, withHealthData: true))
        #expect(try other.files.anchor()?.reading.gyms.values.map(\.name) == ["South"])

        try other.gyms[0].name = "West"
        #expect(try await other.run.run() == .synced)
        #expect(try server.content()?.gyms.values.map(\.name) == ["West"])
    }

    /// Nothing was measured by the sync's books. Once it may see it, it looks.
    @Test func whatWasMeasuredIsLookedAtOnceItMayBe() async throws {
        let device = try Device(on: server, clock: clock)
        device.measure(try device.addWorkout("Morning"), average: 120)
        device.withHealthData = false
        #expect(try await device.run.run() == .synced)
        #expect(try server.content()?.measurements.isEmpty == true)
        device.withHealthData = true
        #expect(try await device.run.run() == .synced)
        #expect(try server.content()?.measurements.count == 1)
    }

    /// Every launch asks: where nothing is left to finish, the files are not
    /// even opened.
    @Test func aLaunchReadsNothingWhereEveryRunGotToItsEnd() async throws {
        let (device, other) = try await Device.pair(on: server, clock: clock) { $0.addGym("North") }
        #expect(!device.files.hasOpenEnds)
        device.after = { if $0 == .savedStore { throw Device.Quit() } }
        try other.addWorkout("Morning")
        #expect(try await other.run.run() == .synced)
        await #expect(throws: Device.Quit.self) { try await device.run.run() }
        #expect(device.files.hasOpenEnds)
        try device.restart()
        #expect(!device.files.hasOpenEnds)
    }
}
