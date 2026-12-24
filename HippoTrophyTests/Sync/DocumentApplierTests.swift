import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// A document, written into the store: what is read afterwards is the
/// document, and nothing was touched that did not differ.
@MainActor
struct DocumentApplierTests {
    private static func emptyStore() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    /// A store as a new installation has it: the catalog, and nothing of
    /// the user's.
    private static func newStore() throws -> ModelContext {
        let context = try emptyStore()
        try CatalogSync.run(in: context)
        try context.save()
        return context
    }

    private static func read(_ context: ModelContext, calendar: Calendar? = nil) throws -> SyncDocument {
        try DocumentReader.read(context, build: WebExport.build, calendar: calendar ?? WebExport.calendar)
    }

    /// The photos of the coverage backup, by their hash.
    private static func photos() throws -> [String: Data] {
        var byHash: [String: Data] = [:]
        for data in try CoverageBackup.package().photos.values {
            byHash[DocumentReader.photo(data, framing: .centered).hash] = data
        }
        return byHash
    }

    private static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    /// Applies, saves and reads again.
    @discardableResult
    private static func apply(
        _ target: SyncDocument, from current: SyncDocument, in context: ModelContext,
        calendar: Calendar? = nil, photos: [String: Data] = [:]
    ) throws -> DocumentApplier.Report {
        let report = try DocumentApplier.apply(target, from: current, in: context, calendar: calendar ?? WebExport.calendar) { photos[$0] }
        try context.save()
        return report
    }

    // MARK: Reading after applying gives the document

    @Test func aNewStoreReadsAsTheDocument() throws {
        let sample = try WebExport.document(in: WebExport.store())
        let context = try Self.newStore()

        let report = try Self.apply(sample, from: try Self.read(context), in: context, photos: try Self.photos())

        #expect(report == DocumentApplier.Report())
        // All but the catalog, which is the app's own: an exercise the
        // catalog adopted on the other device keeps the fields in the order
        // it had there.
        var expected = sample
        expected.catalog = try Self.read(context).catalog
        try Self.expect(try Self.read(context), is: expected)
        #expect(Set(expected.catalog.exercises.keys) == Set(sample.catalog.exercises.keys))
    }

    /// An app older than the catalog the document was written with: the
    /// entries keep their keys and names, the settings it has no exercise
    /// for are named, and nothing else is lost.
    @Test func aStoreWithoutTheCatalogKeepsWhatItCanAndSaysWhatItCannot() throws {
        let sample = try WebExport.document(in: WebExport.store())
        let context = try Self.emptyStore()

        let report = try Self.apply(sample, from: SyncDocument(), in: context, photos: try Self.photos())

        #expect(report.unknownCatalogKeys == Set(sample.catalogSettings.keys))
        var expected = sample
        expected.catalog.exercises = [:]
        expected.catalogSettings = [:]
        try Self.expect(try Self.read(context), is: expected)
    }

    /// The same data under other ids, as another installation would have
    /// them: everything of its own goes, everything of the document comes.
    @Test func aForeignStoreReadsAsTheDocument() throws {
        let sample = try WebExport.document(in: WebExport.store())
        let context = try Self.emptyStore()
        try CoverageBackup.importFile(CoverageBackup.read(), into: context)
        try CatalogSync.run(in: context)
        try context.save()
        let foreign = try Self.read(context)
        #expect(Set(foreign.exercises.keys).isDisjoint(with: sample.exercises.keys))

        try Self.apply(sample, from: foreign, in: context, photos: try Self.photos())

        try Self.expect(try Self.read(context), is: sample)
    }

    /// The entries of an own exercise that is gone stay, with what was
    /// logged and under their name; no exercise is made up for them.
    @Test func theEntriesOfADeletedExerciseStandWithoutIt() throws {
        let context = try Self.emptyStore()
        let gone = SyncID(UUID()), workout = SyncID(UUID())
        var document = SyncDocument()
        document.catalog.writtenByBuild = WebExport.build
        document.workouts[workout] = SyncDocument.Workout(
            name: "Legs", date: Self.date("2026-12-14T08:00:00Z"), notes: "", durationSeconds: nil, gym: nil, healthImport: nil,
            exercises: [Self.entry(.own(gone), name: "Sled Push", sets: [Self.set(weight: 80)])]
        )

        try Self.apply(document, from: SyncDocument(), in: context)

        #expect(try context.fetch(FetchDescriptor<ExerciseDefinition>()).isEmpty)
        let stored = try #require(try context.fetch(FetchDescriptor<ExerciseEntry>()).first)
        #expect(stored.definitionID == gone.uuid && stored.name == "Sled Push")
        try Self.expect(try Self.read(context), is: document)
    }

