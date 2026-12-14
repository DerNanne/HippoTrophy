import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The store, read into a document.
@MainActor
struct DocumentReaderTests {
    private static func store() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    nonisolated private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private static func read(_ context: ModelContext, calendar: Calendar = utc) throws -> SyncDocument {
        try DocumentReader.read(context, build: 40, calendar: calendar)
    }

    @discardableResult
    private static func own(_ name: String, in context: ModelContext) -> ExerciseDefinition {
        let definition = ExerciseDefinition(name: name, orderIndex: 0, fields: [
            FieldDefinition(key: "weight", label: "Weight", typeRawValue: FieldType.weight.rawValue, orderIndex: 0),
            FieldDefinition(key: "reps", label: "Reps", typeRawValue: FieldType.reps.rawValue, orderIndex: 1),
        ])
        context.insert(definition)
        return definition
    }

    @discardableResult
    private static func entry(
        _ name: String, of definitionID: UUID, catalogKey: String? = nil, at index: Int = 0, in session: WorkoutSession
    ) -> ExerciseEntry {
        let entry = ExerciseEntry(name: name, orderIndex: index, definitionID: definitionID, effortScale: .off, catalogKey: catalogKey, session: session)
        session.exercises.append(entry)
        return entry
    }

    private static func workout(_ name: String = "Legs", in context: ModelContext) -> WorkoutSession {
        let session = WorkoutSession(name: name, date: date("2026-12-14T08:00:00Z"))
        context.insert(session)
        return session
    }

    private static func template(_ name: String, order: Int, in context: ModelContext) -> WorkoutSession {
        let session = WorkoutSession(name: name, date: date("2026-12-01T08:00:00Z"))
        session.isTemplate = true
        session.templateOrder = order
        context.insert(session)
        return session
    }

    // MARK: The whole store

    /// Everything a backup of the same store has is in the document, under
    /// the ids the store has: every workout and template with its entries and
    /// sets, every entry of the exercise the backup names.
    @Test func whatABackupHasIsInTheDocument() throws {
        let context = try WebExport.store()
        let document = try WebExport.document(in: context)
        let file = try BackupExporter.everything(in: context, at: WebExport.now).file
        let workouts = file.workouts ?? [], templates = file.templates ?? [], exercises = file.exercises ?? []
        let gyms = file.gyms ?? [], machines = file.machines ?? []

        func name(of entry: SyncDocument.Entry) -> String? {
            if let name = entry.name { return name }
            guard case .own(let id) = entry.exercise else { return nil }
            return document.exercises[id]?.name
        }
        func catalogKey(of entry: SyncDocument.Entry) -> String? {
            guard case .catalog(let key) = entry.exercise else { return nil }
            return key
        }
        func numbers(_ sets: [SyncDocument.LoggedSet]) -> [[Double?]] { sets.map { $0.values.map(\.number) } }
        func numbers(_ sets: [SetRecord]) -> [[Double?]] { sets.map { $0.values.map(\.number) } }
        func expectSame(_ entries: [SyncDocument.Entry], _ records: [EntryRecord]) {
            #expect(entries.map(name) == records.map(\.exercise))
            #expect(entries.map(catalogKey) == records.map(\.catalogKey))
            #expect(entries.map { numbers($0.sets) } == records.map { numbers($0.sets) })
            let machineNames: [String?] = entries.map { entry in entry.machine.flatMap { document.machines[$0]?.name } }
            #expect(machineNames == records.map(\.machine))
        }

        #expect(document.workouts.count == workouts.count)
        for record in workouts {
            let id = SyncID(record.id)
            let workout = try #require(document.workouts[id])
            #expect(workout.name == record.name)
            #expect(workout.date == record.date)
            #expect(workout.notes == record.notes)
            let gym: String? = workout.gym.flatMap { document.gyms[$0]?.name }
            #expect(gym == record.gym)
            #expect(workout.healthImport == record.healthImport.map(DocumentReader.healthImport))
            #expect(workout.healthImport?.entries.map(\.id.uuid) == record.healthImport?.entries.map(\.id))
            #expect(document.measurements[id]?.heartRate == record.heartRate)
            #expect(document.measurements[id]?.energy == record.energy)
            expectSame(workout.exercises, record.exercises)
        }

        #expect(document.templates.count == templates.count)
        for record in templates {
            let template = try #require(document.templates[SyncID(record.id)])
            #expect(template.name == record.name)
            #expect(template.deletedAt == record.deletedAt)
            let day: SyncDay? = record.plannedFor.map { SyncDay($0, calendar: WebExport.calendar) }
            #expect(template.plannedFor == day)
            expectSame(template.exercises, record.exercises)
        }
        let shelf: [SyncID] = templates.filter { $0.deletedAt == nil }.map { SyncID($0.id) }
        #expect(document.templateOrder == shelf)

        let own: [ExerciseRecord] = exercises.filter { $0.catalogKey == nil }
        #expect(document.exercises.values.map(\.name).sorted() == own.map(\.name).sorted())
        #expect(document.catalog.exercises.keys.sorted() == exercises.compactMap(\.catalogKey).sorted())
        #expect(document.catalog.writtenByBuild == WebExport.build)
        var rests: [String: Int?] = [:]
        for record in exercises {
            if let key = record.catalogKey, let rest = record.restSeconds { rests[key] = rest }
        }
        #expect(document.catalogSettings.mapValues(\.restSeconds) == rests)
        #expect(document.gyms.values.map(\.name).sorted() == gyms.map(\.name).sorted())
        #expect(document.machines.values.map(\.name).sorted() == machines.map(\.name).sorted())
        #expect(document.machines.values.filter { $0.photo != nil }.count == machines.filter { $0.photo != nil }.count)
        #expect(document.exercises.values.filter { $0.photo != nil }.count == own.filter { $0.photo != nil }.count)

        // The sync's own: not in the store, so not in a reading.
        #expect(document.redirects == SyncDocument.Redirects())
        #expect(document.stamps == SyncDocument.Stamps())
    }

