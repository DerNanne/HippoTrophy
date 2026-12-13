import Foundation
import Testing
@testable import HippoTrophy

/// What the inbox comes to, without a store: which file applies, which waits
/// in the web app, and the templates after.
struct InboxPlannerTests {
    private func template(_ name: String, id: UUID = UUID(), notes: String = "") -> SyncTemplate {
        SyncTemplate(id: id, name: name, notes: notes, deletedAt: nil, plannedFor: nil, gym: nil, exercises: [
            SyncEntry(
                exercise: "Back Squat", catalogKey: "back-squat", notes: "", instructions: "", mode: "bilateral",
                assistance: "unassisted", effortScale: "off", supersetGroup: nil, machine: nil, startSide: nil,
                sets: [SyncSet(side: "both", effort: nil, supersetPosition: nil, sideOrder: nil, done: false, values: [
                    SyncValue(key: "weight", label: "Weight", type: "weight", text: nil, number: 100),
                    SyncValue(key: "reps", label: "Reps", type: "reps", text: nil, number: 5),
                ])]
            ),
        ])
    }

    private func file(_ name: String, _ operations: SyncOperation...) -> InboxPlanner.File {
        InboxPlanner.File(name: name, content: .success(InboxFile(syncFormat: SyncFormat.current, createdAt: .now, operations: operations)))
    }

    private let legs = SyncTemplate(id: UUID(), name: "Legs", notes: "", deletedAt: nil, plannedFor: nil, gym: nil, exercises: [])

