import Foundation
@testable import HippoTrophy

/// The rule for where fields and values belong, case by case: what goes in,
/// written down here, and what the app makes of it. `export/field-fits.json`
/// holds both for the apps that have the rule in another language. Plain
/// strings, numbers and lists, and nothing of how Swift spells an enum.
@MainActor
enum FieldFitCases {
    struct File: Encodable {
        let fields: [FieldCase]
        let catalog: [CatalogCase]
        let own: [OwnCase]
        let entries: [EntryCase]
    }

    struct Place: Encodable, Equatable {
        /// `sure`, `maybe` or `nowhere`.
        let place: String
        /// The one key where it is sure, the ones it may be, or none.
        let keys: [String]

        init(_ place: FieldFit.Place) {
            switch place {
            case .sure(let key): (self.place, keys) = ("sure", [key])
            case .maybe(let candidates): (self.place, keys) = ("maybe", candidates)
            case .nowhere: (self.place, keys) = ("nowhere", [])
            }
        }
    }

    /// `FieldFit`: `fields` into `target`.
    struct FieldCase: Encodable {
        let name: String
        /// Whether both are of one exercise of the user's own.
        let isOneExercise: Bool
        let fields: [FieldRecord]
        let target: [FieldRecord]
        let places: [Place]
        /// `fits`, `maybe` or `doesNotFit`.
        let verdict: String
    }

    struct Reason: Encodable, Equatable {
        /// `sets`, `sides`, `fields` or `tooManyFields`.
        let kind: String
        var fields: [String]?
        var count: Int?

        init(_ misfit: Misfit) {
            switch misfit {
            case .sets: kind = "sets"
            case .sides: kind = "sides"
            case .fields(let labels): (kind, fields) = ("fields", labels)
            case .tooManyFields(let count): (kind, self.count) = ("tooManyFields", count)
            }
        }
    }

    /// `CatalogMigration.fit`: whether an exercise is the catalog's.
    struct CatalogCase: Encodable {
        let name: String
        let exercise: ExerciseRecord
        let catalog: ExerciseRecord
        /// `fits`, `maybe` or `not`.
        let result: String
        let reason: Reason?
    }

    /// `OwnExercises.place`: which own exercise something becomes.
    struct OwnCase: Encodable {
        let name: String
        let exercise: ExerciseRecord
        let own: [ExerciseRecord]
        /// What it is called then.
        let becomes: String
        let isNew: Bool
        /// Where its fields go, by their keys, in an own exercise that is
        /// there: only those that go to a field it has.
        let moves: [String: String]
    }

    /// `LoggedFields` and `EntryFit`: what an entry has logged, and where it
    /// goes in the catalog's exercise it stands under.
    struct EntryCase: Encodable {
        let name: String
        let entry: EntryRecord
        let target: [FieldRecord]
        let logged: [FieldRecord]
        let places: [Place]
    }

    static var file: File {
        File(
            fields: (fields.map { ($0, $1, $2, false) } + ofOneExercise.map { ($0, $1, $2, true) }).map { name, fields, target, isOne in
                let fit = FieldFit(fields, into: target, isOneExercise: isOne)
                return FieldCase(name: name, isOneExercise: isOne, fields: fields, target: target, places: fit.places.map(Place.init), verdict: fit.verdict.rawValue)
            },
            catalog: catalog.map { name, exercise, target in
                switch CatalogMigration.fit(of: exercise, into: target) {
                case .fits: CatalogCase(name: name, exercise: exercise, catalog: target, result: "fits", reason: nil)
                case .maybe: CatalogCase(name: name, exercise: exercise, catalog: target, result: "maybe", reason: nil)
                case .not(let misfit): CatalogCase(name: name, exercise: exercise, catalog: target, result: "not", reason: Reason(misfit))
                }
            },
            own: own.map { name, exercise, others in
                switch OwnExercises.place(for: exercise, among: others) {
                case .new(let called): OwnCase(name: name, exercise: exercise, own: others, becomes: called, isNew: true, moves: [:])
                case .into(let index, let mapping):
                    OwnCase(name: name, exercise: exercise, own: others, becomes: others[index].name, isNew: false, moves: mapping.keyRewrite)
                }
            },
            entries: entries.map { name, entry, target in
                let fit = EntryFit(entry, into: target)
                return EntryCase(name: name, entry: entry, target: target, logged: fit.logged.fields, places: fit.places.map(Place.init))
            }
        )
    }

