import Foundation
import Testing
@testable import HippoTrophy

/// What the user is told of what other devices did, and what taking it back
/// makes of it. Without a store: that is `SyncRunNoticeTests`.
@MainActor
struct SyncNoticeTests {
    private typealias Cases = DocumentMergeCases
    private typealias Item = SyncNotice.Item

    /// One device between runs: what it holds, and the notice it shows.
    @MainActor
    private struct Device {
        var anchor: SyncAnchor
        var notice: SyncNotice?
        private var revision = 1
        private var minute = 0

        var store: SyncDocument { anchor.reading }

        init(_ document: SyncDocument) {
            var reading = document
            reading.stamps = SyncDocument.Stamps()
            anchor = SyncAnchor(datasetId: Cases.id("b", 1), etag: "1-a", base: document, own: document, reading: reading)
        }

        /// The user does something here.
        mutating func change(_ change: (inout SyncDocument) -> Void) {
            var store = store
            change(&store)
            minute += 1
            anchor.stamp(store, withHealthData: true, at: Cases.at(100 + minute))
        }

        /// Another device did something to what the server has, and a run
        /// brings it here.
        mutating func receive(at stamp: Int = 500, _ change: (inout SyncDocument) -> Void) throws {
            var server = anchor.base
            change(&server)
            for record in server.records(differingFrom: anchor.base) where server.holds(record) { server.stamp(record, at: Cases.at(stamp)) }
            revision += 1
            let plan = try SyncPlan(anchor, server: server, etag: "\(revision)-a", withHealthData: true)
            let next = plan.anchor(withHealthData: true)
            if let news = plan.news(with: next) { notice = SyncNotice.after(news, notice) }
            anchor = next
            anchor.confirm(anchor.own, etag: "\(revision + 1)-a")
            revision += 1
        }

        @discardableResult
        mutating func undo(_ item: SyncRecord? = nil, evenIfChanged: Bool = false) throws -> SyncNotice.Undo {
            var store = store
            store.redirects = anchor.own.redirects
            let undo = try #require(try notice?.undoing(item, evenIfChanged: evenIfChanged, in: store))
            minute += 1
            anchor.own.redirects = undo.target.redirects
            anchor.stamp(undo.target, withHealthData: true, at: Cases.at(600 + minute))
            notice = notice?.having(undo, in: self.store)
            return undo
        }

        var texts: [String] { notice?.items.map(\.text) ?? [] }
    }

    private func device(_ prepare: (inout SyncDocument) -> Void = Cases.small) -> Device {
        Device(Cases.make("", base: prepare).base)
    }

    private let legs = SyncRecord(.workouts, Cases.d(1))
    private let pull = SyncRecord(.workouts, Cases.d(2))

    /// All but the stamps, which say when, and where ids went.
    private func expectSame(_ one: SyncDocument, _ other: SyncDocument, sourceLocation: SourceLocation = #_sourceLocation) {
        let differing = one.records(differingFrom: other)
        #expect(differing.isEmpty, "\(differing.map(\.description).sorted())", sourceLocation: sourceLocation)
    }

    // MARK: What it says

    @Test func eachThingIsSaidByItsNameAndWhatIsDifferent() throws {
        var device = device()
        try device.receive { server in
            server.workouts[Cases.d(1)]?.notes = "From the web"
            server.workouts[Cases.d(1)]?.exercises[0].sets[0].values[0].number = 70
            server.remove(workout: Cases.d(2))
            server.put(Cases.c(1), Cases.gym("North"), at: 1)
        }
        let items = try #require(device.notice?.items)
        #expect(items.map(\.change) == [.deleted, .changed, .added])
        #expect(items.map(\.text) == ["Pull of Dec 14 was deleted.", "Legs of Dec 14 was changed.", "Gym North was added."])
        #expect(items.map(\.differences) == [[], ["notes", "sets"], []])
        #expect(items.allSatisfy { $0.cameHere && !$0.isWarning && !$0.isOvertaken })
    }

