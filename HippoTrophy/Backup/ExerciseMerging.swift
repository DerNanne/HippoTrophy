import Foundation
import SwiftData

/// Writes a merge into the store: the carried-over fields onto the target,
/// and the entries that were logged from the source onto the target. The
/// decision of *what* moves where was made by `DefinitionMerge`; this only
/// carries it out.
@MainActor
enum ExerciseMerging {
    /// Appends the fields the merge carried over to the target definition.
    static func addCarriedFields(_ result: DefinitionMerge.Result, to target: ExerciseDefinition, in context: ModelContext) {
        let known = Set(target.fields.map(\.key))
        var nextIndex = target.fields.count
        for record in result.merged.fields where !known.contains(record.key) {
            let field = FieldDefinition(
                key: record.key,
                label: record.label,
                typeRawValue: record.type,
                orderIndex: nextIndex,
                definition: target
            )
            target.fields.append(field)
            context.insert(field)
            nextIndex += 1
        }
    }

    /// Hangs one entry on a definition: the link, the name, and in every set
    /// the values under the fields `moves` says, plus an empty value for every
    /// field of the definition the set does not have yet — see `align`.
    static func attach(_ entry: ExerciseEntry, to definition: ExerciseDefinition, moves: [LoggedFields.ID: String], in context: ModelContext) {
        entry.definitionID = definition.id
        entry.name = definition.name
        entry.catalogKey = definition.catalogKey
        for set in entry.sets {
            align(set, to: definition, moves: moves, in: context)
        }
    }

    /// Pulls one logged entry into line with its definition after that was
    /// edited: the name, and in every set the field titles and their order, a
    /// converted value where the type changed, an empty value where a field
    /// was added, and nothing at all where a field was deleted.
    ///
    /// A field added later has nothing behind it in a workout that predates
    /// it. It arrives empty, which is what says so — a zero would claim
    /// something was measured. Only a value that was logged under no field at
    /// all, and has its title, finds its place there now; without one it stays
    /// as it is.
    /// - Parameter fieldsBefore: the definition's fields before the edit.
    static func follow(_ definition: ExerciseDefinition, with entry: ExerciseEntry, from fieldsBefore: [FieldRecord], in context: ModelContext) {
        let fields = BackupExporter.record(definition).fields
        let keys = Set(fields.map(\.key))
        let kept = Dictionary(fieldsBefore.map(\.key).filter(keys.contains).map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
        let fit = EntryFit(BackupExporter.record(entry), from: fieldsBefore, keyRewrite: kept, isOwn: !definition.isCatalog, into: fields)
        for set in entry.sets {
            remove(set.values.filter { fit.dropped.contains(LoggedFields.ID($0)) }, from: set, in: context)
        }
        attach(entry, to: definition, moves: fit.sureMoves, in: context)
    }

    /// One set's values lined up with the definition's fields. A field is
    /// logged the way the entry's help says: the weight of an assisted entry
    /// stays the help.
    ///
    /// A value goes where `moves` says, and is converted only where that is a
    /// field of another kind. One it says nothing of stays as it was logged,
    /// behind the fields and never under the key of one: nothing here drops
    /// data, or takes it for something else. An empty one is no data.
    static func align(_ set: SetEntry, to definition: ExerciseDefinition, moves: [LoggedFields.ID: String], in context: ModelContext) {
        let assistance = set.exercise?.assistance ?? .unassisted
        let fields = definition.sortedFields
        let keys = Set(fields.map(\.key))
        var placed: [String: FieldValue] = [:]
        var left: [FieldValue] = []
        var empty: [FieldValue] = []
        for value in set.sortedValues {
            if value.isEmpty {
                empty.append(value)
            } else if let key = moves[LoggedFields.ID(value)], keys.contains(key), placed[key] == nil {
                placed[key] = value
            } else {
                left.append(value)
            }
        }
        for (index, field) in fields.enumerated() {
            let type = assistance.loggedType(for: field.type)
            let label = assistance.loggedLabel(for: field.type, label: field.label)
            if let value = placed[field.key] ?? empty.firstIndex(where: { $0.fieldKey == field.key }).map({ empty.remove(at: $0) }) {
                value.fieldKey = field.key
                value.label = label
                value.orderIndex = index
                if value.type != type {
                    value.convert(to: type)
                }
            } else {
                let value = FieldValue(
                    fieldKey: field.key,
                    label: label,
                    typeRawValue: type.rawValue,
                    orderIndex: index,
                    set: set
                )
                set.values.append(value)
                context.insert(value)
            }
        }
        remove(empty, from: set, in: context)
        var taken = keys
        for (index, value) in left.enumerated() {
            if taken.contains(value.fieldKey) {
                value.fieldKey = FieldRecord.freeKey(from: taken.count + 1, taken: taken.union(left.map(\.fieldKey)))
            }
            taken.insert(value.fieldKey)
            value.orderIndex = fields.count + index
        }
    }

    /// By hand: the cascade fires only when the whole set goes.
    static func remove(_ values: [FieldValue], from set: SetEntry, in context: ModelContext) {
        for value in values {
            set.values.removeAll { $0.id == value.id }
            context.delete(value)
        }
    }

    /// Folds one stored exercise into another: fields carried over, every
    /// entry logged from the source moved to the target, the source deleted.
    /// The caller saves.
    static func merge(
        _ source: ExerciseDefinition,
        into target: ExerciseDefinition,
        mapping: FieldMapping,
        in context: ModelContext
    ) throws {
        let result = try DefinitionMerge.merge(
            source: BackupExporter.record(source),
            into: BackupExporter.record(target),
            mapping: mapping
        ).get()
        let sourceFields = BackupExporter.record(source).fields
        addCarriedFields(result, to: target, in: context)

        let targetFields = BackupExporter.record(target).fields
        for entry in ExerciseHistory.fetch(in: context).entries(loggedFrom: source.id) {
            let fit = EntryFit(BackupExporter.record(entry), from: sourceFields, keyRewrite: result.keyRewrite, isOwn: !source.isCatalog, into: targetFields)
            attach(entry, to: target, moves: fit.sureMoves, in: context)
        }
        // The target keeps its own picture; only one without takes the source's.
        if target.photo == nil, !target.isCatalog, let photo = source.ownPhoto {
            source.photo = nil
            target.photo = photo
        }
        context.delete(source)
    }

    /// How many workouts a merge would move, for saying so before it happens.
    static func workoutCount(loggedFrom definition: ExerciseDefinition, in context: ModelContext) -> Int {
        ExerciseHistory.fetch(in: context).entries(loggedFrom: definition.id).trainedWorkoutCount
    }
}

extension LoggedFields.ID {
    init(_ value: FieldValue) { self.init(key: value.fieldKey, label: value.label, type: value.typeRawValue) }
}
