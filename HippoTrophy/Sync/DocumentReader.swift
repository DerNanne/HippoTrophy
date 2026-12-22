import CryptoKit
import Foundation
import SwiftData

/// Reads the store into a document: every record under the id the store has
/// for it, references as ids, a planned day as a day.
///
/// What it returns is a reading — the store's part of a document. Where an id
/// went and when a record was last changed is not in the store; the sync
/// keeps both and adds them.
///
/// A fetch that fails ends the reading. A list that came back empty because
/// something went wrong would read as "everything was deleted", and the sync
/// would pass that on to every device.
@MainActor
enum DocumentReader {
    enum Problem: Error, Equatable {
        /// Two records of one kind under one id, or two catalog exercises
        /// under one key: one of them would be lost without a word.
        case twice(kind: String, id: String)
    }

    /// - Parameters:
    ///   - build: this app's build number, for the catalog section: the
    ///     newest build among the devices is the one whose catalog counts.
    ///   - calendar: where a planned day is at home; its time zone decides
    ///     which day the stored moment is.
    static func read(_ context: ModelContext, build: Int, calendar: Calendar = .current) throws -> SyncDocument {
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let gyms = try context.fetch(FetchDescriptor<Gym>())
        let machines = try context.fetch(FetchDescriptor<Machine>())
        // All at once, and held until the document is done: one at a time,
        // as their workouts ask for them, they take several times as long.
        let parts: [[any PersistentModel]] = try [
            context.fetch(FetchDescriptor<ExerciseEntry>()), context.fetch(FetchDescriptor<SetEntry>()),
            context.fetch(FetchDescriptor<FieldValue>()), context.fetch(FetchDescriptor<FieldDefinition>()),
        ]
        return try withExtendedLifetime(parts) {
            try document(
                definitions: definitions, sessions: sessions, gyms: gyms, machines: machines, build: build, calendar: calendar
            ).canonical()
        }
    }

    /// The same from the objects, as they are: not yet through the format.
    static func document(
        definitions: [ExerciseDefinition],
        sessions: [WorkoutSession],
        gyms: [Gym],
        machines: [Machine],
        build: Int,
        calendar: Calendar
    ) throws -> SyncDocument {
        var document = SyncDocument()
        document.catalog.writtenByBuild = build

        for definition in definitions {
            if let key = definition.catalogKey {
                try put(catalogExercise(definition), under: key, into: &document.catalog.exercises, kind: "catalog")
                let setting = SyncDocument.CatalogSetting(restSeconds: definition.restSeconds, photo: definition.photo.map(photo))
                if setting != SyncDocument.CatalogSetting() {
                    document.catalogSettings[key] = setting
                }
            } else {
                try put(exercise(definition), under: SyncID(definition.id), into: &document.exercises, kind: "exercises")
            }
        }
        for machine in machines {
            let record = SyncDocument.Machine(name: machine.name, photo: machine.photo.map(photo))
            try put(record, under: SyncID(machine.id), into: &document.machines, kind: "machines")
        }
        for gym in gyms {
            let record = SyncDocument.Gym(name: gym.name, machines: gym.machines.map { SyncID($0.id) }.sorted())
            try put(record, under: SyncID(gym.id), into: &document.gyms, kind: "gyms")
        }

        // An own exercise's name is said once, on the exercise.
        let ownNames = ownNames(definitions)
        for session in sessions {
            let id = SyncID(session.id)
            if session.isTemplate {
                try put(template(session, ownNames: ownNames, calendar: calendar), under: id, into: &document.templates, kind: "templates")
            } else {
                let workout = SyncDocument.Workout(
                    name: session.name, date: session.date, notes: session.notes, durationSeconds: session.durationSeconds,
                    gym: session.gym.map { SyncID($0.id) }, healthImport: session.healthImport.map(healthImport),
                    exercises: entries(of: session, ownNames: ownNames)
                )
                try put(workout, under: id, into: &document.workouts, kind: "workouts")
                document.measurements[id] = measurements(of: session)
            }
        }

        // The shelf as `TemplateShelf` reads it: by number, a tie to the
        // newer one, and the id so that it is never left to chance.
        document.templateOrder = sessions
            .filter { $0.isTemplate && $0.deletedAt == nil }
            .sorted { ($0.templateOrder, $1.date, $0.id.uuidString) < ($1.templateOrder, $0.date, $1.id.uuidString) }
            .map { SyncID($0.id) }
        return document
    }

    /// Nil where nothing was measured.
    static func measurements(of session: WorkoutSession) -> SyncDocument.Measurements? {
        let measured = SyncDocument.Measurements(heartRate: session.heartRate, energy: session.energy)
        return measured == SyncDocument.Measurements() ? nil : measured
    }

    private static func put<Key: Hashable & CustomStringConvertible, Record>(
        _ record: Record, under key: Key, into table: inout [Key: Record], kind: String
    ) throws {
        guard table.updateValue(record, forKey: key) == nil else {
            throw Problem.twice(kind: kind, id: key.description)
        }
    }

    // MARK: Records

    static func exercise(_ definition: ExerciseDefinition) -> SyncDocument.Exercise {
        SyncDocument.Exercise(
            name: definition.name,
            category: definition.categoryName,
            muscleGroupNames: definition.muscleGroupNames,
            secondaryMuscleGroupNames: definition.secondaryMuscleGroupNames,
            tracksSets: definition.tracksSets,
            sides: definition.sides.rawValue,
            offersAssistance: definition.offersAssistance,
            fields: fields(of: definition),
            restSeconds: definition.restSeconds,
            photo: definition.ownPhoto.map(photo)
        )
    }

