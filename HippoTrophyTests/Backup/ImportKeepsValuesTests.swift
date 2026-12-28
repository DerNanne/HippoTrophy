import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// A device for the tests of an import: a store with the catalog in it, and
/// what the app does with a backup file — through its bytes, as a file goes
/// from one iPhone to the next.
@MainActor
struct ImportTestDevice {
    let context: ModelContext

    init() throws {
        context = ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        try CatalogSync.run(in: context)
    }

    func plan(_ file: BackupFile) throws -> ImportPlan {
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        return ImportPlanner.plan(
            file: try BackupCoding.readBackup(from: BackupCoding.encoder.encode(file), at: .now),
            existing: try definitions.map { ImportPlanner.Existing(id: $0.id, record: BackupExporter.record($0)) },
            knownWorkoutIDs: Set(sessions.filter { !$0.isTemplate }.map(\.id)),
            knownTemplateIDs: Set(sessions.filter(\.isTemplate).map(\.id))
        )
    }

    @discardableResult
    func bring(_ file: BackupFile, decisions: ImportDecisions = ImportDecisions(), selection: ImportSelection = ImportSelection()) throws -> ImportSummary {
        let summary = try BackupImporter(context: context).apply(try plan(file), decisions: decisions, selection: selection)
        try context.save()
        try CatalogSync.run(in: context)
        return summary
    }

    func export() throws -> BackupFile {
        try BackupExporter.everything(in: context).file
    }

    var definitions: [ExerciseDefinition] {
        get throws { try context.fetch(FetchDescriptor<ExerciseDefinition>(sortBy: [SortDescriptor(\.orderIndex)])) }
    }

    var own: [ExerciseDefinition] {
        get throws { try definitions.filter { !$0.isCatalog } }
    }

    var entries: [ExerciseEntry] {
        get throws { try context.fetch(FetchDescriptor<ExerciseEntry>()) }
    }

    /// Every value that is filled, by where it stands: what an import must
    /// not lose, move to another title or turn into another kind.
    var logged: [String] {
        get throws { Self.logged(in: try export()) }
    }

    static func logged(in file: BackupFile) -> [String] {
        let sessions = (file.workouts ?? []).map { ($0.id, $0.exercises) } + (file.templates ?? []).map { ($0.id, $0.exercises) }
        return sessions.flatMap { id, entries in
            entries.enumerated().flatMap { index, entry in
                entry.sets.enumerated().flatMap { number, set in
                    set.values.filter { $0.text != nil || $0.number != nil }.map { value in
                        "\(id) \(index).\(number) \(value.label.exerciseKey) \(value.type) \(value.text ?? value.number.map { "\($0)" } ?? "")"
                    }
                }
            }
        }
        .sorted()
    }

    /// Whether every filled value stands under a field of its exercise, of
    /// its title and kind, and no two of a set under one.
    func expectEveryValueHasItsField(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let byID = Dictionary(uniqueKeysWithValues: try definitions.map { ($0.id, $0) })
        for entry in try entries {
            let fields = try #require(byID[entry.definitionID], sourceLocation: sourceLocation).fields
            for set in entry.sets {
                #expect(Set(set.values.map(\.fieldKey)).count == set.values.count, "\(entry.name): one value a field", sourceLocation: sourceLocation)
                for value in set.values where !value.isEmpty {
                    let field = fields.first { $0.key == value.fieldKey }
                    #expect(field?.type == value.type.fieldType, "\(entry.name): \(value.label)", sourceLocation: sourceLocation)
                    if value.type != .assistance {
                        #expect(field?.label.exerciseKey == value.label.exerciseKey, "\(entry.name): \(value.label)", sourceLocation: sourceLocation)
                    }
                }
            }
        }
    }
}

/// Exercises and what was logged with them, made up for these tests.
enum ImportSamples {
    typealias Field = (key: String, label: String, type: String, value: Any?)

    static let date = ISO8601DateFormatter().date(from: "2026-12-20T08:00:00Z")!

