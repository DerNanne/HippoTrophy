import Foundation
@testable import HippoTrophy

/// The cases the app and the web app both merge: three small documents each,
/// written with what the app makes of them to `export/merge/`, a file a case.
/// `DocumentMergeTests` says of each what has to come out.
@MainActor
enum DocumentMergeCases {
    struct Case {
        var name: String
        var base: SyncDocument
        var own: SyncDocument
        var server: SyncDocument
        /// Whether the two sides can be swapped and the same comes out: not
        /// where stamps tie, which goes to whoever is the server.
        var swaps = true

        /// The name of its file: the name in lower case, with hyphens.
        var fileName: String {
            name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-") + ".json"
        }
    }

    /// What goes into a case's file.
    struct File: Codable {
        struct Problem: Codable, Equatable {
            var kind: String
            var record: String
        }

        var name: String
        var base: SyncDocument
        var own: SyncDocument
        var server: SyncDocument
        /// Absent where the merge ends with `problem`.
        var result: SyncDocument?
        var report: DocumentMerge.Report?
        var problem: Problem?
    }

    static func file(_ item: Case) -> File {
        do {
            let outcome = try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
            return File(name: item.name, base: item.base, own: item.own, server: item.server, result: outcome.result, report: outcome.report)
        } catch {
            return File(name: item.name, base: item.base, own: item.own, server: item.server, problem: problem(error))
        }
    }

    static func problem(_ error: Error) -> File.Problem {
        switch error as? DocumentMerge.Problem {
        case .redirectCycle(let record): File.Problem(kind: "redirectCycle", record: record)
        case .unnamedEntry(let id): File.Problem(kind: "unnamedEntry", record: "\(id)")
        case nil: File.Problem(kind: "unknown", record: "\(error)")
        }
    }

    static func named(_ name: String) -> Case {
        all.first { $0.name == name }!
    }

    // MARK: Ids and moments

    /// Ids that say what they are of: e for an exercise, a for a machine, c
    /// for a gym, 7 for a template, d for a workout, f for an entry.
    static func id(_ kind: Character, _ number: Int) -> SyncID {
        SyncID(UUID(uuidString: "\(kind)" + String(format: "%07x-0000-4000-8000-000000000000", number))!)
    }

    static func e(_ number: Int) -> SyncID { id("e", number) }
    static func a(_ number: Int) -> SyncID { id("a", number) }
    static func c(_ number: Int) -> SyncID { id("c", number) }
    static func t(_ number: Int) -> SyncID { id("7", number) }
    static func d(_ number: Int) -> SyncID { id("d", number) }

    /// Minutes after the moment the base was written.
    static func at(_ minute: Int) -> Date {
        ISO8601DateFormatter().date(from: "2026-12-14T10:00:00Z")!.addingTimeInterval(Double(minute * 60))
    }

    // MARK: Records

    static let weightAndReps = [
        SyncDocument.Field(key: "weight", label: "Weight", type: "weight"),
        SyncDocument.Field(key: "reps", label: "Reps", type: "reps"),
    ]

    static func exercise(_ name: String, fields: [SyncDocument.Field] = weightAndReps, photo: String? = nil) -> SyncDocument.Exercise {
        SyncDocument.Exercise(
            name: name, category: "Strength", muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true,
            sides: "both", offersAssistance: false, fields: fields, restSeconds: nil, photo: photo.map(Self.photo)
        )
    }

    static func catalogExercise(_ name: String) -> SyncDocument.CatalogExercise {
        SyncDocument.CatalogExercise(
            name: name, category: "Strength", muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true,
            sides: "both", offersAssistance: false, fields: weightAndReps
        )
    }

    /// A photo named by one letter, for a hash.
    static func photo(_ letter: String) -> SyncDocument.Photo {
        SyncDocument.Photo(hash: String(repeating: letter, count: 64), framing: nil)
    }

    static func machine(_ name: String, photo: String? = nil) -> SyncDocument.Machine {
        SyncDocument.Machine(name: name, photo: photo.map(Self.photo))
    }