    /// What the web app makes of the sample with every edit it knows
    /// (`web/client/test/export.test.ts`): applied over the sample or to a
    /// new installation, it reads as it was written. If it did not, the
    /// iPhone would take the difference for a change of its own.
    @Test(arguments: [true, false])
    func aDocumentEditedInTheWebAppReadsAsItIs(overTheSample: Bool) throws {
        let data = try Data(contentsOf: WebExportTests.folder.appending(path: "web-edited-document.json"))
        let edited = try SyncDocument.read(from: data)
        let context = overTheSample ? try WebExport.store() : try Self.newStore()

        let report = try Self.apply(edited, from: try Self.read(context), in: context, photos: try Self.photos())

        #expect(report == DocumentApplier.Report())
        var expected = edited
        // The catalog is the app's own, as above, and the stamps are kept
        // beside the store, not in it.
        expected.catalog = try Self.read(context).catalog
        expected.stamps = SyncDocument().stamps
        try Self.expect(try Self.read(context), is: expected)
    }

    // MARK: Only what differs

    /// The store already holds the document: told to write all of it,
    /// the applier finds nothing to write.
    @Test func aDocumentTheStoreAlreadyHoldsTouchesNothing() throws {
        let context = try WebExport.store()
        let reading = try Self.read(context)

        _ = try DocumentApplier.apply(reading, from: SyncDocument(), in: context, calendar: WebExport.calendar) { _ in nil }

        #expect(!context.hasChanges)
        #expect(context.insertedModelsArray.isEmpty && context.changedModelsArray.isEmpty && context.deletedModelsArray.isEmpty)
    }

    @Test func oneChangedValueIsOneChangedObject() throws {
        let context = try WebExport.store()
        let reading = try Self.read(context)
        var changed = reading
        let place = try Self.firstValue(in: changed)
        changed.workouts[place.workout]?.exercises[place.entry].sets[place.set].values[place.value].number = 123.5
        let before = try context.fetch(FetchDescriptor<SetEntry>()).first { SyncID($0.id) == place.id }

        _ = try DocumentApplier.apply(changed, from: reading, in: context, calendar: WebExport.calendar) { _ in nil }

        #expect(context.insertedModelsArray.isEmpty && context.deletedModelsArray.isEmpty)
        #expect(context.changedModelsArray.count == 1)
        #expect(context.changedModelsArray.first is FieldValue)
        try context.save()
        // The set is the object it was, for the watch and for a page showing it.
        let after = try context.fetch(FetchDescriptor<SetEntry>()).first { SyncID($0.id) == place.id }
        #expect(before != nil && before === after)
        try Self.expect(try Self.read(context), is: changed)
    }

    /// A record that is the same in both is not looked at, even where the
    /// store says something else: what the device changed since is its own.
    @Test func aRecordThatDoesNotDifferIsLeftAsTheStoreHasIt() throws {
        let context = try WebExport.store()
        let reading = try Self.read(context)
        let workout = try #require(try context.fetch(FetchDescriptor(predicate: WorkoutSession.trained)).first)
        workout.notes = "Typed while the sync ran."
        var changed = reading
        let other = try #require(changed.workouts.keys.sorted().first { $0 != SyncID(workout.id) })
        changed.workouts[other]?.notes = "From another device."

        try Self.apply(changed, from: reading, in: context)

        #expect(workout.notes == "Typed while the sync ran.")
        #expect(try Self.read(context).workouts[other]?.notes == "From another device.")
    }

    // MARK: Every kind of change

    /// One store, one change after the other, each made on the last reading
    /// and each read back as it was made.
    @Test func everyChangeReadsBackAsItWasMade() throws {
        let context = try WebExport.store()
        var reading = try Self.read(context)
        for (name, change) in Self.changes {
            var changed = reading
            do {
                try change(&changed)
            } catch {
                Issue.record("\(name): the sample has nothing to make this change on")
                continue
            }
            #expect(changed != reading, "\(name) changes nothing")
            let report = try Self.apply(changed, from: reading, in: context)
            #expect(report == DocumentApplier.Report(), "\(name)")
            reading = try Self.read(context)
            try Self.expect(reading, is: changed, name)
        }
    }

