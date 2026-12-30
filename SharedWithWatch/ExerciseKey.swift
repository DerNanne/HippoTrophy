import Foundation

extension String {
    /// The one rule for whether two exercise names mean the same exercise:
    /// compared case-insensitively, whitespace trimmed. Everything that asks
    /// — the editor's duplicate check, the picker, history grouping, the
    /// backup import — asks this and nothing else.
    ///
    /// This is a rule in code rather than a `@Attribute(.unique)` on the
    /// store, deliberately: the store cannot express a case-insensitive
    /// constraint, and a unique constraint turns an insert into an upsert,
    /// which is not what any caller here means by "already exists".
    ///
    /// Pure string logic, so not tied to the main actor: the backup's
    /// nonisolated records compare by it too.
    nonisolated var exerciseKey: String {
        trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
    }
}
