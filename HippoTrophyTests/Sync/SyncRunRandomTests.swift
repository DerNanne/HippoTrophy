import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// What holds of the sync whatever two people do on two devices, in whatever
/// order their runs come, and wherever one is broken off: both end up the
/// same, nothing one of them did to a record of their own is lost, and
/// without a change nothing is written.
@MainActor
struct SyncRunRandomTests {
    typealias Device = SyncTestDevice

    /// Two devices, two people, one server.
    @MainActor
    private final class World {
        let server = MemorySyncServer()
        let clock = SyncTestClock()
        let devices: [Device]
        let users: [SyncTestUser]
        var random: SyncTestRandom
        private(set) var diary: [String] = []
        /// Whether something was done there that the server may not know.
        private var isDirty = [true, true]
        /// How often a run was broken off, and where.
        private(set) var brokenOff: [String: Int] = [:]

        init(seed: Int, shares: Bool) throws {
            let devices = [try Device(on: server, clock: clock), try Device(on: server, clock: clock)]
            self.devices = devices
            users = devices.indices.map { index in
                SyncTestUser(devices[index], seed: seed * 10 + index, share: shares ? SyncTestUser.Share(number: UInt8(index)) : nil)
            }
            random = SyncTestRandom(seed: seed * 10 + 7)
        }

        func act(_ index: Int) throws {
            try users[index].doSomething()
            isDirty[index] = true
            clock.advance(Double(Int.random(in: 0...90, using: &random)))
            diary.append("\(index): \(users[index].diary.last ?? "nothing")")
        }

        /// What the second device measured meanwhile is news then.
        func allowHealthData() {
            if !devices[1].withHealthData { isDirty[1] = true }
            devices[1].withHealthData = true
        }

        /// A run that may be broken off, by the network or by the end of the
        /// app, and in which the user may go on.
        func run(_ index: Int, breaks: Bool, actsDuring: Bool) async throws {
            let device = devices[index]
            let revision = server.revision
            let wasDirty = isDirty[index]
            let quitAfter = breaks && random.chance(50) ? Int.random(in: 1...12, using: &random) : 0
            let failAt = breaks && random.chance(30) ? Int.random(in: 1...5, using: &random) : 0
            let losesAnswer = random.chance(50)
            let actsAt = actsDuring && random.chance(40) ? Int.random(in: 1...3, using: &random) : 0
            var (steps, asked, answered) = (0, 0, 0)
            device.after = { [unowned self] step in
                steps += 1
                if steps == quitAfter {
                    brokenOff["\(step)", default: 0] += 1
                    throw Device.Quit()
                }
            }
            device.line.before = { [unowned self] _ in
                asked += 1
                if asked == actsAt { try act(index) }
                if asked == failAt, !losesAnswer { throw URLError(.notConnectedToInternet) }
            }
            device.line.after = { [unowned self] request in
                answered += 1
                if answered == failAt, losesAnswer {
                    brokenOff["answer to \(request == .write ? "a write" : "another")", default: 0] += 1
                    throw URLError(.networkConnectionLost)
                }
            }
            defer {
                device.after = { _ in }
                device.line.before = { _ in }
                device.line.after = { _ in }
            }
            do {
                var outcome = try await device.run.run()
                while case .needsConfirmation(let deletions) = outcome {
                    try device.run.confirm(deletions)
                    outcome = try await device.run.run()
                }
                #expect(outcome == .synced, "\(diary.joined(separator: "\n"))")
                diary.append("\(index): synced, revision \(server.revision)")
                if !wasDirty && asked > 0 && actsAt == 0 {
                    #expect(server.revision == revision, "wrote without a change\n\(diary.joined(separator: "\n"))")
                }
                isDirty[index] = actsAt > 0 && actsAt <= asked
            } catch is Device.Quit {
                diary.append("\(index): quit")
                try restart(index)
            } catch is URLError {
                diary.append("\(index): network gone")
                if random.chance(30) { try restart(index) }
            }
        }

        /// The app may be quit again while it finishes what was begun.
        private func restart(_ index: Int) throws {
            var quits = random.chance(40) ? Int.random(in: 1...4, using: &random) : 0
            while true {
                do {
                    return try devices[index].restart { [unowned self] step in
                        quits -= 1
                        if quits == 0 {
                            brokenOff["\(step), in recovering", default: 0] += 1
                            throw Device.Quit()
                        }
                    }
                } catch is Device.Quit {}
            }
        }

