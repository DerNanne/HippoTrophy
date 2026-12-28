import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// What an import asks before it does anything: only where a value may be
/// one the catalog's exercise logs too, and nobody can tell but the user.
@MainActor
struct ImportQuestionTests {
    private typealias Samples = ImportSamples
    private let pulse: [Samples.Field] = [("f1", "Distance (km)", "number", 5.2), ("f2", "Duration", "time", 1745.0), ("f3", "Avg. Pulse", "heartRate", 151.0)]
    /// The catalog's bike has a distance and a level.
    private let ride: [Samples.Field] = [("f1", "Duration", "time", 1800.0), ("f2", "Resistance", "number", 8.0)]
    private let resistance = ImportQuestion.FieldID(shape: FieldShape(labelKey: "resistance", type: "number"), number: 1)
    private let avgPulse = ImportQuestion.FieldID(shape: FieldShape(labelKey: "avg. pulse", type: "heartRate"), number: 1)

    private func file(_ name: String, _ fields: [Samples.Field]) -> BackupFile {
        Samples.file([Samples.exercise(name, fields)], [Samples.workout(Samples.entry(name, fields))])
    }

    @Test func itNamesTheFieldWithAnExampleAndBothAnswers() throws {
        let plan = try ImportTestDevice().plan(file("Running", pulse))
        let question = try #require(plan.questions().first)
        #expect(plan.questions().count == 1)
        #expect(question.text == "Running has Avg. Pulse (e.g. 151). The catalog's Running has no field of that name.")
        #expect(question.catalogText == "Avg. Pulse becomes Heart Rate")
        #expect(question.ownText == "Avg. Pulse stays as it is")
        #expect(plan.needsReview())
    }

    @Test func aFieldNeverFilledCountsWhereTheFileDescribesTheExercise() throws {
        var file = file("Running", pulse)
        file.workouts = []
        let question = try #require(try ImportTestDevice().plan(file).questions().first)
        #expect(question.text == "Running has Avg. Pulse. The catalog's Running has no field of that name.")
    }

    /// Nothing is picked beforehand, and nothing can be imported meanwhile.
    @Test func itStaysOpenUntilItIsAnswered() throws {
        let plan = try ImportTestDevice().plan(file("Exercise Bike", ride))
        let question = try #require(plan.questions().first)
        var decisions = ImportDecisions()
        func isOpen() -> Bool { !plan.openQuestions(with: ImportSelection(), given: decisions).isEmpty }
        #expect(isOpen())
        // The catalog's, but not which field: there are two.
        #expect(question.catalogText == "you pick the field for Resistance")
        decisions.answers[question.id] = question.catalogsAnswer
        #expect(question.catalogsAnswer == .catalog([:]))
        #expect(isOpen())
        #expect(question.candidates(for: question.fields[0], given: [:]).map(\.label) == ["Distance (km)", "Level"])
        decisions.answers[question.id] = .catalog([resistance: "f3"])
        #expect(!isOpen())
        decisions.answers[question.id] = .catalog([resistance: "f1"])
        #expect(isOpen(), "a duration is no resistance")
        decisions.answers[question.id] = .own
        #expect(!isOpen())
    }

    /// Two fields of one exercise cannot be the same one of the catalog's.
    @Test func whatOneFieldHasTheOtherCannot() throws {
        let plan = try ImportTestDevice().plan(file("Exercise Bike", [("f1", "Resistance", "number", 8.0), ("f2", "Strecke", "number", 12.0)]))
        let question = try #require(plan.questions().first)
        let (first, second) = (question.fields[0], question.fields[1])
        #expect(question.candidates(for: second, given: [first.id: "f3"]).map(\.key) == ["f2"])
        #expect(!question.isSettled(by: .catalog([first.id: "f3", second.id: "f3"])))
        #expect(question.isSettled(by: .catalog([first.id: "f3", second.id: "f2"])))
    }

    @Test func theCatalogsTakesTheValuesUnderItsOwnFields() throws {
        let (first, second) = (try ImportTestDevice(), try ImportTestDevice())
        var decisions = ImportDecisions()
        decisions.answers[.exercise(.own("running"))] = .catalog([avgPulse: "f3"])
        let summary = try first.bring(file("Running", pulse), decisions: decisions)
        #expect(try first.own.isEmpty)
        #expect(summary.exercisesMatchedToCatalog == 1)
        #expect(summary.keptAsOwn.isEmpty)
        try second.bring(first.export())
        for device in [first, second] {
            let set = try #require(try device.entries.first?.sets.first)
            #expect(set.sortedValues.map(\.label) == ["Duration", "Distance (km)", "Heart Rate"])
            #expect(set.sortedValues.map(\.numberValue) == [1745, 5.2, 151])
            try device.expectEveryValueHasItsField()
        }
    }

    /// Said once: the review of My Exercises does not bring it up again.
    @Test func theUsersOwnStaysAsItIsAndIsNotAskedAboutAgain() throws {
        let device = try ImportTestDevice()
        var decisions = ImportDecisions()
        decisions.answers[.exercise(.own("running"))] = .own
        let summary = try device.bring(file("Running", pulse), decisions: decisions)
        let own = try #require(try device.own.first)
        #expect(own.name == "Running")
        #expect(summary.keptAsOwn == [own.id])
        #expect(CatalogReview.open(in: try device.definitions, kept: summary.keptAsOwn).isEmpty)
        #expect(!CatalogReview.open(in: try device.definitions, kept: []).isEmpty)
    }

