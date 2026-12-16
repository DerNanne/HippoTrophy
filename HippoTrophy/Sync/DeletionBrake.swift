import Foundation

/// Stops a run that would delete a lot, here or on the server, until the
/// user says yes.
///
/// A deletion is a record that was there and is not any more. A store read
/// wrongly, an import that replaced everything, a mistake in the app look
/// just like the wish to delete it all, and would reach every device.
nonisolated enum DeletionBrake {
    /// More than this many at once, of whatever kind …
    static let most = 20
    /// … or more than half of a kind, where there are at least this many, or
    /// this many, of whatever kind, and nothing is left.
    static let smallestKind = 5

    /// What a run would delete.
    struct Deletions: Codable, Equatable {
        /// On this device, because the server no longer has them.
        var here: Set<SyncRecord> = []
        /// On the server, because this device no longer has them.
        var onServer: Set<SyncRecord> = []
    }

    /// What the user has to say yes to before the run may go on; nil where
    /// that is nothing. Only the side on which it is too much: the few that
    /// go on the other one are nobody's question. A yes covers what it was
    /// said to: where more has gone since, it is asked again.
    static func question(about deletions: Deletions, confirmed: Deletions, here: SyncDocument, onServer: SyncDocument) -> Deletions? {
        var question = Deletions()
        if isTooMuch(deletions.here, of: here), !deletions.here.isSubset(of: confirmed.here) { question.here = deletions.here }
        if isTooMuch(deletions.onServer, of: onServer), !deletions.onServer.isSubset(of: confirmed.onServer) {
            question.onServer = deletions.onServer
        }
        return question == Deletions() ? nil : question
    }

    /// What is in `before` and not in `after`. A record that went into
    /// another one is not deleted, and what was measured over a workout goes
    /// with it: that is one deletion.
    static func deletions(from before: SyncDocument, to after: SyncDocument) -> Set<SyncRecord> {
        after.records(differingFrom: before).filter { record in
            guard before.holds(record), !after.holds(record) else { return false }
            switch record.kind {
            case .exercises: return SyncID(record.id).map { after.redirects.exercises[$0] == nil } ?? true
            case .machines: return SyncID(record.id).map { after.redirects.machines[$0] == nil } ?? true
            case .gyms: return SyncID(record.id).map { after.redirects.gyms[$0] == nil } ?? true
            case .measurements: return after.holds(SyncRecord(.workouts, record.id))
            case .templates, .workouts, .catalogSettings, .templateOrder: return true
            }
        }
    }

    static func isTooMuch(_ deletions: Set<SyncRecord>, of document: SyncDocument) -> Bool {
        if deletions.count > most { return true }
        let kinds = SyncRecord.Kind.allCases.filter { $0 != .measurements && $0 != .templateOrder }
        let gone = deletions.count { kinds.contains($0.kind) }
        if gone >= smallestKind, gone == kinds.map(document.count).reduce(0, +) { return true }
        return Dictionary(grouping: deletions, by: \.kind).contains { kind, deleted in
            let count = document.count(of: kind)
            return count >= smallestKind && deleted.count * 2 > count
        }
    }
}