    private static let changes: [(String, (inout SyncDocument) throws -> Void)] = [
        ("a value changed", { document in
            let place = try firstValue(in: document)
            document.workouts[place.workout]?.exercises[place.entry].sets[place.set].values[place.value].number = 61.25
        }),
        ("a set added", { document in
            let place = try firstValue(in: document)
            let last = try #require(document.workouts[place.workout]?.exercises[place.entry].sets.last)
            var added = last
            added.id = SyncID(UUID())
            added.done = false
            added.doneAt = nil
            added.timing = nil
            document.workouts[place.workout]?.exercises[place.entry].sets.append(added)
        }),
        ("a set removed", { document in
            let place = try firstValue(in: document)
            document.workouts[place.workout]?.exercises[place.entry].sets.removeFirst()
        }),
        ("the sets of an entry logged left and right", { document in
            let place = try firstValue(in: document)
            let values = try #require(document.workouts[place.workout]?.exercises[place.entry].sets.first?.values)
            document.workouts[place.workout]?.exercises[place.entry].mode = "perSide"
            document.workouts[place.workout]?.exercises[place.entry].startSide = "right"
            document.workouts[place.workout]?.exercises[place.entry].sets = ["left", "right", "left", "right", "left"].enumerated().map { index, side in
                SyncDocument.LoggedSet(
                    id: SyncID(UUID()), side: side, effort: 8, supersetPosition: nil, sideOrder: side == "right" ? 0 : 1,
                    done: true, doneAt: date("2026-09-28T16:10:00Z").addingTimeInterval(Double(index * 60)), timing: nil, values: values
                )
            }
        }),
        ("the entries of a workout in another order", { document in
            let id = try workout(in: document) { $0.exercises.count > 1 }
            document.workouts[id]?.exercises.reverse()
        }),
        ("an entry removed", { document in
            let id = try workout(in: document) { $0.exercises.count > 1 }
            document.workouts[id]?.exercises.removeLast()
        }),
        ("an entry of an own exercise and one of a catalog exercise added", { document in
            let id = try workout(in: document) { !$0.exercises.isEmpty }
            let own = try #require(document.exercises.keys.sorted().first)
            let key = try #require(document.catalog.exercises.keys.sorted().first)
            let name = try #require(document.catalog.exercises[key]?.name)
            document.workouts[id]?.exercises.insert(entry(.own(own), name: nil, sets: [set(weight: 20), set(weight: 22.5)]), at: 0)
            document.workouts[id]?.exercises.append(entry(.catalog(key), name: name, sets: [set(weight: 40)]))
        }),
        ("two entries made a superset, with notes and instructions", { document in
            let id = try workout(in: document) { $0.exercises.count > 1 }
            let superset = SyncID(UUID())
            for index in 0..<2 {
                document.workouts[id]?.exercises[index].superset = superset
                document.workouts[id]?.exercises[index].notes = "Felt heavy."
                document.workouts[id]?.exercises[index].instructions = "Slow on the way down."
                document.workouts[id]?.exercises[index].effortScale = "rir"
                document.workouts[id]?.exercises[index].assistance = "machine"
                let count = document.workouts[id]?.exercises[index].sets.count ?? 0
                for set in 0..<count {
                    document.workouts[id]?.exercises[index].sets[set].supersetPosition = set * 2 + index
                }
            }
        }),
        ("a workout's name, date, notes and duration changed", { document in
            let id = try workout(in: document) { _ in true }
            document.workouts[id]?.name = "Legs, late"
            document.workouts[id]?.date = date("2026-09-30T19:30:00Z")
            document.workouts[id]?.notes = "Short on time."
            document.workouts[id]?.durationSeconds = 1830
        }),
        ("a workout deleted, with what was measured", { document in
            let id = try workout(in: document) { _ in true }
            document.workouts[id] = nil
            document.measurements[id] = nil
        }),
        ("a workout added, in a gym and measured", { document in
            let id = SyncID(UUID())
            let key = try #require(document.catalog.exercises.keys.sorted().last)
            document.workouts[id] = SyncDocument.Workout(
                name: "Pull", date: date("2026-10-02T17:00:00Z"), notes: "", durationSeconds: 3000,
                gym: document.gyms.keys.sorted().first, healthImport: nil,
                exercises: [entry(.catalog(key), name: document.catalog.exercises[key]?.name, sets: [set(weight: 50), set(weight: 55)])]
            )
            document.measurements[id] = SyncDocument.Measurements(heartRate: nil, energy: BurnedEnergy(active: 280, resting: 70))
        }),
        ("what was measured changed, and for another workout taken away", { document in
            let ids = document.measurements.keys.sorted()
            let (first, second) = (try #require(ids.first), try #require(ids.dropFirst().first))
            document.measurements[first] = SyncDocument.Measurements(
                heartRate: HeartRate(average: 131, maximum: 158, parts: [
                    HeartRatePart(startedAt: date("2026-09-24T18:00:00Z"), secondsPerValue: 10, values: [120, 131, 142]),
                ]),
                energy: nil
            )
            document.measurements[second] = nil
        }),
        ("a workout no longer from Apple Health", { document in
            let id = try workout(in: document) { $0.healthImport != nil }
            document.workouts[id]?.healthImport = nil
        }),
        ("an own exercise renamed", { document in
            let id = try usedExercise(in: document)
            document.exercises[id]?.name = "Renamed Elsewhere"
        }),
        ("an own exercise with other fields, muscles and rest", { document in
            let id = try first(document.exercises.keys.sorted()) { document.exercises[$0]?.fields.isEmpty == false }
            document.exercises[id]?.fields[0].label = "Load"
            document.exercises[id]?.fields.append(SyncDocument.Field(key: "f_0a1b2c3d", label: "Incline", type: "number"))
            document.exercises[id]?.fields.reverse()
            document.exercises[id]?.muscleGroupNames = ["back", "biceps"]
            document.exercises[id]?.secondaryMuscleGroupNames = ["forearms"]
            document.exercises[id]?.restSeconds = 75
            document.exercises[id]?.sides = "either"
            document.exercises[id]?.offersAssistance = true
            document.exercises[id]?.category = "Isometrics"
            document.exercises[id]?.tracksSets = false
        }),
        ("an own exercise deleted, its entries saying their name now", { document in
            let id = try usedExercise(in: document)
            let name = try #require(document.exercises[id]?.name)
            document.exercises[id] = nil
            rewriteEntries(in: &document) { entry in
                if entry.exercise == .own(id) { entry.name = name }
            }
        }),
        ("an own exercise added", { document in
            document.exercises[SyncID(UUID())] = SyncDocument.Exercise(
                name: "Sled Push", category: "Strength", muscleGroupNames: ["quads"], secondaryMuscleGroupNames: [],
                tracksSets: true, sides: "both", offersAssistance: false,
                fields: [SyncDocument.Field(key: "weight", label: "Weight", type: "weight"), SyncDocument.Field(key: "f_9f8e7d6c", label: "Metres", type: "number")],
                restSeconds: nil, photo: nil
            )
        }),
        ("a rest set on one catalog exercise and taken off another", { document in
            let set = try #require(document.catalogSettings.keys.sorted().first)
            let free = try first(document.catalog.exercises.keys.sorted()) { document.catalogSettings[$0] == nil }
            document.catalogSettings[set] = nil
            document.catalogSettings[free] = SyncDocument.CatalogSetting(restSeconds: 45, photo: nil)
        }),
        ("a machine added, standing in a gym and used in a workout", { document in
            let machine = SyncID(UUID())
            document.machines[machine] = SyncDocument.Machine(name: "Cable Tower", photo: nil)
            let gym = try #require(document.gyms.keys.sorted().first)
            let standing = document.gyms[gym]?.machines ?? []
            document.gyms[gym]?.machines = (standing + [machine]).sorted()
            let id = try workout(in: document) { !$0.exercises.isEmpty }
            document.workouts[id]?.exercises[0].machine = machine
            document.workouts[id]?.gym = gym
        }),
        ("a gym renamed, with other machines", { document in
            let gym = try #require(document.gyms.keys.sorted().first)
            document.gyms[gym]?.name = "Harbour Gym"
            document.gyms[gym]?.machines.removeFirst()
        }),
        ("a machine deleted, wherever it stood and was used", { document in
            let machine = try first(document.machines.keys.sorted()) { id in document.gyms.values.contains { $0.machines.contains(id) } }
            document.machines[machine] = nil
            for gym in document.gyms.keys {
                document.gyms[gym]?.machines.removeAll { $0 == machine }
            }
            rewriteEntries(in: &document) { entry in
                if entry.machine == machine { entry.machine = nil }
            }
        }),
        ("a gym deleted, wherever was trained there", { document in
            let gym = try #require(document.gyms.keys.sorted().first)
            document.gyms[gym] = nil
            for id in document.workouts.keys where document.workouts[id]?.gym == gym {
                document.workouts[id]?.gym = nil
            }
            for id in document.templates.keys where document.templates[id]?.gym == gym {
                document.templates[id]?.gym = nil
            }
        }),
        ("a gym added and trained in", { document in
            let gym = SyncID(UUID())
            document.gyms[gym] = SyncDocument.Gym(name: "Garage", machines: document.machines.keys.sorted())
            let id = try workout(in: document) { _ in true }
            document.workouts[id]?.gym = gym
        }),
        ("a photo framed anew, and one taken away", { document in
            let machine = try first(document.machines.keys.sorted()) { document.machines[$0]?.photo != nil }
            document.machines[machine]?.photo?.framing = SyncDocument.Framing(x: 0.3, y: 0.6, zoom: 2)
            let exercise = try first(document.exercises.keys.sorted()) { document.exercises[$0]?.photo != nil }
            document.exercises[exercise]?.photo = nil
        }),
        ("a template renamed, with a gym and other entries", { document in
            let id = try first(document.templateOrder) { document.templates[$0]?.exercises.isEmpty == false }
            document.templates[id]?.name = "Push, short"
            document.templates[id]?.notes = "When there is no time."
            document.templates[id]?.gym = document.gyms.keys.sorted().first
            document.templates[id]?.exercises.removeLast()
            let key = try #require(document.catalog.exercises.keys.sorted().first)
            document.templates[id]?.exercises.append(entry(.catalog(key), name: document.catalog.exercises[key]?.name, sets: [set(weight: 30, done: false)]))
        }),
        ("the shelf in another order", { document in
            document.templateOrder.reverse()
        }),
        ("a template deleted and one brought back", { document in
            let leaving = try #require(document.templateOrder.last)
            let back = try first(document.templates.keys.sorted()) { document.templates[$0]?.deletedAt != nil }
            document.templates[leaving]?.deletedAt = date("2026-10-03T09:00:00Z")
            document.templates[back]?.deletedAt = nil
            document.templateOrder.removeLast()
            document.templateOrder.insert(back, at: 0)
        }),
        ("two templates planned, each for a day", { document in
            let first = try #require(document.templateOrder.first)
            let second = try #require(document.templateOrder.dropFirst().first)
            document.templates[first]?.plannedFor = SyncDay(year: 2026, month: 10, day: 9)
            document.templates[second]?.plannedFor = SyncDay(year: 2026, month: 10, day: 6)
        }),
        ("a planned workout moved to another day", { document in
            let planned = try first(document.templateOrder) { document.templates[$0]?.plannedFor != nil }
            document.templates[planned]?.plannedFor = SyncDay(year: 2026, month: 11, day: 2)
        }),
        ("a planned workout kept for good", { document in
            let planned = try first(document.templateOrder) { document.templates[$0]?.plannedFor != nil }
            document.templates[planned]?.plannedFor = nil
        }),
        ("a template added, first on the shelf, and one deleted for good", { document in
            let id = SyncID(UUID())
            let own = try #require(document.exercises.keys.sorted().first)
            document.templates[id] = SyncDocument.Template(
                name: "Core", notes: "", gym: nil, plannedFor: nil, deletedAt: nil,
                exercises: [entry(.own(own), name: nil, sets: [set(weight: 10, done: false)])]
            )
            document.templateOrder.insert(id, at: 0)
            let gone = try first(document.templates.keys.sorted()) { document.templates[$0]?.deletedAt != nil }
            document.templates[gone] = nil
        }),
        ("a set timed, and another no longer", { document in
            let timed = try workout(in: document) { $0.exercises.contains { $0.sets.contains { $0.timing != nil } } }
            rewriteEntries(in: &document) { entry in
                for index in entry.sets.indices where entry.sets[index].timing != nil {
                    entry.sets[index].timing = nil
                }
            }
            let start = date("2026-09-28T16:20:00Z")
            document.workouts[timed]?.exercises[0].sets[0].timing = SyncDocument.Timing(
                startedAt: start, pauses: [SyncDocument.Timing.Pause(from: start.addingTimeInterval(30), to: start.addingTimeInterval(45))],
                seconds: 90, heartRate: nil
            )
        }),
    ]

    // MARK: Names

    @Test func aRenameReachesEveryEntryButThoseNamedOtherwise() throws {
        let context = try Self.emptyStore()
        let exercise = SyncID(UUID()), first = SyncID(UUID()), second = SyncID(UUID())
        var document = SyncDocument()
        document.catalog.writtenByBuild = WebExport.build
        document.exercises[exercise] = SyncDocument.Exercise(
            name: "Sled Push", category: "Strength", muscleGroupNames: [], secondaryMuscleGroupNames: [],
            tracksSets: true, sides: "both", offersAssistance: false, fields: [], restSeconds: nil, photo: nil
        )
        document.workouts[first] = SyncDocument.Workout(
            name: "Legs", date: Self.date("2026-12-14T08:00:00Z"), notes: "", durationSeconds: nil, gym: nil, healthImport: nil,
            exercises: [Self.entry(.own(exercise), name: nil, sets: [])]
        )
        document.workouts[second] = SyncDocument.Workout(
            name: "Legs", date: Self.date("2026-12-12T08:00:00Z"), notes: "", durationSeconds: nil, gym: nil, healthImport: nil,
            exercises: [Self.entry(.own(exercise), name: "Sled Drive", sets: [])]
        )
        try Self.apply(document, from: SyncDocument(), in: context)
        let before = try Self.read(context)
        try Self.expect(before, is: document)

        var renamed = before
        renamed.exercises[exercise]?.name = "Sled Push, Heavy"
        try Self.apply(renamed, from: before, in: context)

        let names = try context.fetch(FetchDescriptor<ExerciseEntry>()).map(\.name).sorted()
        #expect(names == ["Sled Drive", "Sled Push, Heavy"])
        try Self.expect(try Self.read(context), is: renamed)
    }

    /// The store would have to make a name up. Nothing is written at all:
    /// a document that cannot be applied leaves the store as it is.
    @Test func anEntryNobodyCanNameEndsTheApplyBeforeItStarts() throws {
        let context = try WebExport.store()
        let reading = try Self.read(context)
        var broken = reading
        let id = try Self.workout(in: broken) { !$0.exercises.isEmpty }
        let nameless = Self.entry(.own(SyncID(UUID())), name: nil, sets: [])
        broken.workouts[id]?.exercises.append(nameless)
        broken.workouts[id]?.notes = "Would be written, if anything were."
        broken.machines = [:]

        #expect(throws: DocumentApplier.Problem.unnamedEntry(nameless.id)) {
            try DocumentApplier.apply(broken, from: reading, in: context, calendar: WebExport.calendar)
        }
        #expect(!context.hasChanges)
    }

