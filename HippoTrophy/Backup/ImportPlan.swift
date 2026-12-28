import Foundation

/// What an import would do, worked out before anything is written and
/// without a store in reach: the file on one side, a snapshot of what is on
/// the device on the other. Anything the planner cannot decide on its own
/// comes back as a question for the review step.
enum ImportPlanner {
    /// An exercise on the device, reduced to what the planner compares.
    struct Existing: Hashable {
        var id: UUID
        var record: ExerciseRecord
    }

    static func plan(
        file: BackupFile,
        existing: [Existing],
        knownWorkoutIDs: Set<UUID>,
        knownTemplateIDs: Set<UUID> = [],
        catalog: [CatalogExercise] = Catalog.exercises
    ) -> ImportPlan {
        let candidates = existing.map { (identity: $0.record.identity, name: $0.record.name) }
        let records = (file.exercises ?? []).filter { !$0.name.exerciseKey.isEmpty }.map(\.withAKeyForEachField)
        let identitiesInFile = Set(records.map(\.identity))
        let catalogKeys = Set(catalog.map(\.key))

        var items: [ExerciseItem] = []
        var seenInFile = Set<ExerciseIdentity>()
        for record in records {
            // A file that lists one exercise twice means one; the first
            // spelling wins, as it does everywhere else.
            guard seenInFile.insert(record.identity).inserted else { continue }
            // One the catalog no longer has, or not yet, is the user's own
            // here (`CatalogSync`), and one name is one own exercise: where
            // the file has that too, it is the one, and entries of both find
            // it by the name.
            if let key = record.catalogKey, !catalogKeys.contains(key),
               identitiesInFile.contains(.own(record.name.exerciseKey)) { continue }

            // A catalog exercise is found by its key, whatever it is called
            // on either side; failing that by name, an own exercise's own
            // kind first — see `ExerciseNaming.match`.
            var found = ExerciseNaming.match(identity: record.identity, name: record.name, among: candidates).map { existing[$0] }
            // In a file that has both, an own exercise is not the catalog's
            // of its name but the user's version of it, and new here.
            if record.catalogKey == nil, let here = found?.record, here.catalogKey != nil, identitiesInFile.contains(here.identity) {
                found = nil
            }
            guard let local = found else {
                items.append(ExerciseItem(record: record, outcome: .add))
                continue
            }
            items.append(ExerciseItem(
                record: record,
                outcome: local.record.catalogKey == nil ? outcome(of: record, own: local) : outcome(of: record, catalog: local, loggedIn: file)
            ))
        }

        let workouts = (file.workouts ?? []).map { record in
            WorkoutItem(record: record, isKnown: knownWorkoutIDs.contains(record.id))
        }
        let templates = (file.templates ?? []).map { record in
            TemplateItem(record: record, isKnown: knownTemplateIDs.contains(record.id))
        }
        return ImportPlan(
            exercises: items, workouts: workouts, templates: templates,
            gyms: file.gyms ?? [], machines: file.machines ?? [],
            existing: existing
        )
    }

    /// An exercise that is the catalog's only where every field has its place
    /// there: the catalog's keeps its own.
    private static func outcome(of record: ExerciseRecord, catalog local: Existing, loggedIn file: BackupFile) -> Outcome {
        var theirs = record
        // Under one key it is one exercise, and how that is trained is the
        // catalog's: a file from an older one says it otherwise.
        if record.catalogKey == local.record.catalogKey { theirs.sides = local.record.sides }
        switch CatalogMigration.fit(of: theirs, into: local.record) {
        case .fits:
            // The file cannot change the catalog's details. With others it
            // may still be meant as the user's own.
            let differences = differences(between: local.record, and: record)
            return differences.isEmpty ? .same(local) : .catalog(local, differences)
        case .maybe(let fit):
            let entries = file.entries.filter { $0.identity == record.identity }
            return .question(local, fit, ImportQuestion(of: record, fit, catalog: local.record, loggedIn: entries))
        case .not(let misfit):
            return .own(local, misfit)
        }
    }