    @Test func whatWasMeasuredIsSaidWithItsWorkout() throws {
        var device = device()
        try device.receive { $0.put(Cases.d(1), Cases.energy(300), at: 1) }
        #expect(device.texts == ["Legs of Dec 14 was changed."])
        #expect(device.notice?.items.first?.differences == ["heart rate and calories"])
        #expect(device.notice?.items.first?.id == legs)
        try device.undo(legs)
        #expect(device.store.measurements.isEmpty && device.notice == nil)
    }

    /// Nobody changed a hundred workouts: somebody deleted a gym.
    @Test func whatOnlyFollowsIsNotSaid() throws {
        var device = device { document in
            Cases.small(&document)
            document.put(Cases.c(1), Cases.gym("North"), at: 0)
            document.workouts[Cases.d(1)]?.gym = Cases.c(1)
            document.workouts[Cases.d(2)]?.gym = Cases.c(1)
        }
        let before = device.store
        try device.receive { server in
            server.remove(gym: Cases.c(1))
            server.workouts[Cases.d(1)]?.gym = nil
            server.workouts[Cases.d(2)]?.gym = nil
            server.exercises[Cases.e(1)]?.fields[0].label = "Load"
            server.workouts[Cases.d(1)]?.exercises[0].sets[0].values[0].label = "Load"
            server.remove(template: Cases.t(1))
            server.order([], at: 1)
        }
        #expect(device.texts == ["Template Legs was deleted.", "Gym North was deleted.", "Exercise Sled Push was changed."])
        // Taken back, they go along.
        try device.undo(SyncRecord(.gyms, Cases.c(1)))
        #expect(device.store.workouts.values.map(\.gym) == [Cases.c(1), Cases.c(1)])
        try device.undo()
        expectSame(device.store, before)
        #expect(device.notice == nil)
    }

    @Test func aTemplateThrownAwayIsDeletedAndOneTakenOutOfTheTrashIsAdded() throws {
        var device = device(Cases.threeTemplates)
        let id = try #require(device.store.templateOrder.first)
        let before = device.store
        try device.receive { server in
            server.templates[id]?.deletedAt = Cases.at(1)
            server.order(server.templateOrder.filter { $0 != id }, at: 1)
        }
        #expect(device.notice?.items.map(\.change) == [.deleted])
        try device.undo()
        expectSame(device.store, before)

        try device.receive { $0.templates[id]?.deletedAt = Cases.at(2); $0.order($0.templateOrder.filter { $0 != id }, at: 2) }
        try device.receive { $0.remove(template: id) }
        #expect(device.notice?.items.map(\.change) == [.deleted], "what becomes of it in the trash is nobody's news")
    }