    static func catalogExercise(_ definition: ExerciseDefinition) -> SyncDocument.CatalogExercise {
        SyncDocument.CatalogExercise(
            name: definition.name,
            category: definition.categoryName,
            muscleGroupNames: definition.muscleGroupNames,
            secondaryMuscleGroupNames: definition.secondaryMuscleGroupNames,
            tracksSets: definition.tracksSets,
            sides: definition.sides.rawValue,
            offersAssistance: definition.offersAssistance,
            fields: fields(of: definition)
        )
    }

    // Fields, sets and values stand as the store sorts them. Where the store
    // has a tie — it should have none — something that never changes breaks
    // it: a reading that came out one way now and another way next time
    // would be a change with every run.

    private static func fields(of definition: ExerciseDefinition) -> [SyncDocument.Field] {
        definition.fields
            .sorted { ($0.orderIndex, $0.key) < ($1.orderIndex, $1.key) }
            .map { SyncDocument.Field(key: $0.key, label: $0.label, type: $0.typeRawValue) }
    }

    static func photo(_ photo: ExercisePhoto) -> SyncDocument.Photo {
        self.photo(photo.data, framing: photo.framing)
    }

    static func photo(_ photo: MachinePhoto) -> SyncDocument.Photo {
        self.photo(photo.data, framing: photo.framing)
    }

    static func photo(_ data: Data, framing: PhotoFraming) -> SyncDocument.Photo {
        SyncDocument.Photo(
            hash: hash(of: data),
            framing: framing.isCentered ? nil : SyncDocument.Framing(x: framing.x, y: framing.y, zoom: framing.zoom)
        )
    }

    nonisolated static func hash(of photo: Data) -> String {
        SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined()
    }

    /// The names of the user's own exercises, for the entries.
    static func ownNames(_ definitions: [ExerciseDefinition]) -> [UUID: String] {
        Dictionary(definitions.filter { !$0.isCatalog }.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    static func template(_ session: WorkoutSession, ownNames: [UUID: String], calendar: Calendar) -> SyncDocument.Template {
        SyncDocument.Template(
            name: session.name, notes: session.notes, gym: session.gym.map { SyncID($0.id) },
            plannedFor: session.plannedFor.map { SyncDay($0, calendar: calendar) },
            deletedAt: session.deletedAt, exercises: entries(of: session, ownNames: ownNames)
        )
    }

    private static func entries(of session: WorkoutSession, ownNames: [UUID: String]) -> [SyncDocument.Entry] {
        session.exercises
            .sorted { ($0.orderIndex, $0.id.uuidString) < ($1.orderIndex, $1.id.uuidString) }
            .map { entry($0, ownNames: ownNames) }
    }

    /// - Parameter ownNames: the user's own exercises by id. An entry whose
    ///   exercise is one of them, under the name the entry has, leaves its
    ///   name to the exercise; any other says it itself.
    static func entry(_ entry: ExerciseEntry, ownNames: [UUID: String]) -> SyncDocument.Entry {
        let isNamedByItsExercise = entry.catalogKey == nil && ownNames[entry.definitionID] == entry.name
        return SyncDocument.Entry(
            id: SyncID(entry.id),
            exercise: entry.catalogKey.map(ExerciseRef.catalog) ?? .own(SyncID(entry.definitionID)),
            name: isNamedByItsExercise ? nil : entry.name,
            notes: entry.notes,
            instructions: entry.instructions,
            mode: entry.unilateralMode.rawValue,
            assistance: entry.assistance.rawValue,
            effortScale: entry.effortScale.rawValue,
            superset: entry.supersetID.map(SyncID.init),
            machine: entry.machine.map { SyncID($0.id) },
            startSide: entry.startSideRawValue,
            sets: entry.sets
                .sorted { ($0.setNumber, $0.sideRawValue, $0.id.uuidString) < ($1.setNumber, $1.sideRawValue, $1.id.uuidString) }
                .map(loggedSet)
        )
    }

    static func loggedSet(_ set: SetEntry) -> SyncDocument.LoggedSet {
        SyncDocument.LoggedSet(
            id: SyncID(set.id),
            side: set.sideRawValue,
            effort: set.effortValue,
            supersetPosition: set.supersetPosition,
            sideOrder: set.sideOrder,
            done: set.isDone,
            doneAt: set.doneAt,
            timing: set.timing.flatMap(timing),
            values: set.values
                .sorted { ($0.orderIndex, $0.fieldKey) < ($1.orderIndex, $1.fieldKey) }
                .map { SyncDocument.Value(key: $0.fieldKey, label: $0.label, type: $0.typeRawValue, text: $0.textValue, number: $0.numberValue) }
        )
    }

    static func healthImport(_ healthImport: HealthImport) -> SyncDocument.HealthImport {
        SyncDocument.HealthImport(
            createdWorkout: healthImport.createdWorkout,
            entries: healthImport.entries.map {
                SyncDocument.HealthEntry(
                    id: SyncID($0.id), activity: $0.activity, isIndoor: $0.isIndoor, source: $0.source,
                    startedAt: $0.startedAt, seconds: $0.seconds, gaveHeartRate: $0.gaveHeartRate, gaveEnergy: $0.gaveEnergy
                )
            }
        )
    }

    /// Nil for a clock still running: the document says what was trained.
    static func timing(_ timing: SetTiming) -> SyncDocument.Timing? {
        guard let seconds = timing.seconds else { return nil }
        return SyncDocument.Timing(
            startedAt: timing.startedAt,
            pauses: timing.pauses.map { SyncDocument.Timing.Pause(from: $0.start, to: $0.end) },
            seconds: seconds,
            heartRate: timing.heartRate
        )
    }
}
