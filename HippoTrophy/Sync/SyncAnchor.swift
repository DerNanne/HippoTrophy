import Foundation

/// What this device remembers of the server between two runs. It belongs
/// together and is written and replaced as one.
///
/// Three documents:
/// - `base`: as the server last gave or confirmed it.
/// - `own`: the base with what was changed on this device since, each
///   changed record stamped. Where it differs from the base is what the
///   server has yet to get.
/// - `reading`: what the store read as when it was last looked at.
///
/// A change is found by comparing the store with the last reading, never
/// with the base. A record the store spells its own way reads the same
/// every time, so it is no change, and the server's version of it goes back
/// up untouched.
nonisolated struct SyncAnchor: Codable, Equatable {
    /// Rises when this file changes, and with every new format of the
    /// document: there are three of them in it.
    static let currentVersion = 1

    var version = SyncAnchor.currentVersion
    /// The server's set of data. Under another id it is another set, and
    /// nothing here says anything about it.
    var datasetId: SyncID
    /// The server's tag for the base; nil until it has a document.
    var etag: String?
    var base: SyncDocument
    var own: SyncDocument
    var reading: SyncDocument
    /// Records of `own` that did not go into the store, which holds what
    /// `reading` says instead: what was measured, on a device that is to
    /// have no health data, and what was set on a catalog exercise this app
    /// is too old to know. They go in once they may.
    var withheld: Set<SyncRecord> = []
    /// The changes sent last, until the server says that it has them.
    var sent: Sent?
    /// The deletions the user said yes to — see `DeletionBrake`.
    var confirmed = DeletionBrake.Deletions()

    /// Records as they were sent; one that is not in `versions` was deleted.
    struct Sent: Codable, Equatable {
        var records: Set<SyncRecord>
        var versions: SyncDocument
    }

    // MARK: What changed here

    /// Notes what changed in the store since the last reading. Each record
    /// that did is this device's from now on, stamped with `now` — unless it
    /// is back to what the server has: then there is nothing to tell it.
    mutating func stamp(_ store: SyncDocument, withHealthData: Bool, at now: Date) {
        let new = visible(store, withHealthData: withHealthData)
        // The document carries moments to the second.
        let moment = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
        for record in new.records(differingFrom: reading) {
            if new.isSame(record, in: base), sent?.records.contains(record) != true {
                own.take(record, from: base)
            } else {
                own.take(record, from: new)
                own.stamp(record, at: new.holds(record) ? moment : nil)
            }
            withheld.remove(record)
        }
        // The catalog is no record: the newest app's counts.
        if new.catalog.writtenByBuild > own.catalog.writtenByBuild {
            own.catalog = new.catalog
        }
        reading = new
    }

    /// The store as the sync may see it. Without health data, what was
    /// measured stays as it was last seen, whatever the store says — so
    /// none of it ever looks changed, or deleted.
    func visible(_ store: SyncDocument, withHealthData: Bool) -> SyncDocument {
        guard !withHealthData else { return store }
        var visible = store
        visible.measurements = reading.measurements.filter { store.workouts[$0.key] != nil }
        return visible
    }

    /// What of `own` is in the store: all but what was withheld.
    var held: SyncDocument {
        var held = own
        for record in withheld {
            held.take(record, from: reading)
        }
        return held
    }

    /// The records the server has yet to hear of.
    var pending: Set<SyncRecord> {
        own.records(differingFrom: base)
    }

    /// Notes what is pending as about to be sent. The answer may get lost,
    /// and what is done here until the next run is done to this: a workout
    /// made, sent and deleted would otherwise look like one that never was,
    /// and come back from the server as somebody else's.
    mutating func send() {
        var versions = SyncDocument()
        let records = pending
        for record in records { versions.take(record, from: own) }
        sent = records.isEmpty ? nil : Sent(records: records, versions: versions)
    }

    /// Takes into the base what the server has as it was sent from here: it
    /// got that, whether or not this device heard of it.
    mutating func recognize(in server: SyncDocument) {
        guard let sent else { return }
        for record in sent.records where server.isSame(record, in: sent.versions) {
            base.take(record, from: sent.versions)
        }
    }

    /// Whether there is anything to write to the server. A stamp alone is
    /// nothing: nobody would read another thing.
    var hasNews: Bool {
        etag == nil || own.redirects != base.redirects || own.catalog.writtenByBuild > base.catalog.writtenByBuild || !pending.isEmpty
    }

    /// The server has taken `document` and calls it `etag`. What was changed
    /// here since it was sent is still to be told.
    mutating func confirm(_ document: SyncDocument, etag: String) {
        base = document
        self.etag = etag
        sent = nil
        confirmed = DeletionBrake.Deletions()
    }

    // MARK: Which state of the server

    /// Whether the server's state — nil for none — came after the one this
    /// device knows. If it is older, or another one under the same number,
    /// somebody put an earlier copy back: merged with that, what was done
    /// since would look undone by the server.
    func canGoOn(from etag: String?) -> Bool {
        guard let known = self.etag else { return true }
        guard let etag else { return false }
        guard known != etag, let revision = Self.revision(of: etag), let knownRevision = Self.revision(of: known) else { return true }
        return revision > knownRevision
    }

    /// Whether the server was empty when this device offered it everything,
    /// and what is there now is not from here: another device came first.
    /// What was sent may have got there without an answer; then some record
    /// is there as it was sent. What has no id of its own proves nothing.
    func isStranger(to document: SyncDocument?) -> Bool {
        guard etag == nil, base.holdsNothing, let document, !document.holdsNothing else { return false }
        return sent?.records.contains { SyncID($0.id) != nil && document.isSame($0, in: sent?.versions ?? SyncDocument()) } != true
    }

    /// The server's tags begin with the revision: `8-d40e81b0`.
    private static func revision(of etag: String) -> Int? {
        etag.split(separator: "-").first.flatMap { Int($0) }
    }
}

