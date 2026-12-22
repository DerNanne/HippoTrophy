import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// An iPhone as far as the sync sees one: a store and the sync's files, both
/// on disk, so that it can be switched off at any moment and on again.
@MainActor
final class SyncTestDevice {
    /// The app was quit, in the middle of something.
    struct Quit: SyncRun.Interruption {}
    /// No room left on the device.
    struct Full: Error {}

    let line: SyncLine
    /// Left where it is when the test is over, among the temporary files: a
    /// context may outlive its device for a moment, and look for its store.
    private var folder: URL
    private let clock: SyncTestClock
    /// In its keychain: not in a copy of its files.
    private let id: SyncID
    private(set) var context: ModelContext
    private(set) var run: SyncRun!

    var isTraining = false
    var withHealthData = true
    /// Whether saving fails.
    var isFull = false
    var build = WebExport.build
    private(set) var told: [DocumentMerge.Report] = []
    private(set) var pauses = 0
    /// Called with every step of a run; throwing `Quit` ends the app there.
    var after: (SyncRun.Step) throws -> Void = { _ in }

    /// With the catalog in its store, as a new installation has it, and
    /// nothing of the user's.
    init(on server: any SyncServer, clock: SyncTestClock) throws {
        line = SyncLine(to: server)
        self.clock = clock
        id = SyncID(UUID())
        folder = FileManager.default.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: Self.newInstallation.get(), to: folder)
        context = try Self.open(folder)
        startRun()
    }

    /// A new iPhone set up from the backup of another: all of its files, and
    /// nothing from its keychain.
    init(fromBackupOf other: SyncTestDevice) throws {
        line = SyncLine(to: other.line.server)
        clock = other.clock
        id = SyncID(UUID())
        folder = FileManager.default.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try other.save()
        try FileManager.default.copyItem(at: other.folder, to: folder)
        context = try Self.open(folder)
        startRun()
        try run.recover()
    }

    /// Saved when the test says so, and not by itself.
    private static func open(_ folder: URL) throws -> ModelContext {
        let context = ModelContext(try AppSchema.openStore(at: store(in: folder)))
        context.autosaveEnabled = false
        return context
    }

    private static func store(in folder: URL) -> URL {
        folder.appending(path: "device.store", directoryHint: .notDirectory)
    }

    /// Made once: bringing in the catalog takes its time.
    private static let newInstallation = Result {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sync-new-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = ModelContext(try AppSchema.openStore(at: store(in: folder)))
        try CatalogSync.run(in: context)
        try context.save()
        return folder
    }

    var files: SyncFiles {
        SyncFiles(folder: folder.appending(path: "sync", directoryHint: .isDirectory))
    }

    private func startRun() {
        run = SyncRun(
            context: context, server: line, files: files, device: id, build: build, calendar: { WebExport.calendar },
            isResting: { [unowned self] in isTraining }, withHealthData: { [unowned self] in withHealthData },
            now: { [clock] in clock.now }, pause: { [unowned self] _ in pauses += 1 },
            tell: { [unowned self] in told.append($0.report) }, after: { [unowned self] in try after($0) },
            save: { [unowned self] in
                if isFull { throw Full() }
                try context.save()
            }
        )
    }

    /// Switched off and on: what was not saved is gone.
    /// - Parameter after: the steps of what the app does first, for it to be
    ///   quit in that, too.
    func restart(after: @escaping (SyncRun.Step) throws -> Void = { _ in }) throws {
        self.after = after
        // The next life gets a copy of what is on the disk. The context of
        // this one stays alive in the test, and would stumble over rows the
        // next one deletes.
        let next = FileManager.default.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: folder, to: next)
        folder = next
        isFull = false
        context = try Self.open(folder)
        startRun()
        try run.recover()
        self.after = { _ in }
    }

    /// Whether the sync's files can be written: a device that is full.
    func lockFiles(_ isLocked: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o500 : 0o700], ofItemAtPath: files.folder.path)
    }

    func read() throws -> SyncDocument {
        try DocumentReader.read(context, build: build, calendar: WebExport.calendar)
    }

    func forgetReports() {
        told = []
    }
}

@MainActor
extension SyncTestDevice {
    /// Two devices that hold the same: what the first one had.
    static func pair(
        on server: MemorySyncServer, clock: SyncTestClock, _ prepare: (SyncTestDevice) throws -> Void = { _ in }
    ) async throws -> (SyncTestDevice, SyncTestDevice) {
        let (one, other) = (try SyncTestDevice(on: server, clock: clock), try SyncTestDevice(on: server, clock: clock))
        try prepare(one)
        for device in [one, other] {
            #expect(try await device.run.run() == .synced)
        }
        for device in [one, other] {
            device.line.forgetRequests()
            device.forgetReports()
        }
        clock.advance()
        return (one, other)
    }

    static func expectSame(_ one: SyncTestDevice, _ other: SyncTestDevice, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let found = try DocumentApplierTests.differences(one.read(), other.read())
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))", sourceLocation: sourceLocation)
    }

    /// A run whose write gets to the server, and whose answer gets lost.
    func runLosingTheAnswer() async throws {
        line.after = { if $0 == .write { throw URLError(.networkConnectionLost) } }
        defer { line.after = { _ in } }
        await #expect(throws: URLError.self) { try await run.run() }
    }
}

