import Foundation
import SwiftData

/// Which of the user's own exercises something becomes that is to be one:
/// an exercise a backup brings, or what was logged under a catalog exercise
/// that has no field for it. One name is one own exercise, so the one of its
/// name takes it in, with the fields it lacks. Where the two cannot be one,
/// it is the next under that name: "Lauf (2)".
nonisolated enum OwnExercises {
    enum Place: Equatable {
        case new(name: String)
        /// Into the one at this index, field by field.
        case into(Int, FieldMapping)
    }

    static func place(for exercise: ExerciseRecord, among own: [ExerciseRecord]) -> Place {
        let plain = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = plain
        var number = 1
        while let index = own.firstIndex(where: { $0.name.exerciseKey == name.exerciseKey }) {
            if misfit(exercise, into: own[index]) == nil {
                return .into(index, .suggested(from: exercise, into: own[index]))
            }
            number += 1
            name = "\(plain) (\(number))"
        }
        return .new(name: name)
    }

    /// Why the one cannot go into the other, which would take over the
    /// fields it lacks; nil where it can.
    static func misfit(_ exercise: ExerciseRecord, into target: ExerciseRecord) -> Misfit? {
        if let kind = misfitOfKind(exercise, target) { return kind }
        guard case .failure(.tooManyFields(let count)) = DefinitionMerge.merge(
            source: exercise, into: target, mapping: .suggested(from: exercise, into: target)
        ) else { return nil }
        return .tooManyFields(count)
    }

    /// Sets and no sets are different kinds of entry, and the histories of a
    /// bilateral and a unilateral exercise are kept apart.
    static func misfitOfKind(_ exercise: ExerciseRecord, _ target: ExerciseRecord) -> Misfit? {
        if exercise.tracksSets != target.tracksSets { return .sets }
        let (sides, others) = (ExerciseSides(rawValue: exercise.sides) ?? .either, ExerciseSides(rawValue: target.sides) ?? .either)
        return sides.canMerge(into: others) ? nil : .sides
    }
}

/// The exercises of a store while something is brought into them.
@MainActor
final class ExerciseShelf {
    private(set) var definitions: [ExerciseDefinition]
    private let context: ModelContext
    private let catalogKeys = Set(Catalog.exercises.map(\.key))

