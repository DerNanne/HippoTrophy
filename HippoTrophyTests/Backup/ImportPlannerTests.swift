import Foundation
import Testing
@testable import HippoTrophy

/// The planner decides what an import does without touching a store. These
/// pin the rule it rests on: two exercises are the same when their name, kind
/// and fields are — nothing else counts, and nothing else is silently changed.
struct ImportPlannerTests {
    private func exercise(
        _ name: String,
        category: String = "Strength",
        muscles: [String] = [],
        tracksSets: Bool = true,
        fields: [(String, String)] = []
    ) -> ExerciseRecord {
        ExerciseRecord(
            name: name, category: category, muscleGroupNames: muscles, tracksSets: tracksSets,
            sides: tracksSets ? "either" : "both",
            fields: fields.enumerated().map { FieldRecord(key: "f\($0.offset + 1)", label: $0.element.0, type: $0.element.1) }
        )
    }

    private func existing(_ record: ExerciseRecord) -> ImportPlanner.Existing {
        ImportPlanner.Existing(id: UUID(), record: record)
    }

    private func plan(file: [ExerciseRecord], existing: [ExerciseRecord], workouts: [WorkoutRecord] = [], known: Set<UUID> = []) -> ImportPlan {
        ImportPlanner.plan(
            file: BackupFile(exportedAt: .now, exercises: file, workouts: workouts),
            existing: existing.map(self.existing),
            knownWorkoutIDs: known
        )
    }

    /// Every app brings the catalog, so the import sheet counts only the
    /// user's own exercises, each name once, as the planner reads them.
    @Test func theFileCountsOnlyOwnExercises() {
        var bench = exercise("Barbell Bench Press")
        bench.catalogKey = "barbell-bench-press"
        let file = BackupFile(exportedAt: .now, exercises: [bench, exercise("Rowing"), exercise(" rowing "), exercise("Sled Push")])
        #expect(file.ownExerciseCount == 2)
        #expect(!file.bringsNothing)
    }

    /// A file of catalog exercises and nothing else has nothing to bring.
    @Test func catalogExercisesAloneBringNothing() {
        var bench = exercise("Barbell Bench Press")
        bench.catalogKey = "barbell-bench-press"
        #expect(BackupFile(exportedAt: .now, exercises: [bench]).bringsNothing)
        #expect(!BackupFile(exportedAt: .now, exercises: [bench], workouts: [WorkoutRecord(id: UUID(), name: "", date: .now, notes: "", exercises: [])]).bringsNothing)
    }

