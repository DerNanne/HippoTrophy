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
    /// What this device goes by in `SyncDocument.writes`.
    var device = SyncID(UUID())
    /// The server's set of data. Under another id it is another set, and
    /// nothing here says anything about it.
    var datasetId: SyncID
    /// The server's tag for the base; nil until it has a document.
    var etag: String?
    var base: SyncDocument
    var own: SyncDocument
    var reading: SyncDocument
    /// Where the store was in its history when it read as `reading`; nil
    /// where nobody knows, and it has to be read to find out.
    var mark: StoreMark?
    /// Records of `own` that did not go into the store, which holds what
    /// `reading` says instead: what was measured, on a device that is to
    /// have no health data, and what was set on a catalog exercise this app
    /// is too old to know. They go in once they may.
    var withheld: Set<SyncRecord> = []
    /// Withheld records that were changed here all the same, as they were
    /// before: that is what both sides' versions come from, so the merge sees
    /// two changes and says so.
    var origins = Versions()
    /// What was sent over `etag` and not answered, each under the name it has
    /// in `SyncDocument.writes`. At most one of them got there, or will.
    var sent: [Write] = []
    /// Whether this is all a device has, offered to a server that had none.
    var isOffer = false
    /// The deletions the user said yes to — see `DeletionBrake`.
    var confirmed = DeletionBrake.Deletions()
    /// Another one with every run that did something: whose report is whose.
    var turn = SyncID(UUID())

    /// Some records as they were at some time; one `document` does not have
    /// was not there.
    struct Versions: Codable, Equatable {
        private(set) var records: Set<SyncRecord> = []
        private(set) var document = SyncDocument()

        init() {}

        init(of records: Set<SyncRecord>, in document: SyncDocument) {
            for record in records { note(record, from: document) }
        }

        mutating func note(_ record: SyncRecord, from document: SyncDocument) {
            records.insert(record)
            self.document.take(record, from: document)
        }
    }

    struct Write: Codable, Equatable {
        var id: SyncID
        var changes: Versions
    }

    /// Of writes that all went unanswered, as many as are remembered: a
    /// server that can be read and not written to would fill the device.
    static let mostSent = 10

    // MARK: What changed here

    /// Notes what changed in the store since the last reading. Each record
    /// that did is this device's from now on, stamped with `now` — unless it
    /// is back to what the server has: then there is nothing to tell it.
    mutating func stamp(_ store: SyncDocument, withHealthData: Bool, at now: Date) {
        let sent = sent.reduce(into: Set<SyncRecord>()) { $0.formUnion($1.changes.records) }
        let new = visible(store, withHealthData: withHealthData)
        // The document carries moments to the second.
        let moment = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
        for record in new.records(differingFrom: reading) {
            if withheld.contains(record), !new.isSame(record, in: own) {
                origins.note(record, from: reading)
            }
            if new.isSame(record, in: base), !sent.contains(record) {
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

    /// Marks `own` as the next write of this device and remembers what is in
    /// it. The answer may get lost, and what is done here until the next run
    /// is done to this: a workout made, sent and deleted would otherwise look
    /// like one that never was, and come back as somebody else's.
    mutating func send() {
        let changes = Versions(of: pending, in: own)
        // The same once more is the same write: whichever gets there.
        let write = sent.first { $0.changes == changes } ?? Write(id: SyncID(UUID()), changes: changes)
        sent = (sent.filter { $0 != write } + [write]).suffix(Self.mostSent)
        own.writes[device] = write.id
    }

    /// Whether something of what was sent went into `server`, whoever wrote
    /// since.
    private func arrived(in server: SyncDocument) -> Write? {
        sent.first { $0.id == server.writes[device] }
    }

    /// Where a write got to the server without this device hearing of it, the
    /// base is what that write made of it: what others did there since, they
    /// did to this.
    mutating func recognize(in server: SyncDocument) {
        guard let write = arrived(in: server) else { return }
        base.take(write.changes)
    }

    /// On a device that is no longer to have health data: what was measured
    /// before, and did not get to the server by then, does not go up. Once it
    /// may again it is news again.
    mutating func takeBackWhatWasMeasured() {
        for record in pending where record.kind == .measurements && own.holds(SyncRecord(.workouts, record.id)) {
            own.take(record, from: base)
            reading.take(record, from: base)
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
        sent = []
        confirmed = DeletionBrake.Deletions()
    }

    /// This file was another device's: an iPhone set up from its backup has
    /// it too. Under one name, each would take the other's writes for its
    /// own. What was sent and not answered was the other's to hear about.
    mutating func become(_ device: SyncID) {
        guard device != self.device else { return }
        self.device = device
        sent = []
    }

    // MARK: A no to deletions

    /// The user's no to what a run stopped for: the next one brings it back.
    ///
    /// What was deleted here is as the server has it again, and not in the
    /// store yet. What the server no longer has counts as made here just now,
    /// so it goes up again. What was measured goes with its workout. Only the
    /// records themselves come back: a workout that lost its gym on the way
    /// does not get it back with the gym.
    /// - Parameter server: the document the question was about. The base is
    ///   not enough: what was sent and never answered is not in it.
    mutating func refuse(_ deletions: DeletionBrake.Deletions, server: SyncDocument) {
        for record in Self.withMeasurements(deletions.onServer) where server.holds(record) && !own.holds(record) {
            own.take(record, from: server)
            withheld.insert(record)
        }
        let held = held
        for record in Self.withMeasurements(deletions.here) where held.holds(record) {
            own.take(record, from: held)
            withheld.remove(record)
            origins.note(record, from: SyncDocument())
        }
    }

    private static func withMeasurements(_ records: Set<SyncRecord>) -> Set<SyncRecord> {
        records.union(records.filter { $0.kind == .workouts }.map { SyncRecord(.measurements, $0.id) })
    }

    // MARK: A run broken off

    /// What to go on from where this is the anchor a run was to end with, and
    /// nobody knows how far it got: what of it `store` says is done. What it
    /// still says as `known` read it is withheld, for the next run to bring;
    /// anything else the user did since, and the next look finds it.
    ///
    /// Nil where nothing is done. Then the run never was, and `known` stands.
    ///
    /// A record that only just came and was deleted at once looks like one
    /// that did not come, and comes again. The other way round, what others
    /// did would count as undone here, and be undone everywhere.
    func reached(from known: SyncAnchor, in store: SyncDocument, withHealthData: Bool) -> SyncAnchor? {
        let store = known.visible(store, withHealthData: withHealthData)
        let planned = reading.records(differingFrom: known.reading)
        guard planned.contains(where: { store.isSame($0, in: reading) }) else { return nil }
        var anchor = self
        for record in planned where store.isSame(record, in: known.reading) {
            anchor.reading.take(record, from: known.reading)
            anchor.withheld.insert(record)
            anchor.confirmed.here = known.confirmed.here
        }
        return anchor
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
    /// and what is there now did not begin with that: another device came
    /// first.
    func isStranger(to document: SyncDocument?) -> Bool {
        guard isOffer, etag == nil, let document, !document.holdsNothing else { return false }
        return arrived(in: document) == nil
    }

    /// The server's tags begin with the revision: `8-d40e81b0`.
    private static func revision(of etag: String) -> Int? {
        etag.split(separator: "-").first.flatMap { Int($0) }
    }
}

nonisolated extension SyncDocument {
    mutating func take(_ versions: SyncAnchor.Versions) {
        for record in versions.records { take(record, from: versions.document) }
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
        anchor.isOffer = true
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
        // What went into another record there goes into it here, too, and as
        // this device has it: under the new id, which may be gone there.
        let moment = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
        var taken: Set<SyncRecord> = []
        for (record, target) in server.redirects.records where store.holds(record) {
            anchor.own.take(record, from: server)
            anchor.withheld.insert(record)
            guard let target, !store.holds(target), taken.insert(target).inserted else { continue }
            anchor.own.move(record, to: target, as: store, redirects: server.redirects)
            anchor.own.stamp(target, at: moment)
            anchor.withheld.insert(target)
        }
        anchor.confirmed.onServer = server.records(differingFrom: SyncDocument())
        return anchor
    }
}

/// What a run did to the store, for the user: kept in a file until it was
/// told, or the end of the app would keep it from them.
nonisolated struct SyncNews: Codable, Equatable {
    var version = SyncAnchor.currentVersion
    /// The anchor's `turn` once it is done.
    var turn: SyncID
    var report: DocumentMerge.Report
}
