import Foundation

/// One record of a document, by its kind and its id: `workouts/<id>`, as the
/// merge names it in its report. The order of the shelf is one too, the only
/// one of its kind, named `templateOrder`.
nonisolated struct SyncRecord: Hashable, Comparable, CustomStringConvertible {
    enum Kind: String, CaseIterable {
        case exercises, machines, gyms, templates, workouts, measurements, catalogSettings, templateOrder
    }

    let kind: Kind
    /// Empty for the order of the shelf.
    let id: String

    init(_ kind: Kind, _ id: some CustomStringConvertible) {
        self.kind = kind
        self.id = id.description
    }

    static let templateOrder = SyncRecord(.templateOrder, "")

    var description: String {
        self == .templateOrder ? kind.rawValue : "\(kind.rawValue)/\(id)"
    }

    init?(_ text: String) {
        let parts = text.split(separator: "/", maxSplits: 1)
        guard let kind = parts.first.flatMap({ Kind(rawValue: String($0)) }), (kind == .templateOrder) == (parts.count == 1) else { return nil }
        self.init(kind, parts.count == 1 ? "" : String(parts[1]))
    }

    static func < (lhs: SyncRecord, rhs: SyncRecord) -> Bool {
        lhs.description < rhs.description
    }
}

/// As its name, in a file.
nonisolated extension SyncRecord: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let record = SyncRecord(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a record: \(text)")
        }
        self = record
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Records whatever their kind: to say which ones differ between two
/// documents, and to take one over from another.
nonisolated extension SyncDocument {
    /// The records that are not the same in both, those only one of them has
    /// included. Stamps, the catalog, where ids went and who wrote are no
    /// records.
    func records(differingFrom other: SyncDocument) -> Set<SyncRecord> {
        var differing: Set<SyncRecord> = []
        for kind in SyncRecord.Kind.allCases {
            let table = Self.table(of: kind)
            for id in table.ids(self).union(table.ids(other)) where !table.isSame(id, self, other) {
                differing.insert(SyncRecord(kind, id))
            }
        }
        return differing
    }

    func holds(_ record: SyncRecord) -> Bool {
        Self.table(of: record.kind).holds(record.id, self)
    }

    func isSame(_ record: SyncRecord, in other: SyncDocument) -> Bool {
        Self.table(of: record.kind).isSame(record.id, self, other)
    }

    func count(of kind: SyncRecord.Kind) -> Int {
        Self.table(of: kind).ids(self).count
    }

    /// The record as `other` has it, with its stamp: gone here if it is not
    /// there.
    mutating func take(_ record: SyncRecord, from other: SyncDocument) {
        Self.table(of: record.kind).take(record.id, other, &self)
    }

    mutating func stamp(_ record: SyncRecord, at moment: Date?) {
        Self.table(of: record.kind).stamp(record.id, moment, &self)
    }

    /// The photos the records name.
    var photoHashes: Set<String> {
        Set(
            exercises.values.compactMap(\.photo?.hash) + machines.values.compactMap(\.photo?.hash)
                + catalogSettings.values.compactMap(\.photo?.hash)
        )
    }

    /// Whether there is nothing of the user's in it. The catalog is the app's.
    var holdsNothing: Bool {
        records(differingFrom: SyncDocument()).isEmpty
    }

    /// The records of one kind without their type. The kinds are named once,
    /// in `table(of:)`.
    private struct Table {
        var ids: (SyncDocument) -> Set<String>
        var holds: (String, SyncDocument) -> Bool
        var isSame: (String, SyncDocument, SyncDocument) -> Bool
        var take: (String, SyncDocument, inout SyncDocument) -> Void
        var stamp: (String, Date?, inout SyncDocument) -> Void

        init<Key: Hashable & LosslessStringConvertible, Record: Equatable>(
            _ records: WritableKeyPath<SyncDocument, [Key: Record]>, _ stamps: WritableKeyPath<Stamps, [Key: Date]>
        ) {
            ids = { Set($0[keyPath: records].keys.map(\.description)) }
            holds = { id, document in Key(id).map { document[keyPath: records][$0] != nil } ?? false }
            isSame = { id, one, other in
                guard let key = Key(id) else { return true }
                return one[keyPath: records][key] == other[keyPath: records][key]
            }
            take = { id, other, document in
                guard let key = Key(id) else { return }
                document[keyPath: records][key] = other[keyPath: records][key]
                document.stamps[keyPath: stamps][key] = other.stamps[keyPath: stamps][key]
            }
            stamp = { id, moment, document in
                guard let key = Key(id) else { return }
                document.stamps[keyPath: stamps][key] = moment
            }
        }

        /// The order of the shelf: always there, so never gone.
        static let templateOrder = Table(
            ids: { _ in [""] },
            holds: { _, _ in true },
            isSame: { _, one, other in one.templateOrder == other.templateOrder },
            take: { _, other, document in
                document.templateOrder = other.templateOrder
                document.stamps.templateOrder = other.stamps.templateOrder
            },
            stamp: { _, moment, document in document.stamps.templateOrder = moment }
        )

        private init(
            ids: @escaping (SyncDocument) -> Set<String>,
            holds: @escaping (String, SyncDocument) -> Bool,
            isSame: @escaping (String, SyncDocument, SyncDocument) -> Bool,
            take: @escaping (String, SyncDocument, inout SyncDocument) -> Void,
            stamp: @escaping (String, Date?, inout SyncDocument) -> Void
        ) {
            self.ids = ids
            self.holds = holds
            self.isSame = isSame
            self.take = take
            self.stamp = stamp
        }
    }

    private static func table(of kind: SyncRecord.Kind) -> Table {
        switch kind {
        case .exercises: Table(\.exercises, \.exercises)
        case .machines: Table(\.machines, \.machines)
        case .gyms: Table(\.gyms, \.gyms)
        case .templates: Table(\.templates, \.templates)
        case .workouts: Table(\.workouts, \.workouts)
        case .measurements: Table(\.measurements, \.measurements)
        case .catalogSettings: Table(\.catalogSettings, \.catalogSettings)
        case .templateOrder: .templateOrder
        }
    }
}

