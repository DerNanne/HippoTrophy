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

    /// "10 workouts", "10 workouts, 2 templates and 1 gym".
    var summary: String {
        groups.map { $0.kind.counted($0.items.count) }.inWords
    }

    /// - Parameter document: one that still has them.
    init(_ records: Set<SyncRecord>, in document: SyncDocument) {
        let labelled = records.compactMap { record in document.label(of: record).map { (label: $0, record: record) } }
        groups = Dictionary(grouping: labelled, by: \.record.kind)
            .map { kind, items in
                Group(kind: kind, items: items.sorted(by: SyncLabel.comesFirst).map { Item(id: $0.record, name: $0.label.name, date: $0.label.date) })
            }
            .sorted { $0.kind.rank < $1.kind.rank }
    }
}