// MARK: - The first time

nonisolated extension SyncAnchor {
    /// Whose data stand where both this device and the server have some and
    /// neither began with the other's. Only the user can say.
    enum Choice: Equatable {
        case server, device
    }

    /// The anchor a run goes on from: the one there is, with what changed
    /// here since, or the first; nil where the user has to choose.
    /// - Parameters:
    ///   - document: the server's; nil where it has none.
    ///   - isKnown: whether it is the base of the anchor there is.
    static func begin(
        from known: SyncAnchor?, datasetId: SyncID, etag: String?, document: SyncDocument?, isKnown: Bool,
        store: SyncDocument, withHealthData: Bool, choice: Choice?, at now: Date
    ) -> SyncAnchor? {
        // The very document this device knows may be there under another set
        // of data: a copy put back that nobody had written over.
        if var anchor = known, isKnown || (anchor.datasetId == datasetId && anchor.canGoOn(from: etag) && !anchor.isStranger(to: document)) {
            anchor.datasetId = datasetId
            anchor.stamp(store, withHealthData: withHealthData, at: now)
            return anchor
        }
        guard let document, let etag else {
            return offering(store, to: datasetId, withHealthData: withHealthData, at: now)
        }
        // Where one of the two has nothing, there is nothing to choose.
        if store.holdsNothing { return givingWay(store, to: datasetId, withHealthData: withHealthData) }
        if document.holdsNothing { return offering(store, to: datasetId, withHealthData: withHealthData, at: now) }
        switch choice {
        case .server: return givingWay(store, to: datasetId, withHealthData: withHealthData)
        case .device:
            return replacing(document, etag: etag, with: store, in: datasetId, withHealthData: withHealthData, at: now)
        case nil: return nil
        }
    }

    /// With a server that has nothing: all there is here is new to it.
    static func offering(_ store: SyncDocument, to datasetId: SyncID, withHealthData: Bool, at now: Date) -> SyncAnchor {
        var anchor = SyncAnchor(datasetId: datasetId, etag: nil, base: SyncDocument(), own: SyncDocument(), reading: SyncDocument())
        anchor.stamp(store, withHealthData: withHealthData, at: now)
        return anchor
    }

    /// With a server whose data take the place of what is here: nothing here
    /// is news to it, so the merge finds only what the server did.
    static func givingWay(_ store: SyncDocument, to datasetId: SyncID, withHealthData: Bool) -> SyncAnchor {
        var reading = store
        if !withHealthData { reading.measurements = [:] }
        var anchor = SyncAnchor(datasetId: datasetId, etag: nil, base: reading, own: reading, reading: reading)
        anchor.confirmed.here = reading.records(differingFrom: SyncDocument())
        return anchor
    }

    /// With a server whose data give way to what is here: as if this device
    /// had known them and changed everything since.
    static func replacing(_ server: SyncDocument, etag: String, with store: SyncDocument, in datasetId: SyncID, withHealthData: Bool, at now: Date) -> SyncAnchor {
        var anchor = SyncAnchor(datasetId: datasetId, etag: etag, base: server, own: server, reading: server)
        // What was measured stays the server's on a device that is not to
        // say anything about it.
        anchor.stamp(store, withHealthData: withHealthData, at: now)
        if !withHealthData {
            anchor.withheld = Set(anchor.reading.measurements.keys.map { SyncRecord(.measurements, $0) })
            anchor.reading.measurements = [:]
        }
        // Nor does it say anything about an exercise it does not know.
        for key in server.catalogSettings.keys where store.catalog.exercises[key] == nil {
            let record = SyncRecord(.catalogSettings, key)
            anchor.own.take(record, from: server)
            anchor.withheld.insert(record)
        }
        anchor.confirmed.onServer = server.records(differingFrom: SyncDocument())
        return anchor
    }
}

/// The server's document while it is being written into the store. It is
/// kept in a file from before the first object is touched until the anchor
/// is written: whoever starts and finds it finishes what was begun.
nonisolated struct SyncIncoming: Codable, Equatable {
    var version = SyncAnchor.currentVersion
    var datasetId: SyncID
    /// The tag the anchor had before.
    var knownEtag: String?
    var etag: String?
    var document: SyncDocument

    /// Whether `anchor` is the one this came to, or the one it became. Any
    /// other has gone on since, and would take it for the server's latest.
    func belongs(to anchor: SyncAnchor) -> Bool {
        anchor.datasetId == datasetId && (anchor.etag == knownEtag || anchor.etag == etag)
    }
}