nonisolated extension SyncDocument.Redirects {
    /// Which record went into which: nil for a catalog exercise. Always in
    /// the same order.
    var records: [(from: SyncRecord, into: SyncRecord?)] {
        machines.sorted { $0.key < $1.key }.map { (SyncRecord(.machines, $0.key), SyncRecord(.machines, $0.value)) }
            + gyms.sorted { $0.key < $1.key }.map { (SyncRecord(.gyms, $0.key), SyncRecord(.gyms, $0.value)) }
            + exercises.sorted { $0.key < $1.key }.map { id, redirect in
                guard case .own(let target) = redirect.into else { return (SyncRecord(.exercises, id), nil) }
                return (SyncRecord(.exercises, id), SyncRecord(.exercises, target))
            }
    }
}

nonisolated extension SyncDocument {
    /// Puts what `store` has as `record` under the id it went to, the fields
    /// of an exercise under the keys they went to.
    mutating func move(_ record: SyncRecord, to target: SyncRecord, as store: SyncDocument, redirects: Redirects) {
        guard let from = SyncID(record.id), let into = SyncID(target.id) else { return }
        switch record.kind {
        case .machines: machines[into] = store.machines[from]
        case .gyms: gyms[into] = store.gyms[from]
        case .exercises:
            var exercise = store.exercises[from]
            for move in redirects.exercises[from]?.fields ?? [] {
                guard let key = move.to, let index = store.exercises[from]?.fields.firstIndex(where: { $0.key == move.from }) else { continue }
                exercise?.fields[index].key = key
            }
            exercises[into] = exercise
        case .templates, .workouts, .measurements, .catalogSettings, .templateOrder: break
        }
    }
}

nonisolated extension SyncID: LosslessStringConvertible {}
