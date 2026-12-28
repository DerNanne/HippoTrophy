import Foundation
import SwiftData
@testable import HippoTrophy

/// A small backup with every way an exercise of a file may meet one that is
/// here: the catalog's and not, asked about and not, and values logged under
/// the catalog's that it has no field for.
@MainActor
enum MixedImport {
    private typealias Samples = ImportSamples
    typealias Field = ImportSamples.Field

    private static let laps: [Field] = [("f1", "Laps", "number", 12.0), ("f2", "Duration", "time", 900.0)]
    private static let pulse: [Field] = [("f1", "Distance (km)", "number", 5.2), ("f2", "Duration", "time", 1745.0), ("f3", "Avg. Pulse", "heartRate", 151.0)]
    private static let ride: [Field] = [("f1", "Duration", "time", 1800.0), ("f2", "Resistance", "number", 8.0)]
    private static let hold: [Field] = [("f1", "Hold", "time", 45.0)]
    private static let yoga: [Field] = [("f9", "Duration", "time", 3600.0)]
    private static let climb: [Field] = [("f1", "Duration", "time", 3000.0), ("f2", "Elevation (m)", "number", 500.0)]

    static var before: BackupFile {
        Samples.file([Samples.exercise("Lauf", laps), Samples.exercise("Plank", hold)], [])
    }

    static var file: BackupFile {
        var stretch = Samples.exercise("Yoga", yoga, category: "Mobility")
        stretch.muscleGroupNames = ["glutes"]
        return Samples.file(
            [
                // One field may be the catalog's; one has none there; one is filed otherwise.
                Samples.exercise("Running", pulse),
                Samples.exercise("Walking", Samples.run()),
                stretch,
                // The user's own of that name has other fields, or no sets.
                Samples.exercise("Lauf", Samples.run()),
                Samples.exercise("Plank", hold, tracksSets: true),
                // Its field was called Hold when some of it was logged.
                Samples.exercise("Hang", [("f_1a2b3c4d", "Time", "time", nil), ("f1", "Grip", "text", nil)]),
                // In no workout.
                Samples.exercise("Rudern", laps),
                Samples.exercise("Exercise Bike", [("f1", "Duration", "time", nil), ("f2", "Distance (km)", "number", nil), ("f3", "Level", "number", nil), ("f4", "Heart Rate", "heartRate", nil)], key: "exercise-bike"),
            ],
            [
                Samples.workout(
                    Samples.entry("Running", pulse), Samples.entry("Walking", Samples.run()), Samples.entry("Yoga", yoga), Samples.entry("Lauf", Samples.run()),
                    Samples.entry("Plank", hold, hold), id: UUID(uuidString: "5E1A0004-0000-4000-8000-000000000001")!
                ),
                Samples.workout(
                    Samples.entry("Exercise Bike", ride, key: "exercise-bike"),
                    Samples.entry("Exercise Bike", ride + [("f5", "Route", "text", "Old Mill")], key: "exercise-bike"),
                    Samples.entry("Back Squat", Samples.backSquat, Array(Samples.backSquat.prefix(2)), key: "back-squat"),
                    // Nothing describes it but its name, which is the catalog's.
                    Samples.entry("Cycling", climb),
                    // Its own exercise does not have this one either.
                    Samples.entry("Lauf", [("f8", "Shoes", "text", "Red")]),
                    Samples.entry("Hang", [("f_1a2b3c4d", "Hold", "time", 50.0), ("f1", "Rest", "time", 90.0)]),
                    id: UUID(uuidString: "5E1A0004-0000-4000-8000-000000000002")!
                ),
            ],
            templates: [TemplateRecord(
                id: UUID(uuidString: "5E1A0004-0000-4000-8000-000000000003")!, name: "Loop", notes: "",
                exercises: [Samples.entry("Exercise Bike", [("f1", "Duration", "time", nil), ("f2", "Resistance", "number", 10.0)], key: "exercise-bike")]
            )]
        )
    }

    // MARK: Answers

    /// Every question answered the same way.
    static func decisions(for plan: ImportPlan, own: Bool) -> ImportDecisions {
        var decisions = ImportDecisions()
        for question in plan.questions() {
            guard !own, case .catalog(var picked) = question.catalogsAnswer else {
                decisions.answers[question.id] = .own
                continue
            }
            // The last it may be: Level, not Distance.
            for field in question.fields where picked[field.id] == nil {
                picked[field.id] = question.candidates(for: field, given: picked).last?.key
            }
            decisions.answers[question.id] = .catalog(picked)
        }
        if own {
            decisions.keepsOwn = [.own("yoga")]
            decisions.merges[.own("lauf")] = .rename("Waldlauf")
        }
        return decisions
    }

    // MARK: As it is written

