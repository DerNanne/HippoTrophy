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
        private let refuses: Bool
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
            refuses = !shares
        }

        func act(_ index: Int) throws {
            try users[index].doSomething()
            isDirty[index] = true
            clock.advance(Double(Int.random(in: 0...90, using: &random)))
            diary.append("\(index): \(users[index].diary.last ?? "nothing")")
        }

        func didSomething() { isDirty = [true, true] }

        /// What the second device measured meanwhile is news then.
        func allowHealthData() {
            if !devices[1].withHealthData { isDirty[1] = true }
            devices[1].withHealthData = true
        }

        /// A run that may be broken off, by the network, by the end of the
        /// app or by a save that fails, and in which the user may go on.
        func run(_ index: Int, breaks: Bool, actsDuring: Bool) async throws {
            let device = devices[index]
            var refused: Set<SyncRecord> = []
            let revision = server.revision
            let wasDirty = isDirty[index]
            let quitAfter = breaks && random.chance(50) ? Int.random(in: 1...12, using: &random) : 0
            let failAt = breaks && random.chance(30) ? Int.random(in: 1...5, using: &random) : 0
            let losesAnswer = random.chance(50)
            let isFull = breaks && quitAfter == 0 && random.chance(30)
            let actsAt = actsDuring && random.chance(40) ? Int.random(in: 1...3, using: &random) : 0
            var (steps, asked, answered) = (0, 0, 0)
            device.after = { [unowned self] step in
                steps += 1
                if steps == quitAfter {
                    brokenOff["\(step)", default: 0] += 1
                    throw Device.Quit()
                }
                if step == .wroteStore, isFull { device.isFull = true }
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
                    // Where each has records of their own, what they did to
                    // them has to stand.
                    if refuses, random.chance(50) {
                        refused.formUnion(deletions.here.union(deletions.onServer))
                        try device.run.refuse(deletions)
                        brokenOff["a no", default: 0] += 1
                        diary.append("\(index): no to \(deletions.here.count) here, \(deletions.onServer.count) there")
                    } else {
                        try device.run.confirm(deletions)
                    }
                    outcome = try await device.run.run()
                }
                #expect(outcome == .synced, "\(diary.joined(separator: "\n"))")
                diary.append("\(index): synced, revision \(server.revision)")
                if actsAt == 0, let content = try server.content() {
                    let gone = refused.filter { !content.holds($0) }
                    #expect(gone.isEmpty, "deleted all the same: \(gone)\n\(diary.joined(separator: "\n"))")
                }
                if !wasDirty && refused.isEmpty && asked > 0 && actsAt == 0 {
                    #expect(server.revision == revision, "wrote without a change\n\(diary.joined(separator: "\n"))")
                }
                isDirty[index] = actsAt > 0 && actsAt <= asked
            } catch is Device.Quit {
                diary.append("\(index): quit")
                try restart(index)
            } catch is Device.Full {
                device.isFull = false
                // The next save of the app's own takes it along, or it is
                // gone: with the app, or rolled back, which SwiftData does
                // not survive often enough to have it here.
                let isGone = random.chance(50)
                brokenOff[isGone ? "a save, and gone" : "a save", default: 0] += 1
                diary.append("\(index): not saved\(isGone ? ", and gone" : "")")
                if isGone { try restart(index) }
            } catch is URLError {
                diary.append("\(index): network gone")
                if random.chance(30) { try restart(index) }
            }
        }

        /// Takes back what the notice names, or one thing of it.
        func undo(_ index: Int) async throws {
            guard let items = devices[index].run.notice?.items, !items.isEmpty else { return }
            let item = random.chance(50) ? nil : items.filter { $0.action != nil }.randomElement(using: &random)
            guard let undo = try await devices[index].run.undo(item?.id, evenIfChanged: item != nil && random.chance(50)) else { return }
            isDirty[index] = true
            clock.advance()
            let count = (undo.undone.count, undo.overtaken.count)
            diary.append("\(index): took back \(item.map { "\($0.id)" } ?? "all"), \(count.0) records and not \(count.1)")
            brokenOff["taken back", default: 0] += 1
        }

        /// A run of which nothing gets lost but the answer to its write.
        /// - Returns: whether it was.
        func run(_ index: Int, losingTheAnswer losesAnswer: Bool) async throws -> Bool {
            let device = devices[index]
            if losesAnswer { device.line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } } }
            defer { device.line.after = { _ in } }
            do {
                while case .needsConfirmation(let deletions) = try await device.run.run() { try device.run.confirm(deletions) }
                diary.append("\(index): synced, revision \(server.revision)")
                return false
            } catch is URLError {
                diary.append("\(index): synced, revision \(server.revision), unheard")
                return true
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
            content.writes = [:]
            let there = try DocumentApplierTests.differences(devices[0].read(), content)
            #expect(there.isEmpty, "the server differs\n\(there.joined(separator: "\n"))\n\(trace)")

            let revision = server.revision
            for index in [1, 0] {
                try devices[index].restart()
                #expect(try await devices[index].run.run() == .synced)
            }
            #expect(server.revision == revision, "a revision without a change\n\(trace)")
            for device in devices { #expect(try device.files.next() == nil) }
        }
    }

    /// Everybody touches everything, also what the other one just changed or
    /// deleted, and makes things under the same names.
    @Test(arguments: SyncTestRandom.seeds) func bothEndUpTheSameWhateverHappens(seed: Int) async throws {
        let world = try World(seed: seed, shares: false)
        // Now and then one of them is to have no health data, for a while.
        world.devices[1].withHealthData = !seed.isMultiple(of: 3)
        // Every other time there is enough for the sync to ask about what goes.
        if seed.isMultiple(of: 2) { try world.users[0].makeALot() }
        for index in [0, 1] {
            for _ in 0..<8 { try world.act(index) }
            try await world.run(index, breaks: false, actsDuring: false)
            if index == 0 { #expect(try await world.devices[1].run.run() == .synced) }
        }
        for _ in 0..<30 {
            let index = Int.random(in: 0...1, using: &world.random)
            if world.random.chance(60) {
                try world.act(index)
            } else if world.random.chance(80) {
                try await world.run(index, breaks: true, actsDuring: true)
            } else {
                try await world.undo(index)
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

    private func onShelf(_ document: SyncDocument) -> SyncDocument {
        var document = document
        document.templates = document.templates.filter { $0.value.deletedAt == nil }
        return document
    }

    /// Taken back right away, what came was never there, whatever it was.
    /// Each touches only records of their own, so nothing of what is here is
    /// part of it. What goes on in Recently Deleted is nobody's news, and
    /// stays.
    @Test(arguments: SyncTestRandom.seeds) func takenBackAllIsAsItWasBefore(seed: Int) async throws {
        let world = try World(seed: seed, shares: true)
        for device in world.devices { #expect(try await device.run.run() == .synced) }
        var takenBack = 0
        for _ in 0..<6 {
            for _ in 0..<8 { try world.act(0) }
            for _ in 0..<3 { try world.act(1) }
            try await world.run(0, breaks: false, actsDuring: false)
            try world.devices[1].run.closeNotice()
            try world.devices[1].save()
            let before = onShelf(try world.devices[1].read())
            try await world.run(1, breaks: false, actsDuring: false)
            guard let notice = world.devices[1].run.notice, !notice.isClosed else { continue }
            // All at once, or one by one in any order: it comes to the same.
            if world.random.chance(50) {
                // Each one goes away: no more turns than there are items.
                let count = world.devices[1].run.notice?.items.count ?? 0
                for _ in 0..<count {
                    guard let item = world.devices[1].run.notice?.items.filter({ $0.action != nil }).randomElement(using: &world.random) else { break }
                    let undo = try #require(try await world.devices[1].run.undo(item.id))
                    #expect(undo.overtaken.isEmpty && !undo.undone.isEmpty)
                    takenBack += undo.undone.count
                }
                #expect(world.devices[1].run.notice?.items.contains { $0.action != nil } != true)
            } else {
                let undo = try #require(try await world.devices[1].run.undo())
                #expect(undo.overtaken.isEmpty)
                takenBack += undo.undone.count
            }
            let differing = onShelf(try world.devices[1].read()).records(differingFrom: before).subtracting([.templateOrder])
            #expect(differing.isEmpty, "seed \(seed): \(differing.map(\.description).sorted())\n\(world.diary.joined(separator: "\n"))")
        }
        #expect(takenBack > 10)
        world.didSomething()
        try await world.settle(seed)
    }

    /// A lost answer changes nothing: the same two people do the same, once
    /// with every answer and once without some, and both end up with the
    /// same, down to the stamps and the number of revisions — also where the
    /// other one went on with what had got there unheard.
    @Test(arguments: SyncTestRandom.seeds) func aLostAnswerChangesNothing(seed: Int) async throws {
        var ends: [(document: SyncDocument, revision: Int, devices: [SyncDocument], diary: String)] = []
        for losesAnswers in [false, true] {
            let world = try World(seed: seed, shares: false)
            var luck = SyncTestRandom(seed: seed * 10 + 9)
            var lost = 0
            for index in [0, 1] { #expect(try await world.devices[index].run.run() == .synced) }
            for _ in 0..<60 {
                let index = Int.random(in: 0...1, using: &world.random)
                if world.random.chance(65) {
                    try world.act(index)
                } else {
                    let isUnlucky = luck.chance(60)
                    if try await world.run(index, losingTheAnswer: losesAnswers && isUnlucky) { lost += 1 }
                }
            }
            #expect(!losesAnswers || lost > 0)
            try await world.settle(seed)
            var document = try #require(try world.server.content())
            document.writes = [:]
            ends.append((document, world.server.revision, try world.devices.map { try $0.read() }, world.diary.joined(separator: "\n")))
        }
        let found = try DocumentApplierTests.differences(ends[1].document, ends[0].document)
        #expect(found.isEmpty, "seed \(seed)\n\(found.joined(separator: "\n"))\n\(ends[1].diary)")
        #expect(ends[1].document == ends[0].document && ends[1].devices == ends[0].devices, "seed \(seed)")
        #expect(ends[1].revision == ends[0].revision, "seed \(seed)\n\(ends[1].diary)")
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
        for device in [one, other] { #expect(try device.files.next() == nil) }
        // Without what is somebody else's name every time.
        var document = try server.content()
        document?.writes = [:]
        var anchor = try other.files.anchor()
        #expect(anchor?.sent.isEmpty == true)
        anchor?.datasetId = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
        anchor?.device = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
        anchor?.turn = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000003")!)
        anchor?.base.writes = [:]
        anchor?.own.writes = [:]
        let revision = anchor?.etag?.split(separator: "-").first
        anchor?.etag = revision.map(String.init)
        return End(document: document, revision: server.revision, one: try one.read(), other: try other.read(), anchor: anchor)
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

    // MARK: The first connection

    enum First: CaseIterable {
        case empty, takesTheServers, takesTheDevices
    }

    /// A device that meets a server with data for the first time.
    private func first(_ kind: First) async throws -> (server: MemorySyncServer, one: Device, new: Device) {
        let (server, clock) = (MemorySyncServer(), SyncTestClock())
        let one = try Device(on: server, clock: clock)
        var random = SyncTestRandom(seed: 43)
        one.measure(try one.addWorkout("Morning", id: random.uuid()), average: 120)
        one.addMachine("Leg Press", id: random.uuid(), photo: 1)
        try one.addExercise("Cable Curl", id: random.uuid())
        #expect(try await one.run.run() == .synced)
        clock.advance()
        let new = try Device(on: server, clock: clock)
        if kind != .empty {
            for number in 1...7 { try new.addWorkout("Evening \(number)", id: random.uuid()) }
            new.addMachine("Row", id: random.uuid(), photo: 2)
            try new.save()
        }
        return (server, one, new)
    }

    /// Asked again wherever the question still stands.
    private func connect(_ new: Device, _ kind: First) async throws -> SyncRun.Outcome {
        let outcome = try await new.run.run()
        guard outcome == .needsChoice else { return outcome }
        return try await new.run.run(choosing: kind == .takesTheDevices ? .device : .server)
    }

    @Test(arguments: First.allCases, [false, true])
    func aFirstConnectionBrokenOffAnywhereEndsAsOneThatWasNot(kind: First, losesAnswers: Bool) async throws {
        let (server, one, new) = try await first(kind)
        var steps: [SyncRun.Step] = []
        new.after = { steps.append($0) }
        #expect(try await connect(new, kind) == .synced)
        #expect(try await one.run.run() == .synced)
        let reference = (try new.read(), try one.read(), server.revision)
        #expect(reference.0 == reference.1)

        for stop in 1...(losesAnswers ? new.line.requests.count : steps.count) {
            let (server, one, new) = try await first(kind)
            var passed = 0
            if losesAnswers {
                new.line.after = { _ in
                    passed += 1
                    if passed == stop { throw URLError(.networkConnectionLost) }
                }
            } else {
                new.after = { _ in
                    passed += 1
                    if passed == stop { throw Device.Quit() }
                }
            }
            await #expect(throws: (any Error).self) { try await connect(new, kind) }
            new.line.after = { _ in }
            try new.restart()
            #expect(try await connect(new, kind) == .synced)
            #expect(try await one.run.run() == .synced)
            let what = losesAnswers ? "answer \(stop) lost" : "quit after \(steps[stop - 1]), step \(stop)"
            for (device, reference) in [(new, reference.0), (one, reference.1)] {
                let found = try DocumentApplierTests.differences(device.read(), reference)
                #expect(found.isEmpty, "\(what)\n\(found.joined(separator: "\n"))")
            }
            #expect(server.revision == reference.2, "\(what)")
            #expect(try new.files.next() == nil, "\(what)")
        }
    }
}
