import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// The inbox in a whole run against a server in memory: what the web app left is
/// taken before the upload, written as an import writes it, and gone from
/// the inbox — or moved aside when it cannot apply.
@MainActor
struct InboxSyncTests {
    private let server = FakeWebDAV()
    private let defaults: UserDefaults
    private let context: ModelContext
    private let bench: ExerciseDefinition
    private let shelf = FakeHealth()
    private let health: HealthKeeper

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "InboxSyncTests-\(UUID().uuidString)"))
        health = HealthKeeper(shelf: shelf, defaults: defaults)
        health.start()
        context = ModelContext(try ModelContainer(
            for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ))
        bench = ExerciseDefinition.insertPlainSetsAndReps(name: "Bench", orderIndex: 0, in: context)
        context.insert(WorkoutSession(name: "Chest", date: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        try context.save()
    }

    private func center(running: Bool = false) -> SyncCenter {
        let kept = Locked<String?>(nil)
        return SyncCenter(
            defaults: defaults,
            secrets: SyncSecrets(read: { kept.value }, write: { kept.value = $0; return true }),
            session: server.session,
            workoutRunning: { running },
            health: health,
            now: { Date(timeIntervalSinceReferenceDate: 815_000_000) }
        )
    }

    private func connected(running: Bool = false) async throws -> SyncCenter {
        let center = center(running: running)
        #expect(await center.connect(address: server.address, user: server.user, password: server.password) == nil)
        return center
    }

    private func template(_ name: String, id: UUID = UUID(), notes: String = "", weight: Double = 60) -> SyncTemplate {
        SyncTemplate(id: id, name: name, notes: notes, deletedAt: nil, plannedFor: nil, gym: nil, exercises: [
            SyncEntry(
                exercise: "Bench", catalogKey: nil, notes: "", instructions: "", mode: "bilateral",
                assistance: "unassisted", effortScale: "off", supersetGroup: nil, machine: nil, startSide: nil,
                sets: [SyncSet(side: "both", effort: nil, supersetPosition: nil, sideOrder: nil, done: false, values: [
                    SyncValue(key: "weight", label: "Weight", type: "weight", text: nil, number: weight),
                    SyncValue(key: "reps", label: "Reps", type: "reps", text: nil, number: 8),
                ])]
            ),
        ])
    }

    private func leave(_ name: String, _ operations: SyncOperation...) throws {
        let file = InboxFile(syncFormat: SyncFormat.current, createdAt: .now, operations: operations)
        server.place(try SyncFormat.encoder.encode(file), at: "/dav/HippoTrophy/inbox/\(name)")
    }

    private func templates() throws -> [WorkoutSession] {
        try context.fetch(FetchDescriptor(predicate: WorkoutSession.templates, sortBy: [SortDescriptor(\.templateOrder)]))
    }

    @Test func takesANewTemplateAndUploadsIt() async throws {
        let center = try await connected()
        let push = template("Push")
        try leave("2026-11-15T10-00-00.json", .putTemplate(template: push, base: nil))

        #expect(await center.sync(.automatic, in: context) == .uploaded)

        let made = try #require(try templates().first)
        #expect(made.id == push.id && made.name == "Push")
        // Its entry hangs on the exercise here; none is made up.
        #expect(made.exercises.first?.definitionID == bench.id)
        #expect(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count == 1)
        #expect(made.exercises.first?.sortedSets.first?.weightKg == 60)
        #expect(server.files["/dav/HippoTrophy/inbox/2026-11-15T10-00-00.json"] == nil)
        let uploaded = try BackupPackage.read(from: try #require(server.files["/dav/HippoTrophy/backup.zip"]).data)
        #expect(uploaded.file.templates?.map(\.id) == [push.id])
        #expect(center.inboxNotice?.changes == [.added("Push")])
    }

    @Test func aChangedTemplateKeepsItsPlace() async throws {
        let center = try await connected()
        let a = template("A"), b = template("B")
        try leave("1.json", .putTemplate(template: b, base: nil), .putTemplate(template: a, base: nil))
        await center.sync(.automatic, in: context)
        #expect(try templates().map(\.name) == ["A", "B"])

        let seen = try #require(try InboxApplier.state(in: context).templates[b.id])
        var heavier = seen
        heavier.exercises[0].sets[0].values[0].number = 70
        try leave("2.json", .putTemplate(template: heavier, base: seen))
        await center.sync(.automatic, in: context)

        #expect(try templates().map(\.name) == ["A", "B"])
        #expect(try templates().last?.exercises.first?.sortedSets.first?.weightKg == 70)
    }

    /// Planned in the web app, moved there to another day, and made a template
    /// that stays.
    @Test func theDayAWorkoutIsPlannedForComesFromTheWebApp() async throws {
        let center = try await connected()
        let today = Calendar.current.startOfDay(for: .now)
        let later = try #require(Calendar.current.date(byAdding: .day, value: 3, to: today))
        var push = template("Push")
        push.plannedFor = today
        try leave("1.json", .putTemplate(template: push, base: nil))
        await center.sync(.automatic, in: context)
        #expect(try templates().map(\.plannedFor) == [today])

        for (name, day) in [("2.json", later), ("3.json", nil)] {
            let seen = try #require(try InboxApplier.state(in: context).templates[push.id])
            var moved = seen
            moved.plannedFor = day
            try leave(name, .putTemplate(template: moved, base: seen))
            await center.sync(.automatic, in: context)
            #expect(try templates().map(\.plannedFor) == [day])
        }
    }

    @Test func movesAChangeOnAnOldStateAsideForTheWebApp() async throws {
        let center = try await connected()
        let push = template("Push")
        try leave("1.json", .putTemplate(template: push, base: nil))
        await center.sync(.automatic, in: context)
        try templates().first?.notes = "Changed on the phone"
        try context.save()

        var web = push
        web.notes = "Changed on the web"
        try leave("2.json", .putTemplate(template: web, base: push))
        await center.sync(.automatic, in: context)

        #expect(try templates().first?.notes == "Changed on the phone")
        #expect(server.files["/dav/HippoTrophy/inbox/2.json"] == nil)
        #expect(server.files["/dav/HippoTrophy/inbox/conflicts/2.json"] != nil)
        #expect(center.inboxNotice?.conflicts == [.changedHere("Push")])
    }

    @Test func takesNothingDuringAWorkout() async throws {
        let center = try await connected(running: true)
        try leave("1.json", .putTemplate(template: template("Push"), base: nil))
        #expect(await center.sync(.automatic, in: context) == .workoutRunning)
        #expect(try templates().isEmpty)
        #expect(server.files["/dav/HippoTrophy/inbox/1.json"] != nil)
    }

    @Test func takesNothingOverABackupThatIsNotThisDevices() async throws {
        server.place(Data("theirs".utf8), at: "/dav/HippoTrophy/backup.zip")
        let center = try await connected()
        try leave("1.json", .putTemplate(template: template("Push"), base: nil))
        #expect(await center.sync(.automatic, in: context) == .waitingForDecision)
        #expect(try templates().isEmpty)
        #expect(server.files["/dav/HippoTrophy/inbox/1.json"] != nil)
    }

    @Test func leavesAFileFromANewerWebAppAndSaysSo() async throws {
        let center = try await connected()
        server.place(Data(#"{"syncFormat": 3, "createdAt": "2026-11-15T10:00:00Z", "operations": []}"#.utf8), at: "/dav/HippoTrophy/inbox/1.json")
        await center.sync(.automatic, in: context)
        #expect(server.files["/dav/HippoTrophy/inbox/1.json"] != nil)
        #expect(center.inboxNotice?.needsUpdate == true)
    }

    @Test func undoPutsBackWhatTheWebAppChangedAndKeepsWhatChangedHere() async throws {
        let center = try await connected()
        let push = template("Push")
        let legs = template("Legs")
        try leave("1.json", .putTemplate(template: push, base: nil), .putTemplate(template: legs, base: nil))
        await center.sync(.automatic, in: context)
        center.dismissInboxNotice()

        let seen = try InboxApplier.state(in: context)
        var heavier = try #require(seen.templates[push.id])
        heavier.exercises[0].sets[0].values[0].number = 80
        let added = template("Arms")
        try leave("2.json",
                  .putTemplate(template: heavier, base: seen.templates[push.id]),
                  .deleteTemplate(id: legs.id, base: try #require(seen.templates[legs.id])),
                  .putTemplate(template: added, base: nil))
        await center.sync(.automatic, in: context)
        #expect(try templates().map(\.name).sorted() == ["Arms", "Push"])

        center.undoInbox(in: context)

        #expect(center.inboxNotice == nil)
        #expect(try templates().map(\.name).sorted() == ["Legs", "Push"])
        let pushNow = try #require(try templates().first { $0.id == push.id })
        #expect(pushNow.exercises.first?.sortedSets.first?.weightKg == 60)
    }

    // MARK: - Workouts

    private func workouts() throws -> [WorkoutSession] {
        try context.fetch(FetchDescriptor(predicate: WorkoutSession.trained, sortBy: [SortDescriptor(\.date)]))
    }

    @Test func takesAWorkoutLoggedInTheWebApp() async throws {
        let center = try await connected()
        let seen = try InboxApplier.state(in: context)
        let entry = try #require(template("x").exercises.first)
        var set = entry.sets[0]
        set.done = true
        let legs = SyncWorkout(
            id: UUID(), name: "Legs", date: Date(timeIntervalSinceReferenceDate: 810_000_000), notes: "From the web",
            durationSeconds: 2700, gym: nil, exercises: [{ var e = entry; e.sets = [set]; return e }()]
        )
        try leave("1.json", .putWorkout(workout: legs, base: nil))
        #expect(await center.sync(.automatic, in: context) == .uploaded)

        #expect(try workouts().map(\.name) == ["Chest", "Legs"])
        let made = try #require(try workouts().last)
        #expect(made.id == legs.id && made.durationSeconds == 2700 && made.notes == "From the web")
        #expect(made.exercises.first?.definitionID == bench.id)
        #expect(made.setCount == 1)
        #expect(!made.isTemplate)
        #expect(try InboxApplier.state(in: context).workouts.count == seen.workouts.count + 1)
        let uploaded = try BackupPackage.read(from: try #require(server.files["/dav/HippoTrophy/backup.zip"]).data)
        #expect(uploaded.file.workouts?.contains { $0.id == legs.id } == true)
        #expect(center.inboxNotice?.changes == [.workoutAdded("Legs", legs.date)])
    }

    @Test func changesAndDeletesATrainedWorkoutAndLeavesTheTemplatesAlone() async throws {
        let center = try await connected()
        try leave("1.json", .putTemplate(template: template("Push"), base: nil))
        await center.sync(.automatic, in: context)

        let seen = try InboxApplier.state(in: context)
        let chest = try #require(seen.workoutsByDate.first)
        var renamed = chest
        renamed.name = "Chest and Back"
        renamed.date = Date(timeIntervalSinceReferenceDate: 800_003_600)
        try leave("2.json", .putWorkout(workout: renamed, base: chest))
        await center.sync(.automatic, in: context)
        #expect(try workouts().map(\.name) == ["Chest and Back"])
        #expect(try workouts().first?.date == renamed.date)
        #expect(try templates().map(\.name) == ["Push"])

        let now = try #require(try InboxApplier.state(in: context).workouts[chest.id])
        try leave("3.json", .deleteWorkout(id: chest.id, base: now))
        await center.sync(.automatic, in: context)
        #expect(try workouts().isEmpty)
        #expect(try templates().map(\.name) == ["Push"])
    }

    @Test func movesAWorkoutChangeOnAnOldStateAside() async throws {
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let chest = try #require(try InboxApplier.state(in: context).workoutsByDate.first)
        try workouts().first?.notes = "Changed on the phone"
        try context.save()
        var web = chest
        web.notes = "Changed on the web"
        try leave("1.json", .putWorkout(workout: web, base: chest))
        await center.sync(.automatic, in: context)
        #expect(try workouts().first?.notes == "Changed on the phone")
        #expect(server.files["/dav/HippoTrophy/inbox/conflicts/1.json"] != nil)
        #expect(center.inboxNotice?.conflicts == [.workoutChangedHere("Chest", chest.date)])
    }

    @Test func undoBringsBackAWorkoutTheWebAppDeleted() async throws {
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let chest = try #require(try InboxApplier.state(in: context).workoutsByDate.first)
        try leave("1.json", .deleteWorkout(id: chest.id, base: chest))
        await center.sync(.automatic, in: context)
        #expect(try workouts().isEmpty)
        #expect(center.inboxNotice?.canUndo == true)

        center.undoInbox(in: context)
        #expect(try workouts().map(\.id) == [chest.id])
    }

    /// Nobody can be asked while a sync runs, so the notice asks: until then
    /// the entry in Apple Health stays.
    @Test func aWorkoutDeletedInTheWebAppLeavesHealthOnlyWhenToldTo() async throws {
        let session = try #require(try workouts().first)
        session.durationSeconds = 3600
        try context.save()
        let id = session.id
        health.add(session)
        await health.settled()
        let center = try await connected()
        await center.sync(.automatic, in: context)

        let chest = try #require(try InboxApplier.state(in: context).workouts[id])
        try leave("1.json", .deleteWorkout(id: id, base: chest))
        await center.sync(.automatic, in: context)
        await health.settled()
        #expect(center.inboxNotice?.leftInHealth == [id])
        #expect(shelf.held[id] != nil)

        center.removeFromHealth()
        await health.settled()
        #expect(center.inboxNotice?.leftInHealth == [])
        #expect(shelf.held.isEmpty)

        center.undoInbox(in: context)
        await health.settled()
        #expect(try workouts().map(\.id) == [id])
        #expect(shelf.held[id] != nil)
    }

    @Test func aWorkoutMovedInTheWebAppMovesInHealth() async throws {
        let session = try #require(try workouts().first)
        session.durationSeconds = 3600
        try context.save()
        let id = session.id
        health.add(session)
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let chest = try #require(try InboxApplier.state(in: context).workouts[id])
        var moved = chest
        moved.date += 7200
        try leave("1.json", .putWorkout(workout: moved, base: chest))
        await center.sync(.automatic, in: context)
        await health.settled()
        #expect(shelf.held[id]?.entry.start == moved.date)

        center.undoInbox(in: context)
        await health.settled()
        #expect(shelf.held[id]?.entry.start == chest.date)
    }

    /// A workout with a set done at each of `times`, nil for a set without one.
    private func addTimedWorkout(_ times: [Date?]) throws -> WorkoutSession {
        let session = WorkoutSession(name: "Timed", date: Date(timeIntervalSinceReferenceDate: 800_100_000))
        context.insert(session)
        let entry = ExerciseEntry(name: "Bench", orderIndex: 0, definitionID: bench.id, effortScale: .off, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        for (index, time) in times.enumerated() {
            let set = SetEntry(setNumber: index + 1, isDone: true, doneAt: time, exercise: entry)
            context.insert(set)
            entry.sets.append(set)
            let value = FieldValue(fieldKey: "reps", label: "Reps", typeRawValue: "reps", orderIndex: 0, numberValue: Double(8 + index), set: set)
            context.insert(value)
            set.values.append(value)
        }
        try context.save()
        return session
    }

    private func times(of id: UUID) throws -> [Date?] {
        let session = try #require(try workouts().first { $0.id == id })
        return session.exercises[0].sortedSets.map(\.doneAt)
    }

    /// The web app knows nothing of the times: a set changed there keeps its
    /// own, one added has none, and Undo has them all again.
    @Test func aWorkoutChangedInTheWebAppKeepsWhenItsSetsWereDone() async throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_100_000)
        let measured = [start + 60, start + 120, start + 180]
        let id = try addTimedWorkout(measured).id
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let base = try #require(try InboxApplier.state(in: context).workouts[id])

        var changed = base
        changed.exercises[0].sets[1].values[0].number = 12
        changed.exercises[0].sets.append(changed.exercises[0].sets[2])
        try leave("1.json", .putWorkout(workout: changed, base: base))
        await center.sync(.automatic, in: context)
        #expect(try times(of: id) == measured + [nil])

        center.undoInbox(in: context)
        #expect(try times(of: id) == measured)
    }

    private let measured = HeartRate(average: 118, maximum: 156, parts: [
        HeartRatePart(startedAt: Date(timeIntervalSinceReferenceDate: 800_100_000), secondsPerValue: 10, values: [100, 136]),
    ])

    /// The web app sends back neither heart rate nor calories, nor where the
    /// workout is from.
    @Test func aWorkoutChangedInTheWebAppKeepsWhatWasMeasured() async throws {
        let session = try addTimedWorkout([nil])
        session.heartRate = measured
        let burned = BurnedEnergy(active: 320, resting: 90)
        let origin = HealthImport(createdWorkout: false, entries: [HealthImportEntry(
            id: UUID(), activity: 50, source: "Ride Log", startedAt: Date(timeIntervalSinceReferenceDate: 800_100_000), seconds: 3600,
            gaveHeartRate: false, gaveEnergy: true
        )])
        session.energy = burned
        session.healthImport = origin
        try context.save()
        let id = session.id
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let base = try #require(try InboxApplier.state(in: context).workouts[id])

        var changed = base
        changed.name = "Renamed"
        try leave("1.json", .putWorkout(workout: changed, base: base))
        await center.sync(.automatic, in: context)
        let after = try #require(try workouts().first { $0.id == id })
        #expect(after.name == "Renamed")
        #expect(after.heartRate == measured)
        #expect(after.energy == burned)
        #expect(after.healthImport == origin)
    }

    /// Its own time goes with the set, and a duration corrected over there
    /// takes the average over what is left of it.
    @Test func aDurationCorrectedInTheWebAppTakesItsHeartRateAlong() async throws {
        let session = try addTimedWorkout([nil])
        let start = session.date
        session.heartRate = HeartRate(average: 120, maximum: 140, parts: [
            HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 100, count: 30) + Array(repeating: 140, count: 30)),
        ])
        let set = try #require(session.exercises.first?.sets.first)
        for (index, type) in [FieldType.time, .heartRate].enumerated() {
            let value = FieldValue(fieldKey: "f\(index)", label: type.displayName, typeRawValue: type.rawValue, orderIndex: index + 1, set: set)
            context.insert(value)
            set.values.append(value)
        }
        set.setDone(false, at: nil)
        set.clocked.start(at: start)
        set.clocked.finish(at: start + 600, measured: session.heartRate)
        #expect(set.clocked.seconds == 600 && set.clocked.heartRate == 120)
        try context.save()
        let id = session.id
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let base = try #require(try InboxApplier.state(in: context).workouts[id])

        var changed = base
        changed.exercises[0].sets[0].values[1].number = 300
        try leave("1.json", .putWorkout(workout: changed, base: base))
        await center.sync(.automatic, in: context)
        let after = try #require(try workouts().first { $0.id == id }?.exercises.first?.sets.first)
        #expect(after.clocked.seconds == 300)
        #expect(after.clocked.heartRate == 100)
        #expect(after.timing?.startedAt == start)
    }

    /// With the switch off the backup leaves it out; here it stays.
    @Test func theUploadLeavesHealthDataOutWhenToldTo() async throws {
        let session = try addTimedWorkout([nil])
        session.heartRate = measured
        try context.save()
        func uploaded() throws -> [HeartRate] {
            let data = try #require(server.files["/dav/HippoTrophy/backup.zip"]).data
            return (try BackupPackage.read(from: data).file.workouts ?? []).compactMap(\.heartRate)
        }
        let center = try await connected()
        await center.sync(.automatic, in: context)
        #expect(try uploaded() == [measured])

        defaults.set(false, forKey: SettingsKey.syncsHealthData)
        #expect(await center.sync(.automatic, in: context) == .uploaded)
        #expect(try uploaded().isEmpty)
        #expect(session.heartRate == measured)
    }

    @Test func aSetDeletedInTheWebAppTakesOnlyItsOwnTime() async throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_100_000)
        let id = try addTimedWorkout([start + 60, start + 120, start + 180]).id
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let base = try #require(try InboxApplier.state(in: context).workouts[id])

        var changed = base
        changed.exercises[0].sets.remove(at: 1)
        try leave("1.json", .putWorkout(workout: changed, base: base))
        await center.sync(.automatic, in: context)
        #expect(try times(of: id) == [start + 60, start + 180])
    }

    /// Open again in the web app, a set was not done at any time.
    @Test func aSetTakenBackInTheWebAppLosesItsTime() async throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_100_000)
        let id = try addTimedWorkout([start + 60, start + 120]).id
        let center = try await connected()
        await center.sync(.automatic, in: context)
        let base = try #require(try InboxApplier.state(in: context).workouts[id])

        var changed = base
        changed.exercises[0].sets[0].done = false
        try leave("1.json", .putWorkout(workout: changed, base: base))
        await center.sync(.automatic, in: context)
        #expect(try times(of: id) == [nil, start + 120])
    }

    // MARK: - Own exercises

    private func definitions() throws -> [ExerciseDefinition] {
        try context.fetch(FetchDescriptor<ExerciseDefinition>(sortBy: [SortDescriptor(\.name)]))
    }

    @Test func makesAnExerciseFromTheWebAppWithItsFields() async throws {
        let center = try await connected()
        let carry = SyncExercise(
            name: "Sled Push", category: "Cardio", muscleGroupNames: ["quads"], secondaryMuscleGroupNames: ["glutes"],
            tracksSets: true, sides: "both", offersAssistance: false,
            fields: [SyncField(key: "weight", label: "Weight", type: "weight"), SyncField(key: "f1", label: "Distance", type: "number")],
            restSeconds: 120
        )
        try leave("1.json", .putExercise(exercise: carry, base: nil))
        await center.sync(.automatic, in: context)
        let made = try #require(try definitions().first { $0.name == "Sled Push" })
        #expect(made.category == .cardio && made.restSeconds == 120 && made.secondaryMuscleGroupNames == ["glutes"])
        #expect(made.sortedFields.map(\.label) == ["Weight", "Distance"])
        #expect(made.catalogKey == nil)
        #expect(center.inboxNotice?.changes == [.exerciseAdded("Sled Push")])
        let uploaded = try BackupPackage.read(from: try #require(server.files["/dav/HippoTrophy/backup.zip"]).data)
        #expect(uploaded.file.exercises?.contains { $0.name == "Sled Push" } == true)
    }

    @Test func aRenameFromTheWebAppRenamesWhatWasLoggedAndUndoTakesItBack() async throws {
        let center = try await connected()
        try leave("1.json", .putTemplate(template: template("Push"), base: nil))
        await center.sync(.automatic, in: context)
        center.dismissInboxNotice()

        let seen = try InboxApplier.state(in: context)
        let base = try #require(seen.exercises[bench.id])
        var renamed = base
        renamed.name = "Bench Press"
        try leave("2.json", .putExercise(exercise: renamed, base: base))
        await center.sync(.automatic, in: context)

        #expect(bench.name == "Bench Press")
        #expect(try templates().first?.exercises.first?.name == "Bench Press")
        #expect(try templates().first?.exercises.first?.definitionID == bench.id)
        // The template was not written anew: the rename reached it in place.
        #expect(center.inboxNotice?.changes == [.exerciseChanged("Bench Press")])

        center.undoInbox(in: context)
        #expect(bench.name == "Bench")
        #expect(try templates().first?.exercises.first?.name == "Bench")
    }

    @Test func deletingFromTheWebAppLeavesWhatWasLoggedAndUndoRelinksIt() async throws {
        let center = try await connected()
        try leave("1.json", .putTemplate(template: template("Push"), base: nil))
        await center.sync(.automatic, in: context)
        center.dismissInboxNotice()
        let base = try #require(try InboxApplier.state(in: context).exercises[bench.id])
        let entryID = try #require(try templates().first?.exercises.first?.id)

        try leave("2.json", .deleteExercise(base: base))
        await center.sync(.automatic, in: context)
        #expect(try definitions().isEmpty)
        #expect(try templates().first?.exercises.first?.id == entryID)

        center.undoInbox(in: context)
        let back = try #require(try definitions().first)
        #expect(back.id == bench.id && back.name == "Bench")
        #expect(back.sortedFields.map(\.key) == ["weight", "reps"])
    }

    // MARK: - Gyms and machines

    @Test func makesAGymWithANewMachineAndRenamesWhereItWasTrained() async throws {
        let center = try await connected()
        try leave("1.json",
                  .putMachine(machine: SyncMachine(name: "Rack"), base: nil))
        try leave("2.json",
                  .putGym(gym: SyncGym(name: "Home", machines: ["Rack"]), base: nil))
        await center.sync(.automatic, in: context)
        let gym = try #require(try context.fetch(FetchDescriptor<Gym>()).first)
        #expect(gym.name == "Home" && gym.machines.map(\.name) == ["Rack"])

        try workouts().first?.gym = gym
        try context.save()
        await center.sync(.automatic, in: context)
        center.dismissInboxNotice()

        let seen = try InboxApplier.state(in: context)
        let home = try #require(seen.gyms[gym.id])
        try leave("3.json", .putGym(gym: SyncGym(name: "Garage", machines: ["Rack"]), base: home))
        await center.sync(.automatic, in: context)
        #expect(try workouts().first?.gym?.id == gym.id)
        #expect(gym.name == "Garage")

        center.undoInbox(in: context)
        #expect(gym.name == "Home")
        #expect(try workouts().first?.gym?.id == gym.id)
    }

    @Test func deletingAMachineLeavesTheExerciseDoneAtIt() async throws {
        let center = try await connected()
        try leave("1.json", .putMachine(machine: SyncMachine(name: "Rack"), base: nil))
        try leave("2.json", .putTemplate(template: { var t = template("Push"); t.exercises[0].machine = "Rack"; return t }(), base: nil))
        await center.sync(.automatic, in: context)
        #expect(try templates().first?.exercises.first?.machine?.name == "Rack")

        try leave("3.json", .deleteMachine(base: SyncMachine(name: "Rack")))
        await center.sync(.automatic, in: context)
        #expect(try context.fetch(FetchDescriptor<Machine>()).isEmpty)
        #expect(try templates().first?.exercises.first?.machine == nil)
        #expect(try templates().first?.exercises.count == 1)
    }
}
