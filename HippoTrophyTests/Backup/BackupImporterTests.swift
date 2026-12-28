import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The importer against a real, in-memory store: what a file becomes on a
/// device, and what a second import of the same file does not become.
@MainActor
struct BackupImporterTests {
    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    private func definitions(in context: ModelContext) throws -> [ExerciseDefinition] {
        try context.fetch(FetchDescriptor<ExerciseDefinition>())
    }

    private func entries(in context: ModelContext) throws -> [ExerciseEntry] {
        try context.fetch(FetchDescriptor<ExerciseEntry>())
    }

    private let rowing = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: ["back"], tracksSets: false, sides: "both", fields: [
        FieldRecord(key: "f1", label: "Time", type: "time"), FieldRecord(key: "f2", label: "Distance", type: "number")
    ])

    private func file(exercises: [ExerciseRecord], workouts: [WorkoutRecord]) -> BackupFile {
        BackupFile(exportedAt: .now, exercises: exercises, workouts: workouts)
    }

    private func workout(id: UUID = UUID(), _ entries: [EntryRecord]) -> WorkoutRecord {
        WorkoutRecord(id: id, name: "", date: .now, notes: "", exercises: entries)
    }

    private func rowingEntry(timeKey: String = "f1", distanceKey: String = "f2") -> EntryRecord {
        EntryRecord(exercise: "Rowing", notes: "", mode: "bilateral", effortScale: "levels", sets: [
            SetRecord(side: "both", effort: 2, values: [
                ValueRecord(key: timeKey, label: "Time", type: "time", text: nil, number: 480),
                ValueRecord(key: distanceKey, label: "Distance", type: "number", text: nil, number: 2000)
            ])
        ])
    }

    private func single(_ exercise: String, values: [ValueRecord], effort: Double? = nil, mode: String = "bilateral") -> EntryRecord {
        EntryRecord(exercise: exercise, notes: "", mode: mode, effortScale: "levels", sets: [SetRecord(side: mode == "perSide" ? "left" : "both", effort: effort, values: values)])
    }

    private func run(_ file: BackupFile, in context: ModelContext, decisions: ImportDecisions = ImportDecisions(), selection: ImportSelection = ImportSelection()) throws -> ImportSummary {
        let existing = try definitions(in: context).map { ImportPlanner.Existing(id: $0.id, record: BackupExporter.record($0)) }
        let known = Set(try context.fetch(FetchDescriptor<WorkoutSession>()).map(\.id))
        let plan = ImportPlanner.plan(file: file, existing: existing, knownWorkoutIDs: known)
        let summary = try BackupImporter(context: context).apply(plan, decisions: decisions, selection: selection)
        try context.save()
        return summary
    }

    @Test func aFileFillsAnEmptyStore() throws {
        let context = try context()
        let summary = try run(file(exercises: [rowing], workouts: [workout([rowingEntry()])]), in: context)

        #expect(summary.exercisesAdded == 1)
        #expect(summary.workoutsAdded == 1)
        let definition = try #require(try definitions(in: context).first)
        #expect(definition.sortedFields.map(\.label) == ["Time", "Distance"])
        #expect(definition.muscleGroupNames == ["back"])
        let entry = try #require(try entries(in: context).first)
        #expect(entry.definitionID == definition.id)
        let set = try #require(entry.sets.first)
        #expect(set.effort == .level(.hard))
        #expect(set.sortedValues.map(\.numberValue) == [480, 2000])
    }

    @Test func theSameFileTwiceAddsNothing() throws {
        let context = try context()
        let file = file(exercises: [rowing], workouts: [workout([rowingEntry()])])
        _ = try run(file, in: context)
        let again = try run(file, in: context)

        #expect(again.exercisesAdded == 0)
        #expect(again.exercisesUnchanged == 1)
        #expect(again.workoutsAdded == 0)
        #expect(again.workoutsSkipped == 1)
        #expect(try entries(in: context).count == 1)
    }

    /// A rest is never a question: the file brings one the device lacks,
    /// and one set here stays, whatever the file says.
    @Test func aRestSetHereStaysAndAMissingOneComesFromTheFile() throws {
        let context = try context()
        var mine = rowing
        mine.name = "Mine"
        _ = try run(file(exercises: [rowing, mine], workouts: []), in: context)
        let stored = try definitions(in: context)
        try #require(stored.first { $0.name == "Mine" }).restSeconds = 60

        var theirs = rowing
        theirs.restSeconds = 150
        var theirMine = mine
        theirMine.restSeconds = 0
        let summary = try run(file(exercises: [theirs, theirMine], workouts: []), in: context)

        #expect(summary.exercisesUnchanged == 2)
        #expect(stored.first { $0.name == "Rowing" }?.restSeconds == 150)
        #expect(stored.first { $0.name == "Mine" }?.restSeconds == 60)
    }

    /// The other device keyed the same fields differently. A value still
    /// finds its field — by title — so it lands under the right key here.
    @Test func valuesFindTheirFieldByTitleNotByKey() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)

        var theirs = rowing
        theirs.fields = [FieldRecord(key: "f7", label: "Distance", type: "number"), FieldRecord(key: "f8", label: "Time", type: "time")]
        _ = try run(file(exercises: [theirs], workouts: [workout([rowingEntry(timeKey: "f8", distanceKey: "f7")])]), in: context)

        let set = try #require(try entries(in: context).first?.sets.first)
        #expect(set.sortedValues.map(\.fieldKey) == ["f1", "f2"])
        #expect(set.sortedValues.map(\.label) == ["Time", "Distance"])
    }

    /// A key is only ever compared, never read: one drawn at random
    /// (`FieldKey`) comes through an import and an export as it is, beside a
    /// numbered one from before.
    @Test func aDrawnFieldKeyComesThroughAsItIs() throws {
        let context = try context()
        var theirs = rowing
        theirs.fields = [FieldRecord(key: "f_1a2b3c4d", label: "Time", type: "time"), FieldRecord(key: "f2", label: "Distance", type: "number")]
        _ = try run(file(exercises: [theirs], workouts: [workout([rowingEntry(timeKey: "f_1a2b3c4d")])]), in: context)

        let definition = try #require(try definitions(in: context).first)
        #expect(BackupExporter.record(definition).fields.map(\.key) == ["f_1a2b3c4d", "f2"])
        let set = try #require(try entries(in: context).first?.sets.first)
        #expect(set.sortedValues.map(\.fieldKey) == ["f_1a2b3c4d", "f2"])
    }

    /// Another exercise under the name of one of mine is merged into it by
    /// itself: mine gains the field, and the value stands under it even where
    /// its key means something else here.
    @Test func anExerciseWithAnotherFieldIsMergedByItself() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)

        let other = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: [], tracksSets: false, sides: "both", fields: [
            FieldRecord(key: "f1", label: "Heart Rate", type: "number")
        ])
        let entry = single("Rowing", values: [ValueRecord(key: "f1", label: "Heart Rate", type: "number", text: nil, number: 150)])
        let summary = try run(file(exercises: [other], workouts: [workout([entry])]), in: context)

        #expect(summary.exercisesMerged == 1)
        #expect(try definitions(in: context).map { $0.sortedFields.map(\.label) } == [["Time", "Distance", "Heart Rate"]])
        let stored = try #require(try entries(in: context).first?.sets.first)
        #expect(stored.sortedValues.map(\.label) == ["Time", "Distance", "Heart Rate"])
        #expect(stored.sortedValues.map(\.numberValue) == [nil, nil, 150])
    }

    @Test func aMergedConflictCarriesFieldsAndRewritesKeys() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)

        let other = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: [], tracksSets: false, sides: "both", fields: [
            FieldRecord(key: "f1", label: "Dauer", type: "time"), FieldRecord(key: "f2", label: "Heart Rate", type: "number")
        ])
        let entry = single("Rowing", values: [
            ValueRecord(key: "f1", label: "Dauer", type: "time", text: nil, number: 600),
            ValueRecord(key: "f2", label: "Heart Rate", type: "number", text: nil, number: 150)
        ])
        var decisions = ImportDecisions()
        decisions.merges[.own("rowing")] = .merge(FieldMapping(destinations: ["f1": .field(targetKey: "f1"), "f2": .newField]))
        let summary = try run(file(exercises: [other], workouts: [workout([entry])]), in: context, decisions: decisions)

        #expect(summary.exercisesMerged == 1)
        let definition = try #require(try definitions(in: context).first)
        #expect(definition.sortedFields.map(\.label) == ["Time", "Distance", "Heart Rate"])
        let stored = try #require(try entries(in: context).first?.sets.first)
        #expect(stored.sortedValues.map(\.label) == ["Time", "Distance", "Heart Rate"])
        #expect(stored.sortedValues.map(\.numberValue) == [600, nil, 150])
    }

    @Test func aRenamedExerciseIsASecondOne() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)
        var decisions = ImportDecisions()
        decisions.merges[.own("rowing")] = .rename(" Rowing Machine")
        let entry = single("Rowing", values: [ValueRecord(key: "f1", label: "Watts", type: "number", text: nil, number: 180)])
        let summary = try run(file(exercises: [rowingInWatts], workouts: [workout([entry])]), in: context, decisions: decisions)

        #expect(try definitions(in: context).map(\.name).sorted() == ["Rowing", "Rowing Machine"])
        #expect(summary.message == "Added 1 workout.\n\n1 exercise was imported under another name.")
        let stored = try #require(try entries(in: context).first)
        #expect(stored.name == "Rowing Machine")
        #expect(stored.sets.first?.sortedValues.map(\.numberValue) == [180])
    }

    /// Sets and no sets are never one exercise: the file's is the next of
    /// that name, and the same the next time.
    @Test func anExerciseThatCannotBeMergedIsTheNextOfItsName() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)
        let entry = single("Rowing", values: [
            ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 40),
            ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 10)
        ], mode: "perSide")
        _ = try run(file(exercises: [rowingInSets], workouts: [workout([entry])]), in: context)
        _ = try run(file(exercises: [rowingInSets], workouts: [workout([entry])]), in: context)

        #expect(try definitions(in: context).map(\.name).sorted() == ["Rowing", "Rowing (2)"])
        for stored in try entries(in: context) {
            #expect(stored.name == "Rowing (2)")
            #expect(stored.unilateralMode == .perSide)
            #expect(stored.sortedSets.first?.setNumber == 1)
            #expect(stored.sortedSets.first?.weightKg == 40)
            #expect(stored.sortedSets.first?.reps == 10)
        }
    }

    @Test func anEntryWhoseExerciseIsNotInTheFileGetsADefinitionOfItsOwn() throws {
        let context = try context()
        let entry = single("Plank", values: [ValueRecord(key: "f1", label: "Hold", type: "time", text: nil, number: 60)])
        let summary = try run(file(exercises: [], workouts: [workout([entry])]), in: context)

        #expect(summary.exercisesAdded == 1)
        let definition = try #require(try definitions(in: context).first)
        #expect(definition.name == "Plank")
        #expect(definition.tracksSets == false)
        #expect(definition.sortedFields.map(\.label) == ["Hold"])
    }

    @Test func theFilesSideWinsOnlyWhereItWasChosen() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)
        var theirs = rowing
        theirs.category = "Mobility"
        theirs.muscleGroupNames = ["core"]
        var decisions = ImportDecisions()
        decisions.attributes[.own("rowing")] = [.category(local: "Cardio", file: "Mobility"): .file]
        let summary = try run(file(exercises: [theirs], workouts: []), in: context, decisions: decisions)

        #expect(summary.exercisesUpdated == 1)
        let definition = try #require(try definitions(in: context).first)
        #expect(definition.categoryName == "Mobility")
        #expect(definition.muscleGroupNames == ["back"])
    }

    @Test func replacingDeletesWhatWasThereFirst() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: [workout([rowingEntry()])]), in: context)
        var selection = ImportSelection()
        selection.replaceWorkouts = true
        _ = try run(file(exercises: [], workouts: [workout([rowingEntry()])]), in: context, selection: selection)

        #expect(try context.fetch(FetchDescriptor<WorkoutSession>()).count == 1)
    }

    /// A left/right log numbers its sets per side, the way the editor does.
    @Test func sidesAreNumberedSeparately() throws {
        let context = try context()
        let sets = ["left", "right", "left", "right", "left"].map {
            SetRecord(side: $0, values: [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 10)])
        }
        let entry = EntryRecord(exercise: "Leg Curl", notes: "", mode: "perSide", effortScale: "levels", sets: sets)
        _ = try run(file(exercises: [], workouts: [workout([entry])]), in: context)

        let stored = try #require(try entries(in: context).first)
        #expect(stored.sortedSets.filter { $0.side == .left }.map(\.setNumber) == [1, 2, 3])
        #expect(stored.sortedSets.filter { $0.side == .right }.map(\.setNumber) == [1, 2])
    }

    /// The file's group number means nothing outside its own workout — two
    /// entries sharing one get a fresh, shared id; an ungrouped one gets none.
    @Test func entriesSharingAGroupNumberComeBackPaired() throws {
        let context = try context()
        let curl = single("Curl", values: [])
        var pushdown = single("Pushdown", values: [])
        var group = curl
        group.supersetGroup = 1
        pushdown.supersetGroup = 1
        let squat = single("Squat", values: [])
        _ = try run(file(exercises: [], workouts: [workout([group, pushdown, squat])]), in: context)

        let stored = try entries(in: context)
        let byName = Dictionary(uniqueKeysWithValues: stored.map { ($0.name, $0) })
        let curlID = try #require(byName["Curl"]?.supersetID)
        #expect(byName["Pushdown"]?.supersetID == curlID)
        #expect(byName["Squat"]?.supersetID == nil)
    }

    /// Two different groups in the same workout stay two different pairs.
    @Test func twoGroupsInOneWorkoutStayApart() throws {
        let context = try context()
        var a1 = single("Curl", values: []); a1.supersetGroup = 1
        var a2 = single("Pushdown", values: []); a2.supersetGroup = 1
        var b1 = single("Squat", values: []); b1.supersetGroup = 2
        var b2 = single("Lunge", values: []); b2.supersetGroup = 2
        _ = try run(file(exercises: [], workouts: [workout([a1, a2, b1, b2])]), in: context)

        let stored = try entries(in: context)
        let byName = Dictionary(uniqueKeysWithValues: stored.map { ($0.name, $0) })
        let groupA = try #require(byName["Curl"]?.supersetID)
        let groupB = try #require(byName["Squat"]?.supersetID)
        #expect(byName["Pushdown"]?.supersetID == groupA)
        #expect(byName["Lunge"]?.supersetID == groupB)
        #expect(groupA != groupB)
    }

    /// A superset's shared order comes back as it was exported; outside a
    /// superset a stray position is not taken over.
    @Test func aSupersetsSetOrderComesBack() throws {
        let context = try context()
        let reps = [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 8)]
        func set(_ position: Int?) -> SetRecord {
            SetRecord(side: "both", supersetPosition: position, values: reps)
        }
        var curl = single("Curl", values: reps); curl.supersetGroup = 1
        curl.sets = [set(1), set(3), set(4)]
        var pushdown = single("Pushdown", values: reps); pushdown.supersetGroup = 1
        pushdown.sets = [set(2)]
        var squat = single("Squat", values: reps)
        squat.sets = [set(7)]
        _ = try run(file(exercises: [], workouts: [workout([curl, pushdown, squat])]), in: context)

        let stored = try entries(in: context)
        let byName = Dictionary(uniqueKeysWithValues: stored.map { ($0.name, $0) })
        #expect(byName["Curl"]?.sortedSets.map(\.supersetPosition) == [1, 3, 4])
        #expect(byName["Pushdown"]?.sortedSets.map(\.supersetPosition) == [2])
        #expect(byName["Squat"]?.sortedSets.map(\.supersetPosition) == [nil])
    }

    @Test func theScaleAndTheRatingsComeBack() throws {
        let context = try context()
        let reps = [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 8)]
        var bench = single("Bench", values: reps)
        bench.sets = [
            SetRecord(side: "both", effort: 0, values: reps),
            SetRecord(side: "both", values: reps),
            SetRecord(side: "both", effort: 2, values: reps),
        ]
        var plank = single("Plank", values: reps)
        plank.effortScale = "off"
        _ = try run(file(exercises: [], workouts: [workout([bench, plank])]), in: context)

        let byName = Dictionary(uniqueKeysWithValues: try entries(in: context).map { ($0.name, $0) })
        #expect(byName["Bench"]?.effortScale == .levels)
        #expect(byName["Bench"]?.sortedSets.map(\.effort) == [.level(.easy), nil, .level(.hard)])
        #expect(byName["Plank"]?.effortScale == .off)
    }

    /// Only a hand-edited file holds a rating its scale cannot read; it is
    /// dropped, and the import summary does not mention it.
    @Test func dropsARatingTheScaleCannotHoldWithoutSayingSo() throws {
        let context = try context()
        let reps = [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 8)]
        var bench = single("Bench", values: reps, effort: 7)
        var plank = single("Plank", values: reps, effort: 1)
        plank.effortScale = "off"
        bench.notes = "rated 7 on a three-step scale"
        _ = try run(file(exercises: [], workouts: [workout([bench, plank])]), in: context)

        let byName = Dictionary(uniqueKeysWithValues: try entries(in: context).map { ($0.name, $0) })
        #expect(byName["Bench"]?.sets.first?.effortValue == nil)
        #expect(byName["Plank"]?.sets.first?.effortValue == nil)
    }

    /// The same for a scale this version does not know: the entry rates
    /// nothing, and its ratings go with it.
    @Test func readsAnUnknownScaleAsOffWithoutSayingSo() throws {
        let context = try context()
        let reps = [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 8)]
        var bench = single("Bench", values: reps, effort: 2)
        bench.effortScale = "stars"
        _ = try run(file(exercises: [], workouts: [workout([bench])]), in: context)

        let entry = try #require(try entries(in: context).first)
        #expect(entry.effortScale == .off)
        #expect(entry.sets.first?.effortValue == nil)
    }

    // MARK: - Summary

    @Test func theSummaryCountsOneInTheSingular() {
        let summary = ImportSummary(exercisesAdded: 1, exercisesMerged: 1, workoutsAdded: 1, workoutsSkipped: 1)
        #expect(summary.message == "Added 1 exercise and 1 workout.\n\n1 exercise was merged into yours.\n\nSkipped 1 workout already here.")
    }

    @Test func theSummaryCountsSeveralInThePlural() {
        let summary = ImportSummary(exercisesAdded: 2, exercisesMerged: 3, workoutsAdded: 4, workoutsSkipped: 5)
        #expect(summary.message == "Added 2 exercises and 4 workouts.\n\n3 exercises were merged into yours.\n\nSkipped 5 workouts already here.")
    }

    @Test func repsInReserveComeBackToTheHalf() throws {
        let context = try context()
        let reps = [ValueRecord(key: "reps", label: "Reps", type: "reps", text: nil, number: 8)]
        var squat = single("Squat", values: reps)
        squat.effortScale = "rir"
        squat.sets = [0, 2.5, nil, 10].map { SetRecord(side: "both", effort: $0, values: reps) }
        _ = try run(file(exercises: [], workouts: [workout([squat])]), in: context)

        let entry = try #require(try entries(in: context).first)
        #expect(entry.effortScale == .rir)
        #expect(entry.sortedSets.map(\.effort) == [.rir(0), .rir(2.5), nil, .rir(10)])
    }

    /// A catalog exercise is found by its key: a file from a device where the
    /// catalog calls it something else lands on the same exercise, under the
    /// name this device knows, and its entries carry the key.
    @Test func aCatalogExerciseIsFoundByKeyUnderAnotherName() throws {
        let context = try context()
        let bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, muscleGroupNames: ["chest", "triceps"], in: context)
        bench.catalogKey = "barbell-bench-press"
        try context.save()

        var german = BackupExporter.record(bench)
        german.name = "Bankdrücken (Langhantel)"
        var entry = single("Bankdrücken (Langhantel)", values: [ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 80)])
        entry.catalogKey = "barbell-bench-press"
        let summary = try run(file(exercises: [german], workouts: [workout([entry])]), in: context)

        #expect(summary.exercisesAdded == 0)
        #expect(try definitions(in: context).count == 1)
        let logged = try #require(try entries(in: context).first)
        #expect(logged.definitionID == bench.id)
        #expect(logged.name == "Barbell Bench Press")
        #expect(logged.catalogKey == "barbell-bench-press")
    }

    /// The catalog is on every device: finding it unchanged is not worth a
    /// line in the summary, which would otherwise read "Skipped 100
    /// exercises" for a backup with three of the user's own.
    @Test func anUnchangedCatalogExerciseIsNotCountedAsSkipped() throws {
        let context = try context()
        let bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, in: context)
        bench.catalogKey = "barbell-bench-press"
        try context.save()

        let summary = try run(file(exercises: [BackupExporter.record(bench), rowing], workouts: []), in: context)

        #expect(summary.exercisesAdded == 1)
        #expect(summary.exercisesUnchanged == 0)
        #expect(summary.message == "Added 1 exercise.")
    }

    /// An entry of the user's own exercise carries no key, even when the
    /// exercise it lands on by name is a catalog one — it then is that one.
    @Test func anOwnEntryLandingOnACatalogExerciseTakesItsKey() throws {
        let context = try context()
        let bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, in: context)
        bench.catalogKey = "barbell-bench-press"
        try context.save()

        let entry = single("barbell bench press", values: [ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 80)])
        _ = try run(file(exercises: [], workouts: [workout([entry])]), in: context)

        let logged = try #require(try entries(in: context).first)
        #expect(logged.definitionID == bench.id)
        #expect(logged.catalogKey == "barbell-bench-press")
    }

    /// Taking the file's version of a catalog exercise makes it the user's
    /// own, under its own name; the catalog exercise is not touched.
    @Test func theFilesVersionOfACatalogExerciseBecomesOwn() throws {
        let context = try context()
        let bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, muscleGroupNames: ["chest", "triceps"], in: context)
        bench.catalogKey = "barbell-bench-press"
        try context.save()

        var theirs = BackupExporter.record(bench)
        theirs.catalogKey = nil
        theirs.muscleGroupNames = ["chest", "shoulders"]
        let entry = single("Barbell Bench Press", values: [ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 80)])
        var decisions = ImportDecisions()
        decisions.keepsOwn = [.own("barbell bench press")]
        let summary = try run(file(exercises: [theirs], workouts: [workout([entry])]), in: context, decisions: decisions)

        #expect(bench.muscleGroupNames == ["chest", "triceps"])
        let mine = try #require(try definitions(in: context).first { $0.catalogKey == nil })
        #expect(mine.name == "Barbell Bench Press")
        // Said here, it is not asked again in the review of My Exercises.
        #expect(summary.keptAsOwn == [mine.id])
        #expect(mine.muscleGroupNames == ["chest", "shoulders"])
        let logged = try #require(try entries(in: context).first)
        #expect(logged.definitionID == mine.id)
        #expect(logged.catalogKey == nil)
    }

    /// Leaving the file's version to the catalog exercise leaves nothing out:
    /// its workouts land on the catalog's, and the summary says so instead of
    /// "Skipped 1 exercise left out".
    @Test func aConflictLeftToTheCatalogIsAMatchNotASkip() throws {
        let context = try context()
        let bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, muscleGroupNames: ["chest", "triceps"], in: context)
        bench.catalogKey = "barbell-bench-press"
        try context.save()

        var theirs = BackupExporter.record(bench)
        theirs.catalogKey = nil
        theirs.muscleGroupNames = ["chest"]
        let entry = single("Barbell Bench Press", values: [ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 80)])
        let summary = try run(file(exercises: [theirs], workouts: [workout([entry])]), in: context)

        #expect(summary.exercisesMatchedToCatalog == 1)
        #expect(summary.message == "Added 1 workout.\n\n1 exercise is the catalog's here; the workouts use those.")
        #expect(try entries(in: context).first?.definitionID == bench.id)
    }

    /// The user's own version of a catalog exercise lives beside it: an entry
    /// with no key goes to the own one, an entry with the key to the catalog's.
    @Test func entriesFindTheirKindWhenAnOwnVersionSitsBesideTheCatalogExercise() throws {
        let context = try context()
        let catalog = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 0, in: context)
        catalog.catalogKey = "barbell-bench-press"
        let mine = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 1, muscleGroupNames: ["chest"], in: context)
        try context.save()

        let values = [ValueRecord(key: "weight", label: "Weight", type: "weight", text: nil, number: 80)]
        let own = single("Barbell Bench Press", values: values)
        var keyed = single("Barbell Bench Press", values: values)
        keyed.catalogKey = "barbell-bench-press"
        _ = try run(file(exercises: [], workouts: [workout([own]), workout([keyed])]), in: context)

        let logged = try entries(in: context)
        #expect(logged.count == 2)
        #expect(Set(logged.map(\.definitionID)) == [catalog.id, mine.id])
        for entry in logged {
            #expect(entry.catalogKey == (entry.definitionID == catalog.id ? "barbell-bench-press" : nil))
        }
    }

    /// Barbell Bench Press as the catalog has it and the user's own version
    /// of it, with a field more and a workout logged with it: the backup of
    /// the iPhone that has both.
    private func backupWithAnOwnVersionOfACatalogExercise() throws -> BackupFile {
        let context = try context()
        try CatalogSync.run(in: context)
        let own = ExerciseDefinition.insertPlainSetsAndReps(name: "Barbell Bench Press", orderIndex: 1000, muscleGroupNames: ["chest"], in: context)
        let tempo = FieldDefinition(key: "f1", label: "Tempo", typeRawValue: "text", orderIndex: 2, definition: own)
        own.fields.append(tempo)
        context.insert(tempo)
        let session = WorkoutSession(name: "Push", date: .now)
        context.insert(session)
        let entry = ExerciseEntry(name: own.name, orderIndex: 0, definitionID: own.id, effortScale: .levels, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        let set = entry.addSet(on: .both, definition: own, in: context)
        set.values.first { $0.fieldKey == "weight" }?.numberValue = 80
        set.isDone = true
        try context.save()
        // A launch in between, as in the app: it stays the user's own.
        try CatalogSync.run(in: context)
        return try BackupExporter.everything(in: context).file
    }

    /// On a new iPhone, which has the catalog alone, both are there after the
    /// import, and what was logged with the own one is still logged with it.
    @Test func anOwnVersionOfACatalogExerciseArrivesWithItsWorkout() throws {
        let context = try context()
        try CatalogSync.run(in: context)
        let summary = try run(backupWithAnOwnVersionOfACatalogExercise(), in: context)
        try CatalogSync.run(in: context)

        let named = try definitions(in: context).filter { $0.name == "Barbell Bench Press" }
        #expect(named.count == 2)
        let own = try #require(named.first { !$0.isCatalog })
        #expect(own.sortedFields.map(\.label) == ["Weight", "Reps", "Tempo"])
        let logged = try #require(try entries(in: context).first)
        #expect(logged.definitionID == own.id)
        #expect(logged.catalogKey == nil)
        #expect(logged.sets.first?.weightKg == 80)
        #expect(summary.message == "Added 1 exercise and 1 workout.")
    }

    /// Without the exercises, the workout still is not the catalog
    /// exercise's: it gets one of its own, as any other the device lacks.
    @Test func withoutTheExercisesAnOwnVersionsWorkoutIsNotTheCatalogs() throws {
        let context = try context()
        try CatalogSync.run(in: context)
        _ = try run(backupWithAnOwnVersionOfACatalogExercise(), in: context, selection: ImportSelection(exercises: false))

        let logged = try #require(try entries(in: context).first)
        #expect(logged.catalogKey == nil)
        #expect(try definitions(in: context).first { $0.id == logged.definitionID }?.isCatalog == false)
    }

    /// An exercise the catalog here does not have, beside the user's own of
    /// its name: the own one comes in, and what was logged with either is
    /// logged with it.
    @Test func entriesOfAnExerciseTheCatalogLacksGoToTheOwnOneOfItsName() throws {
        let context = try context()
        var gone = rowing
        gone.name = "Future Lift"
        gone.catalogKey = "future-lift"
        var own = gone
        own.catalogKey = nil
        own.fields = [FieldRecord(key: "f1", label: "Time", type: "time"), FieldRecord(key: "f2", label: "Laps", type: "number")]
        let time = [ValueRecord(key: "f1", label: "Time", type: "time", text: nil, number: 60)]
        var ofTheCatalog = single("Future Lift", values: time)
        ofTheCatalog.catalogKey = "future-lift"
        _ = try run(file(exercises: [gone, own], workouts: [workout([ofTheCatalog, single("Future Lift", values: time)])]), in: context)

        #expect(try definitions(in: context).map { $0.sortedFields.map(\.label) } == [["Time", "Laps"]])
        let definition = try #require(try definitions(in: context).first)
        #expect(!definition.isCatalog)
        #expect(try entries(in: context).map(\.definitionID) == [definition.id, definition.id])
        #expect(try entries(in: context).allSatisfy { $0.catalogKey == nil })
    }

    // MARK: - Two fields of one title

    /// An own exercise with two fields called Load, which the editor allows,
    /// and Reps, in the order of `keys`.
    private func dropRow(_ keys: [String]) -> ExerciseRecord {
        ExerciseRecord(name: "Drop Row", category: "Strength", muscleGroupNames: ["back"], tracksSets: true, sides: "both", fields: keys.map { key in
            key == "reps" ? FieldRecord(key: key, label: "Reps", type: "reps") : FieldRecord(key: key, label: "Load", type: "number")
        })
    }

    private func dropRowEntry(_ values: [String: Double]) -> EntryRecord {
        single("Drop Row", values: values.sorted { $0.key < $1.key }.map { key, number in
            ValueRecord(key: key, label: key == "reps" ? "Reps" : "Load", type: key == "reps" ? "reps" : "number", text: nil, number: number)
        })
    }

    private func logged(in context: ModelContext) throws -> [String: Double?] {
        let values = try #require(try entries(in: context).first?.sets.first).values
        #expect(Set(values.map(\.fieldKey)).count == values.count, "one value a field")
        return Dictionary(values.map { ($0.fieldKey, $0.numberValue) }, uniquingKeysWith: { first, _ in first })
    }

    /// The device's own backup, brought back in: each value under its field.
    @Test func twoFieldsOfOneTitleKeepTheirValuesApart() throws {
        let context = try context()
        _ = try run(file(exercises: [dropRow(["f1", "f2", "reps"])], workouts: []), in: context)
        _ = try run(file(exercises: [dropRow(["f1", "f2", "reps"])], workouts: [workout([dropRowEntry(["f1": 10, "f2": 20, "reps": 8])])]), in: context)

        #expect(try logged(in: context) == ["f1": 10, "f2": 20, "reps": 8])
    }

    /// Another device keyed them differently: the first Load there is the
    /// first one here.
    @Test func twoFieldsOfOneTitleUnderOtherKeysArePairedInTheirOrder() throws {
        let context = try context()
        _ = try run(file(exercises: [dropRow(["f1", "f2", "reps"])], workouts: []), in: context)
        _ = try run(file(exercises: [dropRow(["f7", "f8", "reps"])], workouts: [workout([dropRowEntry(["f7": 10, "f8": 20, "reps": 8])])]), in: context)

        #expect(try logged(in: context) == ["f1": 10, "f2": 20, "reps": 8])
    }

    /// The file's order of fields, taken over in the review.
    @Test func theFilesOrderIsTakenOverWithTwoFieldsOfOneTitle() throws {
        let context = try context()
        _ = try run(file(exercises: [dropRow(["f1", "f2", "reps"])], workouts: []), in: context)
        var decisions = ImportDecisions()
        decisions.attributes[.own("drop row")] = [.fieldOrder(local: ["Load", "Load", "Reps"], file: ["Reps", "Load", "Load"]): .file]
        let summary = try run(
            file(exercises: [dropRow(["reps", "f1", "f2"])], workouts: [workout([dropRowEntry(["f1": 10, "f2": 20, "reps": 8])])]),
            in: context, decisions: decisions
        )

        #expect(summary.exercisesUpdated == 1)
        #expect(try definitions(in: context).first?.sortedFields.map(\.key) == ["reps", "f1", "f2"])
        #expect(try logged(in: context) == ["f1": 10, "f2": 20, "reps": 8])
    }

    // MARK: - Another name

    private let rowingInWatts = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: [], tracksSets: false, sides: "both", fields: [
        FieldRecord(key: "f1", label: "Watts", type: "number")
    ])
    private let rowingInSets = ExerciseRecord(name: "Rowing", category: "Strength", muscleGroupNames: [], tracksSets: true, sides: "either", fields: [
        FieldRecord(key: "weight", label: "Weight", type: "weight"), FieldRecord(key: "reps", label: "Reps", type: "reps")
    ])

    /// One name is one own exercise: another name that is taken, in whatever
    /// case, makes no second one of it. It is merged, as without an answer.
    @Test func aRenameToATakenNameMakesNoSecondExerciseOfIt() throws {
        let context = try context()
        var other = rowing
        other.name = "Rowing (2)"
        _ = try run(file(exercises: [rowing, other], workouts: []), in: context)
        var decisions = ImportDecisions()
        decisions.merges[.own("rowing")] = .rename("rowing (2) ")
        let summary = try run(file(exercises: [rowingInWatts], workouts: []), in: context, decisions: decisions)

        #expect(try definitions(in: context).map(\.name).sorted() == ["Rowing", "Rowing (2)"])
        #expect(summary.exercisesRenamed == 0)
        #expect(summary.exercisesMerged == 1)
    }

    /// Nor one that an exercise of the same file comes with.
    @Test func aRenameToANameTheFileBringsMakesNoSecondExerciseOfIt() throws {
        let context = try context()
        _ = try run(file(exercises: [rowing], workouts: []), in: context)
        var coming = rowing
        coming.name = "Rowing (2)"
        var decisions = ImportDecisions()
        decisions.merges[.own("rowing")] = .rename("Rowing (2)")
        _ = try run(file(exercises: [rowingInWatts, coming], workouts: []), in: context, decisions: decisions)

        #expect(try definitions(in: context).map(\.name).sorted() == ["Rowing", "Rowing (2)"])
    }

    /// An assisted entry whose exercise the file does not bring makes one
    /// with a weight field — the help stood in for it — that offers help.
    @Test func anAssistedEntryWithoutItsExerciseMakesOneThatCanBeAssisted() throws {
        let context = try context()
        var entry = single("Pull-Up", values: [
            ValueRecord(key: "weight", label: "Assist", type: "assistance", number: 25),
            ValueRecord(key: "reps", label: "Reps", type: "reps", number: 8)
        ])
        entry.assistance = Assistance.machine.rawValue

        _ = try run(file(exercises: [], workouts: [workout([entry])]), in: context)

        let definition = try #require(try definitions(in: context).first)
        #expect(definition.offersAssistance)
        #expect(definition.sortedFields.map(\.type) == [.weight, .reps])
        let logged = try #require(try entries(in: context).first)
        #expect(logged.assistance == .machine)
        #expect(logged.sets.first?.assistanceKg == 25)
        #expect(logged.sets.first?.values.first { $0.fieldKey == "weight" }?.label == "Assist")
    }

    @Test func importedTemplatesStandFirstInTheFilesOrder() throws {
        let context = try context()
        for (order, name) in ["Push A", "Pull A"].enumerated() {
            let template = WorkoutSession(name: name)
            template.isTemplate = true
            template.templateOrder = order
            context.insert(template)
        }
        let file = BackupFile(exportedAt: .now, templates: [
            TemplateRecord(id: UUID(), name: "Push B", notes: "", plannedFor: .now, exercises: []),
            TemplateRecord(id: UUID(), name: "Pull B", notes: "", exercises: [])
        ])
        _ = try run(file, in: context)

        let shelf = TemplateShelf(try context.fetch(FetchDescriptor<WorkoutSession>()))
        #expect(shelf.templates.map(\.name) == ["Push B", "Pull B", "Push A", "Pull A"])
        #expect(shelf.templates.map(\.templateOrder) == [0, 1, 2, 3])
    }
}