    struct Question: Encodable {
        struct Field: Encodable {
            let label: String
            let type: String
            /// The keys of the catalog's fields it may be.
            let candidates: [String]
            /// The one picked; absent unless the answer is `catalog`.
            let picked: String?
        }

        /// `exercise`: how the file describes it; `logged`: what it logged.
        let about: String
        let name: String
        let text: String
        let catalogText: String
        let ownText: String
        let fields: [Field]
        /// `catalog` or `own`; absent without an answer.
        let answer: String?

        init(_ question: ImportQuestion, _ answer: ImportQuestion.Answer?) {
            if case .logged = question.id { about = "logged" } else { about = "exercise" }
            (name, text, catalogText, ownText) = (question.name, question.text, question.catalogText, question.ownText)
            var picked: [ImportQuestion.FieldID: String] = [:]
            switch answer {
            case nil: self.answer = nil
            case .own: self.answer = "own"
            case .catalog(let keys): (self.answer, picked) = ("catalog", keys)
            }
            fields = question.fields.map { Field(label: $0.label, type: $0.shape.type, candidates: $0.candidates.map(\.key), picked: picked[$0.id]) }
        }
    }

    /// An exercise the review shows without a question.
    struct Item: Encodable {
        let name: String
        /// `catalog`, `own`, `merge` or `another`.
        let comes: String
        /// Why it is `own` or `another`.
        var reason: FieldFitCases.Reason?
        /// What it is called then, where that is another name.
        var becomes: String?
        /// Whether a `catalog` one was picked to be the user's own.
        var keepsOwn: Bool?

        init?(_ item: ImportPlanner.ExerciseItem, in plan: ImportPlan, _ decisions: ImportDecisions) {
            name = item.record.name
            switch item.outcome {
            case .catalog:
                comes = "catalog"
                keepsOwn = decisions.keepsOwn.contains(item.id)
            case .own(_, let misfit): (comes, reason) = ("own", .init(misfit))
            case .another(_, let misfit): (comes, reason, becomes) = ("another", .init(misfit), plan.nextName(for: item))
            case .merge:
                comes = "merge"
                if case .rename(let name) = decisions.merges[item.id] { becomes = name }
            case .add, .same, .review, .question: return nil
            }
        }
    }
}

private extension ImportQuestion.Field {
    var shape: FieldShape { id.shape }
}

/// A store as imports up to build 38 left it, before and after `ExtraValues`:
/// what every app that keeps a store has to make of it. The web app keeps
/// none, and gets the result.
@MainActor
enum ExtraValuesCase {
    static func store() throws -> ModelContext {
        let device = try ImportTestDevice()
        let shelf = try ExerciseShelf(device.context)
        let catalog = { (key: String) in shelf.definitions.first { $0.catalogKey == key }! }
        let lauf = shelf.insert(ImportSamples.exercise("Lauf", [("f1", "Laps", "number", nil), ("f2", "Duration", "time", nil)]), named: "Lauf")
        let left: [(ExerciseDefinition, [[ImportSamples.Field]], Bool)] = [
            // Fits, under other keys.
            (catalog("running"), [[("f1", "Distance (km)", "number", 5.2), ("f3", "Duration", "time", 1745.0)]], false),
            // Does not, in a workout, with other keys, and in a template.
            (catalog("running"), [ImportSamples.run()], false),
            (catalog("running"), [ImportSamples.run(keys: ["f1", "f3", "f4", "f5"])], false),
            (catalog("running"), [ImportSamples.run()], true),
            // Only may fit; the place is taken; nothing but an empty one.
            (catalog("cycling"), [[("f1", "Duration", "time", 3000.0), ("f2", "Elevation (m)", "number", 500.0)]], false),
            (catalog("walking"), [[("f1", "Duration", "time", 5.0), ("f3", "Duration", "time", 1745.0)]], false),
            (catalog("walking"), [[("f1", "Duration", "time", 600.0), ("f4", "Route", "text", nil)]], false),
            // Two sets, one of them without the value.
            (catalog("back-squat"), [ImportSamples.backSquat, Array(ImportSamples.backSquat.prefix(2))], false),
            // The user's own lacks the field.
            (lauf, [ImportSamples.run("Lauf")], false),
            // Nothing to do.
            (catalog("running"), [[("f1", "Duration", "time", 600.0), ("f2", "Distance (km)", "number", 2.0), ("f3", "Heart Rate", "heartRate", nil)]], false),
        ]
        for (index, (exercise, sets, isTemplate)) in left.enumerated() {
            let id = UUID(uuidString: String(format: "5E1A0005-0000-4000-8000-%012X", index + 1))!
            try ExtraValuesTests.leave(sets, on: exercise, id: id, isTemplate: isTemplate, in: device.context)
        }
        return device.context
    }
}