    @Test func aNewTemplateStandsFirst() {
        let state = InboxState(templates: [legs])
        let push = template("Push")
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: push, base: nil))], on: state)
        #expect(plan.outcomes.map(\.outcome) == [.apply([.added("Push")])])
        #expect(plan.result.order == [push.id, legs.id])
        #expect(plan.result.templates[push.id] == push)
    }

    @Test func aChangeAppliesWhileTheTemplateIsAsTheWebAppSawIt() {
        let push = template("Push")
        var changed = push
        changed.notes = "Slow negatives"
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: changed, base: push))], on: InboxState(templates: [legs, push]))
        #expect(plan.outcomes.map(\.outcome) == [.apply([.changed("Push")])])
        #expect(plan.result.templates[push.id]?.notes == "Slow negatives")
        #expect(plan.result.order == [legs.id, push.id])
    }

    @Test func aChangeWaitsWhenTheTemplateChangedHere() {
        let push = template("Push")
        var here = push
        here.name = "Push A"
        var web = push
        web.notes = "Slow negatives"
        let state = InboxState(templates: [here])
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: web, base: push))], on: state)
        #expect(plan.outcomes.map(\.outcome) == [.conflict(.changedHere("Push A"))])
        #expect(plan.result == state)
    }

    @Test func aChangeWaitsWhenTheTemplateWasDeletedHere() {
        let push = template("Push")
        var web = push
        web.notes = "Slow negatives"
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: web, base: push))], on: InboxState(templates: [legs]))
        #expect(plan.outcomes.map(\.outcome) == [.conflict(.deletedHere("Push"))])
    }

    /// Back on the shelf a planned workout has a new day, and that is still only
    /// restoring it.
    @Test func restoringAPlannedWorkoutOnANewDaySaysRestored() {
        var deleted = template("Legs")
        deleted.deletedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        deleted.plannedFor = Date(timeIntervalSinceReferenceDate: 799_000_000)
        var back = deleted
        back.deletedAt = nil
        back.plannedFor = Date(timeIntervalSinceReferenceDate: 800_100_000)
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: back, base: deleted))], on: InboxState(templates: [deleted]))
        #expect(plan.changes == [.restored("Legs")])
    }

    @Test func deletingAndRestoringSayThemselves() {
        let push = template("Push")
        var deleted = push
        deleted.deletedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: deleted, base: push))], on: InboxState(templates: [push]))
        #expect(plan.changes == [.trashed("Push")])
        var back = deleted
        back.deletedAt = nil
        #expect(InboxPlanner.plan([file("2.json", .putTemplate(template: back, base: deleted))], on: plan.result).changes == [.restored("Push")])
    }

    @Test func deletesOnlyWhatTheWebAppSaw() {
        let push = template("Push")
        let plan = InboxPlanner.plan([file("1.json", .deleteTemplate(id: push.id, base: push))], on: InboxState(templates: [legs, push]))
        #expect(plan.changes == [.deleted("Push")])
        #expect(plan.result.order == [legs.id])

        var here = push
        here.notes = "Changed on the phone"
        let refused = InboxPlanner.plan([file("1.json", .deleteTemplate(id: push.id, base: push))], on: InboxState(templates: [here]))
        #expect(refused.conflicts == [.changedHere("Push")])
        #expect(refused.result.templates[push.id] != nil)
    }

    @Test func deletingWhatIsGoneAlreadyChangesNothing() {
        let push = template("Push")
        let plan = InboxPlanner.plan([file("1.json", .deleteTemplate(id: push.id, base: push))], on: InboxState(templates: [legs]))
        #expect(plan.outcomes.map(\.outcome) == [.apply([])])
    }

    @Test func theOrderFromTheWebAppLeavesTemplatesMadeHereInFront() {
        let a = template("A"), b = template("B"), new = template("New here")
        let state = InboxState(templates: [new, a, b])
        let plan = InboxPlanner.plan([file("1.json", .orderTemplates(ids: [b.id, a.id, UUID()]))], on: state)
        #expect(plan.result.order == [new.id, b.id, a.id])
        #expect(plan.changes == [.reordered])
    }

    @Test func aFileTakenTwiceChangesNothingTheSecondTime() {
        let push = template("Push")
        var changed = push
        changed.notes = "Slow negatives"
        let files = [
            file("1.json", .putTemplate(template: push, base: nil), .putTemplate(template: changed, base: push)),
        ]
        let once = InboxPlanner.plan(files, on: InboxState())
        let twice = InboxPlanner.plan(files, on: once.result)
        #expect(twice.result == once.result)
        #expect(twice.changes.isEmpty)
    }

    @Test func aFileAppliesWholeOrNotAtAll() {
        let push = template("Push")
        let other = template("Other")
        var stale = other
        stale.notes = "As the web app saw it"
        let plan = InboxPlanner.plan(
            [file("1.json", .putTemplate(template: push, base: nil), .deleteTemplate(id: other.id, base: stale))],
            on: InboxState(templates: [other])
        )
        #expect(plan.conflicts == [.changedHere("Other")])
        #expect(plan.result.templates[push.id] == nil)
    }

    @Test func aLaterFileBuildsOnAnEarlierOne() {
        let push = template("Push")
        var changed = push
        changed.notes = "Second save"
        let plan = InboxPlanner.plan(
            [file("2.json", .putTemplate(template: changed, base: push)), file("1.json", .putTemplate(template: push, base: nil))],
            on: InboxState()
        )
        #expect(plan.outcomes.map(\.name) == ["1.json", "2.json"])
        #expect(plan.changes == [.added("Push"), .changed("Push")])
    }

    @Test func leavesWhatItCannotReadAndSaysWhatIsNewer() {
        let plan = InboxPlanner.plan([
            InboxPlanner.File(name: "1.json", content: .failure(.tooNew(2))),
            InboxPlanner.File(name: "2.json", content: .failure(.unreadable)),
        ], on: InboxState(templates: [legs]))
        #expect(plan.outcomes.map(\.outcome) == [.tooNew(2), .unreadable])
        #expect(plan.result == InboxState(templates: [legs]))
    }

    @Test func comparesDatesToTheSecondAsTheFileHasThem() {
        var here = template("Variant")
        here.plannedFor = Date(timeIntervalSinceReferenceDate: 800_000_000.4)
        var web = here
        web.plannedFor = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var changed = web
        changed.notes = "Lighter today"
        let plan = InboxPlanner.plan([file("1.json", .putTemplate(template: changed, base: web))], on: InboxState(templates: [here]))
        #expect(plan.changes == [.changed("Variant")])
    }
}

/// The same rules for trained workouts: a change applies while the workout
/// is as the web app saw it, and is named by name and day.
struct InboxPlannerWorkoutTests {
    private let day = Date(timeIntervalSinceReferenceDate: 815_000_000)

    private func workout(_ name: String, notes: String = "") -> SyncWorkout {
        SyncWorkout(id: UUID(), name: name, date: day, notes: notes, durationSeconds: 3600, gym: nil, exercises: [])
    }

    private func file(_ name: String, _ operations: SyncOperation...) -> InboxPlanner.File {
        InboxPlanner.File(name: name, content: .success(InboxFile(syncFormat: SyncFormat.current, createdAt: .now, operations: operations)))
    }