    /// The review shows what sets a catalog conflict apart when the fields
    /// are the same, so the planner's reasons are readable from outside.
    @Test func theDifferencesBehindACatalogConflictCanBeRead() {
        var catalog = exercise("Barbell Bench Press", muscles: ["chest", "triceps"], fields: [("Weight", "weight"), ("Reps", "reps")])
        catalog.catalogKey = "barbell-bench-press"
        let theirs = exercise("Barbell Bench Press", muscles: ["chest"], fields: [("Weight", "weight"), ("Reps", "reps")])
        #expect(ImportPlanner.differences(between: catalog, and: theirs) == [
            .muscles(local: catalog.muscleFiling, file: theirs.muscleFiling)
        ])
    }

    @Test func anUnknownNameIsAdded() {
        let plan = plan(file: [exercise("Squat")], existing: [])
        guard case .add = plan.exercises.first?.outcome else { Issue.record("expected add"); return }
        #expect(!plan.needsReview())
    }

    /// Case and surrounding whitespace are not a different exercise.
    @Test func theSameExerciseIsRecognisedRegardlessOfCase() {
        let plan = plan(file: [exercise(" bench PRESS ")], existing: [exercise("Bench Press")])
        guard case .same = plan.exercises.first?.outcome else { Issue.record("expected same"); return }
    }

    /// Two devices that made the same exercise made it with their own keys and
    /// in their own order. Neither is a difference in what the exercise is.
    @Test func fieldOrderAndKeysDoNotMakeADifferentExercise() {
        let mine = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: [], tracksSets: false, sides: "both", fields: [
            FieldRecord(key: "f1", label: "Time", type: "time"), FieldRecord(key: "f2", label: "Distance", type: "number")
        ])
        let theirs = ExerciseRecord(name: "Rowing", category: "Cardio", muscleGroupNames: [], tracksSets: false, sides: "both", fields: [
            FieldRecord(key: "f9", label: "distance", type: "number"), FieldRecord(key: "f3", label: "Time", type: "time")
        ])
        let plan = plan(file: [theirs], existing: [mine])
        guard case .review(_, let differences) = plan.exercises.first?.outcome else { Issue.record("expected review"); return }
        #expect(differences == [.fieldOrder(local: ["Time", "Distance"], file: ["distance", "Time"])])
    }

    @Test func categoryAndMusclesAreQuestionsNotIdentity() {
        let plan = plan(
            file: [exercise("Deadlift", category: "Mobility", muscles: ["back", "glutes"])],
            existing: [exercise("Deadlift", category: "Strength", muscles: ["back"])]
        )
        guard case .review(_, let differences) = plan.exercises.first?.outcome else { Issue.record("expected review"); return }
        #expect(differences.count == 2)
        #expect(plan.needsReview())
    }

    /// Another field under the name of one of mine: mine gains it, unless the
    /// user wants two.
    @Test func anotherFieldUnderTheSameNameIsMerged() {
        let plan = plan(
            file: [exercise("Rowing", tracksSets: false, fields: [("Time", "time"), ("Heart Rate", "number")])],
            existing: [exercise("Rowing", tracksSets: false, fields: [("Time", "time")])]
        )
        guard case .merge = plan.exercises.first?.outcome else { Issue.record("expected merge"); return }
        #expect(plan.needsReview())
        #expect(plan.questions().isEmpty)
    }

    /// Another kind, or more fields than an exercise can hold, is another
    /// exercise wearing the same name. Nothing to ask, but the reason.
    @Test func whatCannotBeMergedIsAnotherExercise() {
        func misfit(_ file: ExerciseRecord, _ mine: ExerciseRecord) -> Misfit? {
            let plan = plan(file: [file], existing: [mine])
            #expect(plan.needsReview() && plan.questions().isEmpty)
            #expect(plan.nextName(for: plan.exercises[0]) == "\(mine.name) (2)")
            guard case .another(_, let misfit) = plan.exercises.first?.outcome else { return nil }
            return misfit
        }
        #expect(misfit(exercise("Plank", tracksSets: false, fields: [("Time", "time")]), exercise("Plank", fields: [("Time", "time")])) == .sets)
        var (left, both) = (exercise("Plank", fields: [("Time", "time")]), exercise("Plank", fields: [("Time", "time")]))
        (left.sides, both.sides) = ("one", "both")
        #expect(misfit(left, both) == .sides)
        let four = ["A", "B", "C", "D"].map { ($0, "number") }, others = ["D", "E", "F", "G"].map { ($0, "number") }
        #expect(misfit(exercise("Plank", fields: four), exercise("Plank", fields: others)) == .tooManyFields(7))
    }

    /// A file that names one exercise twice means one exercise.
    @Test func aDuplicateInTheFileIsPlannedOnce() {
        let plan = plan(file: [exercise("Squat"), exercise("squat")], existing: [])
        #expect(plan.exercises.count == 1)
    }

    /// The catalog's exercise and one of the user's own under its name are
    /// two in the file, and stay two: the own one is new here, whichever of
    /// them comes first, and there is nothing to ask.
    @Test(arguments: [false, true])
    func anOwnExerciseBesideTheCatalogsOfItsNameInTheFileIsNew(ownFirst: Bool) {
        var catalog = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps")])
        catalog.catalogKey = "barbell-bench-press"
        let own = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps"), ("Tempo", "text")])
        let plan = plan(file: ownFirst ? [own, catalog] : [catalog, own], existing: [catalog])

        #expect(plan.exercises.count == 2)
        #expect(!plan.needsReview())
        for item in plan.exercises {
            if item.record.catalogKey == nil {
                guard case .add = item.outcome else { Issue.record("expected add"); continue }
            } else {
                guard case .same = item.outcome else { Issue.record("expected same"); continue }
            }
        }
    }

    /// Which exercise of the catalog the file has, its key says: also where
    /// the catalog calls it something else.
    @Test func anOwnExerciseIsNotTheCatalogsTheFileHasUnderAnotherName() {
        var here = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps")])
        here.catalogKey = "barbell-bench-press"
        var there = here
        there.name = "Bankdrücken (Langhantel)"
        let own = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps")])
        let plan = plan(file: [there, own], existing: [here])

        #expect(plan.exercises.map(\.id) == [.catalog("barbell-bench-press"), .own("barbell bench press")])
        #expect(plan.exercises.map(\.outcome.isNew) == [false, true])
    }

    /// An exercise the catalog here does not have becomes the user's own, and
    /// one name is one own exercise: beside the file's own one it does not
    /// come in, nor is it held against the one here.
    @Test(arguments: [false, true])
    func anExerciseTheCatalogLacksGivesWayToTheOwnOneOfItsName(isHere: Bool) {
        var gone = exercise("Future Lift", muscles: ["core"], fields: [("Weight", "weight"), ("Reps", "reps")])
        gone.catalogKey = "future-lift"
        let own = exercise("Future Lift", muscles: ["back"], fields: [("Weight", "weight"), ("Reps", "reps")])
        for file in [[gone, own], [own, gone]] {
            let plan = plan(file: file, existing: isHere ? [own] : [])
            #expect(plan.exercises.map(\.id) == [.own("future lift")])
            #expect(plan.exercises.map(\.outcome.isNew) == [!isHere])
            #expect(!plan.needsReview())
        }
    }

    /// Two fields of one title are two fields: with one more of them, it logs
    /// something else.
    @Test func aSecondFieldOfTheSameTitleMakesADifferentExercise() {
        let plan = plan(
            file: [exercise("Drop Row", fields: [("Load", "number"), ("Load", "number"), ("Reps", "reps")])],
            existing: [exercise("Drop Row", fields: [("Load", "number"), ("Reps", "reps")])]
        )
        guard case .merge = plan.exercises.first?.outcome else { Issue.record("expected merge"); return }
    }

    @Test func aKnownWorkoutIsSkippedAndAnUnknownOneAdded() {
        let known = UUID()
        let workouts = [
            WorkoutRecord(id: known, name: "", date: .now, notes: "", exercises: []),
            WorkoutRecord(id: UUID(), name: "", date: .now, notes: "", exercises: [])
        ]
        let plan = plan(file: [], existing: [], workouts: workouts, known: [known])
        #expect(plan.workouts.map(\.isKnown) == [true, false])
    }

    /// Whether an exercise offers the one-sided modes is an attribute two
    /// devices can disagree on, not a different exercise.
    @Test func sidesAreAQuestionNotIdentity() {
        var theirs = exercise("Plank", tracksSets: true, fields: [("Hold", "time")])
        theirs.sides = "both"
        let mine = exercise("Plank", tracksSets: true, fields: [("Hold", "time")])
        let plan = plan(file: [theirs], existing: [mine])

        guard case .review(_, let differences) = plan.exercises.first?.outcome else { Issue.record("expected review"); return }
        #expect(differences == [.sides(local: .either, file: .both)])
    }

    /// How a catalog exercise is trained is the catalog's: a file that says
    /// otherwise — one from before format 11 cannot know — asks nothing.
    @Test func aCatalogExercisesSidesAreNotAQuestion() {
        var theirs = exercise("Leg Press", tracksSets: true, fields: [("Weight", "weight"), ("Reps", "reps")])
        theirs.catalogKey = "leg-press"
        theirs.sides = "either"
        var mine = theirs
        mine.sides = "both"
        let plan = plan(file: [theirs], existing: [mine])
        guard case .same = plan.exercises.first?.outcome else { Issue.record("expected same"); return }
    }

    /// The catalog's exercise and the user's own of its name can both raise a
    /// question; an answer is to one of them.
    @Test func twoOfOneNameAreAnsweredApart() {
        var catalog = exercise("Barbell Bench Press", muscles: ["chest", "triceps"], fields: [("Weight", "weight"), ("Reps", "reps")])
        catalog.catalogKey = "barbell-bench-press"
        var older = catalog
        older.muscleGroupNames = ["chest"]
        let own = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps"), ("Tempo", "text")])
        let theirs = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps"), ("Pause", "time")])
        let plan = plan(file: [older, theirs], existing: [catalog, own])

        #expect(plan.openItems().map(\.id) == [.catalog("barbell-bench-press"), .own("barbell bench press")])
        guard case .catalog = plan.openItems()[0].outcome, case .merge = plan.openItems()[1].outcome else {
            Issue.record("expected the catalog's and a merge"); return
        }
    }

    // MARK: - Another name

    /// Rowing here logs a time, the file's logs nothing. Rowing (2) is here
    /// too, and Sled Push comes with the file.
    private func planWithATakenName() -> ImportPlan {
        var bench = exercise("Barbell Bench Press")
        bench.catalogKey = "barbell-bench-press"
        return plan(
            file: [exercise("Rowing"), exercise("Sled Push")],
            existing: [exercise("Rowing", fields: [("Time", "time")]), exercise("Rowing (2)"), bench]
        )
    }

    /// One name is one own exercise: those here count, and those that come in
    /// with this one. The catalog's name an own exercise may have.
    @Test(arguments: [
        ("Rowing Machine", true), ("Barbell Bench Press", true),
        ("Rowing", false), ("rowing (2) ", false), ("sled push", false), (" ", false), ("", false),
    ])
    func anotherNameHasToBeFree(name: String, isFree: Bool) throws {
        let plan = planWithATakenName()
        let rowing = try #require(plan.openItems().first)
        #expect((plan.refusal(of: name, for: rowing, given: ImportDecisions()) == nil) == isFree)
    }

    @Test func twoExercisesCannotHaveTheSameNewName() throws {
        let timed = [("Time", "time")]
        let plan = plan(
            file: [exercise("Rowing"), exercise("Sled Push")],
            existing: [exercise("Rowing", fields: timed), exercise("Sled Push", fields: timed)]
        )
        let (rowing, sled) = (try #require(plan.openItems().first), try #require(plan.openItems().last))
        var decisions = ImportDecisions()
        decisions.merges[rowing.id] = .rename("In Sets")
        #expect(plan.refusal(of: "In Sets", for: rowing, given: decisions) == nil)
        #expect(plan.refusal(of: "in sets", for: sled, given: decisions) != nil)
    }

    @Test func theNameSuggestedIsFree() throws {
        let plan = planWithATakenName()
        let rowing = try #require(plan.openItems().first)
        #expect(plan.suggestedName(for: rowing, given: ImportDecisions()) == "Rowing (3)")
    }

    @Test func decisionsDefaultToMine() {
        let decisions = ImportDecisions()
        #expect(decisions.side(for: .own("deadlift"), .category(local: "a", file: "b")) == .mine)
    }

    /// The testers' case: a format-8 file names an exercise the device now
    /// has as a catalog exercise. Own on one side, catalog on the other, but
    /// the same sets and fields — the same exercise, nothing to ask.
    @Test func anOwnExerciseInTheFileIsTheCatalogExerciseOfItsName() {
        var catalog = exercise("Back Squat", muscles: ["quads", "glutes"], fields: [("Weight", "weight"), ("Reps", "reps")])
        catalog.catalogKey = "back-squat"
        let plan = plan(file: [exercise("back squat", fields: [("Weight", "weight"), ("Reps", "reps")])], existing: [catalog])
        guard case .same = plan.exercises.first?.outcome else { Issue.record("expected same"); return }
        #expect(!plan.needsReview())
    }

    /// No muscles in the file is "not filed yet", not a choice to weigh
    /// against the device's.
    @Test func noMusclesInTheFileIsNoQuestion() {
        let plan = plan(file: [exercise("Squat")], existing: [exercise("Squat", muscles: ["quads"])])
        guard case .same = plan.exercises.first?.outcome else { Issue.record("expected same"); return }
    }

    /// A catalog exercise is found by its key even under another name — the
    /// catalog in another language.
    @Test func aCatalogExerciseIsMatchedByKeyNotName() {
        var here = exercise("Barbell Bench Press", fields: [("Weight", "weight"), ("Reps", "reps")])
        here.catalogKey = "barbell-bench-press"
        var there = exercise("Bankdrücken (Langhantel)", fields: [("Weight", "weight"), ("Reps", "reps")])
        there.catalogKey = "barbell-bench-press"
        let plan = plan(file: [there], existing: [here])
        guard case .same = plan.exercises.first?.outcome else { Issue.record("expected same"); return }
    }

    /// The file cannot change a catalog exercise's details: different ones
    /// ask whether to leave it to the catalog or bring the file's in as an
    /// exercise of the user's own.
    @Test func aCatalogExerciseWithOtherDetailsIsAQuestionOfWhose() {
        var catalog = exercise("Barbell Bench Press", muscles: ["chest", "triceps"], fields: [("Weight", "weight"), ("Reps", "reps")])
        catalog.catalogKey = "barbell-bench-press"
        let plan = plan(file: [exercise("Barbell Bench Press", muscles: ["chest", "shoulders"], fields: [("Weight", "weight"), ("Reps", "reps")])], existing: [catalog])
        guard case .catalog(_, let differences) = plan.exercises.first?.outcome else { Issue.record("expected the catalog's"); return }
        #expect(differences.count == 1)
        #expect(plan.questions().isEmpty)
        #expect(plan.needsReview())
    }

    /// Whether an own exercise can be assisted is a question like its sides;
    /// a catalog exercise's is the catalog's.
    @Test func whetherAnOwnExerciseCanBeAssistedIsAskedACatalogOnesIsNot() {
        var mine = exercise("Pull-Up", fields: [("Weight", "weight"), ("Reps", "reps")])
        var theirs = mine
        theirs.offersAssistance = true
        guard case .review(_, let differences) = plan(file: [theirs], existing: [mine]).exercises.first?.outcome else {
            Issue.record("expected review"); return
        }
        #expect(differences == [.assistance(local: false, file: true)])

        mine.catalogKey = "pull-up"
        theirs.catalogKey = "pull-up"
        guard case .same = plan(file: [theirs], existing: [mine]).exercises.first?.outcome else {
            Issue.record("expected same"); return
        }
    }
}

private extension ImportPlanner.Outcome {
    var isNew: Bool {
        if case .add = self { true } else { false }
    }
}
