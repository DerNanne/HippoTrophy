import Foundation
import SwiftData
@testable import HippoTrophy

/// A small backup made of the corners of an import that `CoverageBackup.json`
/// does not reach, and what is there before it comes. What the app makes of
/// it stands in `export/coverage-document-imports.json`, for the web app's
/// import to do the same.
enum OddImport {
    private static let date = ISO8601DateFormatter().date(from: "2026-09-20T08:00:00Z")!

    private static let ownName = "Push-Up, my way"

    /// An own exercise beside the catalog's of the same name: an import does
    /// not make one, renaming does.
    @MainActor static func rename(in context: ModelContext) throws {
        let own = try context.fetch(FetchDescriptor<ExerciseDefinition>()).first { $0.name == ownName }
        own?.name = "Push-Up"
    }

    static var before: BackupFile {
        BackupFile(exportedAt: date, exercises: [
            // Has a rest already: the file's does not take its place.
            exercise("Plank", rest: 30, fields: [field("f4", "Hold", "time")]),
            // Logs something else than the file's of that name.
            exercise("Sled Push", fields: [field("f1", "Distance", "number")]),
            exercise(ownName, fields: [field("f1", "Reps", "reps")]),
            catalogued("Back Squat", "back-squat", rest: 100),
        ])
    }

    static var file: BackupFile {
        BackupFile(
            exportedAt: date,
            exercises: [
                exercise("Plank", rest: 60, fields: [field("f1", "Hold", "time")]),
                exercise("Sled Push", rest: 90, fields: [field("f1", "Weight", "weight")]),
                exercise("Push-Up", fields: [field("reps", "Reps", "reps")]),
                catalogued("Back Squat", "back-squat", rest: 200),
                // Known by its key, whatever it was called, and its muscles are not said: the same one, under other keys.
                catalogued("Bench, as it was called", "barbell-bench-press", muscles: [], fields: [field("a", "Weight", "weight"), field("b", "Reps", "reps")]),
                // Filed otherwise than the catalog has it: its values stay under their own keys.
                catalogued("Deadlift", "deadlift", muscles: ["chest"], rest: 210, fields: [field("a", "Weight", "weight"), field("b", "Reps", "reps")]),
                // Of a catalog this app does not have.
                catalogued("Future Lift", "future-lift", rest: 75),
            ],
            workouts: [WorkoutRecord(
                id: UUID(uuidString: "5E1A0003-0000-4000-8000-000000000001")!, name: "Corners", date: date, notes: "",
                exercises: [
                    entry("Plank", [set([value("f1", "Hold", "time", 45)])]),
                    entry("Sled Push", [set([value("f1", "Weight", "weight", 80)])]),
                    entry("Push-Up", [set([value("reps", "Reps", "reps", 12)])]),
                    entry("Push-Up", key: "push-up", [set([value("weight", "Weight", "weight", 5), value("reps", "Reps", "reps", 12)])]),
                    // A key nobody knows, under a name both kinds have.
                    entry("Push-Up", key: "old-push-up", [set([value("weight", "Weight", "weight", 5), value("reps", "Reps", "reps", 10)])]),
                    entry("Bench, as it was called", key: "barbell-bench-press", [set([value("a", "Weight", "weight", 60), value("b", "Reps", "reps", 8)])]),
                    entry("Deadlift", key: "deadlift", [set([value("a", "Weight", "weight", 120), value("b", "Reps", "reps", 5)])]),
                    entry("Future Lift", key: "future-lift", [set([value("weight", "Weight", "weight", 40)])]),
                    // All of one side before the other, ratings the scale does not have, and a place in no superset.
                    entry("Plank", mode: "perSide", scale: "levels", ["left", "left", "right", "right"].enumerated().map { index, side in
                        set([value("f1", "Hold", "time", Double(20 + index))], side: side, effort: index == 0 ? 2 : 9, position: index + 1)
                    }),
                    entry("Plank", scale: "off", [set([value("f1", "Hold", "time", 50)], effort: 1)]),
                ]
            )]
        )
    }

    private static func exercise(_ name: String, rest: Int? = nil, fields: [FieldRecord]) -> ExerciseRecord {
        ExerciseRecord(name: name, category: "Strength", muscleGroupNames: ["core"], tracksSets: true, sides: "both", fields: fields, restSeconds: rest)
    }

    private static func catalogued(
        _ name: String, _ key: String, muscles: [String] = [], rest: Int? = nil,
        fields: [FieldRecord] = [field("weight", "Weight", "weight"), field("reps", "Reps", "reps")]
    ) -> ExerciseRecord {
        ExerciseRecord(
            name: name, category: "Strength", muscleGroupNames: muscles, tracksSets: true, sides: "both", fields: fields,
            catalogKey: key, restSeconds: rest
        )
    }

    private static func field(_ key: String, _ label: String, _ type: String) -> FieldRecord {
        FieldRecord(key: key, label: label, type: type)
    }

    private static func value(_ key: String, _ label: String, _ type: String, _ number: Double) -> ValueRecord {
        ValueRecord(key: key, label: label, type: type, number: number)
    }

    private static func set(_ values: [ValueRecord], side: String = "both", effort: Double? = nil, position: Int? = nil) -> SetRecord {
        SetRecord(side: side, effort: effort, supersetPosition: position, values: values)
    }

    private static func entry(
        _ exercise: String, key: String? = nil, mode: String = "bilateral", scale: String = "off", _ sets: [SetRecord]
    ) -> EntryRecord {
        EntryRecord(exercise: exercise, catalogKey: key, notes: "", mode: mode, effortScale: scale, sets: sets)
    }
}
