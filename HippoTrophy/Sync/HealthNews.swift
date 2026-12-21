import Foundation

/// Workouts Apple Health has yet to hear of, because another device did
/// something to them or the user took that back. Kept in a file until it did:
/// the app may end in between, and nobody can look into Apple Health while
/// the iPhone is locked.
nonisolated struct HealthNews: Codable, Equatable {
    var version = SyncAnchor.currentVersion
    /// Those whose entry goes along, if this iPhone has one.
    private(set) var changed: Set<SyncID> = []
    /// Those that are gone: if there is an entry, the user is asked.
    private(set) var deleted: Set<SyncID> = []
    /// Those that are back, with their entry: the user had it taken out.
    private(set) var again: Set<SyncID> = []

    var isEmpty: Bool { changed.isEmpty && deleted.isEmpty && again.isEmpty }

    /// What a run did here. A workout that is new to this iPhone is none of
    /// its Apple Health's.
    /// - Parameter removed: see `add(_:removed:)` for an undo: brought back
    ///   elsewhere, it is back with its entry, too.
    mutating func add(_ news: SyncNews, removed: Set<SyncID> = []) {
        for record in news.stands.records where record.kind == .workouts {
            guard let id = SyncID(record.id) else { continue }
            let was = news.other.document.workouts[id] != nil
            if news.stands.document.workouts[id] != nil {
                let wasAskedAbout = deleted.remove(id) != nil
                // Its gym is no business of Apple Health's.
                if wasAskedAbout || (was && news.remarks[record] != .follows) { changed.insert(id) }
                if removed.contains(id) { changed.insert(id); again.insert(id) }
            } else if was {
                forget(id)
                deleted.insert(id)
            }
        }
    }

    /// - Parameter removed: the workouts whose entries the user had taken out
    ///   when they were deleted.
    mutating func add(_ undo: SyncNotice.Undo, removed: Set<SyncID>) {
        for record in undo.undone.subtracting(undo.along) where record.kind == .workouts {
            guard let id = SyncID(record.id) else { continue }
            forget(id)
            guard undo.target.workouts[id] != nil else { continue }
            changed.insert(id)
            if removed.contains(id) { again.insert(id) }
        }
    }

    /// Apple Health heard of these.
    mutating func subtract(_ heard: HealthNews) {
        changed.subtract(heard.changed)
        deleted.subtract(heard.deleted)
        again.subtract(heard.again)
    }

    private mutating func forget(_ id: SyncID) {
        changed.remove(id)
        deleted.remove(id)
        again.remove(id)
    }

    /// All of it but those that are gone: whether they have an entry, nobody
    /// could say.
    var withoutDeleted: HealthNews {
        var news = self
        news.deleted = []
        return news
    }
}
