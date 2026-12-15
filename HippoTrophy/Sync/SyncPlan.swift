import Foundation

/// What a run does with the server's document, worked out before any of it
/// is done: what the store is to say, what it would cost, and what the
/// anchor says once it is through.
nonisolated struct SyncPlan {
    /// What of the sync's data is in the store, and what is to be.
    let held: SyncDocument
    let target: SyncDocument
    let report: DocumentMerge.Report
    let deletions: DeletionBrake.Deletions
    /// Whether the user has to say yes first.
    let needsConfirmation: Bool
    /// The anchor once the store says `target`, all but its reading: what
    /// the store then reads as is only known when it does.
    private let anchor: SyncAnchor

    /// - Parameters:
    ///   - known: the anchor, with what changed here up to now stamped.
    ///   - server: the document there, or the base where it is still that.
    init(_ known: SyncAnchor, server: SyncDocument, etag: String?, withHealthData: Bool) throws {
        var anchor = known
        anchor.recognize(in: server)
        let outcome = try DocumentMerge.merge(base: anchor.base, own: anchor.own, server: server)
        let result = outcome.result
        let held = anchor.held

        var target = result
        var withheld: Set<SyncRecord> = []
        for record in result.records(differingFrom: held) where !Self.isStorable(record, of: result, on: anchor.reading, withHealthData: withHealthData) {
            target.take(record, from: held)
            withheld.insert(record)
        }

        var next = anchor
        next.base = server
        next.etag = etag
        next.own = result
        next.withheld = withheld
        // Still the document of before: what was sent may be on its way.
        if next.etag != known.etag || next.hasNews { next.send() }

        self.held = held
        self.target = target
        self.anchor = next
        report = outcome.report
        deletions = DeletionBrake.Deletions(
            here: DeletionBrake.deletions(from: held, to: target), onServer: DeletionBrake.deletions(from: server, to: result)
        )
        needsConfirmation = !DeletionBrake.lets(deletions, confirmed: anchor.confirmed, here: held, onServer: server)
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

    /// The anchor from now on.
    /// - Parameter store: what the store reads as with `target` in it; nil
    ///   where it said that before.
    func anchor(reading store: SyncDocument?, withHealthData: Bool) -> SyncAnchor {
        var next = anchor
        if let store { next.reading = anchor.visible(store, withHealthData: withHealthData) }
        next.confirmed.here = []
        return next
    }
}
