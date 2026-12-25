import Foundation

/// The document: everything one person's devices share, as one file on the
/// server. Sync format 3: 1 and 2 were files of changes the web app once left
/// for an iPhone to take, and nothing reads them any more.
///
/// Unlike a backup it mirrors the store. A backup travels between people and
/// installations and so names things; the document travels between the
/// devices of one set of data and uses the ids the store already has. A
/// record — a workout with all its entries and sets, a template, an own
/// exercise, a gym, a machine, a catalog setting, a workout's measurements —
/// is the unit: it is compared, and wins or loses, as a whole.
///
/// Canonical, so that two devices spell the same thing the same way: ids in
/// lower case, moments in UTC to the second, a planned day as a calendar day,
/// what has no order of its own sorted. Records are compared as the types
/// here, never as text.
nonisolated struct SyncDocument: Codable, Equatable {
    static let currentFormat = 3

    var syncFormat: Int = SyncDocument.currentFormat
    /// The user's own exercises. Catalog exercises are in `catalog`.
    var exercises: [SyncID: Exercise] = [:]
    var machines: [SyncID: Machine] = [:]
    var gyms: [SyncID: Gym] = [:]
    /// Those in Recently Deleted too.
    var templates: [SyncID: Template] = [:]
    /// The templates on the shelf, in their order; none that is deleted.
    var templateOrder: [SyncID] = []
    var workouts: [SyncID: Workout] = [:]
    /// Heart rate and calories, by workout, apart from the workout: a device
    /// that does not share health data leaves them alone, and correcting a
    /// workout does not touch them.
    var measurements: [SyncID: Measurements] = [:]
    var catalog: Catalog = Catalog()
    /// What the user set on a catalog exercise, by catalog key.
    var catalogSettings: [String: CatalogSetting] = [:]
    /// Where an id went. Not read from the store: the sync keeps them.
    var redirects: Redirects = Redirects()
    /// When each record was last changed. Not read from the store either.
    var stamps: Stamps = Stamps()
    /// The last write of each device that got here, as the device named it,
    /// by the device's id. A device whose answer was lost sees by this that
    /// its write is in here, whoever wrote since. From the sync, too.
    var writes: [SyncID: SyncID] = [:]

    // MARK: Master data

    /// One of the user's own exercises.
    struct Exercise: Codable, Equatable {
        var name: String
        var category: String
        /// In the order they were picked, as the store has them.
        var muscleGroupNames: [String]
        var secondaryMuscleGroupNames: [String]
        var tracksSets: Bool
        /// An `ExerciseSides` raw value.
        var sides: String
        var offersAssistance: Bool
        /// In display order.
        var fields: [Field]
        /// Absent while it follows the setting; 0 for no rest timer.
        var restSeconds: Int?
        var photo: Photo?
    }

    struct Field: Codable, Equatable {
        var key: String
        var label: String
        /// A `FieldType` raw value.
        var type: String
    }

    /// A photo by what it shows: the SHA-256 of its bytes, in lower-case hex,
    /// which is also the name the server keeps it under.
    struct Photo: Codable, Equatable {
        var hash: String
        /// Absent for the middle, unzoomed.
        var framing: Framing?
    }

    /// See `PhotoFraming`.
    struct Framing: Codable, Equatable {
        var x: Double
        var y: Double
        var zoom: Double
    }

    struct Machine: Codable, Equatable {
        var name: String
        var photo: Photo?
    }

    struct Gym: Codable, Equatable {
        var name: String
        /// The machines standing in it, sorted: they have no order.
        var machines: [SyncID]
    }

    // MARK: Templates and workouts

    struct Template: Codable, Equatable {
        var name: String
        var notes: String
        var gym: SyncID?
        /// Set on a planned workout only.
        var plannedFor: SyncDay?
        /// Since when it lies in Recently Deleted.
        var deletedAt: Date?
        var exercises: [Entry]
    }

    struct Workout: Codable, Equatable {
        var name: String
        var date: Date
        var notes: String
        /// In whole seconds; absent when it was not timed.
        var durationSeconds: Int?
        var gym: SyncID?
        /// Stays with the workout, not with its measurements: without it a
        /// second iPhone on the same Apple Health would offer the workout
        /// for import again.
        var healthImport: HealthImport?
        var exercises: [Entry]
    }

    /// What a workout has from Apple Health — see `HippoTrophy.HealthImport`.
    /// A type of its own for the ids, which are written like every other id
    /// here.
    struct HealthImport: Codable, Equatable {
        var createdWorkout: Bool
        var entries: [HealthEntry]
    }

    struct HealthEntry: Codable, Equatable {
        /// The entry's own id in Apple Health.
        var id: SyncID
        /// An `HKWorkoutActivityType` raw value.
        var activity: Int
        var isIndoor: Bool?
        var source: String
        var startedAt: Date
        var seconds: Int
        var gaveHeartRate: Bool
        var gaveEnergy: Bool
    }

    /// What was measured over a workout. There only where something was.
    struct Measurements: Codable, Equatable {
        var heartRate: HeartRate?
        var energy: BurnedEnergy?
    }

    /// One exercise in a workout or a template, under the id it has in the
    /// store: the watch addresses it by that, and a change finds it by that.
    struct Entry: Codable, Equatable {
        var id: SyncID
        var exercise: ExerciseRef
        /// Its name, only where nobody else knows it: on an entry of a
        /// catalog exercise, which a device may not have, and on one whose
        /// own exercise is gone or is called something else. Otherwise the
        /// name is the exercise's, so that a rename changes one record.
        var name: String?
        /// What happened this time.
        var notes: String
        /// How it is to be done this time.
        var instructions: String
        /// A `UnilateralMode` raw value.
        var mode: String
        /// An `Assistance` raw value.
        var assistance: String
        /// An `EffortScale` raw value.
        var effortScale: String
        /// Shared by the entries of one superset.
        var superset: SyncID?
        var machine: SyncID?
        /// An `ExerciseSide` raw value.
        var startSide: String?
        /// In set order.
        var sets: [LoggedSet]
    }

    struct LoggedSet: Codable, Equatable {
        var id: SyncID
        /// A `SetSide` raw value.
        var side: String
        var effort: Double?
        var supersetPosition: Int?
        var sideOrder: Int?
        var done: Bool
        var doneAt: Date?
        var timing: Timing?
        /// In display order. They need no ids: a value hangs on its set by
        /// its field's key.
        var values: [Value]
    }

    /// How a set was timed, once its clock stopped — see `SetTiming`.
    struct Timing: Codable, Equatable {
        struct Pause: Codable, Equatable {
            var from: Date
            var to: Date
        }

        var startedAt: Date
        var pauses: [Pause]
        var seconds: Int
        var heartRate: Int?
    }

    struct Value: Codable, Equatable {
        var key: String
        var label: String
        var type: String
        var text: String?
        var number: Double?
    }

    // MARK: Catalog

    /// The catalog as the newest app among the devices ships it, for the web
    /// app, which has none, and for an iPhone on an older build.
    struct Catalog: Codable, Equatable {
        /// The build of the app that wrote this section.
        var writtenByBuild: Int = 0
        var exercises: [String: CatalogExercise] = [:]
    }

    struct CatalogExercise: Codable, Equatable {
        var name: String
        var category: String
        var muscleGroupNames: [String]
        var secondaryMuscleGroupNames: [String]
        var tracksSets: Bool
        var sides: String
        var offersAssistance: Bool
        var fields: [Field]
    }

    /// There only where something is set.
    struct CatalogSetting: Codable, Equatable {
        var restSeconds: Int?
        /// The photo of an own exercise the catalog adopted, kept unseen for
        /// the day it is released again — see `ExerciseDefinition.ownPhoto`.
        var photo: Photo?
    }

    // MARK: What the sync keeps

    struct Redirects: Codable, Equatable {
        var exercises: [SyncID: ExerciseRedirect] = [:]
        var gyms: [SyncID: SyncID] = [:]
        var machines: [SyncID: SyncID] = [:]
    }

    /// An own exercise folded into another, or into a catalog exercise.
    struct ExerciseRedirect: Codable, Equatable {
        var into: ExerciseRef
        var fields: [FieldMove]
    }

    /// Where the values of one field went: under `to`, or, `to` absent, onto
    /// the target as a field of its own — see `FieldMapping`.
    struct FieldMove: Codable, Equatable {
        var from: String
        var to: String?
    }

    /// A table for each kind: a workout and its measurements share an id and
    /// are stamped apart. Only a record that is there has a stamp.
    struct Stamps: Codable, Equatable {
        var exercises: [SyncID: Date] = [:]
        var machines: [SyncID: Date] = [:]
        var gyms: [SyncID: Date] = [:]
        var templates: [SyncID: Date] = [:]
        var workouts: [SyncID: Date] = [:]
        var measurements: [SyncID: Date] = [:]
        var catalogSettings: [String: Date] = [:]
        var templateOrder: Date?
    }
}

/// Which exercise an entry is of: the user's own, by its id, or a catalog
/// exercise, by its key. A catalog exercise has a different id in every
/// store, and the same key in all of them.
nonisolated enum ExerciseRef: Hashable {
    case own(SyncID)
    case catalog(String)
}