    /// An exercise the catalog adopted on this device already, still the
    /// user's own in the document: the catalog's exercise is not written over.
    @Test func anOwnExerciseThatIsTheCatalogsHereIsLeftToTheCatalog() throws {
        let context = try Self.emptyStore()
        let adopted = ExerciseDefinition(name: "Back Squat", orderIndex: 0, catalogKey: "back-squat")
        context.insert(adopted)
        try context.save()
        var document = try Self.read(context)
        document.exercises[SyncID(adopted.id)] = SyncDocument.Exercise(
            name: "My Squat", category: "Strength", muscleGroupNames: [], secondaryMuscleGroupNames: [],
            tracksSets: true, sides: "both", offersAssistance: false, fields: [], restSeconds: 30, photo: nil
        )

        try Self.apply(document, from: try Self.read(context), in: context)

        #expect(adopted.name == "Back Squat" && adopted.catalogKey == "back-squat" && adopted.restSeconds == nil)
        #expect(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count == 1)
    }

    // MARK: Days, clocks, the shelf

    /// A workout planned in Berlin, applied in Berlin: its day is the same,
    /// so the moment stays. Another day begins where the device is at home.
    @Test func aPlannedDayKeepsItsMomentUntilTheDayIsAnother() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let context = try Self.emptyStore()
        let planned = WorkoutSession(name: "Legs", date: Self.date("2026-12-01T08:00:00Z"))
        planned.isTemplate = true
        planned.plannedFor = Self.date("2026-12-15T23:00:00.5Z".replacingOccurrences(of: ".5", with: "")).addingTimeInterval(0.5)
        context.insert(planned)
        try context.save()
        let reading = try Self.read(context, calendar: berlin)
        let id = SyncID(planned.id)
        #expect(reading.templates[id]?.plannedFor?.description == "2026-12-16")

