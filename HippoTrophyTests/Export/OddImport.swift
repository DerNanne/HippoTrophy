import Foundation
@testable import HippoTrophy

/// A small backup made of the corners of an import that `CoverageBackup.json`
/// does not reach, and what is there before it comes. What the app makes of
/// it stands in `export/coverage-document-imports.json`, for the web app's
/// import to do the same.
enum OddImport {
    private static let date = ISO8601DateFormatter().date(from: "2026-09-20T08:00:00Z")!

    static var before: BackupFile {
        BackupFile(exportedAt: date, exercises: [
            // Has a rest already: the file's does not take its place.
            exercise("Plank", rest: 30, fields: [field("f4", "Hold", "time")]),
            // Logs something else than the file's of that name.
            exercise("Sled Push", fields: [field("f1", "Distance", "number")]),
            // Beside the catalog's of the same name.
            exercise("Push-Up", fields: [field("f1", "Reps", "reps")]),
            catalogued("Push-Up", "push-up"),
            catalogued("Back Squat", "back-squat", rest: 100),
            // Two fields of one title, and one of it.
            exercise("Drop Row", fields: [field("f1", "Load", "number"), field("f2", "Load", "number")]),
            exercise("Sled Pull", fields: [field("f1", "Load", "number"), field("f2", "Reps", "reps")]),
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
                // The user's own version of a catalog exercise, which is not there yet.
                catalogued("Pull-Up", "pull-up"),
                exercise("Pull-Up", rest: 150, fields: [field("f1", "Reps", "reps"), field("f2", "Tempo", "text")]),
                // The same two fields of one title under other keys, and one more of them.
                exercise("Drop Row", fields: [field("f7", "Load", "number"), field("f8", "Load", "number")]),
                exercise("Sled Pull", fields: [field("f1", "Load", "number"), field("f2", "Load", "number"), field("f3", "Reps", "reps")]),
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
                    entry("Pull-Up", [set([value("f1", "Reps", "reps", 9)])]),
                    entry("Pull-Up", key: "pull-up", [set([value("weight", "Weight", "weight", 10), value("reps", "Reps", "reps", 6)])]),
                    entry("Drop Row", [set([value("f7", "Load", "number", 10), value("f8", "Load", "number", 20)])]),
                    entry("Sled Pull", [set([value("f1", "Load", "number", 30), value("f2", "Load", "number", 40), value("f3", "Reps", "reps", 8)])]),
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