    init(_ context: ModelContext) throws {
        self.context = context
        definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>(sortBy: [SortDescriptor(\.orderIndex)]))
    }

    /// Whether its fields are the catalog's. One of a catalog this app does
    /// not have is the user's own here — see `CatalogSync`.
    func isCatalogs(_ definition: ExerciseDefinition) -> Bool {
        definition.catalogKey.map(catalogKeys.contains) ?? false
    }

    func definition(_ id: UUID) -> ExerciseDefinition? {
        definitions.first { $0.id == id }
    }

    @discardableResult
    func insert(_ record: ExerciseRecord, named name: String) -> ExerciseDefinition {
        let definition = ExerciseDefinition(
            name: name,
            orderIndex: (definitions.map(\.orderIndex).max() ?? -1) + 1,
            categoryName: ExerciseCategory.resolve(record.category)?.name ?? "",
            muscleGroupNames: record.muscleGroupNames,
            secondaryMuscleGroupNames: record.secondaryMuscleGroupNames,
            tracksSets: record.tracksSets,
            sides: ExerciseSides(rawValue: record.sides) ?? .either,
            offersAssistance: record.offersAssistance,
            // A catalog exercise this store lacks — only if nothing here
            // holds the key already; `CatalogSync` sorts out the rest.
            catalogKey: record.catalogKey.flatMap { key in
                definitions.contains { $0.catalogKey == key } ? nil : key
            },
            restSeconds: record.restSeconds
        )
        context.insert(definition)
        for (index, field) in record.fields.enumerated() {
            let stored = FieldDefinition(
                key: field.key, label: field.label, typeRawValue: field.type, orderIndex: index, definition: definition
            )
            definition.fields.append(stored)
            context.insert(stored)
        }
        definitions.append(definition)
        return definition
    }

    /// The user's own exercise this one is from now on — see `OwnExercises`.
    struct Settled {
        let definition: ExerciseDefinition
        /// Where each of its fields went.
        let keyRewrite: [String: String]
        let isNew: Bool
    }

    func settle(_ record: ExerciseRecord) -> Settled {
        var record = record
        record.catalogKey = nil
        let own = definitions.filter { !isCatalogs($0) }
        switch OwnExercises.place(for: record, among: own.map(BackupExporter.record)) {
        case .new(let name):
            return Settled(
                definition: insert(record, named: name),
                keyRewrite: Dictionary(record.fields.map { ($0.key, $0.key) }, uniquingKeysWith: { first, _ in first }), isNew: true
            )
        case .into(let index, let mapping):
            guard let merged = merge(record, into: own[index], mapping: mapping) else {
                preconditionFailure("place(for:among:) found that it holds up")
            }
            return merged
        }
    }

    /// Folds what a file has into an exercise here: the fields it lacks, and
    /// nothing else. Nil where the mapping does not hold up.
    func merge(_ record: ExerciseRecord, into definition: ExerciseDefinition, mapping: FieldMapping) -> Settled? {
        guard case .success(let result) = DefinitionMerge.merge(
            source: record, into: BackupExporter.record(definition), mapping: mapping
        ) else { return nil }
        ExerciseMerging.addCarriedFields(result, to: definition, in: context)
        return Settled(definition: definition, keyRewrite: result.keyRewrite, isNew: false)
    }

    /// Hangs an entry on `definition` with every value it holds under a
    /// field of its own. Where the exercise has none for one of them, the
    /// whole entry goes to an own exercise of its name that has.
    /// - Parameters:
    ///   - entry: in the store already.
    ///   - source: the fields it was logged under, and where they went.
    ///   - isOwn: whether they are those of an own exercise.
    ///   - fitsSets: false where the exercise is logged once per workout and
    ///     the entry, which nothing else is known of, has several sets.
    ///   - answered: the user's word on values the catalog's exercise may
    ///     have a field for.
    /// - Returns: the own exercise it went to instead, if it did.
    @discardableResult
    func hang(
        _ entry: ExerciseEntry, on definition: ExerciseDefinition, from source: [FieldRecord] = [], keyRewrite: [String: String] = [:], isOwn: Bool = false,
        fitsSets: Bool = true, answered: (EntryFit) -> [LoggedFields.ID: String]? = { _ in nil }
    ) -> Settled? {
        let logged = BackupExporter.record(entry)
        var record = BackupExporter.record(definition)
        let fit = EntryFit(logged, from: source, keyRewrite: keyRewrite, isOwn: isOwn, into: record.fields)
        if fitsSets, let moves = fit.moves ?? answered(fit) {
            ExerciseMerging.attach(entry, to: definition, moves: moves, in: context)
            return nil
        }
        var fields = fit.logged.fields
        if !isCatalogs(definition) {
            // What has a field here goes along as that, whatever it was called.
            for (index, place) in fit.places.enumerated() {
                guard case .sure(let key) = place, let field = record.fields.first(where: { $0.key == key }) else { continue }
                fields[index] = field
            }
            let taken = Set(record.fields.map(\.key))
            for (index, place) in fit.places.enumerated() where taken.contains(fields[index].key) {
                if case .sure = place { continue }
                fields[index].key = FieldRecord.freeKey(from: taken.count + 1, taken: taken.union(fields.map(\.key)))
            }
        }
        record.fields = fields
        if !fitsSets { record.tracksSets = true }
        let settled = settle(record)
        let moves = Dictionary(
            zip(fit.logged.ids, fields).compactMap { id, field in settled.keyRewrite[field.key].map { (id, $0) } }, uniquingKeysWith: { first, _ in first }
        )
        ExerciseMerging.attach(entry, to: settled.definition, moves: moves, in: context)
        return settled
    }
}

extension ExerciseRecord {
    /// An exercise nobody describes, as far as an entry says it.
    ///
    /// Whether it tracked sets is not in the file — it belongs to the
    /// definition the file did not bring. Several sets say it did; a single
    /// set of weight and reps almost certainly did too. Sides are not in it
    /// either: that the entry logged some is the only evidence there is that
    /// the exercise offers them. Help logged in place of the weight says there
    /// is a weight field, and that the exercise offers help.
    static func madeUp(from entry: EntryRecord) -> ExerciseRecord {
        var seen = Set<String>()
        let fields = (entry.sets.first?.values ?? []).filter { seen.insert($0.key).inserted }.map { value in
            value.type == FieldType.assistance.rawValue
                ? FieldRecord(key: value.key, label: FieldType.weight.displayName, type: FieldType.weight.rawValue)
                : FieldRecord(key: value.key, label: value.label, type: value.type)
        }
        let types = fields.map(\.type)
        let weightTraining = types.contains(FieldType.weight.rawValue) && types.contains(FieldType.reps.rawValue)
        let tracksSets = entry.sets.count > 1 || weightTraining
        return ExerciseRecord(
            name: entry.exercise,
            category: tracksSets ? ExerciseCategory.strength.name : "",
            muscleGroupNames: [],
            tracksSets: tracksSets,
            sides: (entry.sets.contains { $0.side != SetSide.both.rawValue } || weightTraining
                ? ExerciseSides.either : .both).rawValue,
            offersAssistance: Assistance(rawValue: entry.assistance)?.isAssisted ?? false,
            fields: fields
        )
    }
}
