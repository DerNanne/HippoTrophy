import Foundation

/// What somebody has, in a few numbers: shown for both sides where the user
/// has to say whose data stand.
nonisolated struct SyncStand: Equatable {
    var workouts: Int
    var templates: Int
    var exercises: Int
    var lastWorkout: Date?

    init(of document: SyncDocument) {
        workouts = document.workouts.count
        templates = document.templates.values.count { $0.deletedAt == nil }
        exercises = document.exercises.count
        lastWorkout = document.workouts.values.map(\.date).max()
    }
}

/// Deletions by name, for the user to see what they say yes or no to.
nonisolated struct DeletionList: Equatable {
    struct Group: Identifiable, Equatable {
        var kind: SyncRecord.Kind
        var items: [Item]
        var id: SyncRecord.Kind { kind }
    }

    struct Item: Identifiable, Equatable {
        var id: SyncRecord
        var name: String
        /// When it was, for a workout: there are many of one name.
        var date: Date?
    }

    /// The kinds in the order the user would miss them in.
    var groups: [Group]

    var count: Int { groups.map(\.items.count).reduce(0, +) }

    /// - Parameter document: one that still has them.
    init(_ records: Set<SyncRecord>, in document: SyncDocument) {
        let items = records.compactMap { Self.item($0, in: document) }
        groups = Dictionary(grouping: items, by: \.id.kind)
            .map { kind, items in Group(kind: kind, items: items.sorted(by: Self.comesFirst)) }
            .sorted { Self.rank($0.kind) < Self.rank($1.kind) }
    }

    private static let order: [SyncRecord.Kind] = [.workouts, .templates, .exercises, .machines, .gyms, .catalogSettings, .measurements]

    private static func rank(_ kind: SyncRecord.Kind) -> Int {
        order.firstIndex(of: kind) ?? order.count
    }

    /// Workouts newest first, the others by name.
    private static func comesFirst(_ one: Item, _ other: Item) -> Bool {
        if let date = one.date, let otherDate = other.date, date != otherDate { return date > otherDate }
        let order = one.name.localizedStandardCompare(other.name)
        return order == .orderedSame ? one.id < other.id : order == .orderedAscending
    }

    private static func item(_ record: SyncRecord, in document: SyncDocument) -> Item? {
        let id = SyncID(record.id)
        switch record.kind {
        case .workouts, .measurements:
            return id.flatMap { document.workouts[$0] }.map { Item(id: record, name: $0.name, date: $0.date) }
        case .templates: return id.flatMap { document.templates[$0] }.map { Item(id: record, name: $0.name) }
        case .exercises: return id.flatMap { document.exercises[$0] }.map { Item(id: record, name: $0.name) }
        case .machines: return id.flatMap { document.machines[$0] }.map { Item(id: record, name: $0.name) }
        case .gyms: return id.flatMap { document.gyms[$0] }.map { Item(id: record, name: $0.name) }
        case .catalogSettings: return Item(id: record, name: document.catalog.exercises[record.id]?.name ?? record.id)
        case .templateOrder: return nil
        }
    }
}