    /// What does not fit is no question: the review says why, no more.
    @Test func whatDoesNotFitIsNotAsked() throws {
        let plan = try ImportTestDevice().plan(file("Running", Samples.run()))
        #expect(plan.questions().isEmpty)
        guard case .own(_, let misfit) = plan.openItems().first?.outcome else { Issue.record("expected the user's own"); return }
        #expect(misfit == .fields(["Route"]))
        #expect(misfit.text(name: "Running", isCatalogs: true) == "Route has no field in the catalog's Running.")
    }

    // MARK: Logged under the catalog's

    private func mixedUp(_ entries: [Samples.Field]...) throws -> BackupFile {
        var file = try ImportTestDevice().export()
        file.workouts = entries.map { Samples.workout(Samples.entry("Exercise Bike", $0, key: "exercise-bike")) }
        return file
    }

    /// One question for all workouts of an exercise, about what only may
    /// fit; an entry with a route is the user's own without one.
    @Test func whatWasLoggedUnderTheCatalogsIsAskedOnce() throws {
        let file = try mixedUp(
            ride,
            [("f1", "Duration", "time", 900.0), ("f3", "Resistance", "number", 9.0), ("f4", "Avg. Pulse", "heartRate", 140.0)],
            [("f1", "Duration", "time", 900.0), ("f2", "Distance (km)", "number", 11.0)],
            [("f1", "Duration", "time", 900.0), ("f3", "Resistance", "number", 9.0), ("f5", "Route", "text", "Old Mill")]
        )
        let device = try ImportTestDevice()
        let plan = try device.plan(file)
        #expect(plan.openItems().isEmpty)
        let question = try #require(plan.questions().first)
        #expect(plan.questions().map(\.id) == [.logged("exercise-bike")])
        #expect(question.text == "Exercise Bike has Resistance (e.g. 8) and Avg. Pulse (e.g. 140). The catalog's Exercise Bike has no fields of those names.")
        #expect(question.catalogText == "Avg. Pulse becomes Heart Rate and you pick the field for Resistance")

        var decisions = ImportDecisions()
        decisions.answers[question.id] = .catalog([resistance: "f3", avgPulse: "f4"])
        try device.bring(file, decisions: decisions)
        try device.expectEveryValueHasItsField()
        let entries = try device.entries
        #expect(entries.filter { $0.catalogKey == "exercise-bike" }.count == 3)
        #expect(entries.filter { $0.catalogKey == nil }.count == 1)
        let own = try #require(try device.own.first)
        #expect(own.sortedFields.map(\.label) == ["Duration", "Resistance", "Route"])
        #expect(own.categoryName == "Cardio" && !own.muscleGroupNames.isEmpty)
        #expect(entries.flatMap(\.sets).flatMap(\.values).filter { $0.label == "Level" && !$0.isEmpty }.compactMap(\.numberValue).sorted() == [8, 9])
    }

    /// Only what the field may be in every workout is offered, and what
    /// leaves nothing to answer is not asked about.
    @Test func aFieldIsOfferedOnlyWhatItMayBeEverywhere() throws {
        let plan = try ImportTestDevice().plan(try mixedUp(
            ride,
            [("f2", "Distance (km)", "number", 11.0), ("f3", "Resistance", "number", 9.0)],
            [("f2", "Level", "number", 4.0), ("f3", "Resistance", "number", 9.0)]
        ))
        let question = try #require(plan.questions().first)
        #expect(question.fields.map { $0.candidates.map(\.label) } == [["Level"]])
        #expect(question.isSettled(by: question.catalogsAnswer))
    }

    @Test func keptOnesGoToAnOwnExerciseNamedAsTheCatalogs() throws {
        let device = try ImportTestDevice()
        var decisions = ImportDecisions()
        decisions.answers[.logged("exercise-bike")] = .own
        let summary = try device.bring(try mixedUp(ride, ride), decisions: decisions)
        #expect(try device.own.map(\.name) == ["Exercise Bike"])
        #expect(try device.own.map(\.id) == Array(summary.keptAsOwn))
        #expect(summary.exercisesAdded == 1)
    }

    // MARK: Without My Exercises

    /// What the workouts need comes along, with its question, and nothing
    /// else does.
    @Test func withoutMyExercisesOnlyWhatTheWorkoutsNeedComes() throws {
        var file = file("Running", pulse)
        file.exercises?.append(Samples.exercise("Rudern", ride))
        let device = try ImportTestDevice()
        let plan = try device.plan(file)
        let alone = ImportSelection(exercises: false)
        #expect(plan.items(with: alone).map(\.record.name) == ["Running"])
        #expect(plan.questions(with: alone).count == 1)
        #expect(plan.questions(with: ImportSelection(exercises: false, workouts: false)).isEmpty)
        try device.bring(file, selection: alone)
        #expect(try device.own.map(\.name) == ["Running"])
    }

    /// A workout that is here already is not brought in, and asks nothing.
    @Test func aWorkoutThatIsHereAsksNothing() throws {
        let device = try ImportTestDevice()
        let file = try mixedUp(ride)
        try device.bring(file)
        #expect(try device.plan(file).questions().isEmpty)
        #expect(try device.plan(file).questions(with: ImportSelection(replaceWorkouts: true)).count == 1)
    }

    /// Looking at a file changes nothing: whoever cancels has what they had.
    @Test func aPlanAloneChangesNothing() throws {
        let device = try ImportTestDevice()
        _ = try device.plan(file("Running", pulse)).questions()
        #expect(!device.context.hasChanges)
    }
}
