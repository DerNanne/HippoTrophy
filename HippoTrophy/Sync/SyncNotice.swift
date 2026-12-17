import Foundation

/// What the runs since the user last closed it did here, and what stood
/// before: what the notice over the tab bar says, and what can be taken back.
///
/// Decides only; `SyncRun` writes what comes of it into the store.
nonisolated struct SyncNotice: Codable, Equatable {
    typealias Remark = SyncNews.Remark

    var version = SyncAnchor.currentVersion
    /// The last run in it: news told twice is in it once.
    private(set) var turn: SyncID
    /// No longer shown over the tab bar. The next news begins a new one;
    /// until then this one can still be looked up.
    var isClosed = false
    /// See `SyncNews`. Over several runs `other` is what was there before the
    /// first of them, unless the user changed it in between.
    private(set) var stands = SyncAnchor.Versions()
    private(set) var other = SyncAnchor.Versions()
    private(set) var remarks: [SyncRecord: Remark] = [:]
    private(set) var labels: [SyncRecord: SyncLabel] = [:]
    private(set) var exerciseNames: [SyncID: String] = [:]
    /// Records found to have changed here since: not taken back without
    /// another word.
    private(set) var overtaken: Set<SyncRecord> = []
    /// Workouts deleted on another device that Apple Health still has, which
    /// only the user can say what to do with.
    private(set) var leftInHealth: Set<SyncID> = []
    /// Those the user had taken out there, too.
    private(set) var removedFromHealth: Set<SyncID> = []

    private init(turn: SyncID) { self.turn = turn }

    /// The notice with what one more run did; nil where there is nothing to
    /// say, or no longer.
    static func after(_ news: SyncNews, _ known: SyncNotice?) -> SyncNotice? {
        guard known?.turn != news.turn else { return known }
        let isOpen = known?.isClosed == false
        var notice = isOpen ? known! : SyncNotice(turn: news.turn)
        notice.add(news)
        if notice.isEmpty { return isOpen ? nil : known }
        return notice
    }

    private mutating func add(_ news: SyncNews) {
        turn = news.turn
        labels.merge(news.labels) { _, new in new }
        for record in news.stands.records {
            // Where the user did something to it in between, that is what
            // they would want back.
            let goesOn = stands.records.contains(record) && remarks[record] != .clashed(stands: .own)
                && stands.document.isSame(record, in: news.other.document)
            if !goesOn { other.note(record, from: news.other.document) }
            stands.note(record, from: news.stands.document)
            overtaken.remove(record)
            switch news.remarks[record] {
            case .follows where goesOn: break
            case nil where goesOn && remarks[record] != .follows: break
            case let remark: remarks[record] = remark
            }
        }
        remarks.merge(news.remarks.filter { !news.stands.records.contains($0.key) }) { _, new in new }
        exerciseNames.merge(news.exerciseNames) { _, new in new }
        // Back to what it was before: nothing happened.
        for record in stands.records where stands.document.isSame(record, in: other.document) { forget(record) }
    }

    private mutating func forget(_ record: SyncRecord) {
        stands.forget(record)
        other.forget(record)
        remarks[record] = nil
        overtaken.remove(record)
    }

    var isEmpty: Bool { items.isEmpty && leftInHealth.isEmpty }

    // MARK: Apple Health

    mutating func foundInHealth(_ workouts: Set<SyncID>) { leftInHealth.formUnion(workouts) }

    mutating func tookOutOfHealth() {
        removedFromHealth.formUnion(leftInHealth)
        leftInHealth = []
    }
}

// MARK: - What it says

