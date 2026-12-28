import Foundation
import SwiftData

/// Which parts of a backup file to read back, and how to treat the workouts.
struct ImportSelection {
    var exercises = true
    var workouts = true
    var templates = true
    /// Merge is the default everywhere; replacing is a deliberate "this device
    /// starts over from the file" and only ever applies to workouts —
    /// templates are not history, and are only ever added to.
    var replaceWorkouts = false

    var isEmpty: Bool { !exercises && !workouts && !templates }
}

/// Writes a plan and the decisions made on it into the store. Nothing is
/// half-imported: the caller saves once at the end, and rolls back on failure.
@MainActor
struct BackupImporter {
    let context: ModelContext

    /// Where an entry from the file ends up.
    private struct Target {
        var definition: ExerciseDefinition
        /// The fields the file describes the exercise with; none where it
        /// does not.
        var source: [FieldRecord] = []
        /// Their keys → those of the definition's fields.
        var keyRewrite: [String: String] = [:]
        /// Whether it is one of the user's own in the file.
        var isOwn = false
        /// Whether the file says what the exercise is.
        var isDescribed = true
    }

    func apply(_ plan: ImportPlan, decisions: ImportDecisions, selection: ImportSelection, photos: [String: Data] = [:]) throws -> ImportSummary {
        var summary = ImportSummary()
        let shelf = try ExerciseShelf(context)
        /// A file exercise's identity → the definition its entries hang on.
        var resolved: [ExerciseIdentity: Target] = [:]
        var unknownMuscleKeys = Set<String>()

        func muscles(_ raw: [String]) -> [String] {
            let read = MuscleGroup.read(raw)
            for name in read.unknown where unknownMuscleKeys.insert(name.exerciseKey).inserted {
                summary.unknownMuscles.append(name)
            }
            return read.muscles
        }

        /// The file's exercise with the muscles the app knows.
        func known(_ record: ExerciseRecord) -> ExerciseRecord {
            var record = record
            record.muscleGroupNames = muscles(record.muscleGroupNames)
            record.secondaryMuscleGroupNames = muscles(record.secondaryMuscleGroupNames)
            return record
        }

        /// A rest is how the user trains an exercise, so it is never a
        /// question: one set here stays, and one the device lacks comes
        /// from the file.
        func adoptRest(of record: ExerciseRecord, into definition: ExerciseDefinition) {
            if definition.restSeconds == nil {
                definition.restSeconds = record.restSeconds
            }
        }

        /// A photo is the same kind of thing as a rest: never a question. One
        /// here stays, and one the device lacks comes from the file. A catalog
        /// exercise has the catalog's picture.
        func adoptPhoto(of record: ExerciseRecord, into definition: ExerciseDefinition) {
            guard let name = record.photo, definition.photo == nil, !definition.isCatalog else { return }
            guard let data = photos[name].flatMap(PhotoFile.arriving) else {
                summary.photosMissing += 1
                return
            }
            definition.setPhoto(data, framing: record.photoFraming?.framing ?? .centered, in: context)
            summary.photosAdded += 1
        }

        /// Without My Exercises, one that is here gains the fields the
        /// workouts need, and nothing else.
        func adoptDetails(of record: ExerciseRecord, into definition: ExerciseDefinition) {
            guard selection.exercises else { return }
            adoptRest(of: record, into: definition)
            adoptPhoto(of: record, into: definition)
        }

        /// The user's own exercise that the file's is here.
        func settle(_ record: ExerciseRecord) -> Target {
            let settled = shelf.settle(known(record))
            if settled.isNew {
                adoptPhoto(of: record, into: settled.definition)
                if settled.definition.name.exerciseKey == record.name.exerciseKey {
                    summary.exercisesAdded += 1
                } else {
                    summary.exercisesRenamed += 1
                }
            } else {
                adoptDetails(of: record, into: settled.definition)
                summary.exercisesMerged += 1
            }
            return Target(definition: settled.definition, source: record.fields, keyRewrite: settled.keyRewrite, isOwn: record.catalogKey == nil)
        }

        /// The exercise here that is the file's. Two devices key the same
        /// field differently, so a value finds its field by title and type.
        func same(_ record: ExerciseRecord, _ definition: ExerciseDefinition) -> Target {
            adoptDetails(of: record, into: definition)
            let mapping = FieldMapping.suggested(from: record, into: BackupExporter.record(definition))
            return Target(definition: definition, source: record.fields, keyRewrite: mapping.keyRewrite, isOwn: record.catalogKey == nil)
        }

        for item in plan.items(with: selection) {
            let key = item.id
            let record = item.record
            switch item.outcome {
            case .add:
                // One the catalog has, or a newer one, keeps its key.
                guard record.catalogKey != nil else {
                    resolved[key] = settle(record)
                    continue
                }
                let added = shelf.insert(known(record), named: record.name)
                adoptPhoto(of: record, into: added)
                resolved[key] = same(record, added)
                summary.exercisesAdded += 1

            case .same(let local):
                guard let definition = shelf.definition(local.id) else { continue }
                resolved[key] = same(record, definition)
                // Every app has the catalog: one found unchanged is not
                // news, and would bury the few of the user's own.
                if record.catalogKey == nil, selection.exercises { summary.exercisesUnchanged += 1 }

            case .review(let local, let differences):
                guard let definition = shelf.definition(local.id) else { continue }
                let target = same(record, definition)
                resolved[key] = target
                guard selection.exercises else { continue }
                let taken = differences.filter { decisions.side(for: key, $0) == .file }
                for difference in taken {
                    switch difference {
                    case .category(_, let file):
                        definition.categoryName = ExerciseCategory.resolve(file)?.name ?? ""
                    case .muscles(_, let file):
                        definition.muscleGroupNames = muscles(file.primary)
                        definition.secondaryMuscleGroupNames = muscles(file.secondary)
                    case .sides(_, let file):
                        definition.sides = file
                    case .assistance(_, let file):
                        definition.offersAssistance = file
                    case .fieldOrder:
                        // The file's order; a field the file does not
                        // name keeps its place at the end.
                        let order = record.fields.compactMap { target.keyRewrite[$0.key] }
                        for field in definition.fields {
                            field.orderIndex = order.firstIndex(of: field.key) ?? order.count
                        }
                    }
                }
                if taken.isEmpty { summary.exercisesUnchanged += 1 } else { summary.exercisesUpdated += 1 }

            case .catalog(let local, _):
                guard let definition = shelf.definition(local.id) else { continue }
                if decisions.keepsOwn.contains(key) {
                    let target = settle(record)
                    summary.keptAsOwn.insert(target.definition.id)
                    resolved[key] = target
                } else {
                    resolved[key] = same(record, definition)
                    summary.exercisesMatchedToCatalog += 1
                }

            case .question(let local, let fit, let question):
                guard let definition = shelf.definition(local.id) else { continue }
                let answer = decisions.answers[question.id]
                if let rewrite = question.keyRewrite(of: record, fit, answer: answer) {
                    adoptDetails(of: record, into: definition)
                    resolved[key] = Target(definition: definition, source: record.fields, keyRewrite: rewrite, isOwn: record.catalogKey == nil)
                    summary.exercisesMatchedToCatalog += 1
                } else {
                    // Without an answer nobody guesses: it stays what it was.
                    let target = settle(record)
                    if answer == .own { summary.keptAsOwn.insert(target.definition.id) }
                    resolved[key] = target
                }

            case .own, .another:
                resolved[key] = settle(record)

            case .merge(let local):
                guard let definition = shelf.definition(local.id) else { continue }
                switch decisions.merges[key] {
                case .rename(let name) where plan.refusal(of: name, for: item, given: decisions) == nil:
                    var renamed = record
                    renamed.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    resolved[key] = settle(renamed)
                    summary.exercisesAdded -= 1
                    summary.exercisesRenamed += 1
                case .merge(let mapping):
                    guard let merged = shelf.merge(known(record), into: definition, mapping: mapping) else { fallthrough }
                    adoptDetails(of: record, into: definition)
                    resolved[key] = Target(definition: definition, source: record.fields, keyRewrite: merged.keyRewrite, isOwn: record.catalogKey == nil)
                    summary.exercisesMerged += 1
                default:
                    resolved[key] = settle(record)
                }
            }
        }

        // A file written without health data does not say a workout has none:
        // what was measured here stays with the workout it is of.
        var measuredHere: [UUID: (heartRate: HeartRate?, energy: BurnedEnergy?, healthImport: HealthImport?)] = [:]
        if selection.workouts && selection.replaceWorkouts {
            for session in (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.trained))) ?? [] {
                measuredHere[session.id] = (session.heartRate, session.energy, session.healthImport)
                context.delete(session)
            }
        }

        /// The definition an entry hangs on when the file's exercise section
        /// did not settle it: one already here under that name, or else one
        /// made from the entry's first set, so no entry is left without one.
        func target(for entry: EntryRecord) -> Target {
            let key = entry.identity
            if let known = resolved[key] { return known }
            if let index = ExerciseNaming.match(
                identity: key, name: entry.exercise,
                among: shelf.definitions.map { (identity: $0.identity, name: $0.name) }
            ) {
                // Nothing said how the file's fields relate to this one's:
                // every entry speaks for itself.
                let found = Target(definition: shelf.definitions[index], isDescribed: false)
                resolved[key] = found
                return found
            }
            let made = shelf.settle(.madeUp(from: entry))
            summary.exercisesAdded += 1
            let target = Target(definition: made.definition, isDescribed: false)
            resolved[key] = target
            return target
        }

        let questions = Dictionary(
            plan.questions(with: selection, given: decisions).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )

        /// Hangs an entry on its exercise, or on an own one where that has
        /// no field for something logged in it.
        func hang(_ entry: ExerciseEntry, _ record: EntryRecord, on target: Target) {
            let definition = target.definition
            let id = definition.catalogKey.map(ImportQuestion.ID.logged)
            let answer = id.flatMap { decisions.answers[$0] }
            // Several sets of what the catalog has logged once: only where
            // nothing but the entry says what it is.
            let fitsSets = definition.tracksSets || target.isDescribed || record.catalogKey != nil || record.sets.count < 2
            var isAsked = false
            guard let settled = shelf.hang(
                entry, on: definition, from: target.source, keyRewrite: target.keyRewrite, isOwn: target.isOwn, fitsSets: fitsSets,
                answered: { fit in
                    isAsked = !fit.places.contains(.nowhere)
                    return id.flatMap { questions[$0] }?.moves(for: fit, answer: answer)
                }
            ) else { return }
            if settled.isNew { summary.exercisesAdded += 1 }
            if isAsked, answer == .own, shelf.isCatalogs(definition) { summary.keptAsOwn.insert(settled.definition.id) }
        }

        /// Writes a workout's or a template's entries, in the file's order.
        // Gyms and machines are found by name, and made where there is none:
        // the file's lists first, then whatever a workout names.
        var gyms = (try? context.fetch(FetchDescriptor<Gym>())) ?? []
        var machines = (try? context.fetch(FetchDescriptor<Machine>())) ?? []
        func gym(named name: String) -> Gym? {
            guard !name.exerciseKey.isEmpty else { return nil }
            if let found = gyms.first(where: { $0.name.exerciseKey == name.exerciseKey }) { return found }
            let gym = GymChoices.addGym(named: name.trimmingCharacters(in: .whitespacesAndNewlines), in: context)
            gyms.append(gym)
            summary.gymsAdded += 1
            return gym
        }
        func machine(named name: String) -> Machine? {
            guard !name.exerciseKey.isEmpty else { return nil }
            if let found = machines.first(where: { $0.name.exerciseKey == name.exerciseKey }) { return found }
            let machine = GymChoices.addMachine(named: name.trimmingCharacters(in: .whitespacesAndNewlines), at: nil, in: context)
            machines.append(machine)
            summary.machinesAdded += 1
            return machine
        }
        for record in plan.machines {
            guard let machine = machine(named: record.name) else { continue }
            // Like an exercise's: one here stays, one the device lacks comes
            // from the file.
            guard let name = record.photo, machine.photo == nil else { continue }
            guard let data = photos[name].flatMap(PhotoFile.arriving) else {
                summary.photosMissing += 1
                continue
            }
            machine.setPhoto(data, framing: record.photoFraming?.framing ?? .centered, in: context)
            summary.photosAdded += 1
        }
        for record in plan.gyms {
            guard let gym = gym(named: record.name) else { continue }
            for name in record.machines {
                if let machine = machine(named: name), !gym.machines.contains(where: { $0.id == machine.id }) {
                    gym.machines.append(machine)
                }
            }
        }

        func fill(_ session: WorkoutSession, with records: [EntryRecord]) {
            // The file's group numbers mean nothing outside this workout;
            // each one gets a fresh id here, shared by every entry that
            // names it.
            var supersetIDs: [Int: UUID] = [:]

            for (index, record) in records.enumerated() {
                let target = target(for: record)
                let entry = ExerciseEntry(
                    name: target.definition.name,
                    notes: record.notes,
                    instructions: record.instructions,
                    orderIndex: index,
                    definitionID: target.definition.id,
                    supersetID: record.supersetGroup.map { group in
                        if let known = supersetIDs[group] { return known }
                        let id = UUID()
                        supersetIDs[group] = id
                        return id
                    },
                    effortScale: EffortScale(rawValue: record.effortScale) ?? .off,
                    catalogKey: target.definition.catalogKey,
                    session: session
                )
                entry.machine = record.machine.flatMap(machine(named:))
                entry.unilateralMode = UnilateralMode(rawValue: record.mode) ?? .bilateral
                entry.startSideRawValue = record.startSide
                entry.assistance = Assistance(rawValue: record.assistance) ?? .unassisted
                // A rating is kept only as the entry's scale reads it; one the
                // scale cannot hold has no meaning to carry over.
                let scale = entry.effortScale
                context.insert(entry)

                // Sets are numbered per side, the way the editor numbers them:
                // a left/right log counts left 1, 2, 3 and right 1, 2, 3.
                var numbers: [String: Int] = [:]
                for set in record.sets {
                    numbers[set.side, default: 0] += 1
                    let stored = SetEntry(
                        setNumber: numbers[set.side] ?? 1, sideRawValue: set.side,
                        effortValue: scale.effort(storedAs: set.effort)?.storedValue,
                        supersetPosition: record.supersetGroup == nil ? nil : set.supersetPosition,
                        sideOrder: set.sideOrder,
                        isDone: set.done, doneAt: set.doneAt, timing: set.timing?.timing, exercise: entry
                    )
                    entry.sets.append(stored)
                    context.insert(stored)
                    for (order, value) in set.values.enumerated() {
                        let storedValue = FieldValue(
                            fieldKey: value.key, label: value.label, typeRawValue: value.type, orderIndex: order,
                            textValue: value.text, numberValue: value.number, set: stored
                        )
                        stored.values.append(storedValue)
                        context.insert(storedValue)
                    }
                }
                hang(entry, record, on: target)
                session.exercises.append(entry)
            }
        }

        if selection.workouts {
            for item in plan.workouts {
                guard !item.isKnown || selection.replaceWorkouts else {
                    summary.workoutsSkipped += 1
                    continue
                }
                let session = WorkoutSession(name: item.record.name, date: item.record.date, notes: item.record.notes)
                session.id = item.record.id
                session.durationSeconds = item.record.durationSeconds
                let here = measuredHere[item.record.id]
                session.heartRate = item.record.heartRate ?? here?.heartRate
                session.energy = item.record.energy ?? here?.energy
                session.healthImport = item.record.healthImport ?? here?.healthImport
                context.insert(session)
                session.gym = item.record.gym.flatMap(gym(named:))
                fill(session, with: item.record.exercises)
                summary.workoutsAdded += 1
            }
        }

        if selection.templates {
            // The file's templates stand first, in the file's order, like a
            // template made here: what was just brought in is what is wanted
            // next. The ones already here move back behind them.
            let existing = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: WorkoutSession.templates))) ?? []
            let arriving = plan.templates.filter { !$0.isKnown }.count
            if arriving > 0 {
                for template in existing {
                    template.templateOrder += arriving
                }
            }
            var order = 0
            for item in plan.templates {
                guard !item.isKnown else {
                    summary.templatesSkipped += 1
                    continue
                }
                let template = WorkoutSession(name: item.record.name, notes: item.record.notes)
                template.id = item.record.id
                template.isTemplate = true
                template.deletedAt = item.record.deletedAt
                template.plannedFor = item.record.plannedFor
                template.templateOrder = order
                order += 1
                context.insert(template)
                template.gym = item.record.gym.flatMap(gym(named:))
                fill(template, with: item.record.exercises)
                summary.templatesAdded += 1
            }
        }
        return summary
    }
}