/// One clock for all devices, which moves only when told.
@MainActor
final class SyncTestClock {
    private(set) var now = ISO8601DateFormatter().date(from: "2026-12-15T08:00:00Z")!

    func advance(_ seconds: Double = 60) {
        now += seconds
    }
}

// MARK: - What a user does

@MainActor
extension SyncTestDevice {
    /// Photos anybody may have.
    static func photo(_ number: Int) -> Data {
        Data("photo \(number)".utf8)
    }

    static func hash(ofPhoto number: Int) -> String {
        MemorySyncServer.hash(photo(number))
    }

    var workouts: [WorkoutSession] {
        get throws { try context.fetch(FetchDescriptor(predicate: WorkoutSession.trained)).sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    var templates: [WorkoutSession] {
        get throws { try context.fetch(FetchDescriptor(predicate: WorkoutSession.templates)).sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    var ownExercises: [ExerciseDefinition] {
        get throws { try context.fetch(FetchDescriptor<ExerciseDefinition>()).filter { !$0.isCatalog }.sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    var catalogExercises: [ExerciseDefinition] {
        get throws { try context.fetch(FetchDescriptor<ExerciseDefinition>()).filter(\.isCatalog).sorted { $0.name < $1.name } }
    }

    var gyms: [Gym] {
        get throws { try context.fetch(FetchDescriptor<Gym>()).sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    var machines: [Machine] {
        get throws { try context.fetch(FetchDescriptor<Machine>()).sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    @discardableResult
    func addWorkout(_ name: String, id: UUID = UUID(), reps: [Double] = [8, 8, 6], of exercise: ExerciseDefinition? = nil) throws -> WorkoutSession {
        let workout = WorkoutSession(name: name, date: clock.now)
        workout.id = id
        context.insert(workout)
        if let exercise = try exercise ?? catalogExercises.first {
            try addEntry(of: exercise, to: workout, reps: reps)
        }
        return workout
    }

    @discardableResult
    func addTemplate(_ name: String, id: UUID = UUID()) throws -> WorkoutSession {
        let others = try templates
        let template = WorkoutSession(name: name, date: clock.now)
        template.id = id
        template.isTemplate = true
        template.templateOrder = (others.map(\.templateOrder).min() ?? 1) - 1
        context.insert(template)
        if let exercise = try catalogExercises.last {
            try addEntry(of: exercise, to: template, reps: [10])
        }
        return template
    }

    /// With ids made from the workout's own: two devices told to do the same
    /// do the same.
    func addEntry(of exercise: ExerciseDefinition, to workout: WorkoutSession, reps: [Double]) throws {
        let index = workout.exercises.count
        let entry = ExerciseEntry(
            name: exercise.name, orderIndex: index, definitionID: exercise.id, effortScale: .off, catalogKey: exercise.catalogKey, session: workout
        )
        entry.id = Self.derived(workout.id, index + 1, 0)
        context.insert(entry)
        for (number, count) in reps.enumerated() {
            let set = SetEntry(setNumber: number + 1, exercise: entry)
            set.id = Self.derived(workout.id, index + 1, number + 1)
            context.insert(set)
            let value = FieldValue(fieldKey: "reps", label: "Reps", typeRawValue: "reps", orderIndex: 0, numberValue: count, set: set)
            context.insert(value)
        }
    }

    private static func derived(_ id: UUID, _ entry: Int, _ set: Int) -> UUID {
        var bytes = id.uuid
        bytes.14 ^= UInt8(entry & 0xff)
        bytes.15 ^= UInt8(set & 0xff)
        return UUID(uuid: bytes)
    }

    @discardableResult
    func addExercise(_ name: String, id: UUID = UUID(), fields: [(key: String, label: String)] = [("reps", "Reps")]) throws -> ExerciseDefinition {
        let last = try context.fetch(FetchDescriptor<ExerciseDefinition>()).map(\.orderIndex).max() ?? -1
        let exercise = ExerciseDefinition(name: name, orderIndex: last + 1)
        exercise.id = id
        context.insert(exercise)
        for (index, field) in fields.enumerated() {
            context.insert(FieldDefinition(key: field.key, label: field.label, orderIndex: index, definition: exercise))
        }
        return exercise
    }

    /// The entries go along, as the app has it.
    func rename(_ exercise: ExerciseDefinition, _ name: String) throws {
        for entry in try context.fetch(FetchDescriptor<ExerciseEntry>()) where entry.definitionID == exercise.id {
            entry.name = name
        }
        exercise.name = name
    }

    @discardableResult
    func addGym(_ name: String, id: UUID = UUID()) -> Gym {
        let gym = Gym(name: name)
        gym.id = id
        context.insert(gym)
        return gym
    }

    @discardableResult
    func addMachine(_ name: String, id: UUID = UUID(), photo: Int? = nil) -> Machine {
        let machine = Machine(name: name)
        machine.id = id
        context.insert(machine)
        if let photo { machine.setPhoto(Self.photo(photo), in: context) }
        return machine
    }

    func measure(_ workout: WorkoutSession, average: Int) {
        workout.heartRate = HeartRate(
            average: average, maximum: average + 20,
            parts: [HeartRatePart(startedAt: workout.date, secondsPerValue: 10, values: [average - 5, average, average + 5])]
        )
    }

    func save() throws {
        try context.save()
    }
}