    static func run(_ name: String = "Running", keys: [String] = ["f1", "f2", "f3", "f4"]) -> [Field] {
        [(keys[0], "Distance (km)", "number", 5.2), (keys[1], "Duration", "time", 1745.0), (keys[2], "Route", "text", "Old Mill"), (keys[3], "Avg. Pulse", "heartRate", 151.0)]
    }

    static func exercise(_ name: String, _ fields: [Field], key: String? = nil, category: String = "Cardio", tracksSets: Bool = false, sides: String = "both") -> ExerciseRecord {
        ExerciseRecord(
            name: name, category: category, muscleGroupNames: [], tracksSets: tracksSets, sides: sides,
            fields: fields.map { FieldRecord(key: $0.key, label: $0.label, type: $0.type) }, catalogKey: key
        )
    }

    static func entry(_ name: String, _ sets: [Field]..., key: String? = nil) -> EntryRecord {
        EntryRecord(exercise: name, catalogKey: key, notes: "", mode: "bilateral", effortScale: "off", sets: sets.map { fields in
            SetRecord(side: "both", values: fields.map {
                ValueRecord(key: $0.key, label: $0.label, type: $0.type, text: $0.value as? String, number: $0.value as? Double)
            })
        })
    }

    static func workout(_ entries: EntryRecord..., id: UUID = UUID()) -> WorkoutRecord {
        WorkoutRecord(id: id, name: "Outside", date: date, notes: "", exercises: entries)
    }

    static func file(_ exercises: [ExerciseRecord], _ workouts: [WorkoutRecord], templates: [TemplateRecord]? = nil) -> BackupFile {
        BackupFile(exportedAt: date, exercises: exercises, workouts: workouts, templates: templates)
    }

    static let backSquat: [Field] = [("weight", "Weight", "weight", 100.0), ("reps", "Reps", "reps", 5.0), ("f1", "Tempo", "text", "3-1-1")]
}

/// Whatever a backup logs comes out of an import as it went in, and out of
/// the next one on another iPhone. Nobody answers a question here: that is
/// what an import comes to by itself.
@MainActor
struct ImportKeepsValuesTests {
    private typealias Samples = ImportSamples

    /// Brought in, exported and brought in on a second iPhone.
    private func expectRoundTrip(_ file: BackupFile, over there: BackupFile? = nil, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let (first, second) = (try ImportTestDevice(), try ImportTestDevice())
        if let there { try first.bring(there) }
        try first.bring(file)
        let original = ImportTestDevice.logged(in: file)
        #expect(try first.logged == original, "the first iPhone", sourceLocation: sourceLocation)
        try first.expectEveryValueHasItsField(sourceLocation: sourceLocation)
        try second.bring(first.export())
        #expect(try second.logged == original, "the second iPhone", sourceLocation: sourceLocation)
        try second.expectEveryValueHasItsField(sourceLocation: sourceLocation)
    }

    private func file(_ name: String, _ fields: [Samples.Field], inTemplateToo: Bool = false) -> BackupFile {
        let entry = Samples.entry(name, fields)
        return Samples.file(
            [Samples.exercise(name, fields)], [Samples.workout(entry)],
            templates: inTemplateToo ? [TemplateRecord(id: UUID(), name: "Loop", notes: "", exercises: [entry])] : nil
        )
    }

    /// 5.2 km came out as a duration of 0:05: the catalog's Running keeps
    /// its duration under the key the file has its distance under.
    @Test(arguments: [["f1", "f2", "f3", "f4"], ["f1", "f3", "f4", "f5"], ["f_00000001", "f_00000002", "f_00000003", "f_00000004"]])
    func aRunWithARouteStaysWhatItIs(keys: [String]) throws {
        try expectRoundTrip(file("Running", Samples.run(keys: keys), inTemplateToo: true))
    }