        /// Runs until nobody has anything to say, then looks whether that
        /// holds.
        func settle(_ seed: Int) async throws {
            for index in [0, 1, 0, 1] { try await run(index, breaks: false, actsDuring: false) }
            let trace = "seed \(seed)\n\(diary.joined(separator: "\n"))"
            let found = try DocumentApplierTests.differences(devices[0].read(), devices[1].read())
            #expect(found.isEmpty, "the devices differ\n\(found.joined(separator: "\n"))\n\(trace)")
            var content = try #require(try server.content())
            content.stamps = SyncDocument.Stamps()
            content.redirects = SyncDocument.Redirects()
            let there = try DocumentApplierTests.differences(devices[0].read(), content)
            #expect(there.isEmpty, "the server differs\n\(there.joined(separator: "\n"))\n\(trace)")

            let revision = server.revision
            for index in [1, 0] {
                try devices[index].restart()
                #expect(try await devices[index].run.run() == .synced)
            }
            #expect(server.revision == revision, "a revision without a change\n\(trace)")
            for device in devices { #expect(try device.files.incoming() == nil) }
        }
    }

    /// Everybody touches everything, also what the other one just changed or
    /// deleted, and makes things under the same names.
    @Test(arguments: SyncTestRandom.seeds) func bothEndUpTheSameWhateverHappens(seed: Int) async throws {
        let world = try World(seed: seed, shares: false)
        // Now and then one of them is to have no health data, for a while.
        world.devices[1].withHealthData = !seed.isMultiple(of: 3)
        for index in [0, 1] {
            for _ in 0..<8 { try world.act(index) }
            try await world.run(index, breaks: false, actsDuring: false)
            if index == 0 { #expect(try await world.devices[1].run.run() == .synced) }
        }
        for _ in 0..<30 {
            let index = Int.random(in: 0...1, using: &world.random)
            if world.random.chance(65) {
                try world.act(index)
            } else {
                try await world.run(index, breaks: true, actsDuring: true)
            }
        }
        world.allowHealthData()
        try await world.settle(seed)
    }

    /// Each touches only records of their own. Then whatever they did last
    /// to each of them is what both devices hold in the end.
    @Test(arguments: SyncTestRandom.seeds) func whatEachDidToTheirOwnRecordsSurvives(seed: Int) async throws {
        let world = try World(seed: seed, shares: true)
        #expect(try await world.devices[0].run.run() == .synced)
        #expect(try await world.devices[1].run.run() == .synced)
        for _ in 0..<60 {
            let index = Int.random(in: 0...1, using: &world.random)
            if world.random.chance(70) {
                try world.act(index)
            } else {
                try await world.run(index, breaks: true, actsDuring: true)
            }
        }
        // What each holds of their own, before they hear of the other's last.
        var expected = SyncDocument()
        for index in [0, 1] {
            let share = SyncTestUser.Share(number: UInt8(index))
            let reading = try world.devices[index].read()
            for record in reading.records(differingFrom: SyncDocument()) where record != .templateOrder {
                if SyncID(record.id).map({ share.holds($0.uuid) }) ?? share.holds(record.id) { expected.take(record, from: reading) }
            }
        }
        try await world.settle(seed)
        for device in world.devices {
            var reading = try device.read()
            #expect(Set(reading.templateOrder) == Set(reading.templates.filter { $0.value.deletedAt == nil }.keys))
            reading.templateOrder = []
            let lost = reading.records(differingFrom: expected)
            #expect(lost.isEmpty, "seed \(seed): \(lost.map(\.description).sorted())\n\(world.diary.joined(separator: "\n"))")
        }
    }

    // MARK: Broken off after every step

    /// Two devices that held the same and went on apart: changes to the same
    /// and to different records, new ones, deleted ones, photos. The first
    /// one has told the server; the second one's run is what the test is
    /// about.
    private func twoApart() async throws -> (server: MemorySyncServer, one: Device, other: Device) {
        let (server, clock) = (MemorySyncServer(), SyncTestClock())
        let (one, other) = (try Device(on: server, clock: clock), try Device(on: server, clock: clock))
        var random = SyncTestRandom(seed: 42)
        let ids = (0..<20).map { _ in random.uuid() }
        let curl = try one.addExercise("Cable Curl", id: ids[0])
        for number in 1...4 {
            one.measure(try one.addWorkout("Workout \(number)", id: ids[number], of: number == 1 ? curl : nil), average: 120 + number)
        }
        one.addMachine("Leg Press", id: ids[5], photo: 1)
        one.addGym("North", id: ids[6]).machines = try one.machines
        try one.addTemplate("Push", id: ids[7])
        #expect(try await one.run.run() == .synced)
        #expect(try await other.run.run() == .synced)
        clock.advance()

        func workout(_ number: Int, on device: Device) throws -> WorkoutSession {
            try #require(try device.workouts.first { $0.id == ids[number] })
        }
        try workout(1, on: one).notes = "From one"
        try workout(2, on: one).notes = "From one"
        one.context.delete(try workout(3, on: one))
        one.addMachine("Row", id: ids[8], photo: 2)
        one.addGym("South", id: ids[9])
        try one.rename(try #require(one.ownExercises.first), "Curl")
        try one.catalogExercises[0].restSeconds = 75
        #expect(try await one.run.run() == .synced)
        clock.advance()

        try workout(2, on: other).notes = "From the other"
        other.context.delete(try workout(4, on: other))
        other.addMachine("Pulldown", id: ids[10], photo: 3)
        other.addGym("south", id: ids[11])
        try other.addWorkout("Workout 5", id: ids[12], of: try other.ownExercises.first)
        try other.addTemplate("Pull", id: ids[13])
        try other.catalogExercises[1].setPhoto(Device.photo(4), in: other.context)
        try other.save()
        return (server, one, other)
    }

    private struct End: Equatable {
        var document: SyncDocument?
        var revision: Int
        var one: SyncDocument
        var other: SyncDocument
        var anchor: SyncAnchor?
    }

    /// The second one's run, once more where it was broken off, and then the
    /// first one's.
    private func finish(_ server: MemorySyncServer, _ one: Device, _ other: Device) async throws -> End {
        #expect(try await other.run.run() == .synced)
        #expect(try await one.run.run() == .synced)
        var anchor = try other.files.anchor()
        anchor?.datasetId = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
        for device in [one, other] { #expect(try device.files.incoming() == nil) }
        return End(document: try server.content(), revision: server.revision, one: try one.read(), other: try other.read(), anchor: anchor)
    }

    private func expect(_ end: End, is reference: End, _ what: String) throws {
        #expect(end.revision == reference.revision, "\(what)")
        let found = try DocumentApplierTests.differences(end.other, reference.other)
        #expect(end == reference, "\(what)\n\(found.joined(separator: "\n"))")
    }

    @Test func aRunBrokenOffAfterAnyStepEndsAsOneThatWasNot() async throws {
        var steps: [SyncRun.Step] = []
        let (server, one, other) = try await twoApart()
        other.after = { steps.append($0) }
        let reference = try await finish(server, one, other)
        #expect(reference.one == reference.other)
        #expect(reference.other.gyms.values.map { $0.name.lowercased() }.sorted() == ["north", "south"], "two of one name are one")
        #expect(reference.other.workouts.count == 3)
        #expect(Set(steps) == Set(SyncRun.Step.allCases), "the run goes through all there are")

        for stop in steps.indices {
            let (server, one, other) = try await twoApart()
            var passed = 0
            other.after = { _ in
                passed += 1
                if passed == stop + 1 { throw Device.Quit() }
            }
            await #expect(throws: Device.Quit.self) { try await other.run.run() }
            try other.restart()
            try expect(try await finish(server, one, other), is: reference, "quit after \(steps[stop]), step \(stop + 1)")
        }
    }

    /// The same for what is asked of the server: the question or the answer
    /// gets lost, and the app goes on.
    @Test func aRunWhoseRequestsGetLostEndsAsOneWhoseDidNot() async throws {
        let (server, one, other) = try await twoApart()
        other.line.forgetRequests()
        let reference = try await finish(server, one, other)
        let requests = other.line.requests
        #expect(Set(requests).count >= 5 && requests.contains(.write))

        for stop in requests.indices {
            for losesAnswer in [false, true] {
                let (server, one, other) = try await twoApart()
                var passed = 0
                let lose: (SyncLine.Request) throws -> Void = { _ in
                    passed += 1
                    if passed == stop + 1 { throw URLError(.networkConnectionLost) }
                }
                if losesAnswer { other.line.after = lose } else { other.line.before = lose }
                await #expect(throws: URLError.self) { try await other.run.run() }
                other.line.before = { _ in }
                other.line.after = { _ in }
                try expect(
                    try await finish(server, one, other), is: reference, "\(losesAnswer ? "answer to" : "question") \(stop + 1), \(requests[stop]), lost"
                )
            }
        }
    }
}
