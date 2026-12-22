import Foundation

/// What is different between two versions of one record, in a few words: what
/// somebody has to know to say which of the two they want.
nonisolated enum SyncDifference {
    /// In the order the app shows these things; empty where one of the two
    /// does not have the record.
    static func words(for record: SyncRecord, from old: SyncDocument, to new: SyncDocument) -> [String] {
        let id = SyncID(record.id)
        func both<Record>(_ table: KeyPath<SyncDocument, [SyncID: Record]>) -> (Record, Record)? {
            guard let id, let one = old[keyPath: table][id], let other = new[keyPath: table][id] else { return nil }
            return (one, other)
        }
        switch record.kind {
        case .workouts:
            guard let (one, other) = both(\.workouts) else { return [] }
            return words([
                ("name", one.name != other.name), ("date", one.date != other.date), ("duration", one.durationSeconds != other.durationSeconds),
                ("gym", one.gym != other.gym), ("notes", one.notes != other.notes),
            ]) + words(from: one.exercises, to: other.exercises) + words([("Apple Health", one.healthImport != other.healthImport)])
        case .templates:
            guard let (one, other) = both(\.templates) else { return [] }
            return words([
                ("name", one.name != other.name), ("day", one.plannedFor != other.plannedFor),
                ("gym", one.gym != other.gym), ("notes", one.notes != other.notes),
            ]) + words(from: one.exercises, to: other.exercises)
        case .exercises:
            guard let (one, other) = both(\.exercises) else { return [] }
            return words([
                ("name", one.name != other.name), ("category", one.category != other.category),
                ("muscles", one.muscleGroupNames != other.muscleGroupNames || one.secondaryMuscleGroupNames != other.secondaryMuscleGroupNames),
                ("what is logged", one.fields != other.fields || one.tracksSets != other.tracksSets
                    || one.sides != other.sides || one.offersAssistance != other.offersAssistance),
                ("rest", one.restSeconds != other.restSeconds), ("photo", one.photo != other.photo),
            ])
        case .machines:
            guard let (one, other) = both(\.machines) else { return [] }
            return words([("name", one.name != other.name), ("photo", one.photo != other.photo)])
        case .gyms:
            guard let (one, other) = both(\.gyms) else { return [] }
            return words([("name", one.name != other.name), ("machines", one.machines != other.machines)])
        case .catalogSettings:
            let (one, other) = (old.catalogSettings[record.id], new.catalogSettings[record.id])
            return words([("rest", one?.restSeconds != other?.restSeconds), ("photo", one?.photo != other?.photo)])
        case .measurements, .templateOrder:
            return []
        }
    }

    private static func words(from old: [SyncDocument.Entry], to new: [SyncDocument.Entry]) -> [String] {
        func kept(_ entries: [SyncDocument.Entry]) -> [(id: SyncID, exercise: ExerciseRef)] { entries.map { ($0.id, $0.exercise) } }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pairs = new.compactMap { entry in before[entry.id].map { ($0, entry) } }
        return words([
            ("exercises", !kept(old).elementsEqual(kept(new)) { $0 == $1 }),
            ("sets", pairs.contains { $0.sets != $1.sets }),
            ("how an exercise is done", pairs.contains { !$0.isDoneLike($1) }),
        ])
    }

    private static func words(_ differences: [(word: String, isThere: Bool)]) -> [String] {
        differences.filter(\.isThere).map(\.word)
    }
}

nonisolated private extension SyncDocument.Entry {
    /// All that is not its sets, nor which exercise it is.
    func isDoneLike(_ other: Self) -> Bool {
        var one = self
        (one.sets, one.exercise, one.name) = (other.sets, other.exercise, other.name)
        return one == other
    }
}