    private static func outcome(of record: ExerciseRecord, own local: Existing) -> Outcome {
        if let misfit = OwnExercises.misfit(record, into: local.record) { return .another(local, misfit) }
        guard local.record.shape == record.shape else { return .merge(local) }
        let differences = differences(between: local.record, and: record)
        return differences.isEmpty ? .same(local) : .review(local, differences)
    }

    /// The ways two exercises of the same shape can still disagree. Each is a
    /// question with two answers, mine or the file's — or, against a catalog
    /// exercise, what makes the file's one of its own.
    static func differences(between local: ExerciseRecord, and file: ExerciseRecord) -> [Difference] {
        var result: [Difference] = []
        if local.category.exerciseKey != file.category.exerciseKey {
            result.append(.category(local: local.category, file: file.category))
        }
        // No muscles in the file means not filed yet there, not a different
        // filing: nothing to take over, so nothing to ask.
        if !file.muscleGroupNames.isEmpty, local.muscleFiling != file.muscleFiling {
            result.append(.muscles(local: local.muscleFiling, file: file.muscleFiling))
        }
        // How a catalog exercise is trained is the catalog's, and a file from
        // before format 11 could not even say it: nothing to ask.
        let localSides = ExerciseSides(rawValue: local.sides) ?? .either
        let fileSides = ExerciseSides(rawValue: file.sides) ?? .either
        if local.catalogKey == nil, localSides != fileSides {
            result.append(.sides(local: localSides, file: fileSides))
        }
        // Whether a catalog exercise can be assisted is the catalog's too.
        if local.catalogKey == nil, local.offersAssistance != file.offersAssistance {
            result.append(.assistance(local: local.offersAssistance, file: file.offersAssistance))
        }
        // A catalog exercise's fields stand as the catalog has them.
        guard local.catalogKey == nil else { return result }
        let localOrder = local.fields.map(\.label.exerciseKey)
        let fileOrder = file.fields.map(\.label.exerciseKey)
        if localOrder != fileOrder {
            result.append(.fieldOrder(local: local.fields.map(\.label), file: file.fields.map(\.label)))
        }
        return result
    }
}

extension BackupFile {
    /// Everything it logs, workouts first.
    var entries: [EntryRecord] {
        (workouts ?? []).flatMap(\.exercises) + (templates ?? []).flatMap(\.exercises)
    }
}

struct ImportPlan {
    var exercises: [ImportPlanner.ExerciseItem]
    var workouts: [ImportPlanner.WorkoutItem]
    var templates: [ImportPlanner.TemplateItem] = []
    /// Brought in with anything else: a gym or machine of a name already
    /// here is that one, and gains the file's machines.
    var gyms: [GymRecord] = []
    var machines: [MachineRecord] = []
    /// The exercises on the device.
    var existing: [ImportPlanner.Existing]

    /// What the workouts and templates that come in have logged.
    func entries(with selection: ImportSelection) -> [EntryRecord] {
        (selection.workouts ? workouts.filter { !$0.isKnown || selection.replaceWorkouts }.flatMap(\.record.exercises) : [])
            + (selection.templates ? templates.filter { !$0.isKnown }.flatMap(\.record.exercises) : [])
    }

    /// The exercises that come in: all of them, or without My Exercises those
    /// that what was logged needs, so that no value is left without a field.
    func items(with selection: ImportSelection) -> [ImportPlanner.ExerciseItem] {
        guard !selection.exercises else { return exercises }
        var needed = Set<ExerciseIdentity>()
        let entries = Dictionary(entries(with: selection).map { ($0.identity, $0.exercise) }, uniquingKeysWith: { first, _ in first })
        for (identity, name) in entries {
            if exercises.contains(where: { $0.id == identity }) {
                needed.insert(identity)
            } else if !existing.contains(where: { $0.record.identity == identity }) {
                needed.formUnion(exercises.filter { $0.record.name.exerciseKey == name.exerciseKey }.map(\.id))
            }
        }
        return exercises.filter { needed.contains($0.id) }
    }

    /// The exercises the review step has something to say of, in the file's
    /// order. Without My Exercises nothing about the ones here changes but
    /// the fields they gain.
    func openItems(with selection: ImportSelection = ImportSelection()) -> [ImportPlanner.ExerciseItem] {
        items(with: selection).filter { item in
            if case .review = item.outcome { return selection.exercises }
            return item.outcome.isShown
        }
    }