        var renamed = reading
        renamed.templates[id]?.name = "Legs, heavy"
        try Self.apply(renamed, from: reading, in: context, calendar: berlin)
        #expect(planned.name == "Legs, heavy")
        #expect(planned.plannedFor == Self.date("2026-12-15T23:00:00Z").addingTimeInterval(0.5))

        var moved = renamed
        moved.templates[id]?.plannedFor = SyncDay(year: 2026, month: 12, day: 18)
        try Self.apply(moved, from: renamed, in: context, calendar: berlin)
        #expect(planned.plannedFor == Self.date("2026-12-17T23:00:00Z"))
    }

    /// A clock that runs is not in a document. Writing the rest of its
    /// workout leaves it running; one that stopped goes when the document
    /// says so.
    @Test func aRunningClockIsLeftRunning() throws {
        let context = try Self.emptyStore()
        let workout = WorkoutSession(name: "Ride", date: Self.date("2026-12-14T08:00:00Z"))
        context.insert(workout)
        let entry = ExerciseEntry(name: "Exercise Bike", orderIndex: 0, definitionID: UUID(), effortScale: .off, catalogKey: "exercise-bike", session: workout)
        workout.exercises.append(entry)
        let start = Self.date("2026-12-14T08:00:00Z")
        entry.sets = [
            SetEntry(setNumber: 1, isDone: false, timing: SetTiming(startedAt: start), exercise: entry),
            SetEntry(setNumber: 2, timing: SetTiming(startedAt: start, pauses: [], seconds: 100, heartRate: 110), exercise: entry),
        ]
        try context.save()
        let reading = try Self.read(context)
        let id = SyncID(workout.id)

        var changed = reading
        changed.workouts[id]?.notes = "Easy pace."
        changed.workouts[id]?.exercises[0].sets[1].timing = nil
        try Self.apply(changed, from: reading, in: context)

        let sets = entry.sortedSets
        #expect(workout.notes == "Easy pace.")
        #expect(sets[0].timing == SetTiming(startedAt: start))
        #expect(sets[1].timing == nil)
    }

    /// A template the list does not know — two devices, one made it while
    /// the other sorted — stands behind the listed ones, never among them.
    @Test func aTemplateTheOrderDoesNotKnowStandsBehindTheOthers() throws {
        let context = try Self.emptyStore()
        let ids = (0..<3).map { _ in SyncID(UUID()) }
        var document = SyncDocument()
        document.catalog.writtenByBuild = WebExport.build
        for (index, id) in ids.enumerated() {
            document.templates[id] = SyncDocument.Template(name: "Template \(index)", notes: "", gym: nil, plannedFor: nil, deletedAt: nil, exercises: [])
        }
        document.templateOrder = [ids[2], ids[0]]

        try Self.apply(document, from: SyncDocument(), in: context)

        #expect(try Self.read(context).templateOrder == [ids[2], ids[0], ids[1]])
    }

    // MARK: Photos

    @Test func aPhotoWhoseBytesAreNotAtHandWaitsWithThePictureThatWasThere() throws {
        let context = try Self.emptyStore()
        let machine = Machine(name: "Cable Tower")
        context.insert(machine)
        machine.setPhoto(Data("the old picture".utf8), in: context)
        try context.save()
        let reading = try Self.read(context)
        let id = SyncID(machine.id)
        let new = Data("the new picture".utf8)
        let hash = DocumentReader.photo(new, framing: .centered).hash
        var changed = reading
        changed.machines[id]?.photo = SyncDocument.Photo(hash: hash, framing: SyncDocument.Framing(x: 0.2, y: 0.4, zoom: 3))

        let waiting = try Self.apply(changed, from: reading, in: context)
        #expect(waiting.awaitedPhotos == [hash])
        #expect(machine.photo?.data == Data("the old picture".utf8))
        try Self.expect(try Self.read(context), is: reading)

        // The bytes arrived: applied again, from what the store reads now.
        let done = try Self.apply(changed, from: try Self.read(context), in: context, photos: [hash: new])
        #expect(done.awaitedPhotos.isEmpty)
        #expect(machine.photo?.data == new)
        try Self.expect(try Self.read(context), is: changed)
    }

    /// Asked before applying: the photos of records that differ, without
    /// the pictures those records already have.
    @Test func thePhotosAnApplyNeedsAreKnownBeforehand() throws {
        let context = try Self.emptyStore()
        let kept = Machine(name: "Cable Tower"), replaced = Machine(name: "Leg Press"), untouched = Machine(name: "Rower")
        for machine in [kept, replaced, untouched] {
            context.insert(machine)
            machine.setPhoto(Data("the picture of \(machine.name)".utf8), in: context)
        }
        try context.save()
        let reading = try Self.read(context)
        func hash(_ text: String) -> String { DocumentReader.photo(Data(text.utf8), framing: .centered).hash }
        var changed = reading
        changed.machines[SyncID(kept.id)]?.photo?.framing = SyncDocument.Framing(x: 0.1, y: 0.9, zoom: 2)
        changed.machines[SyncID(replaced.id)]?.photo = SyncDocument.Photo(hash: hash("another picture"), framing: nil)
        changed.machines[SyncID(UUID())] = SyncDocument.Machine(name: "Sled", photo: SyncDocument.Photo(hash: hash("the sled"), framing: nil))
        changed.exercises[SyncID(UUID())] = SyncDocument.Exercise(
            name: "Sled Push", category: "Strength", muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true,
            sides: "both", offersAssistance: false, fields: [], restSeconds: nil, photo: SyncDocument.Photo(hash: hash("the push"), framing: nil)
        )

        let needed = try DocumentApplier.photosNeeded(for: changed, from: reading, in: context)

        #expect(needed == [hash("another picture"), hash("the sled"), hash("the push")])
        #expect(!context.hasChanges)
    }

    /// A wrong picture under an exercise would go on to every device.
    @Test func bytesThatAreNotThePhotoNamedAreNotTaken() throws {
        let context = try Self.emptyStore()
        let id = SyncID(UUID())
        let hash = DocumentReader.photo(Data("the picture".utf8), framing: .centered).hash
        var document = SyncDocument()
        document.catalog.writtenByBuild = WebExport.build
        document.machines[id] = SyncDocument.Machine(name: "Cable Tower", photo: SyncDocument.Photo(hash: hash, framing: nil))

        let report = try Self.apply(document, from: SyncDocument(), in: context, photos: [hash: Data("another picture".utf8)])

        #expect(report.awaitedPhotos == [hash])
        #expect(try context.fetch(FetchDescriptor<Machine>()).first?.photo == nil)
    }

    /// Kept unseen, for the day the catalog lets the exercise go again.
    @Test func thePhotoOfAnAdoptedExerciseComesWithItsSetting() throws {
        let context = try Self.emptyStore()
        let adopted = ExerciseDefinition(name: "Back Squat", orderIndex: 0, catalogKey: "back-squat")
        context.insert(adopted)
        try context.save()
        let reading = try Self.read(context)
        let picture = Data("the picture".utf8)
        let hash = DocumentReader.photo(picture, framing: .centered).hash
        var changed = reading
        changed.catalogSettings["back-squat"] = SyncDocument.CatalogSetting(restSeconds: 200, photo: SyncDocument.Photo(hash: hash, framing: nil))

        try Self.apply(changed, from: reading, in: context, photos: [hash: picture])

        #expect(adopted.restSeconds == 200 && adopted.photo?.data == picture && adopted.ownPhoto == nil)
        try Self.expect(try Self.read(context), is: changed)
    }

    // MARK: Comparing

    /// Expects a reading to be the document, and says where it is not.
    private static func expect(
        _ read: SyncDocument, is expected: SyncDocument, _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let found = try differences(read, expected)
        #expect(found.isEmpty, "\(what)\n\(found.joined(separator: "\n"))", sourceLocation: sourceLocation)
    }

    /// Where two documents differ, as paths into their files.
    static func differences(_ read: SyncDocument, _ expected: SyncDocument) throws -> [String] {
        guard read != expected else { return [] }
        let left = try JSONSerialization.jsonObject(with: read.encoded())
        let right = try JSONSerialization.jsonObject(with: expected.encoded())
        var found: [String] = []
        func walk(_ left: Any?, _ right: Any?, _ path: String) {
            guard found.count < 12 else { return }
            if let left = left as? [String: Any], let right = right as? [String: Any] {
                for key in Set(left.keys).union(right.keys).sorted() {
                    walk(left[key], right[key], path + "/" + key)
                }
            } else if let left = left as? [Any], let right = right as? [Any], left.count == right.count {
                for index in left.indices {
                    walk(left[index], right[index], path + "/\(index)")
                }
            } else if !same(left, right) {
                found.append("\(path): read \(short(left)), expected \(short(right))")
            }
        }
        func same(_ left: Any?, _ right: Any?) -> Bool {
            switch (left, right) {
            case (nil, nil): true
            case (let left as NSObject, let right as NSObject): left == right
            default: false
            }
        }
        func short(_ value: Any?) -> String {
            guard let value else { return "nothing" }
            if let list = value as? [Any] { return "\(list.count) items" }
            if value is [String: Any] { return "a record" }
            return String(String(describing: value).prefix(80))
        }
        walk(left, right, "")
        return found.isEmpty ? ["equal as files, not as values"] : found
    }

    // MARK: Making records

    private static func entry(_ exercise: ExerciseRef, name: String?, sets: [SyncDocument.LoggedSet]) -> SyncDocument.Entry {
        SyncDocument.Entry(
            id: SyncID(UUID()), exercise: exercise, name: name, notes: "", instructions: "", mode: "bilateral",
            assistance: "unassisted", effortScale: "off", superset: nil, machine: nil, startSide: nil, sets: sets
        )
    }

    private static func set(weight: Double, done: Bool = true) -> SyncDocument.LoggedSet {
        SyncDocument.LoggedSet(
            id: SyncID(UUID()), side: "both", effort: nil, supersetPosition: nil, sideOrder: nil, done: done,
            doneAt: done ? date("2026-12-14T08:10:00Z") : nil, timing: nil,
            values: [
                SyncDocument.Value(key: "weight", label: "Weight", type: "weight", text: nil, number: weight),
                SyncDocument.Value(key: "reps", label: "Reps", type: "reps", text: nil, number: 8),
            ]
        )
    }

    // MARK: Finding records

    private struct ValuePlace {
        var workout: SyncID
        var entry: Int
        var set: Int
        var value: Int
        var id: SyncID
    }

    /// The first value with a number, in the first workout that has one.
    private static func firstValue(in document: SyncDocument) throws -> ValuePlace {
        for id in document.workouts.keys.sorted() {
            guard let workout = document.workouts[id] else { continue }
            for (entryIndex, entry) in workout.exercises.enumerated() {
                for (setIndex, set) in entry.sets.enumerated() {
                    if let valueIndex = set.values.firstIndex(where: { $0.number != nil }) {
                        return ValuePlace(workout: id, entry: entryIndex, set: setIndex, value: valueIndex, id: set.id)
                    }
                }
            }
        }
        throw Missing()
    }

    private struct Missing: Error {}

    private static func first<ID>(_ ids: some Sequence<ID>, where matches: (ID) -> Bool) throws -> ID {
        for id in ids where matches(id) { return id }
        throw Missing()
    }

    private static func workout(in document: SyncDocument, where matches: (SyncDocument.Workout) -> Bool) throws -> SyncID {
        for id in document.workouts.keys.sorted() {
            if let workout = document.workouts[id], matches(workout) { return id }
        }
        throw Missing()
    }

    /// An own exercise that entries leave their name to.
    private static func usedExercise(in document: SyncDocument) throws -> SyncID {
        let entries = document.workouts.values.flatMap(\.exercises) + document.templates.values.flatMap(\.exercises)
        for id in document.exercises.keys.sorted() where entries.contains(where: { $0.exercise == .own(id) && $0.name == nil }) {
            return id
        }
        throw Missing()
    }

    private static func rewriteEntries(in document: inout SyncDocument, _ rewrite: (inout SyncDocument.Entry) -> Void) {
        for id in document.workouts.keys {
            for index in document.workouts[id]?.exercises.indices ?? 0..<0 {
                rewrite(&document.workouts[id]!.exercises[index])
            }
        }
        for id in document.templates.keys {
            for index in document.templates[id]?.exercises.indices ?? 0..<0 {
                rewrite(&document.templates[id]!.exercises[index])
            }
        }
    }
}