    // MARK: - The cases

    static func field(_ key: String, _ label: String, _ type: String) -> FieldRecord {
        FieldRecord(key: key, label: label, type: type)
    }

    static let running = [field("f1", "Duration", "time"), field("f2", "Distance (km)", "number"), field("f3", "Heart Rate", "heartRate")]
    static let bike = [field("f1", "Duration", "time"), field("f2", "Distance (km)", "number"), field("f3", "Level", "number"), field("f4", "Heart Rate", "heartRate")]
    static let plain = [field("weight", "Weight", "weight"), field("reps", "Reps", "reps")]
    private static let distance = field("f1", "Distance (km)", "number")
    private static let route = field("f3", "Route", "text")
    private static let pulse = field("f4", "Avg. Pulse", "heartRate")
    private static let duration = field("f2", "Duration", "time")

    static let fields: [(name: String, fields: [FieldRecord], target: [FieldRecord])] = [
        ("the same fields under each other's keys", [distance, duration, field("f3", "heart rate ", "heartRate")], running),
        ("fewer fields than the target has", [field("reps", "Reps", "reps")], plain),
        ("no fields at all", [], running),
        ("one of the same kind under another title", [distance, duration, pulse], running),
        ("one of a kind the target does not have", [distance, duration, route, pulse], running),
        ("the same key, and the kind too, is not the same field", [field("f2", "Elevation (m)", "number")], running),
        ("two fields it may be", [field("f1", "Elevation (m)", "number")], bike),
        ("one of two is taken by its title", [field("f1", "Distance (km)", "number"), field("f2", "Elevation (m)", "number")], bike),
        ("two of a kind for one place", [field("f1", "Laps", "number"), field("f2", "Elevation (m)", "number")], running),
        ("two of a kind for two places", [field("f1", "Laps", "number"), field("f2", "Elevation (m)", "number")], bike),
        ("two of one title go by their order", [field("f7", "Load", "number"), field("f8", "Load", "number")], [field("f1", "Load", "number"), field("f2", "Load", "number")]),
        ("two of one title go by their keys where those are the same", [field("f2", "Load", "number")], [field("f1", "Load", "number"), field("f2", "Load", "number")]),
        ("the same title of another kind is another field", [field("f1", "Duration", "text")], running),
        ("weight and reps under another title may be them", [field("f1", "Gewicht", "weight"), field("f2", "Wdh", "reps")], plain),
    ]

    private static let hold = field("f_1a2b3c4d", "Hold", "time")

    /// What was logged with an own exercise whose fields have other titles
    /// by now. A key that was drawn is one field's for good.
    static let ofOneExercise: [(name: String, fields: [FieldRecord], target: [FieldRecord])] = [
        ("a retitled field is known by the key it drew", [hold], [field("f_1a2b3c4d", "Time", "time")]),
        ("also beside another of its old title", [hold], [field("f_5e6f7a8b", "Hold", "time"), field("f_1a2b3c4d", "Time", "time")]),
        ("not where its kind is another", [hold], [field("f_1a2b3c4d", "Time", "text")]),
        ("a counted key says nothing", [distance], [field("f1", "Laps", "number")]),
    ]

    private static func exercise(
        _ name: String, _ fields: [FieldRecord], tracksSets: Bool = false, sides: String = "both", key: String? = nil
    ) -> ExerciseRecord {
        ExerciseRecord(name: name, category: "Cardio", muscleGroupNames: [], tracksSets: tracksSets, sides: sides, fields: fields, catalogKey: key)
    }