    static func gym(_ name: String, _ machines: [SyncID] = []) -> SyncDocument.Gym {
        SyncDocument.Gym(name: name, machines: machines.sorted())
    }

    /// An entry with one set done: 60 by 8, or what `values` says, by field key.
    static func entry(
        _ number: Int, _ exercise: ExerciseRef, name: String? = nil, machine: SyncID? = nil,
        values: [(key: String, label: String, type: String, number: Double)] = [("weight", "Weight", "weight", 60), ("reps", "Reps", "reps", 8)]
    ) -> SyncDocument.Entry {
        let set = SyncDocument.LoggedSet(
            id: SyncID(UUID(uuidString: String(format: "f%07x-0000-4000-8000-000000000001", number))!),
            side: "both", effort: nil, supersetPosition: nil, sideOrder: nil, done: true, doneAt: at(-60), timing: nil,
            values: values.map { SyncDocument.Value(key: $0.key, label: $0.label, type: $0.type, text: nil, number: $0.number) }
        )
        return SyncDocument.Entry(
            id: id("f", number), exercise: exercise, name: name, notes: "", instructions: "", mode: "bilateral",
            assistance: "unassisted", effortScale: "off", superset: nil, machine: machine, startSide: nil, sets: [set]
        )
    }

    static func workout(_ name: String, notes: String = "", gym: SyncID? = nil, _ entries: [SyncDocument.Entry] = []) -> SyncDocument.Workout {
        SyncDocument.Workout(name: name, date: at(-90), notes: notes, durationSeconds: 3600, gym: gym, healthImport: nil, exercises: entries)
    }

    static func template(_ name: String, deletedAt: Date? = nil, _ entries: [SyncDocument.Entry] = []) -> SyncDocument.Template {
        SyncDocument.Template(name: name, notes: "", gym: nil, plannedFor: nil, deletedAt: deletedAt, exercises: entries)
    }

    static func energy(_ active: Int) -> SyncDocument.Measurements {
        SyncDocument.Measurements(heartRate: nil, energy: BurnedEnergy(active: active, resting: 80))
    }

    /// A document with the catalog every case begins with, then `base`; and
    /// the two sides, each the base with what that side did.
    static func make(
        _ name: String, swaps: Bool = true,
        base: @MainActor (inout SyncDocument) -> Void,
        own: @MainActor (inout SyncDocument) -> Void = { _ in },
        server: @MainActor (inout SyncDocument) -> Void = { _ in }
    ) -> Case {
        var document = SyncDocument()
        document.catalog = SyncDocument.Catalog(writtenByBuild: 36, exercises: [
            "back-squat": catalogExercise("Back Squat"),
            "pull-up": catalogExercise("Pull-Up"),
        ])
        base(&document)
        var (mine, theirs) = (document, document)
        own(&mine)
        server(&theirs)
        return Case(name: name, base: document, own: mine, server: theirs, swaps: swaps)
    }

    // MARK: The cases

    static let all: [Case] = plain + deletions + redirects + names + catalog + references + shelf + oddities

    /// One exercise, one workout with it, one template: where most cases begin.
    static func small(_ document: inout SyncDocument) {
        document.put(e(1), exercise("Sled Push"), at: 0)
        document.put(d(1), workout("Legs", [entry(1, .own(e(1)))]), at: 0)
        document.put(d(2), workout("Pull", [entry(2, .catalog("pull-up"), name: "Pull-Up")]), at: 0)
        document.put(t(1), template("Legs"), at: 0)
        document.order([t(1)], at: 0)
    }