    @Test func aWorkoutLoggedInTheWebAppIsAdded() {
        let push = workout("Push")
        let plan = InboxPlanner.plan([file("1.json", .putWorkout(workout: push, base: nil))], on: InboxState())
        #expect(plan.changes == [.workoutAdded("Push", day)])
        #expect(plan.result.workouts[push.id] == push)
        #expect(plan.result.order.isEmpty)
    }

    @Test func aChangeAppliesWhileTheWorkoutIsAsTheWebAppSawIt() {
        let push = workout("Push")
        var changed = push
        changed.notes = "Shoulder fine"
        let plan = InboxPlanner.plan([file("1.json", .putWorkout(workout: changed, base: push))], on: InboxState(workouts: [push]))
        #expect(plan.changes == [.workoutChanged("Push", day)])
        #expect(plan.result.workouts[push.id]?.notes == "Shoulder fine")
    }

    @Test func aChangeWaitsWhenTheWorkoutChangedOrWentHere() {
        let push = workout("Push")
        var web = push
        web.notes = "Web"
        let changedHere = InboxPlanner.plan([file("1.json", .putWorkout(workout: web, base: push))], on: InboxState(workouts: [workout("Other"), { var w = push; w.notes = "Phone"; return w }()]))
        #expect(changedHere.conflicts == [.workoutChangedHere("Push", day)])
        let goneHere = InboxPlanner.plan([file("1.json", .putWorkout(workout: web, base: push))], on: InboxState())
        #expect(goneHere.conflicts == [.workoutDeletedHere("Push", day)])
    }

    @Test func deletesOnlyWhatTheWebAppSaw() {
        let push = workout("Push")
        let plan = InboxPlanner.plan([file("1.json", .deleteWorkout(id: push.id, base: push))], on: InboxState(workouts: [push]))
        #expect(plan.changes == [.workoutDeleted("Push", day)])
        #expect(plan.result.workouts.isEmpty)
        var here = push
        here.name = "Push A"
        #expect(InboxPlanner.plan([file("1.json", .deleteWorkout(id: push.id, base: push))], on: InboxState(workouts: [here])).conflicts
            == [.workoutChangedHere("Push A", day)])
        #expect(InboxPlanner.plan([file("1.json", .deleteWorkout(id: push.id, base: push))], on: InboxState()).changes.isEmpty)
    }

    @Test func comparesTheDateToTheSecondAsTheFileHasIt() {
        var here = workout("Push")
        here.date = Date(timeIntervalSinceReferenceDate: 815_000_000.4)
        var web = here
        web.date = Date(timeIntervalSinceReferenceDate: 815_000_000)
        var changed = web
        changed.notes = "n"
        #expect(InboxPlanner.plan([file("1.json", .putWorkout(workout: changed, base: web))], on: InboxState(workouts: [here])).changes.count == 1)
    }

    @Test func aWorkoutWithoutANameIsNamedByItsDay() {
        #expect(workoutLabel("  ", day).hasPrefix("the workout of "))
        #expect(workoutLabel("Push", day).hasPrefix("Push of "))
    }
}

/// Own exercises: found by name, renamed with their entries, and how they
/// log their sets left alone while something is logged with them.
struct InboxPlannerExerciseTests {
    private func exercise(_ name: String, category: String = "Strength", tracksSets: Bool = true) -> SyncExercise {
        SyncExercise(
            name: name, category: category, muscleGroupNames: ["chest"], secondaryMuscleGroupNames: [],
            tracksSets: tracksSets, sides: "both", offersAssistance: false,
            fields: [SyncField(key: "weight", label: "Weight", type: "weight"), SyncField(key: "reps", label: "Reps", type: "reps")],
            restSeconds: nil
        )
    }

    private func file(_ operations: SyncOperation...) -> InboxPlanner.File {
        InboxPlanner.File(name: "1.json", content: .success(InboxFile(syncFormat: SyncFormat.current, createdAt: .now, operations: operations)))
    }

    private func workout(with name: String) -> SyncWorkout {
        SyncWorkout(id: UUID(), name: "Push", date: .now, notes: "", durationSeconds: nil, gym: nil, exercises: [
            SyncEntry(exercise: name, catalogKey: nil, notes: "", instructions: "", mode: "bilateral", assistance: "unassisted",
                      effortScale: "off", supersetGroup: nil, machine: nil, startSide: nil, sets: []),
        ])
    }

