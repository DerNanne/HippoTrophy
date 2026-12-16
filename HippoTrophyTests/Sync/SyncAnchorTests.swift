import Foundation
import Testing
@testable import HippoTrophy

/// What a device remembers of the server: what counts as changed here, what
/// it goes on from, and what a run would delete.
@MainActor
struct SyncAnchorTests {
    typealias Cases = DocumentMergeCases

    private let datasetId = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)

    private let device = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)

    private let turn = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000003")!)

    private func gym(_ name: String) -> SyncDocument.Gym {
        SyncDocument.Gym(name: name, machines: [])
    }

    private func workout(_ name: String) -> SyncDocument.Workout {
        SyncDocument.Workout(name: name, date: Cases.at(0), notes: "", durationSeconds: nil, gym: nil, healthImport: nil, exercises: [])
    }

    private func measured(_ calories: Int) -> SyncDocument.Measurements {
        SyncDocument.Measurements(heartRate: nil, energy: BurnedEnergy(active: calories, resting: nil))
    }

    /// Three gyms the server has and the store holds, the second in a
    /// spelling of its own.
    private var settled: SyncAnchor {
        var base = SyncDocument()
        base.gyms = [Cases.c(1): gym("North"), Cases.c(2): gym("South"), Cases.c(3): gym("West")]
        base.stamps.gyms = [Cases.c(1): Cases.at(1), Cases.c(2): Cases.at(2), Cases.c(3): Cases.at(3)]
        var reading = base
        reading.stamps = SyncDocument.Stamps()
        reading.gyms[Cases.c(2)] = gym("SOUTH")
        return SyncAnchor(device: device, datasetId: datasetId, etag: "5-aaaaaaaa", base: base, own: base, reading: reading, turn: turn)
    }

    // MARK: Stamping

    @Test func whatReadsAsBeforeIsNoChange() {
        var anchor = settled
        anchor.stamp(anchor.reading, withHealthData: true, at: Cases.at(60))
        #expect(anchor == settled)
        #expect(!anchor.hasNews)
    }

    @Test func aChangedAMadeAndADeletedRecordArePending() {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(1)] = gym("Northwest")
        store.gyms[Cases.c(3)] = nil
        store.gyms[Cases.c(4)] = gym("East")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60).addingTimeInterval(0.7))

        #expect(anchor.pending == [SyncRecord(.gyms, Cases.c(1)), SyncRecord(.gyms, Cases.c(3)), SyncRecord(.gyms, Cases.c(4))])
        #expect(anchor.own.gyms == [Cases.c(1): gym("Northwest"), Cases.c(2): gym("South"), Cases.c(4): gym("East")])
        #expect(anchor.own.stamps.gyms == [Cases.c(1): Cases.at(60), Cases.c(2): Cases.at(2), Cases.c(4): Cases.at(60)], "to the second")
        #expect(anchor.reading == store)
        #expect(anchor.base == settled.base)
    }

    /// A later look does not make an earlier change later.
    @Test func aChangeKeepsTheStampOfTheLookThatFoundIt() {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(1)] = gym("Northwest")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        store.gyms[Cases.c(3)] = gym("Far West")
        anchor.stamp(store, withHealthData: true, at: Cases.at(90))
        #expect(anchor.own.stamps.gyms == [Cases.c(1): Cases.at(60), Cases.c(2): Cases.at(2), Cases.c(3): Cases.at(90)])
    }

    @Test func aChangeTakenBackIsTheServersVersionAgain() {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(1)] = gym("Northwest")
        store.gyms[Cases.c(3)] = nil
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        anchor.stamp(settled.reading, withHealthData: true, at: Cases.at(90))
        #expect(anchor == settled)
    }

    @Test func theOrderOfTheShelfIsARecordLikeAnyOther() {
        var anchor = settled
        var store = anchor.reading
        store.templateOrder = [Cases.t(2), Cases.t(1)]
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(anchor.pending == [.templateOrder])
        #expect(anchor.own.stamps.templateOrder == Cases.at(60))
    }

    @Test func theCatalogOfANewerBuildIsNewsAndThatOfAnOlderIsNot() {
        var anchor = settled
        anchor.base.catalog.writtenByBuild = 5
        anchor.own.catalog.writtenByBuild = 5
        var store = anchor.reading
        store.catalog.writtenByBuild = 4
        store.catalog.exercises = ["row": Cases.catalogExercise("Row")]
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(!anchor.hasNews && anchor.own.catalog.exercises.isEmpty)

        store.catalog.writtenByBuild = 6
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(anchor.hasNews && anchor.own.catalog == store.catalog)
        #expect(anchor.pending.isEmpty, "it is no record")
    }

    /// What was measured is neither new, changed nor deleted for a device
    /// that is to say nothing of it — but gone with its workout.
    @Test func withoutHealthDataWhatWasMeasuredNeverLooksChanged() {
        var anchor = SyncAnchor(datasetId: datasetId, etag: "1-a", base: SyncDocument(), own: SyncDocument(), reading: SyncDocument())
        var store = SyncDocument()
        store.workouts = [Cases.d(1): workout("A"), Cases.d(2): workout("B"), Cases.d(3): workout("C")]
        store.measurements = [Cases.d(1): measured(100), Cases.d(2): measured(200)]
        anchor.stamp(store, withHealthData: true, at: Cases.at(1))
        anchor.confirm(anchor.own, etag: "2-b")

        store.measurements = [Cases.d(1): measured(150), Cases.d(3): measured(300)]
        anchor.stamp(store, withHealthData: false, at: Cases.at(2))
        #expect(anchor.pending.isEmpty)

        store.workouts[Cases.d(2)] = nil
        anchor.stamp(store, withHealthData: false, at: Cases.at(3))
        #expect(anchor.own.measurements == [Cases.d(1): measured(100)])

        anchor.stamp(store, withHealthData: true, at: Cases.at(4))
        #expect(anchor.own.measurements == store.measurements)
    }

    // MARK: What is in the store

    @Test func whatWasWithheldIsInTheStoreAsItWasRead() {
        var anchor = settled
        anchor.own.catalogSettings["hover-press"] = SyncDocument.CatalogSetting(restSeconds: 75, photo: nil)
        anchor.own.measurements[Cases.d(1)] = measured(150)
        anchor.reading.measurements[Cases.d(1)] = measured(100)
        anchor.withheld = [SyncRecord(.catalogSettings, "hover-press"), SyncRecord(.measurements, Cases.d(1))]
        #expect(anchor.held.catalogSettings.isEmpty)
        #expect(anchor.held.measurements == [Cases.d(1): measured(100)])
        #expect(anchor.held.gyms == anchor.own.gyms, "as the server has them, not as the store spells them")
    }

    // MARK: Where a run goes on from

    private func begin(
        _ known: SyncAnchor?, dataset: SyncID? = nil, etag: String? = "9-bbbbbbbb", document: SyncDocument? = nil, isKnown: Bool = false,
        store: SyncDocument? = nil, choice: SyncAnchor.Choice? = nil
    ) -> SyncAnchor? {
        SyncAnchor.begin(
            from: known, datasetId: dataset ?? datasetId, etag: etag, document: document, isKnown: isKnown,
            store: store ?? settled.reading, withHealthData: true, choice: choice, at: Cases.at(60)
        )
    }

    @Test func aLaterRevisionGoesOnFromTheAnchor() {
        #expect(begin(settled, document: settled.base) == settled)
        #expect(begin(settled, etag: settled.etag, document: settled.base, isKnown: true) == settled)
    }

    @Test(arguments: ["5-bbbbbbbb", "4-aaaaaaaa"]) func anEarlierRevisionIsTheUsersToChoose(etag: String) {
        #expect(begin(settled, etag: etag, document: settled.base) == nil)
    }

    @Test func anotherSetIsTheUsersToChooseUnlessItHoldsTheSame() {
        let other = SyncID(UUID())
        #expect(begin(settled, dataset: other, document: settled.base) == nil)
        #expect(begin(settled, dataset: other, etag: settled.etag, document: settled.base, isKnown: true)?.datasetId == other)
    }

    @Test func aServerThatHasNothingIsOfferedEverything() throws {
        let anchor = try #require(begin(settled, etag: nil))
        #expect(anchor.etag == nil && anchor.base == SyncDocument() && anchor.own.gyms == settled.reading.gyms)
        #expect(Set(anchor.own.stamps.gyms.values) == [Cases.at(60)])
        #expect(anchor.hasNews)
        #expect(begin(nil, etag: nil, store: SyncDocument())?.hasNews == true, "the first document, even of nothing")
    }

    @Test func whoHasNothingDoesNotAsk() {
        #expect(begin(nil, document: settled.base, store: SyncDocument())?.own == SyncDocument())
        #expect(begin(nil, document: SyncDocument())?.own.gyms == settled.reading.gyms)
        #expect(begin(nil, document: settled.base) == nil)
    }

    /// The server was empty, the first document got lost on the way, and
    /// another device was quicker. Both have data now.
    @Test func whoComesSecondToAnEmptyServerIsAsked() throws {
        var offered = try #require(begin(nil, etag: nil))
        var theirs = SyncDocument()
        theirs.gyms[Cases.c(9)] = gym("Elsewhere")
        theirs.catalogSettings["row"] = SyncDocument.CatalogSetting(restSeconds: 60, photo: nil)
        offered.send()
        #expect(begin(offered, document: theirs) == nil)
        #expect(begin(offered, document: theirs, choice: .server)?.own.gyms == settled.reading.gyms)

        // It did get there, and somebody has gone on with it.
        theirs.writes = offered.own.writes
        #expect(begin(offered, document: theirs) == offered)
        // Nothing to lose there.
        #expect(begin(offered, document: SyncDocument()) == offered)
    }

    /// What a device gets while it is still empty is no offer of its own.
    @Test func whoGaveWayIsNoStrangerLater() throws {
        var new = try #require(begin(nil, document: settled.base, store: SyncDocument()))
        var store = SyncDocument()
        store.gyms[Cases.c(4)] = gym("East")
        new.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(begin(new, document: settled.base, store: store) == new)
    }

    // MARK: What was sent

    /// Sent, and changed again before the answer: where that write got to the
    /// server, it is what the later change was made to.
    @Test func whatTheServerHasFromHereIsTheBaseOfWhatCameAfter() {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(1)] = gym("Northwest")
        store.gyms[Cases.c(3)] = nil
        store.gyms[Cases.c(4)] = gym("East")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        anchor.send()
        // Somebody has gone on since, with one of the three.
        var sent = anchor.own
        sent.gyms[Cases.c(4)] = nil
        anchor.stamp(settled.reading, withHealthData: true, at: Cases.at(90))
        #expect(anchor.pending.isEmpty)
        #expect(anchor.own.stamps.gyms[Cases.c(1)] == Cases.at(90), "later than what was sent")

        var got = anchor
        got.recognize(in: sent)
        #expect(got.pending == [SyncRecord(.gyms, Cases.c(1)), SyncRecord(.gyms, Cases.c(3)), SyncRecord(.gyms, Cases.c(4))])

        var didNot = anchor
        didNot.recognize(in: settled.base)
        #expect(didNot == anchor)
    }

    /// Any of those that went unanswered may be the one that got there.
    @Test func everyUnansweredWriteIsRemembered() {
        var anchor = settled
        var store = anchor.reading
        var writes: [SyncDocument] = []
        for minute in 1...3 {
            store.gyms[Cases.c(1)] = gym("North \(minute)")
            anchor.stamp(store, withHealthData: true, at: Cases.at(minute))
            anchor.send()
            writes.append(anchor.own)
            anchor.send()
            #expect(anchor.own == writes.last, "the same is sent under the same name")
        }
        #expect(anchor.sent.count == 3)
        for (number, write) in writes.enumerated() {
            var known = anchor
            known.recognize(in: write)
            #expect(known.base.gyms[Cases.c(1)] == gym("North \(number + 1)"))
        }
        for minute in 4...20 {
            store.gyms[Cases.c(1)] = gym("North \(minute)")
            anchor.stamp(store, withHealthData: true, at: Cases.at(minute))
            anchor.send()
        }
        #expect(anchor.sent.count == SyncAnchor.mostSent)
        anchor.confirm(anchor.own, etag: "6-b")
        #expect(anchor.sent.isEmpty && !anchor.hasNews)
    }

    /// Under another tag none of them can get there any more.
    @Test func aWriteOverAnOldTagIsForgotten() throws {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(4)] = gym("East")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        anchor.send()
        let same = try SyncPlan(anchor, server: settled.base, etag: settled.etag, withHealthData: true)
        #expect(same.anchor(withHealthData: true).sent == anchor.sent)
        let next = try SyncPlan(anchor, server: anchor.own, etag: "6-b", withHealthData: true)
        #expect(next.anchor(withHealthData: true).sent.isEmpty)
    }

    // MARK: Withheld and changed here

    /// Measured here while the device was to have no health data, and by
    /// another one, too: two changes to one record, which the merge tells.
    @Test func aChangeToWhatWasWithheldIsAConflict() throws {
        let record = SyncRecord(.measurements, Cases.d(1))
        var base = SyncDocument()
        base.workouts = [Cases.d(1): workout("A")]
        base.measurements = [Cases.d(1): measured(100)]
        base.stamps.measurements = [Cases.d(1): Cases.at(1)]
        let known = SyncAnchor(datasetId: datasetId, etag: "1-a", base: base, own: base, reading: base)
        var server = base
        server.measurements = [Cases.d(1): measured(130)]
        server.stamps.measurements = [Cases.d(1): Cases.at(10)]
        var anchor = try SyncPlan(known, server: server, etag: "2-b", withHealthData: false).anchor(withHealthData: false)
        #expect(anchor.withheld == [record])

        var store = base
        store.measurements = [Cases.d(1): measured(90)]
        anchor.stamp(store, withHealthData: true, at: Cases.at(20))
        let plan = try SyncPlan(anchor, server: server, etag: "2-b", withHealthData: true)
        #expect(plan.report.conflicts == [DocumentMerge.Report.Conflict(record: record.description, winner: .own)])
        #expect(plan.target.measurements == store.measurements)
        let next = plan.anchor(withHealthData: true)
        #expect(next.origins == SyncAnchor.Versions() && next.withheld.isEmpty)

        // The same as there is no conflict, and nothing to tell the server.
        anchor = try SyncPlan(known, server: server, etag: "2-b", withHealthData: false).anchor(withHealthData: false)
        anchor.stamp(server, withHealthData: true, at: Cases.at(20))
        #expect(!anchor.hasNews && anchor.origins == SyncAnchor.Versions() && anchor.withheld.isEmpty)
    }

    /// Measured and looked at, and switched off before it got there: it does
    /// not go up, whether or not it was sent. Switched on again, it does.
    @Test(arguments: [false, true], [false, true]) func whatWasMeasuredIsNotSentOnceThatIsSwitchedOff(isSent: Bool, getsThere: Bool) throws {
        let record = SyncRecord(.measurements, Cases.d(1))
        var anchor = SyncAnchor(datasetId: datasetId, etag: "1-a", base: SyncDocument(), own: SyncDocument(), reading: SyncDocument())
        var store = SyncDocument()
        store.workouts = [Cases.d(1): workout("A")]
        store.measurements = [Cases.d(1): measured(100)]
        anchor.stamp(store, withHealthData: true, at: Cases.at(1))
        if isSent { anchor.send() }
        let isThere = isSent && getsThere
        let server = isThere ? anchor.own : anchor.base
        anchor.stamp(store, withHealthData: false, at: Cases.at(2))
        let plan = try SyncPlan(anchor, server: server, etag: isThere ? "2-b" : "1-a", withHealthData: false)
        var next = plan.anchor(withHealthData: false)
        #expect(next.pending == (isThere ? [] : [SyncRecord(.workouts, Cases.d(1))]))
        #expect(next.own.holds(record) == isThere, "what is there is not taken from anybody")
        next.stamp(store, withHealthData: true, at: Cases.at(3))
        #expect(next.own.measurements == store.measurements)
    }

    // MARK: A run broken off

    /// A plan for two changed gyms and a new one, and the anchor it ends with.
    private func planned() throws -> SyncAnchor {
        var server = settled.base
        for number in 1...2 {
            server.gyms[Cases.c(number)] = gym("Server \(number)")
            server.stamps.gyms[Cases.c(number)] = Cases.at(30)
        }
        server.gyms[Cases.c(5)] = gym("Server 5")
        return try SyncPlan(settled, server: server, etag: "6-b", withHealthData: true).anchor(withHealthData: true)
    }

    @Test func aRunThatDidNotGetToTheStoreNeverWas() throws {
        #expect(try planned().reached(from: settled, in: settled.reading, withHealthData: true) == nil)
        var store = settled.reading
        store.gyms[Cases.c(1)] = gym("Mine 1")
        #expect(try planned().reached(from: settled, in: store, withHealthData: true) == nil, "nor where only the user changed something")
    }

    @Test func aRunThatGotThereIsDone() throws {
        let next = try planned()
        #expect(next.reading.gyms == [Cases.c(1): gym("Server 1"), Cases.c(2): gym("Server 2"), Cases.c(3): gym("West"), Cases.c(5): gym("Server 5")])
        #expect(next.reached(from: settled, in: next.reading, withHealthData: true) == next)
    }

    /// The user changed one that had come, deleted one nobody else touched,
    /// and made a new one.
    @Test func whatTheUserDidMeanwhileIsFoundByTheNextLook() throws {
        let next = try planned()
        var store = next.reading
        store.gyms[Cases.c(1)] = gym("Mine 1")
        store.gyms[Cases.c(3)] = nil
        store.gyms[Cases.c(4)] = gym("Mine 4")
        var anchor = try #require(next.reached(from: settled, in: store, withHealthData: true))
        #expect(anchor == next)
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(anchor.pending == [SyncRecord(.gyms, Cases.c(1)), SyncRecord(.gyms, Cases.c(3)), SyncRecord(.gyms, Cases.c(4))])
        #expect(anchor.own.gyms == store.gyms)
        #expect(anchor.own.stamps.gyms[Cases.c(1)] == Cases.at(60) && anchor.own.stamps.gyms[Cases.c(2)] == Cases.at(30))
    }

    /// Half of it is there, or the user happened to do the same as others.
    /// What is as before counts as not come yet, never as undone here.
    @Test func whatIsAsItWasBeforeComesWithTheNextRun() throws {
        let next = try planned()
        var known = settled
        known.confirmed.here = [SyncRecord(.gyms, Cases.c(9))]
        var store = settled.reading
        store.gyms[Cases.c(1)] = gym("Server 1")
        var anchor = try #require(next.reached(from: known, in: store, withHealthData: true))
        #expect(anchor.withheld == [SyncRecord(.gyms, Cases.c(2)), SyncRecord(.gyms, Cases.c(5))])
        #expect(anchor.confirmed.here == known.confirmed.here, "the user's yes is still to be used")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        #expect(!anchor.hasNews)
        let plan = try SyncPlan(anchor, server: anchor.base, etag: "6-b", withHealthData: true)
        #expect(plan.target.records(differingFrom: plan.held) == anchor.withheld)
        #expect(plan.target.gyms == next.own.gyms)
    }

    /// What is there under its old id takes the new one, as it is here.
    @Test func replacingTheServerMovesWhatWentElsewhereThere() throws {
        var server = SyncDocument()
        server.gyms = [Cases.c(1): gym("Theirs")]
        server.redirects.gyms = [Cases.c(2): Cases.c(1), Cases.c(3): Cases.c(1)]
        server.redirects.machines = [Cases.a(2): Cases.a(1)]
        server.redirects.exercises = [Cases.e(2): SyncDocument.ExerciseRedirect(into: .own(Cases.e(1)), fields: [SyncDocument.FieldMove(from: "reps", to: "f1")])]
        var store = SyncDocument()
        store.gyms = [Cases.c(2): gym("Mine"), Cases.c(3): gym("Mine, too")]
        store.machines = [Cases.a(2): Cases.machine("Row")]
        store.exercises = [Cases.e(2): Cases.exercise("Curl")]
        let anchor = SyncAnchor.replacing(server, etag: "9-b", with: store, in: datasetId, withHealthData: true, at: Cases.at(60))
        let plan = try SyncPlan(anchor, server: server, etag: "9-b", withHealthData: true)
        #expect(plan.target.gyms == [Cases.c(1): gym("Mine")])
        #expect(plan.target.machines == [Cases.a(1): Cases.machine("Row")])
        #expect(plan.target.exercises.keys.sorted() == [Cases.e(1)])
        let keys = store.exercises[Cases.e(2)]?.fields.map { $0.key == "reps" ? "f1" : $0.key }
        #expect(plan.target.exercises[Cases.e(1)]?.fields.map(\.key) == keys)
        #expect(plan.anchor(withHealthData: true).own.stamps.gyms == [Cases.c(1): Cases.at(60)])
    }

    // MARK: The device's data for the server's

    @Test func replacingTheServerKeepsWhatThisDeviceCannotSpeakOf() throws {
        var server = settled.base
        server.workouts = [Cases.d(1): workout("A"), Cases.d(2): workout("B")]
        server.measurements = [Cases.d(1): measured(100), Cases.d(2): measured(200)]
        server.catalogSettings = ["hover-press": SyncDocument.CatalogSetting(restSeconds: 75, photo: nil), "row": SyncDocument.CatalogSetting(restSeconds: 60, photo: nil)]
        var store = SyncDocument()
        store.workouts = [Cases.d(1): workout("A"), Cases.d(3): workout("C")]
        store.measurements = [Cases.d(3): measured(300)]
        store.catalog.exercises = ["row": Cases.catalogExercise("Row")]

        let anchor = SyncAnchor.replacing(server, etag: "9-b", with: store, in: datasetId, withHealthData: false, at: Cases.at(60))
        let plan = try SyncPlan(anchor, server: server, etag: "9-b", withHealthData: false)
        let result = plan.anchor(withHealthData: false).own

        #expect(result.gyms.isEmpty && result.workouts == store.workouts)
        #expect(result.measurements == [Cases.d(1): measured(100)])
        #expect(result.catalogSettings.keys.sorted() == ["hover-press"])
        #expect(plan.question == nil && !plan.changesStore)
    }

    // MARK: What a run would delete

    private func gyms(_ count: Int) -> SyncDocument {
        var document = SyncDocument()
        for number in 0..<count { document.gyms[Cases.c(number)] = gym("Gym \(number)") }
        return document
    }

    private func isTooMuch(_ gone: Int, of count: Int) -> Bool {
        let before = gyms(count)
        var after = before
        for number in 0..<gone { after.gyms[Cases.c(number)] = nil }
        let deletions = DeletionBrake.deletions(from: before, to: after)
        #expect(deletions.count == gone)
        return DeletionBrake.isTooMuch(deletions, of: before)
    }

    @Test func moreThanTwentyOrMoreThanHalfOfAKindIsTooMuch() {
        #expect(!isTooMuch(20, of: 100))
        #expect(isTooMuch(21, of: 100))
        #expect(!isTooMuch(4, of: 4), "of four, all may go")
        #expect(!isTooMuch(2, of: 5))
        #expect(isTooMuch(3, of: 5))
        #expect(!isTooMuch(3, of: 6), "half is not more than half")
        #expect(!isTooMuch(0, of: 0))
    }

    /// A store that comes up empty, of somebody who has little yet.
    @Test func nothingLeftOfALittleIsTooMuch() {
        var before = gyms(3)
        for number in 0..<3 { before.machines[Cases.a(number)] = Cases.machine("Machine \(number)") }
        before.workouts = [Cases.d(1): workout("A")]
        before.measurements = [Cases.d(1): measured(1)]
        before.templateOrder = [Cases.t(1)]
        #expect(DeletionBrake.isTooMuch(DeletionBrake.deletions(from: before, to: SyncDocument()), of: before))
        var after = SyncDocument()
        after.machines[Cases.a(0)] = before.machines[Cases.a(0)]
        #expect(!DeletionBrake.isTooMuch(DeletionBrake.deletions(from: before, to: after), of: before))
    }

    /// The few that go on the other side are nobody's question, whichever
    /// side that is.
    @Test func onlyTheSideOnWhichItIsTooMuchIsAskedAbout() {
        let all = gyms(10)
        let many = Set((0..<6).map { SyncRecord(.gyms, Cases.c($0)) })
        let few: Set = [SyncRecord(.gyms, Cases.c(9))]
        func question(here: Set<SyncRecord>, onServer: Set<SyncRecord>) -> DeletionBrake.Deletions? {
            DeletionBrake.question(
                about: DeletionBrake.Deletions(here: here, onServer: onServer), confirmed: DeletionBrake.Deletions(), here: all, onServer: all
            )
        }
        #expect(question(here: many, onServer: few) == DeletionBrake.Deletions(here: many))
        #expect(question(here: few, onServer: many) == DeletionBrake.Deletions(onServer: many))
        #expect(question(here: many, onServer: many) == DeletionBrake.Deletions(here: many, onServer: many))
        #expect(question(here: few, onServer: few) == nil)
    }

    /// Twenty-one of different kinds are twenty-one.
    @Test func allKindsCountTogether() {
        var before = gyms(100)
        for number in 0..<100 { before.machines[Cases.a(number)] = Cases.machine("Machine \(number)") }
        var after = before
        for number in 0..<10 { after.gyms[Cases.c(number)] = nil }
        for number in 0..<10 { after.machines[Cases.a(number)] = nil }
        #expect(!DeletionBrake.isTooMuch(DeletionBrake.deletions(from: before, to: after), of: before))
        after.machines[Cases.a(10)] = nil
        #expect(DeletionBrake.isTooMuch(DeletionBrake.deletions(from: before, to: after), of: before))
    }

    @Test func whatWentIntoAnotherOrWithItsWorkoutIsNotCounted() {
        var before = SyncDocument()
        before.exercises = [Cases.e(1): Cases.exercise("A"), Cases.e(2): Cases.exercise("B")]
        before.machines = [Cases.a(1): Cases.machine("A"), Cases.a(2): Cases.machine("B")]
        before.gyms = [Cases.c(1): gym("A"), Cases.c(2): gym("B")]
        before.workouts = [Cases.d(1): workout("A"), Cases.d(2): workout("B")]
        before.measurements = [Cases.d(1): measured(1), Cases.d(2): measured(2)]
        var after = SyncDocument()
        after.redirects.exercises[Cases.e(1)] = SyncDocument.ExerciseRedirect(into: .catalog("row"), fields: [])
        after.redirects.machines[Cases.a(1)] = Cases.a(2)
        after.redirects.gyms[Cases.c(1)] = Cases.c(2)
        after.workouts = [Cases.d(2): workout("B")]
        #expect(DeletionBrake.deletions(from: before, to: after) == [
            SyncRecord(.exercises, Cases.e(2)), SyncRecord(.machines, Cases.a(2)), SyncRecord(.gyms, Cases.c(2)),
            SyncRecord(.workouts, Cases.d(1)), SyncRecord(.measurements, Cases.d(2)),
        ])
    }

    // MARK: Files

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "sync-files-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func theAnchorComesBackFromItsFileAsItWas() throws {
        let files = SyncFiles(folder: folder())
        defer { try? FileManager.default.removeItem(at: files.folder) }
        #expect(try files.anchor() == nil && files.next() == nil)
        var anchor = settled
        anchor.own.catalog.exercises = ["row": Cases.catalogExercise("Row")]
        anchor.withheld = [.templateOrder, SyncRecord(.catalogSettings, "hover-press"), SyncRecord(.measurements, Cases.d(1))]
        anchor.confirmed = DeletionBrake.Deletions(here: [SyncRecord(.gyms, Cases.c(1))], onServer: [SyncRecord(.workouts, Cases.d(1))])
        try files.keep(anchor)
        #expect(try files.anchor() == anchor)

        anchor.own.gyms[Cases.c(1)] = nil
        anchor.own.gyms[Cases.c(2)] = gym("Southeast")
        anchor.send()
        anchor.origins.note(SyncRecord(.gyms, Cases.c(1)), from: settled.base)
        anchor.isOffer = true
        try files.keep(anchor)
        #expect(anchor.sent.first?.changes.records.count == 2)
        #expect(try files.anchor() == anchor)

        // The next one takes its place in one move.
        var next = anchor
        next.etag = "6-b"
        try files.keepNext(next)
        #expect(try files.next() == next && files.anchor() == anchor)
        try files.takeNext()
        #expect(try files.next() == nil && files.anchor() == next)
        #expect(throws: POSIXError.self) { try files.takeNext() }
        #expect(try files.anchor() == next)
        try files.dropNext()

        var report = DocumentMerge.Report()
        report.serverCreated = ["workouts/1"]
        let news = SyncNews(turn: next.turn, report: report)
        try files.keep(news)
        #expect(try files.news() == news)
        try files.dropNews()
        try files.dropNews()
        #expect(try files.news() == nil)
    }

    /// Taken for none, it would begin a sync anew over data both sides have.
    @Test(arguments: ["", "{}", #"{"version":2}"#, #"{"version":1}"#]) func aFileThatCannotBeReadIsNotTakenForNone(text: String) throws {
        let files = SyncFiles(folder: folder())
        defer { try? FileManager.default.removeItem(at: files.folder) }
        try FileManager.default.createDirectory(at: files.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: files.folder.appending(path: "anchor.json"))
        #expect(throws: SyncFiles.Problem.unreadable("anchor.json")) { try files.anchor() }
    }

    @Test func aRecordIsNamedAsTheMergeNamesIt() {
        for record in [SyncRecord(.workouts, Cases.d(1)), SyncRecord(.catalogSettings, "a/b"), .templateOrder] {
            #expect(SyncRecord(record.description) == record)
        }
        #expect(SyncRecord.templateOrder.description == "templateOrder")
        #expect(SyncRecord("workouts") == nil && SyncRecord("templateOrder/x") == nil && SyncRecord("what/x") == nil)
    }
}