    static let plain: [Case] = [
        make("nothing changed", base: small),
        make("only the server changed", base: { document in
            small(&document)
            document.put(e(2), exercise("Dead Hang"), at: 0)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(10)
            server.put(t(2), template("Core"), at: 11)
            server.order([t(2), t(1)], at: 11)
            server.remove(exercise: e(2))
            server.put(a(1), machine("Cable Tower"), at: 12)
        }),
        make("only this device changed", base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(10)
            own.put(d(3), workout("Core"), at: 11)
            own.remove(template: t(1))
            own.order([], at: 12)
        }),
        make("different records changed on both sides", base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(10)
        }, server: { server in
            server.workouts[d(2)]?.notes = "Changed on the web."
            server.stamps.workouts[d(2)] = at(5)
            server.exercises[e(1)]?.name = "Sled Push, Heavy"
            server.stamps.exercises[e(1)] = at(6)
        }),
        make("the same workout changed on both sides, this device later", base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(20)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(10)
        }),
        make("the same workout changed on both sides, the server later", base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(10)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(20)
        }),
        make("the same workout changed on both sides at the same moment", swaps: false, base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(10)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(10)
        }),
        make("both sides made the same change", swaps: false, base: small, own: { own in
            own.workouts[d(1)]?.notes = "Felt heavy."
            own.stamps.workouts[d(1)] = at(20)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Felt heavy."
            server.stamps.workouts[d(1)] = at(10)
        }),
        make("both sides made a template under one id, each its own way", base: small, own: { own in
            own.put(t(2), template("Core, short"), at: 20)
            own.order([t(2), t(1)], at: 20)
        }, server: { server in
            server.put(t(2), template("Core, long"), at: 10)
            server.order([t(2), t(1)], at: 10)
        }),
        make("a catalog setting set on both sides", base: small, own: { own in
            own.put("back-squat", SyncDocument.CatalogSetting(restSeconds: 90, photo: nil), at: 10)
        }, server: { server in
            server.put("back-squat", SyncDocument.CatalogSetting(restSeconds: 120, photo: nil), at: 20)
            server.put("pull-up", SyncDocument.CatalogSetting(restSeconds: 60, photo: nil), at: 20)
        }),
        make("what was measured goes its own way", base: { document in
            small(&document)
            document.put(d(1), energy(300), at: 0)
        }, own: { own in
            own.put(d(1), energy(320), at: 10)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(5)
        }),
    ]

    static let deletions: [Case] = [
        make("deleted here, changed there", base: small, own: { own in
            own.remove(workout: d(1))
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(10)
        }),
        make("changed here, deleted there", base: small, own: { own in
            own.workouts[d(1)]?.notes = "Changed here."
            own.stamps.workouts[d(1)] = at(10)
        }, server: { server in
            server.remove(workout: d(1))
        }),
        make("deleted on both sides", base: small, own: { own in
            own.remove(workout: d(1))
        }, server: { server in
            server.remove(workout: d(1))
        }),
        make("a workout deleted there takes what was measured here with it", base: { document in
            small(&document)
            document.put(d(1), energy(300), at: 0)
        }, own: { own in
            own.put(d(1), energy(320), at: 10)
        }, server: { server in
            server.remove(workout: d(1))
            server.remove(measurements: d(1))
        }),
    ]

    /// Two own exercises with what was logged with the second one.
    static func twoExercises(_ document: inout SyncDocument) {
        document.put(e(1), exercise("Sled Push"), at: 0)
        document.put(e(2), exercise("Sled Drive"), at: 0)
        document.put(d(1), workout("Legs", [entry(1, .own(e(2)))]), at: 0)
        document.put(d(2), workout("Legs", [entry(2, .own(e(2)))]), at: 0)
        document.put(t(1), template("Legs", [entry(3, .own(e(2)))]), at: 0)
        document.order([t(1)], at: 0)
    }

    static let sameFields = [SyncDocument.FieldMove(from: "weight", to: "weight"), SyncDocument.FieldMove(from: "reps", to: "reps")]

    static let redirects: [Case] = [
        // The merge here touched every workout with the exercise; the change
        // on the web is the only one a person made to the first of them.
        make("an exercise merged here while the web changed a workout with it", base: twoExercises, own: { own in
            own.remove(exercise: e(2))
            own.redirects.exercises[e(2)] = SyncDocument.ExerciseRedirect(into: .own(e(1)), fields: sameFields)
            own.put(d(1), workout("Legs", [entry(1, .own(e(1)))]), at: 10)
            own.put(d(2), workout("Legs", [entry(2, .own(e(1)))]), at: 10)
            own.put(t(1), template("Legs", [entry(3, .own(e(1)))]), at: 10)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(5)
            server.templates[t(1)]?.notes = "Changed on the web."
            server.stamps.templates[t(1)] = at(5)
            server.exercises[e(2)]?.name = "Sled Drive, Low"
            server.stamps.exercises[e(2)] = at(6)
        }),
        make("redirects in a chain", base: { document in
            document.put(e(1), exercise("Sled Push"), at: 0)
            document.put(e(2), exercise("Sled Drive"), at: 0)
            document.put(e(3), exercise("Sled"), at: 0)
            document.put(d(1), workout("Legs", [entry(1, .own(e(1)))]), at: 0)
        }, own: { own in
            own.remove(exercise: e(1))
            own.redirects.exercises[e(1)] = SyncDocument.ExerciseRedirect(into: .own(e(2)), fields: sameFields)
            own.put(d(1), workout("Legs", [entry(1, .own(e(2)))]), at: 10)
        }, server: { server in
            server.remove(exercise: e(2))
            server.redirects.exercises[e(2)] = SyncDocument.ExerciseRedirect(into: .own(e(3)), fields: sameFields)
        }),
        make("an exercise that went into a catalog exercise", base: twoExercises, own: { own in
            // The catalog took "Sled Drive" over under a key of its own.
            own.catalog.writtenByBuild = 37
            own.catalog.exercises["sled-drive"] = catalogExercise("Sled Drive")
            own.remove(exercise: e(2))
            own.redirects.exercises[e(2)] = SyncDocument.ExerciseRedirect(into: .catalog("sled-drive"), fields: sameFields)
            own.put(d(1), workout("Legs", [entry(1, .catalog("sled-drive"), name: "Sled Drive")]), at: 10)
            own.put(d(2), workout("Legs", [entry(2, .catalog("sled-drive"), name: "Sled Drive")]), at: 10)
            own.put(t(1), template("Legs", [entry(3, .catalog("sled-drive"), name: "Sled Drive")]), at: 10)
        }, server: { server in
            server.workouts[d(2)]?.notes = "Changed on the web."
            server.stamps.workouts[d(2)] = at(5)
        }),
        make("a redirect that leads back", base: twoExercises, own: { own in
            own.redirects.exercises[e(1)] = SyncDocument.ExerciseRedirect(into: .own(e(2)), fields: sameFields)
        }, server: { server in
            server.redirects.exercises[e(2)] = SyncDocument.ExerciseRedirect(into: .own(e(1)), fields: sameFields)
        }),
    ]

    static let hold = [SyncDocument.Field(key: "f_1a2b3c4d", label: "Hold", type: "time")]

    static let names: [Case] = [
        make("two gyms of one name", base: { document in
            small(&document)
            document.put(a(1), machine("Cable Tower"), at: 0)
            document.put(a(2), machine("Leg Press"), at: 0)
        }, own: { own in
            own.put(c(2), gym("Garage", [a(1)]), at: 10)
            own.put(d(3), workout("Core", gym: c(2)), at: 10)
        }, server: { server in
            server.put(c(1), gym("garage ", [a(2)]), at: 5)
            server.put(d(4), workout("Push", gym: c(1)), at: 5)
        }),
        make("two machines of one name", base: { document in
            small(&document)
            document.put(c(1), gym("Garage"), at: 0)
        }, own: { own in
            own.put(a(2), machine("Leg Press", photo: "b"), at: 10)
            own.put(c(1), gym("Garage", [a(2)]), at: 10)
            own.put(d(3), workout("Legs", gym: c(1), [entry(4, .catalog("back-squat"), name: "Back Squat", machine: a(2))]), at: 10)
        }, server: { server in
            server.put(a(1), machine("Leg Press"), at: 5)
        }),
        make("two exercises of one name that log the same", base: small, own: { own in
            own.put(e(3), exercise("Dead Hang", fields: hold, photo: "c"), at: 10)
            own.put(d(3), workout("Core", [entry(4, .own(e(3)), values: [("f_1a2b3c4d", "Hold", "time", 45)])]), at: 10)
        }, server: { server in
            server.put(e(2), exercise("dead hang", fields: [SyncDocument.Field(key: "f_9e8d7c6b", label: "Hold", type: "time")]), at: 5)
        }),
        make("two exercises of one name that log different things", base: small, own: { own in
            own.put(e(3), exercise("Dead Hang", fields: hold), at: 10)
            own.put(d(3), workout("Core", [entry(4, .own(e(3)), values: [("f_1a2b3c4d", "Hold", "time", 45)])]), at: 10)
        }, server: { server in
            server.put(e(2), exercise("Dead Hang"), at: 5)
        }),
    ]

    static let catalog: [Case] = [
        // This device runs the newer app: its catalog renamed an exercise,
        // and its store says the new name on every entry.
        make("the catalog of the newer app stands", base: { document in
            small(&document)
            document.put(d(3), workout("Pull", [entry(4, .catalog("pull-up"), name: "Pull-Up")]), at: 0)
        }, own: { own in
            own.catalog.writtenByBuild = 37
            own.catalog.exercises["pull-up"] = catalogExercise("Pull-Up, Wide")
            own.put(d(2), workout("Pull", [entry(2, .catalog("pull-up"), name: "Pull-Up, Wide")]), at: 10)
            own.put(d(3), workout("Pull", [entry(4, .catalog("pull-up"), name: "Pull-Up, Wide")]), at: 10)
        }, server: { server in
            server.workouts[d(3)]?.notes = "Changed on the web."
            server.stamps.workouts[d(3)] = at(5)
        }),
        // The newer catalog let "Pull-Up" go; this device made it the user's
        // own. The web still has the entry under the key.
        make("an entry whose catalog exercise was let go", base: small, own: { own in
            own.catalog.writtenByBuild = 37
            own.catalog.exercises["pull-up"] = nil
            own.put(e(5), exercise("Pull-Up"), at: 10)
            own.put(d(2), workout("Pull", [entry(2, .own(e(5)))]), at: 10)
        }, server: { server in
            server.workouts[d(2)]?.notes = "Changed on the web."
            server.stamps.workouts[d(2)] = at(5)
        }),
    ]

    static let references: [Case] = [
        make("an entry of an exercise deleted elsewhere keeps its name", base: { document in
            document.put(e(1), exercise("Sled Push"), at: 0)
        }, own: { own in
            own.put(d(1), workout("Legs", [entry(1, .own(e(1)))]), at: 10)
        }, server: { server in
            server.remove(exercise: e(1))
        }),
        // The web deleted the exercise, and so wrote its name onto the entry;
        // this device changed the exercise, which keeps it.
        make("an exercise kept despite its deletion says the name of its entries again", base: { document in
            document.put(e(1), exercise("Sled Push"), at: 0)
            document.put(d(1), workout("Legs", [entry(1, .own(e(1)))]), at: 0)
        }, own: { own in
            own.exercises[e(1)]?.restSeconds = 90
            own.stamps.exercises[e(1)] = at(10)
        }, server: { server in
            server.remove(exercise: e(1))
            server.put(d(1), workout("Legs", [entry(1, .own(e(1)), name: "Sled Push")]), at: 5)
        }),
        make("a gym and a machine deleted elsewhere leave the workout", base: { document in
            small(&document)
            document.put(a(1), machine("Cable Tower"), at: 0)
            document.put(c(1), gym("Garage", [a(1)]), at: 0)
        }, own: { own in
            own.put(d(3), workout("Core", gym: c(1), [entry(4, .own(e(1)), machine: a(1))]), at: 10)
        }, server: { server in
            server.remove(gym: c(1))
            server.remove(machine: a(1))
        }),
    ]

    static func threeTemplates(_ document: inout SyncDocument) {
        document.put(t(1), template("Legs"), at: 0)
        document.put(t(2), template("Pull"), at: 0)
        document.put(t(3), template("Push"), at: 0)
        document.order([t(1), t(2), t(3)], at: 0)
    }

    static let shelf: [Case] = [
        make("a new template stands first on a shelf sorted elsewhere", base: threeTemplates, own: { own in
            own.put(t(4), template("Core"), at: 10)
            own.order([t(4), t(1), t(2), t(3)], at: 10)
        }, server: { server in
            server.order([t(3), t(2), t(1)], at: 20)
        }),
        make("the shelf lists nothing deleted and nothing twice", base: threeTemplates, own: { own in
            own.put(t(2), template("Pull", deletedAt: at(10)), at: 10)
            own.order([t(1), t(3)], at: 10)
        }, server: { server in
            server.order([t(3), t(2), t(1), t(3)], at: 20)
        }),
        make("the shelf sorted on both sides", base: threeTemplates, own: { own in
            own.order([t(2), t(1), t(3)], at: 20)
        }, server: { server in
            server.order([t(3), t(2), t(1)], at: 10)
        }),
    ]
}