    @Test func aNewOneIsAddedUnlessTheNameIsTaken() {
        let press = exercise("Floor Press")
        let added = InboxPlanner.plan([file(.putExercise(exercise: press, base: nil))], on: InboxState())
        #expect(added.changes == [.exerciseAdded("Floor Press")])
        #expect(Array(added.result.exercises.values) == [press])
        let taken = InboxPlanner.plan([file(.putExercise(exercise: exercise("floor press", category: "Cardio"), base: nil))], on: added.result)
        #expect(taken.conflicts == [.exerciseNameTaken("floor press")])
        #expect(InboxPlanner.plan([file(.putExercise(exercise: press, base: nil))], on: added.result).changes.isEmpty)
    }

    @Test func aRenameReachesItsEntries() {
        let id = UUID()
        let press = exercise("Floor Press")
        var renamed = press
        renamed.name = "Floor Press (Dumbbell)"
        let state = InboxState(workouts: [workout(with: "floor press")], exercises: [id: press])
        let plan = InboxPlanner.plan([file(.putExercise(exercise: renamed, base: press))], on: state)
        #expect(plan.changes == [.exerciseChanged("Floor Press (Dumbbell)")])
        #expect(plan.result.exercises[id]?.name == "Floor Press (Dumbbell)")
        #expect(plan.result.workouts.values.first?.exercises.first?.exercise == "Floor Press (Dumbbell)")
        // Taken a second time, it finds the new name and changes nothing.
        #expect(InboxPlanner.plan([file(.putExercise(exercise: renamed, base: press))], on: plan.result).changes.isEmpty)
    }

    @Test func aRenameOntoAnotherOwnExerciseWaits() {
        let press = exercise("Floor Press")
        var renamed = press
        renamed.name = "Dip"
        let plan = InboxPlanner.plan([file(.putExercise(exercise: renamed, base: press))], on: InboxState(exercises: [UUID(): press, UUID(): exercise("Dip")]))
        #expect(plan.conflicts == [.exerciseNameTaken("Dip")])
    }

    @Test func howItLogsChangesOnlyWhileNothingIsLogged() {
        let press = exercise("Floor Press")
        let once = exercise("Floor Press", tracksSets: false)
        let free = InboxPlanner.plan([file(.putExercise(exercise: once, base: press))], on: InboxState(exercises: [UUID(): press]))
        #expect(free.changes == [.exerciseChanged("Floor Press")])
        let used = InboxState(workouts: [workout(with: "Floor Press")], exercises: [UUID(): press])
        #expect(InboxPlanner.plan([file(.putExercise(exercise: once, base: press))], on: used).conflicts == [.exerciseInUse("Floor Press")])
        // Category, muscles and rest are free all the same.
        var refiled = press
        refiled.category = "Isometrics"
        refiled.restSeconds = 90
        #expect(InboxPlanner.plan([file(.putExercise(exercise: refiled, base: press))], on: used).changes == [.exerciseChanged("Floor Press")])
    }

    @Test func changesAndDeletesOnlyWhatTheWebAppSaw() {
        let press = exercise("Floor Press")
        var here = press
        here.muscleGroupNames = ["triceps"]
        var web = press
        web.restSeconds = 60
        let state = InboxState(exercises: [UUID(): here])
        #expect(InboxPlanner.plan([file(.putExercise(exercise: web, base: press))], on: state).conflicts == [.exerciseChangedHere("Floor Press")])
        #expect(InboxPlanner.plan([file(.deleteExercise(base: press))], on: state).conflicts == [.exerciseChangedHere("Floor Press")])
        #expect(InboxPlanner.plan([file(.putExercise(exercise: web, base: press))], on: InboxState()).conflicts == [.exerciseDeletedHere("Floor Press")])
        let deleted = InboxPlanner.plan([file(.deleteExercise(base: here))], on: state)
        #expect(deleted.changes == [.exerciseDeleted("Floor Press")])
        #expect(deleted.result.exercises.isEmpty)
        #expect(InboxPlanner.plan([file(.deleteExercise(base: here))], on: deleted.result).changes.isEmpty)
    }
}

/// Gyms and machines: found by name, and a rename or delete reaches what
/// was trained at them.
struct InboxPlannerGymTests {
    private func file(_ operations: SyncOperation...) -> InboxPlanner.File {
        InboxPlanner.File(name: "1.json", content: .success(InboxFile(syncFormat: SyncFormat.current, createdAt: .now, operations: operations)))
    }