    /// The catalog's fields in another order, under each other's keys.
    @Test func theCatalogsFieldsInAnotherOrderStayWhatTheyAre() throws {
        try expectRoundTrip(file("Running", [("f1", "Heart Rate", "heartRate", 151.0), ("f2", "Duration", "time", 1745.0), ("f3", "Distance (km)", "number", 5.2)]))
    }

    /// 500 metres up are not 500 kilometres.
    @Test func anElevationIsNoDistance() throws {
        try expectRoundTrip(file("Running", [("f1", "Duration", "time", 1745.0), ("f2", "Elevation (m)", "number", 500.0)]))
    }

    /// No catalog in it: two own exercises of one name that log different things.
    @Test func twoOwnExercisesOfOneNameKeepTheirValues() throws {
        let laps: [Samples.Field] = [("f1", "Laps", "number", 12.0), ("f2", "Duration", "time", 900.0)]
        let (first, second) = (try ImportTestDevice(), try ImportTestDevice())
        let (here, coming) = (file("Lauf", laps), file("Lauf", Samples.run()))
        try first.bring(here)
        try first.bring(coming)
        let both = (ImportTestDevice.logged(in: here) + ImportTestDevice.logged(in: coming)).sorted()
        #expect(try first.logged == both)
        try first.expectEveryValueHasItsField()
        try second.bring(first.export())
        #expect(try second.logged == both)
        try second.expectEveryValueHasItsField()
    }

    @Test func aBackSquatWithATempoKeepsIt() throws {
        try expectRoundTrip(Samples.file(
            [Samples.exercise("Back Squat", Samples.backSquat, category: "Strength", tracksSets: true)],
            [Samples.workout(Samples.entry("Back Squat", Samples.backSquat, Samples.backSquat))]
        ))
    }

    /// What build 38 wrote after an import: the catalog's exercise with the
    /// catalog's fields, and values under keys that mean something else there.
    @Test func aBackupThatHasThemMixedUpUnderTheCatalogsComesOutRight() throws {
        var file = try ImportTestDevice().export()
        file.workouts = [Samples.workout(
            Samples.entry("Running", Samples.run(), key: "running"),
            Samples.entry("Back Squat", Samples.backSquat, key: "back-squat"),
            Samples.entry("Running", [("f1", "Duration", "time", 600.0), ("f2", "Elevation (m)", "number", 500.0)], key: "running")
        )]
        try expectRoundTrip(file)
    }

    /// My Exercises switched off: what the workouts need comes along.
    @Test func theWorkoutsAloneKeepTheirValues() throws {
        let file = file("Running", Samples.run())
        let (first, second) = (try ImportTestDevice(), try ImportTestDevice())
        let alone = ImportSelection(exercises: false)
        try first.bring(file, selection: alone)
        try first.expectEveryValueHasItsField()
        try second.bring(first.export(), selection: alone)
        #expect(try second.logged == ImportTestDevice.logged(in: file))
        try second.expectEveryValueHasItsField()
    }

    /// The device's own backup over what it is of.
    @Test func replacingAllWithItsOwnBackupChangesNothing() throws {
        let device = try ImportTestDevice()
        try device.bring(file("Running", Samples.run()))
        let (backup, before) = (try device.export(), try device.logged)
        try device.bring(backup, selection: ImportSelection(replaceWorkouts: true))
        #expect(try device.logged == before)
        #expect(try device.export().exercises == backup.exercises)
        try device.expectEveryValueHasItsField()
    }

    /// Not by the app, but by hand: two fields of an exercise under one key.
    @Test func aFileWithOneKeyForTwoFieldsComesIn() throws {
        try expectRoundTrip(file("Rudern", [("f1", "Laps", "number", 12.0), ("f1", "Duration", "time", 900.0), ("f1", "Shoes", "text", "Red")]))
        try expectRoundTrip(file("Running", [("f1", "Duration", "time", 900.0), ("f1", "Elevation (m)", "number", 500.0)]))
    }

    /// The backup with everything the app knows.
    @Test func theCoverageBackupKeepsEveryValue() throws {
        try expectRoundTrip(CoverageBackup.read())
    }
}