extension DocumentMergeCases {
    /// What the merge does and should not.
    static let oddities: [Case] = [
        // A new title for a field is written onto every value logged under
        // it, so every workout with the exercise is changed and stamped.
        make("a field retitled here rewrites its workouts", base: { document in
            document.put(e(1), exercise("Dead Hang", fields: hold), at: 0)
            document.put(d(1), workout("Core", [entry(1, .own(e(1)), values: [("f_1a2b3c4d", "Hold", "time", 45)])]), at: 0)
        }, own: { own in
            own.put(e(1), exercise("Dead Hang", fields: [SyncDocument.Field(key: "f_1a2b3c4d", label: "Time", type: "time")]), at: 10)
            own.put(d(1), workout("Core", [entry(1, .own(e(1)), values: [("f_1a2b3c4d", "Time", "time", 45)])]), at: 10)
        }, server: { server in
            server.workouts[d(1)]?.notes = "Changed on the web."
            server.stamps.workouts[d(1)] = at(5)
        }),
        // This device has marked the write it is about to send; the server
        // knows of an earlier one, and of another device's.
        make("who wrote is the servers to say", swaps: false, base: { document in
            small(&document)
            document.writes = [id("1", 1): id("2", 1)]
        }, own: { own in
            own.writes = [id("1", 1): id("2", 3)]
            own.put(a(1), machine("Cable Tower"), at: 12)
        }, server: { server in
            server.writes = [id("1", 1): id("2", 1), id("1", 2): id("2", 2)]
        }),
    ]
}