    private func workout(gym: String?, machine: String?) -> SyncWorkout {
        SyncWorkout(id: UUID(), name: "Push", date: .now, notes: "", durationSeconds: nil, gym: gym, exercises: [
            SyncEntry(exercise: "Bench", catalogKey: nil, notes: "", instructions: "", mode: "bilateral", assistance: "unassisted",
                      effortScale: "off", supersetGroup: nil, machine: machine, startSide: nil, sets: []),
        ])
    }

    private let rack = SyncMachine(name: "Rack")
    private let press = SyncMachine(name: "Chest Press")

    @Test func aGymIsAddedWithMachinesThatAreHere() {
        let state = InboxState(machines: [UUID(): rack])
        let home = SyncGym(name: "Home", machines: ["Rack"])
        #expect(InboxPlanner.plan([file(.putGym(gym: home, base: nil))], on: state).changes == [.gymAdded("Home")])
        let elsewhere = SyncGym(name: "Home", machines: ["Rower"])
        #expect(InboxPlanner.plan([file(.putGym(gym: elsewhere, base: nil))], on: state).conflicts == [.machineDeletedHere("Rower")])
    }

    @Test func machinesInAnotherOrderAreTheSame() {
        #expect(SyncGym(name: "Home", machines: ["Rack", "chest press"]) == SyncGym(name: "Home", machines: ["Chest Press", "Rack"]))
    }

    @Test func renamingAGymReachesWhatWasTrainedThere() {
        let home = SyncGym(name: "Home", machines: [])
        var garage = home
        garage.name = "Garage"
        let plan = InboxPlanner.plan([file(.putGym(gym: garage, base: home))], on: InboxState(workouts: [workout(gym: "home", machine: nil)], gyms: [UUID(): home]))
        #expect(plan.changes == [.gymChanged("Garage")])
        #expect(plan.result.workouts.values.first?.gym == "Garage")
        let deleted = InboxPlanner.plan([file(.deleteGym(base: garage))], on: plan.result)
        #expect(deleted.result.workouts.values.first?.gym == nil)
        #expect(deleted.result.gyms.isEmpty)
    }

    @Test func renamingAMachineReachesItsEntriesAndGyms() {
        let home = SyncGym(name: "Home", machines: ["Rack"])
        let state = InboxState(workouts: [workout(gym: "Home", machine: "Rack")], gyms: [UUID(): home], machines: [UUID(): rack])
        let plan = InboxPlanner.plan([file(.putMachine(machine: SyncMachine(name: "Squat Rack"), base: rack))], on: state)
        #expect(plan.changes == [.machineChanged("Squat Rack")])
        #expect(plan.result.workouts.values.first?.exercises.first?.machine == "Squat Rack")
        #expect(plan.result.gyms.values.first?.machines == ["Squat Rack"])
        let deleted = InboxPlanner.plan([file(.deleteMachine(base: SyncMachine(name: "Squat Rack")))], on: plan.result)
        #expect(deleted.result.workouts.values.first?.exercises.first?.machine == nil)
        #expect(deleted.result.gyms.values.first?.machines == [])
    }

    @Test func namesStayOneEach() {
        let state = InboxState(gyms: [UUID(): SyncGym(name: "Home", machines: []), UUID(): SyncGym(name: "Garage", machines: [])],
                               machines: [UUID(): rack, UUID(): press])
        #expect(InboxPlanner.plan([file(.putGym(gym: SyncGym(name: "home", machines: []), base: SyncGym(name: "Garage", machines: [])))], on: state).conflicts
            == [.gymNameTaken("home")])
        #expect(InboxPlanner.plan([file(.putMachine(machine: SyncMachine(name: "Rack"), base: press))], on: state).conflicts == [.machineNameTaken("Rack")])
        #expect(InboxPlanner.plan([file(.putMachine(machine: SyncMachine(name: "Rack"), base: nil))], on: state).changes.isEmpty)
    }
}