nonisolated extension SyncNotice {
    enum Change: Int, Comparable {
        case deleted, changed, added

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// One thing the user reads, whatever records it takes.
    struct Item: Identifiable, Equatable {
        /// A workout where only what was measured over it changed, too.
        var id: SyncRecord
        var change: Change
        var remark: Remark?
        var label: SyncLabel
        /// What is different, in words: "notes", "sets".
        var differences: [String] = []
        var isOvertaken = false

        /// Whether a version of it was set aside, or brought back unasked.
        var isWarning: Bool {
            switch remark {
            case .clashed, .kept: true
            case .merged, .tookIn, .renamed, .follows, nil: false
            }
        }

        /// Whether taking back the notice takes this back: what came from
        /// another device, and can go again.
        var cameHere: Bool {
            switch remark {
            case .clashed(stands: .server), .kept(deletedBy: .own), nil: true
            case .clashed(stands: .own), .kept(deletedBy: .server), .merged, .tookIn, .renamed, .follows: false
            }
        }

        /// Whether the other version can be had instead.
        var canSwitch: Bool {
            if case .clashed = remark { return true }
            return cameHere
        }
    }

    /// What was set aside first, then what is gone, what is different, and
    /// what is new.
    var items: [Item] {
        let records = stands.records.union(remarks.keys)
        let items = Set(records.map(Self.shown)).compactMap(item)
        return items.sorted { one, other in
            if one.isWarning != other.isWarning { return one.isWarning }
            if one.change != other.change { return one.change < other.change }
            if one.id.kind != other.id.kind { return one.id.kind.rank < other.id.kind.rank }
            return SyncLabel.comesFirst((one.label, one.id), (other.label, other.id))
        }
    }

    /// What was measured is shown with its workout.
    private static func shown(_ record: SyncRecord) -> SyncRecord {
        record.kind == .measurements ? SyncRecord(.workouts, record.id) : record
    }

    private func item(_ record: SyncRecord) -> Item? {
        let measured = SyncRecord(.measurements, record.id)
        let said = remarks[record] == .follows ? nil : remarks[record]
        let isItself = stands.records.contains(record) && remarks[record] != .follows
        let isMeasured = record.kind == .workouts && stands.records.contains(measured) && remarks[measured] != .follows
        guard isItself || isMeasured || said != nil, said != .tookIn else { return nil }
        let remark = said ?? (isItself ? nil : remarks[measured])
        let label = labels[record] ?? labels[measured] ?? SyncLabel(name: "")
        if case .merged = remark { return Item(id: record, change: .changed, remark: remark, label: label) }
        // Made and thrown away on the other device: nobody saw it here.
        if isItself, isInTrash(record, in: stands.document), !isOnShelf(record, in: other.document) { return nil }

        let change = isItself ? self.change(of: record) : .changed
        var differences: [String] = []
        if change == .changed {
            if isItself { differences = SyncDifference.words(for: record, from: other.document, to: stands.document) }
            if isMeasured { differences.append("heart rate and calories") }
        }
        return Item(
            id: record, change: change, remark: remark, label: label, differences: differences,
            isOvertaken: overtaken.contains { Self.shown($0) == record }
        )
    }

    private func change(of record: SyncRecord) -> Change {
        guard record.kind != .templateOrder else { return .changed }
        let (was, isNow) = (isOnShelf(record, in: other.document), isOnShelf(record, in: stands.document))
        return was == isNow ? .changed : isNow ? .added : .deleted
    }

    /// Whether it is there, for the user: a template in Recently Deleted is
    /// not.
    private func isOnShelf(_ record: SyncRecord, in document: SyncDocument) -> Bool {
        document.holds(record) && !isInTrash(record, in: document)
    }

    private func isInTrash(_ record: SyncRecord, in document: SyncDocument) -> Bool {
        guard record.kind == .templates, let id = SyncID(record.id) else { return false }
        return document.templates[id]?.deletedAt != nil
    }
}

// MARK: - Taking it back

nonisolated extension SyncNotice {
    struct Undo: Equatable {
        /// What the store is to say.
        var target: SyncDocument
        /// The records that are as they were before.
        var undone: Set<SyncRecord> = []
        /// Those that were changed here since, and stay.
        var overtaken: Set<SyncRecord> = []
        /// Those as the store had them until now.
        var givenUp = SyncAnchor.Versions()
        /// The one item it was about; nil for all that came.
        var item: SyncRecord?
    }

    /// Puts back what was there before, as if the user had done it by hand.
    /// What was changed here since stays.
    /// - Parameters:
    ///   - item: one alone, or nil for all that came from other devices.
    ///   - evenIfChanged: whether the item goes back all the same.
    ///   - store: how the store reads, with where ids went.
    func undoing(_ item: SyncRecord?, evenIfChanged: Bool = false, in store: SyncDocument) throws -> Undo {
        var undo = Undo(target: store, item: item)
        var wanted = store
        func putBack(_ record: SyncRecord) {
            wanted.take(record, from: other.document)
            undo.givenUp.note(record, from: store)
            undo.undone.insert(record)
        }
        for record in records(of: item) {
            if evenIfChanged || store.isSame(record, in: stands.document) {
                putBack(record)
            } else {
                undo.overtaken.insert(record)
            }
        }
        // With a gym, a machine or an exercise what pointed at it.
        let causes = undo.undone
        for record in stands.records where remarks[record] == .follows && store.isSame(record, in: stands.document) {
            if record == .templateOrder {
                if item == nil, causes.contains(where: { $0.kind == .templates }) { putBack(record) }
            } else if !other.document.references(of: record).isDisjoint(with: causes) {
                putBack(record)
            }
        }
        wanted.nameEntries(of: undo.undone, by: exerciseNames)
        // As a merge with nobody on the other side: what it points at may be
        // gone by now, or under another id, and its name taken.
        undo.target = try DocumentMerge.merge(base: store, own: wanted, server: store).result
        return undo
    }

    /// What an item is made of: a workout with what was measured over it, as
    /// far as it is the same side that stands.
    private func records(of item: SyncRecord?) -> Set<SyncRecord> {
        guard let item else {
            let came = Set(items.filter(\.cameHere).map(\.id))
            return stands.records.filter { came.contains(Self.shown($0)) && remarks[$0] != .follows && !isOurs($0) }
        }
        let leads = stands.records.contains(item) ? item : SyncRecord(.measurements, item.id)
        return stands.records.filter { Self.shown($0) == item && remarks[$0] != .follows && isOurs($0) == isOurs(leads) }
    }

    /// Whether this device's version of it stood against another.
    private func isOurs(_ record: SyncRecord) -> Bool {
        remarks[record] == .clashed(stands: .own)
    }

    /// The notice once that is done; nil where nothing is left to say.
    /// - Parameter store: how the store reads since.
    func having(_ undo: Undo, in store: SyncDocument) -> SyncNotice? {
        var notice = self
        for record in undo.undone {
            // Of two versions the user goes back and forth between, the one
            // given up now is the other one.
            if let item = undo.item, Self.shown(record) == item, case .clashed(let side) = remarks[item] ?? remarks[record] {
                notice.stands.note(record, from: store)
                notice.other.note(record, from: undo.givenUp.document)
                notice.remarks[record] = .clashed(stands: side == .own ? .server : .own)
                notice.overtaken.remove(record)
            } else {
                notice.forget(record)
            }
            if record.kind == .workouts, let id = SyncID(record.id) {
                notice.leftInHealth.remove(id)
                notice.removedFromHealth.remove(id)
            }
        }
        notice.overtaken.formUnion(undo.overtaken)
        // All that came is gone again: what is left is for looking it up.
        if undo.item == nil, undo.overtaken.isEmpty { notice.isClosed = true }
        return notice.isEmpty ? nil : notice
    }

    /// The photos of what can be taken back.
    var photoHashes: Set<String> { other.document.photoHashes }
}

nonisolated private extension SyncDocument {
    /// Has the entries of some records say what their exercise was called,
    /// where it is not there to say it.
    mutating func nameEntries(of records: Set<SyncRecord>, by names: [SyncID: String]) {
        func named(_ entry: Entry) -> Entry {
            guard entry.name == nil, case .own(let id) = entry.exercise, exercises[id] == nil else { return entry }
            var entry = entry
            entry.name = names[id]
            return entry
        }
        for record in records {
            guard let id = SyncID(record.id) else { continue }
            switch record.kind {
            case .workouts: if let entries = workouts[id]?.exercises { workouts[id]?.exercises = entries.map(named) }
            case .templates: if let entries = templates[id]?.exercises { templates[id]?.exercises = entries.map(named) }
            case .exercises, .machines, .gyms, .measurements, .catalogSettings, .templateOrder: break
            }
        }
    }
}
