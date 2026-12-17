import Foundation

/// What a run does with the server's document, worked out before any of it
/// is done: what the store is to say, what it would cost, and what the
/// anchor says once it is through.
nonisolated struct SyncPlan {
    /// What of the sync's data is in the store, and what is to be.
    let held: SyncDocument
    let target: SyncDocument
    let report: DocumentMerge.Report
    /// What the user has to say yes to first.
    let question: DeletionBrake.Deletions?
    /// The anchor once the store says `target`, all but its reading.
    private let anchor: SyncAnchor
    private let server: SyncDocument
    /// Whether this device is being given what the server has, for the first
    /// time or in place of what it had.
    private let isFirst: Bool

    /// - Parameters:
    ///   - known: the anchor, with what changed here up to now stamped.
    ///   - server: the document there, or the base where it is still that.
    init(_ known: SyncAnchor, server: SyncDocument, etag: String?, withHealthData: Bool) throws {
        var anchor = known
        anchor.recognize(in: server)
        // Only now: what did get there is the server's.
        if !withHealthData { anchor.takeBackWhatWasMeasured() }
        var base = anchor.base
        base.take(anchor.origins)
        let outcome = try DocumentMerge.merge(base: base, own: anchor.own, server: server)
        let result = outcome.result
        let held = anchor.held

        var target = result
        var withheld: Set<SyncRecord> = []
        for record in result.records(differingFrom: held) where !Self.isStorable(record, of: result, on: anchor.reading, withHealthData: withHealthData) {
            target.take(record, from: held)
            withheld.insert(record)
        }
        let deletions = DeletionBrake.Deletions(
            here: DeletionBrake.deletions(from: held, to: target), onServer: DeletionBrake.deletions(from: server, to: result)
        )

        var next = anchor
        next.base = server
        next.etag = etag
        next.own = result
        next.withheld = withheld
        next.origins = SyncAnchor.Versions()
        // Under another tag, none of what was sent over the old one can get
        // there any more.
        if etag != known.etag { next.sent = [] }
        if next.hasNews { next.send() }
        // A yes is to what is being deleted, not to whatever comes later.
        next.confirmed.here = []
        next.confirmed.onServer.formIntersection(deletions.onServer)
        if target != held || outcome.report != DocumentMerge.Report() { next.turn = SyncID(UUID()) }

        self.held = held
        self.target = target
        self.anchor = next
        self.server = server
        isFirst = known.etag == nil && !known.isOffer
        report = outcome.report
        question = DeletionBrake.question(about: deletions, confirmed: anchor.confirmed, here: held, onServer: server)
    }

    /// Whether this device may and can put the record into its store.
    private static func isStorable(_ record: SyncRecord, of result: SyncDocument, on device: SyncDocument, withHealthData: Bool) -> Bool {
        switch record.kind {
        // What was measured goes with its workout.
        case .measurements: withHealthData || !result.holds(SyncRecord(.workouts, record.id))
        case .catalogSettings: device.catalog.exercises[record.id] != nil
        default: true
        }
    }

    var changesStore: Bool {
        !target.records(differingFrom: held).isEmpty
    }

    /// What the user is told of it; nil where that is nothing.
    /// - Parameters:
    ///   - next: the anchor from now on, as far as it is known.
    ///   - unseen: see `SyncNews`.
    func news(with next: SyncAnchor, unseen: SyncAnchor.Versions = SyncAnchor.Versions()) -> SyncNews? {
        guard report != DocumentMerge.Report() else { return nil }
        guard !isFirst else { return SyncNews(turn: next.turn, report: report) }
        return SyncNews(
            turn: next.turn, report: report, changed: target.records(differingFrom: held),
            before: anchor.reading, after: next.reading, merged: anchor.own, server: server, unseen: unseen
        )
    }

    /// The anchor from now on.
    /// - Parameter store: what the store reads as with `target` in it. Nil
    ///   before that: then it is what it should read as, if it spelled
    ///   everything as it is told.
    func anchor(reading store: SyncDocument? = nil, withHealthData: Bool) -> SyncAnchor {
        var next = anchor
        if let store {
            next.reading = anchor.visible(store, withHealthData: withHealthData)
        } else {
            for record in target.records(differingFrom: held) { next.reading.take(record, from: target) }
        }
        // Only what the sync says is stamped, never what the store does.
        next.reading.stamps = SyncDocument.Stamps()
        // The store is not there yet: it has to be saved first.
        if changesStore { next.mark = nil }
        return next
    }
}