struct InboxFileTests {
    @Test func readsWhatItWrites() throws {
        let template = SyncTemplate(id: UUID(), name: "Push", notes: "", deletedAt: nil, plannedFor: nil, gym: "Home", exercises: [])
        let file = InboxFile(syncFormat: SyncFormat.current, createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000), operations: [
            .putTemplate(template: template, base: nil),
            .deleteTemplate(id: template.id, base: template),
            .orderTemplates(ids: [template.id]),
            .putWorkout(workout: SyncWorkout(id: UUID(), name: "Legs", date: Date(timeIntervalSinceReferenceDate: 800_000_000), notes: "", durationSeconds: nil, gym: "Home", exercises: []), base: nil),
            .deleteWorkout(id: template.id, base: SyncWorkout(id: template.id, name: "", date: Date(timeIntervalSinceReferenceDate: 800_000_000), notes: "", durationSeconds: 60, gym: nil, exercises: [])),
            .putExercise(exercise: SyncExercise(name: "Floor Press", category: "", muscleGroupNames: [], secondaryMuscleGroupNames: [], tracksSets: true, sides: "one", offersAssistance: true, fields: [SyncField(key: "f1", label: "Band", type: "text")], restSeconds: 90), base: nil),
            .deleteExercise(base: SyncExercise(name: "Dip", category: "Strength", muscleGroupNames: ["triceps"], secondaryMuscleGroupNames: ["chest"], tracksSets: true, sides: "both", offersAssistance: false, fields: [], restSeconds: nil)),
            .putGym(gym: SyncGym(name: "Home", machines: ["Rack"]), base: nil),
            .deleteGym(base: SyncGym(name: "Garage", machines: [])),
            .putMachine(machine: SyncMachine(name: "Rack"), base: SyncMachine(name: "Squat Rack")),
            .deleteMachine(base: SyncMachine(name: "Rower")),
        ])
        #expect(InboxFile.read(from: try SyncFormat.encoder.encode(file)) == .success(file))
    }

    @Test func leavesANewerFormatAlone() {
        #expect(InboxFile.read(from: Data(#"{"syncFormat": 3, "createdAt": "2026-11-15T10:00:00Z", "operations": []}"#.utf8)) == .failure(.tooNew(3)))
    }

    /// A file the web app left before it was updated still counts: a template
    /// it archived is simply there, a planned workout it archived is in the
    /// trash, and everything else reads as it did.
    @Test func bringsAVersionOneFileForward() throws {
        let kept = UUID(), variant = UUID()
        func template(_ id: UUID, archived: Bool, plannedFor: String? = nil) -> String {
            let day = plannedFor.map { #", "plannedFor": "\#($0)""# } ?? ""
            return #"{"id": "\#(id.uuidString)", "name": "Push", "notes": "", "archived": \#(archived), "exercises": []\#(day)}"#
        }
        let day = "2026-11-01T00:00:00Z"
        let json = """
        {"syncFormat": 1, "createdAt": "2026-11-15T10:00:00Z", "operations": [
            {"op": "putTemplate", "template": \(template(kept, archived: true)), "base": \(template(kept, archived: false))},
            {"op": "putTemplate", "template": \(template(variant, archived: true, plannedFor: day)), "base": \(template(variant, archived: false, plannedFor: day))},
            {"op": "deleteTemplate", "id": "\(kept.uuidString)", "base": \(template(kept, archived: true))},
            {"op": "orderTemplates", "ids": ["\(kept.uuidString)"]}
        ]}
        """
        let createdAt = try #require(ISO8601DateFormatter().date(from: "2026-11-15T10:00:00Z"))
        let push = SyncTemplate(id: kept, name: "Push", notes: "", deletedAt: nil, plannedFor: nil, gym: nil, exercises: [])
        let planned = SyncTemplate(id: variant, name: "Push", notes: "", deletedAt: nil, plannedFor: ISO8601DateFormatter().date(from: day), gym: nil, exercises: [])
        var away = planned
        away.deletedAt = createdAt
        #expect(InboxFile.read(from: Data(json.utf8)) == .success(InboxFile(syncFormat: SyncFormat.current, createdAt: createdAt, operations: [
            .putTemplate(template: push, base: push),
            .putTemplate(template: away, base: planned),
            .deleteTemplate(id: kept, base: push),
            .orderTemplates(ids: [kept])
        ])))
    }

    @Test func doesNotGuessAnOperationItDoesNotKnow() {
        let json = #"{"syncFormat": 2, "createdAt": "2026-11-15T10:00:00Z", "operations": [{"op": "putWorkout"}]}"#
        #expect(InboxFile.read(from: Data(json.utf8)) == .failure(.unreadable))
        #expect(InboxFile.read(from: Data("<html>".utf8)) == .failure(.unreadable))
    }
}