    @Test func theFirstTimeIsNoNews() throws {
        let store = SyncDocument()
        let server = Cases.make("", base: Cases.small).base
        let anchor = try #require(SyncAnchor.begin(
            from: nil, datasetId: Cases.id("b", 1), etag: "1-a", document: server, isKnown: false,
            store: store, withHealthData: true, choice: nil, at: Cases.at(1)
        ))
        let plan = try SyncPlan(anchor, server: server, etag: "1-a", withHealthData: true)
        let news = try #require(plan.news(with: plan.anchor(withHealthData: true)))
        #expect(!news.report.serverCreated.isEmpty && news.stands.records.isEmpty)
        #expect(SyncNotice.after(news, nil) == nil)
    }

    // MARK: Both sides

    @Test(arguments: [true, false]) func ofTwoVersionsTheOtherOneCanBeHad(thisOneIsLater: Bool) throws {
        var device = device()
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        try device.receive(at: thisOneIsLater ? 5 : 500) { $0.workouts[Cases.d(1)]?.notes = "From there" }
        func notes() -> String? { device.store.workouts[Cases.d(1)]?.notes }
        let (here, there) = (
            "Legs of Dec 14 was changed here and on another device. This iPhone's version stands.",
            "Legs of Dec 14 was changed here and on another device. The other device's version stands."
        )
        #expect(notes() == (thisOneIsLater ? "From here" : "From there"))
        #expect(device.texts == [thisOneIsLater ? here : there])
        #expect(device.notice?.items[0].isWarning == true && device.notice?.items[0].differences == ["notes"])

        // To and fro, as often as the user likes.
        try device.undo(legs)
        #expect(notes() == (thisOneIsLater ? "From there" : "From here"))
        #expect(device.texts == [thisOneIsLater ? there : here])
        try device.undo(legs)
        #expect(notes() == (thisOneIsLater ? "From here" : "From there"))
        #expect(device.texts == [thisOneIsLater ? here : there])
    }

    /// What stood here against the other side did not come from there.
    @Test func takingBackAllLeavesWhatStoodHere() throws {
        var device = device()
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        try device.receive(at: 5) { server in
            server.workouts[Cases.d(1)]?.notes = "From there"
            server.workouts[Cases.d(2)]?.notes = "From there"
        }
        try device.undo()
        #expect(device.store.workouts[Cases.d(1)]?.notes == "From here")
        #expect(device.store.workouts[Cases.d(2)]?.notes == "")
        #expect(device.notice?.isClosed == true && device.notice?.items.map(\.id) == [legs], "to be looked up")
    }

    @Test func whatOneSideDeletedAndTheOtherChangedSaysSo() throws {
        var device = device()
        device.change { $0.remove(workout: Cases.d(1)); $0.workouts[Cases.d(2)]?.notes = "From here" }
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "From there"; $0.remove(workout: Cases.d(2)) }
        #expect(Set(device.texts) == [
            "Legs of Dec 14 was deleted here and changed on another device, so it is back.",
            "Pull of Dec 14 was deleted on another device and changed here, so it stays.",
        ])
        let stays = try #require(device.notice?.items.first { $0.id == pull })
        #expect(!stays.canSwitch && !stays.cameHere && stays.isWarning)
        try device.undo()
        #expect(device.store.workouts.keys.map(\.self) == [Cases.d(2)])
    }

    /// What was measured came from there, and the notes from here stood.
    @Test func aWorkoutAndWhatWasMeasuredGoEachTheirWay() throws {
        var device = device()
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        try device.receive(at: 5) { server in
            server.workouts[Cases.d(1)]?.notes = "From there"
            server.put(Cases.d(1), Cases.energy(300), at: 1)
        }
        try device.undo(legs)
        #expect(device.store.workouts[Cases.d(1)]?.notes == "From there")
        #expect(device.store.measurements[Cases.d(1)] == Cases.energy(300))
    }

    // MARK: Two become one

    @Test func whatWentIntoAnotherIsSaidAndStays() throws {
        var device = device { document in
            Cases.small(&document)
            document.put(Cases.e(2), Cases.exercise("Sledge"), at: 0)
        }
        device.change { $0.gyms[Cases.c(2)] = Cases.gym("North") }
        let moves = Cases.weightAndReps.map { SyncDocument.FieldMove(from: $0.key, to: $0.key) }
        try device.receive { server in
            server.put(Cases.c(1), Cases.gym("north"), at: 1)
            server.remove(exercise: Cases.e(1))
            server.redirects.exercises[Cases.e(1)] = SyncDocument.ExerciseRedirect(into: .own(Cases.e(2)), fields: moves)
            server.workouts[Cases.d(1)]?.exercises[0].exercise = .own(Cases.e(2))
        }
        #expect(device.texts == ["Exercise Sled Push was merged into Sledge.", "Gym North was there twice and is one now."])
        #expect(device.notice?.items.allSatisfy { !$0.cameHere && !$0.canSwitch && !$0.isWarning } == true)
        #expect(device.notice?.undoQuestion == nil)
        let after = device.store
        try device.undo()
        expectSame(device.store, after)
    }

    @Test func anExerciseThatGotANumberSaysWhy() throws {
        var device = device()
        device.change { $0.exercises[Cases.e(3)] = Cases.exercise("Hop") }
        try device.receive { $0.put(Cases.e(2), Cases.exercise("Hop", fields: [.init(key: "time", label: "Time", type: "duration")]), at: 1) }
        #expect(device.texts.contains("Exercise Hop 2 got its number because another exercise of that name logs something else."))
    }

    // MARK: One run after another

    @Test func severalRunsAreOneNoticeThatGoesBackToBeforeTheFirst() throws {
        var device = device()
        let before = device.store
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "Once" }
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "Twice"; $0.put(Cases.c(1), Cases.gym("North"), at: 1) }
        #expect(device.texts == ["Legs of Dec 14 was changed.", "Gym North was added."])
        try device.undo()
        expectSame(device.store, before)
        #expect(device.notice == nil)
    }

    @Test func whatCameAndWentAgainIsNoNews() throws {
        var device = device()
        try device.receive { $0.put(Cases.c(1), Cases.gym("North"), at: 1); $0.workouts[Cases.d(1)]?.notes = "Once" }
        try device.receive { $0.remove(gym: Cases.c(1)); $0.workouts[Cases.d(1)]?.notes = "" }
        #expect(device.notice == nil)
    }

    /// What the user made of it in between is what they want back.
    @Test func aChangeOfTheUsersInBetweenIsWhatComesBack() throws {
        var device = device()
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "Once" }
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        device.anchor.confirm(device.anchor.own, etag: "50-a")
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "Twice" }
        try device.undo()
        #expect(device.store.workouts[Cases.d(1)]?.notes == "From here")
    }

    @Test func onceClosedTheNextNewsBeginsAnew() throws {
        var device = device()
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "Once" }
        device.notice?.isClosed = true
        let closed = device.notice
        try device.receive { $0.catalog.writtenByBuild += 1 }
        #expect(device.notice == closed, "nothing to say")
        try device.receive { $0.workouts[Cases.d(2)]?.notes = "Twice" }
        #expect(device.notice?.isClosed == false && device.notice?.items.map(\.id) == [pull])
    }

    @Test func newsToldTwiceIsInItOnce() throws {
        let item = Cases.make("", base: Cases.small, server: { $0.workouts[Cases.d(1)]?.notes = "Once" })
        let anchor = SyncAnchor(datasetId: Cases.id("b", 1), etag: "1-a", base: item.base, own: item.base, reading: item.base)
        let plan = try SyncPlan(anchor, server: item.server, etag: "2-a", withHealthData: true)
        let news = try #require(plan.news(with: plan.anchor(withHealthData: true)))
        let notice = try #require(SyncNotice.after(news, nil))
        #expect(SyncNotice.after(news, notice) == notice)
    }

    // MARK: Taking it back

    @Test func whatWasChangedHereSinceStaysUnlessTheUserSaysSo() throws {
        var device = device()
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "From there"; $0.workouts[Cases.d(2)]?.notes = "From there" }
        device.change { $0.workouts[Cases.d(1)]?.notes = "Since" }
        try device.undo()
        #expect(device.store.workouts[Cases.d(1)]?.notes == "Since" && device.store.workouts[Cases.d(2)]?.notes == "")
        #expect(device.notice?.items.map(\.id) == [legs] && device.notice?.items[0].isOvertaken == true)
        #expect(device.notice?.isClosed == false)

        try device.undo(legs)
        #expect(device.store.workouts[Cases.d(1)]?.notes == "Since")
        try device.undo(legs, evenIfChanged: true)
        #expect(device.store.workouts[Cases.d(1)]?.notes == "" && device.notice == nil)
    }

    /// Going to and fro, it is the user's latest that is kept.
    @Test func ofTwoVersionsTheOneChangedSinceIsTheOther() throws {
        var device = device()
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "From there" }
        device.change { $0.workouts[Cases.d(1)]?.notes = "Since" }
        try device.undo(legs, evenIfChanged: true)
        #expect(device.store.workouts[Cases.d(1)]?.notes == "From here")
        try device.undo(legs)
        #expect(device.store.workouts[Cases.d(1)]?.notes == "Since")
    }

    /// The workout comes back with the exercise's name on it, and without the
    /// gym: neither is there any more.
    @Test func whatItPointedAtMayBeGone() throws {
        var device = device { document in
            Cases.small(&document)
            document.put(Cases.c(1), Cases.gym("North"), at: 0)
            document.workouts[Cases.d(1)]?.gym = Cases.c(1)
        }
        try device.receive { $0.remove(workout: Cases.d(1)) }
        device.change { $0.remove(gym: Cases.c(1)); $0.remove(exercise: Cases.e(1)) }
        try device.undo()
        let legs = try #require(device.store.workouts[Cases.d(1)])
        #expect(legs.gym == nil && legs.exercises[0].name == "Sled Push")
        #expect(legs.exercises[0].sets.count == 1)
    }

    /// Two gyms of one name are one, here as everywhere.
    @Test func aNameTakenSinceIsSharedNotDoubled() throws {
        var device = device { $0.put(Cases.c(2), Cases.gym("North"), at: 0); $0.put(Cases.d(1), Cases.workout("Legs", gym: Cases.c(2)), at: 0) }
        try device.receive { $0.remove(gym: Cases.c(2)); $0.workouts[Cases.d(1)]?.gym = nil }
        device.change { $0.gyms[Cases.c(1)] = Cases.gym("North") }
        try device.undo()
        #expect(device.store.gyms.keys.map(\.self) == [Cases.c(1)])
        #expect(device.store.workouts[Cases.d(1)]?.gym == Cases.c(1))
        #expect(device.anchor.own.redirects.gyms == [Cases.c(2): Cases.c(1)])
    }

    // MARK: In a few lines

    @Test func aFewAreNamedAndManyCounted() throws {
        var device = device { document in for number in 1...9 { document.put(Cases.d(number), Cases.workout("W\(number)"), at: 0) } }
        device.change { $0.workouts[Cases.d(9)]?.notes = "From here" }
        try device.receive { server in
            server.workouts[Cases.d(1)]?.notes = "From there"
            server.workouts[Cases.d(9)]?.notes = "From there"
        }
        #expect(device.notice?.summary().lines == ["W1 of Dec 14 was changed."])
        #expect(device.notice?.summary().warnings.count == 1)
        try device.receive { server in
            for number in 2...4 { server.workouts[Cases.d(number)]?.notes = "From there" }
            server.remove(workout: Cases.d(5))
            server.put(Cases.c(1), Cases.gym("North"), at: 1)
            server.put(Cases.c(2), Cases.gym("South"), at: 1)
        }
        let summary = try #require(device.notice?.summary())
        #expect(summary.lines == ["Deleted: 1 workout", "Changed: 4 workouts", "Added: 2 gyms"])
        #expect(summary.warnings.count == 1)
        #expect(device.notice?.undoQuestion
            == "1 deleted item comes back, 5 changed items are as before and 2 added items are deleted again. This goes to your other devices too.")
    }

    @Test func manyChangedOnBothSidesAreCountedAfterAFew() throws {
        var device = device { document in for number in 1...9 { document.put(Cases.d(number), Cases.workout("W\(number)"), at: 0) } }
        device.change { for number in 1...9 { $0.workouts[Cases.d(number)]?.notes = "From here" } }
        try device.receive { for number in 1...9 { $0.workouts[Cases.d(number)]?.notes = "From there" } }
        let warnings = try #require(device.notice?.summary().warnings)
        #expect(warnings.count == 4 && warnings.last == "6 more were changed on both sides.")
    }

    @Test func aNoticeIsTheSameInItsFile() throws {
        var device = device()
        device.change { $0.workouts[Cases.d(1)]?.notes = "From here" }
        try device.receive { $0.workouts[Cases.d(1)]?.notes = "From there"; $0.remove(workout: Cases.d(2)); $0.order([], at: 1) }
        device.notice?.foundInHealth([Cases.d(2)])
        let notice = try #require(device.notice)
        #expect(try SyncDocument.decoder.decode(SyncNotice.self, from: SyncDocument.encoder.encode(notice)) == notice)
    }
}