    /// What the sync compares a reading with is a reading it kept in a file.
    @Test func aReadingComesBackFromItsFileAsItIs() throws {
        let context = try WebExport.store()
        let reading = try WebExport.document(in: context)
        #expect(try SyncDocument.read(from: reading.encoded()) == reading)
        #expect(try WebExport.document(in: context) == reading)
    }

    // MARK: Entries

    @Test func anEntryOfAnOwnExerciseLeavesItsNameToTheExercise() throws {
        let context = try Self.store()
        let exercise = Self.own("Sled Push", in: context)
        let workout = Self.workout(in: context)
        let entry = Self.entry("Sled Push", of: exercise.id, in: workout)

        let read = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first)
        #expect(read.id == SyncID(entry.id))
        #expect(read.exercise == .own(SyncID(exercise.id)))
        #expect(read.name == nil)
    }

    /// A device may not have the catalog exercise yet, and the web app has
    /// no catalog but the document's.
    @Test func anEntryOfACatalogExerciseSaysItsName() throws {
        let context = try Self.store()
        let workout = Self.workout(in: context)
        Self.entry("Back Squat", of: UUID(), catalogKey: "back-squat", in: workout)

        let read = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first)
        #expect(read.exercise == .catalog("back-squat"))
        #expect(read.name == "Back Squat")
    }

    @Test func anEntryWhoseExerciseIsGoneSaysItsName() throws {
        let context = try Self.store()
        let workout = Self.workout(in: context)
        let gone = UUID()
        Self.entry("Sled Push", of: gone, in: workout)

        let read = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first)
        #expect(read.exercise == .own(SyncID(gone)))
        #expect(read.name == "Sled Push")
    }

    /// Should not happen, a rename reaches the entries. Where it has, the
    /// entry keeps saying what it is called.
    @Test func anEntryCalledOtherwiseThanItsExerciseSaysItsName() throws {
        let context = try Self.store()
        let exercise = Self.own("Sled Push", in: context)
        let workout = Self.workout(in: context)
        Self.entry("Sled Drive", of: exercise.id, in: workout)

        let read = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first)
        #expect(read.name == "Sled Drive")
    }

    @Test func entriesAndSetsStandInTheirOrderWithTheirValues() throws {
        let context = try Self.store()
        let exercise = Self.own("Sled Push", in: context)
        let workout = Self.workout(in: context)
        let second = Self.entry("Sled Push", of: exercise.id, at: 1, in: workout)
        Self.entry("Back Squat", of: UUID(), catalogKey: "back-squat", at: 0, in: workout)
        for number in [2, 1] {
            let set = SetEntry(setNumber: number, effortValue: 8.5, isDone: number == 1, doneAt: number == 1 ? Self.date("2026-12-14T08:10:00Z") : nil, exercise: second)
            set.values = [
                FieldValue(fieldKey: "reps", label: "Reps", typeRawValue: FieldType.reps.rawValue, orderIndex: 1, numberValue: Double(number * 5), set: set),
                FieldValue(fieldKey: "weight", label: "Weight", typeRawValue: FieldType.weight.rawValue, orderIndex: 0, numberValue: 60, set: set),
            ]
            second.sets.append(set)
        }

        let entries = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises)
        #expect(entries.map(\.exercise) == [.catalog("back-squat"), .own(SyncID(exercise.id))])
        let sets = entries[1].sets
        #expect(sets.map(\.done) == [true, false])
        #expect(sets.map(\.doneAt) == [Self.date("2026-12-14T08:10:00Z"), nil])
        #expect(sets.map(\.effort) == [8.5, 8.5])
        #expect(sets.map { $0.values.map(\.key) } == [["weight", "reps"], ["weight", "reps"]])
        #expect(sets.map { $0.values.map(\.number) } == [[60, 5], [60, 10]])
        #expect(Set(sets.map(\.id)) == Set(second.sets.map { SyncID($0.id) }))
    }

    /// Two sets under one number should not be. Where they are, they are
    /// read in one order every time, or every run would see a change.
    @Test func aTieInTheStoreIsReadTheSameWayEveryTime() throws {
        let context = try Self.store()
        let workout = Self.workout(in: context)
        let entry = Self.entry("Back Squat", of: UUID(), catalogKey: "back-squat", in: workout)
        entry.sets = (0..<6).map { _ in SetEntry(setNumber: 1, exercise: entry) }

        let sets = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first?.sets)
        #expect(sets.map(\.id) == entry.sets.map { SyncID($0.id) }.sorted { $0.uuid.uuidString < $1.uuid.uuidString })
    }

    @Test func theEntriesOfASupersetShareItsID() throws {
        let context = try Self.store()
        let workout = Self.workout(in: context)
        let superset = UUID()
        for index in 0..<3 {
            let entry = Self.entry("Back Squat", of: UUID(), catalogKey: "back-squat", at: index, in: workout)
            entry.supersetID = index < 2 ? superset : nil
        }

        let entries = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises)
        #expect(entries.map(\.superset) == [SyncID(superset), SyncID(superset), nil])
    }

    @Test func anEntrySaysItsMachineByID() throws {
        let context = try Self.store()
        let machine = Machine(name: "Cable Tower")
        context.insert(machine)
        let workout = Self.workout(in: context)
        Self.entry("Back Squat", of: UUID(), catalogKey: "back-squat", in: workout).machine = machine

        let document = try Self.read(context)
        #expect(document.workouts[SyncID(workout.id)]?.exercises.first?.machine == SyncID(machine.id))
        #expect(document.machines == [SyncID(machine.id): SyncDocument.Machine(name: "Cable Tower")])
    }

    /// The document says what was trained. A clock that runs is this
    /// device's business until it stops.
    @Test func aClockStillRunningIsNotInTheDocument() throws {
        let context = try Self.store()
        let workout = Self.workout(in: context)
        let entry = Self.entry("Exercise Bike", of: UUID(), catalogKey: "exercise-bike", in: workout)
        let start = Self.date("2026-12-14T08:00:00Z")
        entry.sets = [
            SetEntry(setNumber: 1, isDone: false, timing: SetTiming(startedAt: start), exercise: entry),
            SetEntry(
                setNumber: 2,
                timing: SetTiming(startedAt: start, pauses: [DateInterval(start: start.addingTimeInterval(60), duration: 20)], seconds: 100, heartRate: 110),
                exercise: entry
            ),
        ]

        let sets = try #require(try Self.read(context).workouts[SyncID(workout.id)]?.exercises.first?.sets)
        #expect(sets[0].timing == nil)
        #expect(sets[1].timing == SyncDocument.Timing(
            startedAt: start,
            pauses: [SyncDocument.Timing.Pause(from: start.addingTimeInterval(60), to: start.addingTimeInterval(80))],
            seconds: 100, heartRate: 110
        ))
    }

    // MARK: Templates and workouts

    @Test func aPlannedDayIsTheDayWhereItWasPlanned() throws {
        let context = try Self.store()
        let planned = Self.template("Legs", order: 0, in: context)
        planned.plannedFor = Self.date("2026-12-15T23:00:00Z") // midnight on the 16th, in Berlin
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!

        #expect(try Self.read(context, calendar: berlin).templates[SyncID(planned.id)]?.plannedFor?.description == "2026-12-16")
    }

    /// The shelf's order is one record of its own: moving a template changes
    /// it, and no template.
    @Test func theShelfIsInItsOrderWithoutWhatWasDeleted() throws {
        let context = try Self.store()
        let third = Self.template("Pull", order: 2, in: context)
        let first = Self.template("Push", order: 0, in: context)
        let deleted = Self.template("Old", order: 1, in: context)
        deleted.deletedAt = Self.date("2026-12-10T08:00:00Z")
        let tied = Self.template("Legs", order: 2, in: context)
        tied.date = Self.date("2026-12-02T08:00:00Z") // newer than "Pull": it goes first, as on the shelf

        let document = try Self.read(context)
        #expect(document.templateOrder == [first, tied, third].map { SyncID($0.id) })
        #expect(document.templates[SyncID(deleted.id)]?.deletedAt == Self.date("2026-12-10T08:00:00Z"))
        #expect(document.templates.count == 4)
        #expect(document.workouts.isEmpty)

        let shelf = TemplateShelf(try context.fetch(FetchDescriptor<WorkoutSession>()))
        #expect(shelf.kept.map { SyncID($0.id) } == document.templateOrder)
    }

    /// Heart rate and calories are another record than the workout, so a
    /// device that shares no health data leaves them alone. Where the workout
    /// came from stays on it: a second iPhone would import it again.
    @Test func whatWasMeasuredStandsApartFromTheWorkout() throws {
        let context = try Self.store()
        let measured = Self.workout("Ride", in: context)
        measured.heartRate = HeartRate(average: 120, maximum: 150, parts: [
            HeartRatePart(startedAt: Self.date("2026-12-14T08:00:00Z"), secondsPerValue: 10, values: [110, 130]),
        ])
        measured.energy = BurnedEnergy(active: 300, resting: nil)
        measured.healthImport = HealthImport(createdWorkout: true, entries: [HealthImportEntry(
            id: UUID(), activity: 13, isIndoor: true, source: "Ride Log", startedAt: Self.date("2026-12-14T08:00:00Z"),
            seconds: 1800, gaveHeartRate: true, gaveEnergy: true
        )])
        let plain = Self.workout("Legs", in: context)

        let document = try Self.read(context)
        #expect(document.measurements == [SyncID(measured.id): SyncDocument.Measurements(heartRate: measured.heartRate, energy: measured.energy)])
        let healthImport = try #require(document.workouts[SyncID(measured.id)]?.healthImport)
        #expect(healthImport.createdWorkout)
        #expect(healthImport.entries.map(\.id.uuid) == measured.healthImport?.entries.map(\.id))
        #expect(healthImport.entries.map(\.source) == ["Ride Log"])
        #expect(healthImport.entries.map(\.startedAt) == [Self.date("2026-12-14T08:00:00Z")])
        #expect(document.workouts[SyncID(plain.id)]?.healthImport == nil)
    }

    // MARK: Master data

    @Test func anOwnExerciseIsReadAsItIs() throws {
        let context = try Self.store()
        let exercise = ExerciseDefinition(
            name: "Sled Push", orderIndex: 7, categoryName: ExerciseCategory.strength.name,
            muscleGroupNames: ["quads", "glutes"], secondaryMuscleGroupNames: ["calves"], sides: .both, restSeconds: 0,
            fields: [
                FieldDefinition(key: "f_0a1b2c3d", label: "Distance", orderIndex: 1),
                FieldDefinition(key: "weight", label: "Weight", typeRawValue: FieldType.weight.rawValue, orderIndex: 0),
            ]
        )
        context.insert(exercise)

        #expect(try Self.read(context).exercises == [SyncID(exercise.id): SyncDocument.Exercise(
            name: "Sled Push", category: "Strength", muscleGroupNames: ["quads", "glutes"], secondaryMuscleGroupNames: ["calves"],
            tracksSets: true, sides: "both", offersAssistance: false,
            fields: [
                SyncDocument.Field(key: "weight", label: "Weight", type: "weight"),
                SyncDocument.Field(key: "f_0a1b2c3d", label: "Distance", type: "number"),
            ],
            restSeconds: 0, photo: nil
        )])
    }

    /// A catalog exercise is the catalog's, under its key; only what the
    /// user set on it is the user's.
    @Test func aCatalogExerciseIsInTheCatalogAndItsRestInTheSettings() throws {
        let context = try Self.store()
        context.insert(ExerciseDefinition(name: "Back Squat", orderIndex: 0, catalogKey: "back-squat", restSeconds: 240))
        context.insert(ExerciseDefinition(name: "Lat Pulldown", orderIndex: 1, catalogKey: "lat-pulldown"))

        let document = try Self.read(context)
        #expect(document.exercises.isEmpty)
        #expect(document.catalog.writtenByBuild == 40)
        #expect(document.catalog.exercises.keys.sorted() == ["back-squat", "lat-pulldown"])
        #expect(document.catalog.exercises["back-squat"]?.name == "Back Squat")
        #expect(document.catalogSettings == ["back-squat": SyncDocument.CatalogSetting(restSeconds: 240, photo: nil)])
    }

    /// SHA-256, as the server names the file: the same picture is the same
    /// photo on every device.
    @Test func aPhotoIsNamedByItsBytes() throws {
        let context = try Self.store()
        let exercise = Self.own("Sled Push", in: context)
        exercise.setPhoto(Data("abc".utf8), framing: PhotoFraming(x: 0.5, y: 0.25, zoom: 1.5), in: context)
        let machine = Machine(name: "Cable Tower")
        context.insert(machine)
        machine.setPhoto(Data("abc".utf8), in: context)

        let document = try Self.read(context)
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(document.exercises[SyncID(exercise.id)]?.photo == SyncDocument.Photo(hash: hash, framing: SyncDocument.Framing(x: 0.5, y: 0.25, zoom: 1.5)))
        #expect(document.machines[SyncID(machine.id)]?.photo == SyncDocument.Photo(hash: hash, framing: nil))
    }

    /// The store keeps it for the day the catalog lets the exercise go
    /// again; a second device should then have it too.
    @Test func thePhotoOfAnAdoptedExerciseStaysWithItsSetting() throws {
        let context = try Self.store()
        let adopted = ExerciseDefinition(name: "Back Squat", orderIndex: 0, catalogKey: "back-squat")
        context.insert(adopted)
        adopted.setPhoto(Data("abc".utf8), in: context)

        let document = try Self.read(context)
        #expect(document.catalogSettings["back-squat"]?.photo?.hash.hasPrefix("ba7816bf") == true)
        #expect(document.catalogSettings["back-squat"]?.restSeconds == nil)
    }

    @Test func aGymNamesItsMachinesByIDInOneOrder() throws {
        let context = try Self.store()
        let machines = ["Cable Tower", "Leg Press", "Smith Machine"].map { Machine(name: $0) }
        machines.forEach(context.insert)
        let gym = Gym(name: "Harbour Gym")
        context.insert(gym)
        gym.machines = machines.shuffled()

        #expect(try Self.read(context).gyms == [SyncID(gym.id): SyncDocument.Gym(name: "Harbour Gym", machines: machines.map { SyncID($0.id) }.sorted())])
    }

    // MARK: What must not pass quietly

    /// One of the two would be gone from the document, and with the next
    /// run from every device.
    @Test func twoRecordsUnderOneIDEndTheReading() {
        let first = ExerciseDefinition(name: "Sled Push", orderIndex: 0)
        let second = ExerciseDefinition(name: "Sled Drive", orderIndex: 1)
        second.id = first.id
        #expect(throws: DocumentReader.Problem.twice(kind: "exercises", id: SyncID(first.id).description)) {
            try DocumentReader.document(definitions: [first, second], sessions: [], gyms: [], machines: [], build: 40, calendar: Self.utc)
        }
    }

    @Test func twoCatalogExercisesUnderOneKeyEndTheReading() {
        let twins = [0, 1].map { ExerciseDefinition(name: "Back Squat", orderIndex: $0, catalogKey: "back-squat") }
        #expect(throws: DocumentReader.Problem.twice(kind: "catalog", id: "back-squat")) {
            try DocumentReader.document(definitions: twins, sessions: [], gyms: [], machines: [], build: 40, calendar: Self.utc)
        }
    }

    @Test func anEmptyStoreIsAnEmptyDocument() throws {
        var empty = SyncDocument()
        empty.catalog.writtenByBuild = 40
        #expect(try Self.read(try Self.store()) == empty)
    }
}