    private static let catalogsRunning = exercise("Running", running, key: "running")
    private static let catalogsSplitSquat = exercise("Bulgarian Split Squat", plain, tracksSets: true, sides: "one", key: "bulgarian-split-squat")

    static let catalog: [(name: String, exercise: ExerciseRecord, catalog: ExerciseRecord)] = [
        ("every field has its place", exercise("Running", [distance, duration]), catalogsRunning),
        ("one may be another", exercise("Running", [distance, pulse]), catalogsRunning),
        ("one has none", exercise("Running", [distance, route, pulse]), catalogsRunning),
        ("two have none", exercise("Running", [route, field("f5", "Shoes", "text")]), catalogsRunning),
        ("sets and no sets", exercise("Running", [distance], tracksSets: true), catalogsRunning),
        ("bilateral and unilateral", exercise("Bulgarian Split Squat", plain, tracksSets: true), catalogsSplitSquat),
        ("undecided goes with both", exercise("Bulgarian Split Squat", plain, tracksSets: true, sides: "either"), catalogsSplitSquat),
    ]

    private static let laps = [field("f1", "Laps", "number"), duration]

    static let own: [(name: String, exercise: ExerciseRecord, own: [ExerciseRecord])] = [
        ("none of its name", exercise(" Lauf ", laps), [exercise("Rudern", laps)]),
        ("into the one of its name, which has a field", exercise("lauf", [distance, duration]), [exercise("Lauf", laps)]),
        ("sets and no sets are two", exercise("Lauf", laps, tracksSets: true), [exercise("Lauf", laps)]),
        ("bilateral and unilateral are two", exercise("Lauf", laps, sides: "one"), [exercise("Lauf", laps)]),
        (
            "more than six fields are two", exercise("Lauf", [distance, duration, route, pulse]),
            [exercise("Lauf", laps + [field("f5", "Shoes", "text"), field("f6", "Weather", "text")])]
        ),
        ("the second of its name takes it in", exercise("Lauf", plain, tracksSets: true), [exercise("Lauf", laps), exercise("Lauf (2)", plain, tracksSets: true)]),
        ("the third is new", exercise("Lauf", plain, tracksSets: true), [exercise("Lauf", laps), exercise("LAUF (2)", laps)]),
    ]

    private static func value(_ key: String, _ label: String, _ type: String, _ number: Double? = nil, text: String? = nil) -> ValueRecord {
        ValueRecord(key: key, label: label, type: type, text: text, number: number)
    }

    private static func entry(_ sets: [ValueRecord]..., assistance: String = "unassisted") -> EntryRecord {
        EntryRecord(
            exercise: "Running", catalogKey: "running", notes: "", mode: "bilateral", assistance: assistance, effortScale: "off",
            sets: sets.map { SetRecord(side: "both", values: $0) }
        )
    }

    static let entries: [(name: String, entry: EntryRecord, target: [FieldRecord])] = [
        ("as the exercise has it", entry([value("f1", "Duration", "time", 1745), value("f2", "Distance (km)", "number", 5.2)]), running),
        (
            "under keys that mean something else",
            entry([value("f1", "Distance (km)", "number", 5.2), value("f3", "Duration", "time", 1745), value("f4", "Route", "text", text: "Old Mill"), value("f5", "Avg. Pulse", "heartRate", 151)]),
            running
        ),
        ("an empty one does not count", entry([value("f1", "Duration", "time", 1745), value("f4", "Route", "text"), value("f5", "Shoes", "text", text: "  ")]), running),
        (
            "a place taken in any set is not free",
            entry([value("f1", "Duration", "time", 5)], [value("f1", "Duration", "time"), value("f3", "Duration", "time", 1745)]), running
        ),
        ("one key for two, in two sets", entry([value("f1", "Distance (km)", "number", 5.2)], [value("f1", "Duration", "time", 1745)]), running),
        ("help is the weight's", entry([value("weight", "Assist", "assistance", 25), value("reps", "Reps", "reps", 8)], assistance: "machine"), plain),
    ]
}