/// Records put into a document with their stamp, and taken out with it.
@MainActor
extension SyncDocument {
    mutating func put(_ id: SyncID, _ record: Exercise, at minute: Int) {
        exercises[id] = record
        stamps.exercises[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ id: SyncID, _ record: Machine, at minute: Int) {
        machines[id] = record
        stamps.machines[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ id: SyncID, _ record: Gym, at minute: Int) {
        gyms[id] = record
        stamps.gyms[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ id: SyncID, _ record: Template, at minute: Int) {
        templates[id] = record
        stamps.templates[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ id: SyncID, _ record: Workout, at minute: Int) {
        workouts[id] = record
        stamps.workouts[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ id: SyncID, _ record: Measurements, at minute: Int) {
        measurements[id] = record
        stamps.measurements[id] = DocumentMergeCases.at(minute)
    }

    mutating func put(_ key: String, _ record: CatalogSetting, at minute: Int) {
        catalogSettings[key] = record
        stamps.catalogSettings[key] = DocumentMergeCases.at(minute)
    }

    mutating func order(_ ids: [SyncID], at minute: Int) {
        templateOrder = ids
        stamps.templateOrder = DocumentMergeCases.at(minute)
    }

    mutating func remove(exercise id: SyncID) {
        exercises[id] = nil
        stamps.exercises[id] = nil
    }

    mutating func remove(machine id: SyncID) {
        machines[id] = nil
        stamps.machines[id] = nil
    }

    mutating func remove(gym id: SyncID) {
        gyms[id] = nil
        stamps.gyms[id] = nil
    }

    mutating func remove(template id: SyncID) {
        templates[id] = nil
        stamps.templates[id] = nil
    }

    mutating func remove(workout id: SyncID) {
        workouts[id] = nil
        stamps.workouts[id] = nil
    }

    mutating func remove(measurements id: SyncID) {
        measurements[id] = nil
        stamps.measurements[id] = nil
    }
}