    /// What the user has to answer before anything is brought in.
    func questions(with selection: ImportSelection = ImportSelection(), given decisions: ImportDecisions = ImportDecisions()) -> [ImportQuestion] {
        items(with: selection).compactMap { item in
            if case .question(_, _, let question) = item.outcome { question } else { nil }
        } + loggedQuestions(with: selection, given: decisions)
    }

    /// Those still without an answer.
    func openQuestions(with selection: ImportSelection, given decisions: ImportDecisions) -> [ImportQuestion] {
        questions(with: selection, given: decisions).filter { !$0.isSettled(by: decisions.answers[$0.id]) }
    }

    /// Whether the review step has anything to show.
    func needsReview(with selection: ImportSelection = ImportSelection()) -> Bool {
        !openItems(with: selection).isEmpty || !questions(with: selection).isEmpty
    }

    /// What was logged under a catalog exercise with a value it may have a
    /// field for.
    private func loggedQuestions(with selection: ImportSelection, given decisions: ImportDecisions) -> [ImportQuestion] {
        var order: [String] = []
        var found: [String: (catalog: ExerciseRecord, entries: [(entry: EntryRecord, fit: EntryFit)])] = [:]
        for entry in entries(with: selection) {
            guard let target = catalogTarget(of: entry, given: decisions), let key = target.exercise.catalogKey else { continue }
            let fit = EntryFit(entry, from: target.source, keyRewrite: target.keyRewrite, isOwn: target.isOwn, into: target.exercise.fields)
            guard fit.moves == nil, !fit.places.contains(.nowhere) else { continue }
            if found[key] == nil { order.append(key) }
            found[key, default: (target.exercise, [])].entries.append((entry, fit))
        }
        return order.compactMap { key in found[key].flatMap { ImportQuestion(loggedUnder: key, catalog: $0.catalog, $0.entries) } }
    }

    /// The catalog exercise an entry of the file hangs on as long as its
    /// values fit; nil where it is one of the user's own.
    private func catalogTarget(
        of entry: EntryRecord, given decisions: ImportDecisions
    ) -> (exercise: ExerciseRecord, source: [FieldRecord], keyRewrite: [String: String], isOwn: Bool)? {
        if let item = exercises.first(where: { $0.id == entry.identity }) {
            switch item.outcome {
            case .catalog where decisions.keepsOwn.contains(item.id): return nil
            case .same(let local), .catalog(let local, _):
                guard local.record.catalogKey != nil else { return nil }
                return (local.record, item.record.fields, FieldMapping.suggested(from: item.record, into: local.record).keyRewrite, item.record.catalogKey == nil)
            default: return nil
            }
        }
        guard let index = ExerciseNaming.match(
            identity: entry.identity, name: entry.exercise, among: existing.map { (identity: $0.record.identity, name: $0.record.name) }
        ), existing[index].record.catalogKey != nil else { return nil }
        return (existing[index].record, [], [:], false)
    }
}

// MARK: - Another name

extension ImportPlan {
    /// Why an exercise of the file cannot come in as `name`, for the line
    /// under the field it was typed in: nil when it can. One name is one own
    /// exercise, those that come in with this one counted.
    func refusal(of name: String, for item: ImportPlanner.ExerciseItem, given decisions: ImportDecisions) -> String? {
        if name.exerciseKey.isEmpty { return "The exercise needs a name." }
        return isFree(name, for: item, given: decisions) ? nil : "There is an exercise of this name already."
    }

    /// The name the field starts with: the first that is free.
    func suggestedName(for item: ImportPlanner.ExerciseItem, given decisions: ImportDecisions) -> String {
        let name = item.record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var number = 2
        while !isFree("\(name) (\(number))", for: item, given: decisions) { number += 1 }
        return "\(name) (\(number))"
    }

    /// What an exercise that cannot go into the user's own of its name is
    /// called: the next that is free, or can take it in.
    func nextName(for item: ImportPlanner.ExerciseItem) -> String {
        let own = existing.map(\.record).filter { $0.catalogKey == nil }
        switch OwnExercises.place(for: item.record, among: own) {
        case .new(let name): return name
        case .into(let index, _): return own[index].name
        }
    }

