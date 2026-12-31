import Foundation

/// Other fields for an exercise that is logged already, and where that puts
/// each value. What the editor says before Save (`FieldChangeImpact`) and what
/// Save does (`ExerciseMerging.follow`) both go by this, so that nothing goes
/// without having been said.
nonisolated struct FieldEdit {
    let before: [FieldRecord]
    let after: [FieldRecord]
    /// Whether the exercise is one of the user's own — see `FieldFit`.
    let isOwn: Bool

    func fit(_ entry: EntryRecord) -> EntryFit {
        let left = Set(after.map(\.key))
        let kept = Dictionary(before.map(\.key).filter(left.contains).map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
        return EntryFit(entry, from: before, keyRewrite: kept, isOwn: isOwn, into: after)
    }
}

/// An entry of the exercise that is edited, read out of the store.
nonisolated struct LoggedEntry {
    /// The workout or template it is in.
    let workoutID: UUID
    let isInTemplate: Bool
    let record: EntryRecord
}

extension LoggedEntry {
    init(_ entry: ExerciseEntry) {
        self.init(workoutID: entry.session?.id ?? entry.id, isInTemplate: entry.isInTemplate, record: BackupExporter.record(entry))
    }
}
