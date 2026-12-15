import Foundation
import Testing
@testable import HippoTrophy

/// What a device remembers of the server: what counts as changed here, what
/// it goes on from, and what a run would delete.
@MainActor
struct SyncAnchorTests {
    typealias Cases = DocumentMergeCases

    private let datasetId = SyncID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)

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
        return SyncAnchor(datasetId: datasetId, etag: "5-aaaaaaaa", base: base, own: base, reading: reading)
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
        offered.own.catalogSettings = theirs.catalogSettings
        offered.send()
        #expect(begin(offered, document: theirs) == nil)
        #expect(begin(offered, document: theirs, choice: .server)?.own.gyms == settled.reading.gyms)

        // It did get there, and somebody has gone on with it.
        theirs.gyms[Cases.c(1)] = gym("North")
        #expect(begin(offered, document: theirs) == offered)
        // Nothing to lose there.
        #expect(begin(offered, document: SyncDocument()) == offered)
    }

    @Test func whatWasComingInBelongsToOneAnchor() {
        let incoming = SyncIncoming(datasetId: datasetId, knownEtag: "5-aaaaaaaa", etag: "6-b", document: SyncDocument())
        var anchor = settled
        #expect(incoming.belongs(to: anchor))
        anchor.etag = "6-b"
        #expect(incoming.belongs(to: anchor))
        anchor.etag = "7-c"
        #expect(!incoming.belongs(to: anchor))
        anchor = settled
        anchor.datasetId = SyncID(UUID())
        #expect(!incoming.belongs(to: anchor))
    }

    // MARK: What was sent

    /// Sent, and changed again before the answer: where the server has it as
    /// it was sent, that is what the later change was made to.
    @Test func whatTheServerHasFromHereIsTheBaseOfWhatCameAfter() {
        var anchor = settled
        var store = anchor.reading
        store.gyms[Cases.c(1)] = gym("Northwest")
        store.gyms[Cases.c(3)] = nil
        store.gyms[Cases.c(4)] = gym("East")
        anchor.stamp(store, withHealthData: true, at: Cases.at(60))
        anchor.send()
        let sent = anchor.own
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
        let result = plan.anchor(reading: nil, withHealthData: false).own

        #expect(result.gyms.isEmpty && result.workouts == store.workouts)
        #expect(result.measurements == [Cases.d(1): measured(100)])
        #expect(result.catalogSettings.keys.sorted() == ["hover-press"])
        #expect(!plan.needsConfirmation && !plan.changesStore)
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
        #expect(try files.anchor() == nil && files.incoming() == nil)
        var anchor = settled
        anchor.own.catalog.exercises = ["row": Cases.catalogExercise("Row")]
        anchor.withheld = [.templateOrder, SyncRecord(.catalogSettings, "hover-press"), SyncRecord(.measurements, Cases.d(1))]
        anchor.confirmed = DeletionBrake.Deletions(here: [SyncRecord(.gyms, Cases.c(1))], onServer: [SyncRecord(.workouts, Cases.d(1))])
        try files.keep(anchor)
        #expect(try files.anchor() == anchor)

        anchor.own.gyms[Cases.c(1)] = nil
        anchor.own.gyms[Cases.c(2)] = gym("Southeast")
        anchor.send()
        try files.keep(anchor)
        #expect(anchor.sent?.records.count == 2)
        #expect(try files.anchor() == anchor)

        let incoming = SyncIncoming(datasetId: datasetId, knownEtag: "4-a", etag: nil, document: anchor.own)
        try files.keep(incoming)
        #expect(try files.incoming() == incoming)
        try files.dropIncoming()
        try files.dropIncoming()
        #expect(try files.incoming() == nil)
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