    private func isFree(_ name: String, for item: ImportPlanner.ExerciseItem, given decisions: ImportDecisions) -> Bool {
        let arriving = exercises.compactMap { other -> String? in
            guard other.id != item.id else { return nil }
            switch other.outcome {
            case .add, .own, .question:
                // The user's own here even with a key: one the catalog lacks.
                return other.record.name
            case .catalog:
                return decisions.keepsOwn.contains(other.id) ? other.record.name : nil
            case .another:
                return nextName(for: other)
            case .merge:
                guard case .rename(let name) = decisions.merges[other.id] else { return nil }
                return name
            case .same, .review:
                return nil
            }
        }
        let own = existing.filter { $0.record.catalogKey == nil }.map(\.record.name)
        return ExerciseNaming.isFree(name, amongOwn: (own + arriving).map { ($0, nil) })
    }
}

extension ImportPlanner {
    struct ExerciseItem: Identifiable {
        var id: ExerciseIdentity { record.identity }
        var record: ExerciseRecord
        var outcome: Outcome
    }

    enum Outcome {
        /// Nothing on the device is this exercise.
        case add
        /// The same exercise. Nothing to do.
        case same(Existing)
        /// The same exercise, disagreeing on things that are not its identity.
        case review(Existing, [Difference])
        /// The catalog's, with every field in its place, but filed otherwise:
        /// the catalog's unless the user wants it as their own.
        case catalog(Existing, [Difference])
        /// The catalog's, or the user's own: only the user can say.
        case question(Existing, FieldFit, ImportQuestion)
        /// Not the catalog's of its name: the user's own beside it.
        case own(Existing, Misfit)
        /// The user's own of its name, with fields that one lacks: they are
        /// merged unless the user wants two.
        case merge(Existing)
        /// Neither can it be merged into the user's own of its name: another,
        /// under the next name.
        case another(Existing, Misfit)

        /// Whether there is something to say of it before it comes in.
        var isShown: Bool {
            switch self {
            case .add, .same, .question: return false
            case .review, .catalog, .own, .merge, .another: return true
            }
        }
    }

    enum Difference: Hashable {
        case category(local: String, file: String)
        case muscles(local: MuscleFiling, file: MuscleFiling)
        case sides(local: ExerciseSides, file: ExerciseSides)
        /// Whether the exercise can be logged assisted.
        case assistance(local: Bool, file: Bool)
        case fieldOrder(local: [String], file: [String])
    }

    struct WorkoutItem {
        var record: WorkoutRecord
        /// A workout already here is history and is left exactly as it is.
        var isKnown: Bool
    }

    struct TemplateItem {
        var record: TemplateRecord
        /// A template already here stays as it is, edits since included: a
        /// second copy beside it would only be clutter.
        var isKnown: Bool
    }
}

// MARK: - Decisions

/// What the user answered in the review step, keyed by which of the file's
/// exercises it is about: a name can be two of them, the catalog's and one of
/// the user's own.
struct ImportDecisions {
    /// For every `.review` item: which side wins, per difference.
    var attributes: [ExerciseIdentity: [ImportPlanner.Difference: Side]] = [:]
    /// The answers to `ImportPlan.questions`.
    var answers: [ImportQuestion.ID: ImportQuestion.Answer] = [:]
    /// The `.catalog` items that are to be the user's own all the same.
    var keepsOwn: Set<ExerciseIdentity> = []
    /// For every `.merge` item; without one it is merged as suggested.
    var merges: [ExerciseIdentity: MergeResolution] = [:]

    enum Side: Hashable {
        case mine
        case file
    }

    enum MergeResolution: Equatable {
        /// Fold the file's exercise into the one here, field by field.
        case merge(FieldMapping)
        /// Import the file's exercise under another name; both exist
        /// afterwards. Only a name that is free — see `ImportPlan.refusal`.
        case rename(String)
    }

    func side(for exercise: ExerciseIdentity, _ difference: ImportPlanner.Difference) -> Side {
        attributes[exercise]?[difference] ?? .mine
    }
}
