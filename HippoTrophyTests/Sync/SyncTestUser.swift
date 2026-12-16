import Foundation
import SwiftData
@testable import HippoTrophy

/// Numbers that look random and are the same every time: a test that fails
/// for one seed fails for it again.
struct SyncTestRandom: RandomNumberGenerator {
    /// The worlds to be tried. Others, or more, with
    ///     TEST_RUNNER_SYNC_SEEDS=101-200 xcodebuild test …
    /// About a hundred at a time: each keeps its stores open to the end.
    static let seeds: ClosedRange<Int> = {
        let bounds = (ProcessInfo.processInfo.environment["SYNC_SEEDS"] ?? "").split(separator: "-").compactMap { Int($0) }
        return bounds.count == 2 && bounds[0] <= bounds[1] ? bounds[0]...bounds[1] : 1...12
    }()

    private var state: UInt64

    init(seed: Int) {
        state = UInt64(truncatingIfNeeded: seed)
        // Seeds next to each other would give the same numbers one step
        // apart: two users would make things under the same ids.
        state = next() ^ (next() << 1)
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func chance(_ percent: Int) -> Bool {
        Int.random(in: 0..<100, using: &self) < percent
    }

    mutating func uuid() -> UUID {
        let (high, low) = (next(), next())
        func byte(_ value: UInt64, _ index: Int) -> UInt8 { UInt8(truncatingIfNeeded: value >> (8 * index)) }
        return UUID(uuid: (
            byte(high, 0), byte(high, 1), byte(high, 2), byte(high, 3), byte(high, 4), byte(high, 5), byte(high, 6), byte(high, 7),
            byte(low, 0), byte(low, 1), byte(low, 2), byte(low, 3), byte(low, 4), byte(low, 5), byte(low, 6), byte(low, 7)
        ))
    }
}

/// Somebody who uses a device without a plan: makes, changes and deletes
/// whatever there is, one thing at a time, as the app would let them.
@MainActor
final class SyncTestUser {
    /// What each of two users keeps to, so that they never touch the same
    /// record: every id belongs to one of them.
    struct Share {
        let number: UInt8

        func holds(_ id: UUID) -> Bool { id.uuid.0 % 2 == number }
        func holds(_ key: String) -> Bool { key.utf8.reduce(0, &+) % 2 == number }
    }

    var random: SyncTestRandom
    private let device: SyncTestDevice
    private let share: Share?
    /// What was done, to be read where a test fails.
    private(set) var diary: [String] = []

    init(_ device: SyncTestDevice, seed: Int, share: Share? = nil) {
        self.device = device
        self.share = share
        random = SyncTestRandom(seed: seed)
    }

    private var context: ModelContext { device.context }

    private func mine(_ id: UUID) -> Bool { share?.holds(id) ?? true }

    private func newID() -> UUID {
        while true {
            let id = random.uuid()
            if mine(id) { return id }
        }
    }

    private func pick<Object>(_ objects: [Object], _ id: (Object) -> UUID) -> Object? {
        objects.filter { mine(id($0)) }.randomElement(using: &random)
    }

    private func workout() throws -> WorkoutSession? { pick(try device.workouts, \.id) }
    private func template() throws -> WorkoutSession? { pick(try device.templates, \.id) }
    private func gym() throws -> Gym? { pick(try device.gyms, \.id) }
    private func machine() throws -> Machine? { pick(try device.machines, \.id) }
    private func own() throws -> ExerciseDefinition? { pick(try device.ownExercises, \.id) }

    private func exercise() throws -> ExerciseDefinition? {
        random.chance(50) ? try own() : try device.catalogExercises.prefix(8).randomElement(using: &random)
    }

    /// One of few names, so that two devices come up with the same one — but
    /// no device has a name twice, which the app does not allow.
    private func name(_ kind: String, besides taken: [String]) -> String? {
        let mark = share.map { $0.number == 0 ? " of one" : " of the other" } ?? ""
        let name = "\(kind) \(Int.random(in: 1...9, using: &random))\(mark)"
        return taken.contains { $0.exerciseKey == name.exerciseKey } ? nil : name
    }

    /// Does one thing, and saves it.
    func doSomething() throws {
        for _ in 0..<20 {
            if let done = try attempt() {
                diary.append(done)
                return try device.save()
            }
        }
    }

    /// Workouts of many weeks, for `clearOut` to have something to do.
    func makeALot() throws {
        for _ in 0..<8 { _ = try makeWorkout() }
        diary.append("made eight workouts")
        try device.save()
    }

    private func attempt() throws -> String? {
        switch Int.random(in: 0..<31, using: &random) {
        case 0...2: return try makeWorkout()
        case 3...8: return try changeWorkout()
        case 9: return try deleteWorkout()
        case 10: return try measureWorkout()
        case 11, 12: return try makeTemplate()
        case 13...15: return try changeTemplate()
        case 16: return try sortTemplates()
        case 17, 18: return try makeExercise()
        case 19...21: return try changeExercise()
        case 22: return try makeMachine()
        case 23, 24: return try changeMachine()
        case 25: return try makeGym()
        case 26, 27: return try changeGym()
        case 30: return try clearOut()
        default: return try setCatalogExercise()
        }
    }

    // MARK: Workouts

    private func makeWorkout() throws -> String? {
        let workout = try device.addWorkout("Workout \(Int.random(in: 1...99, using: &random))", id: newID(), reps: [8, 8], of: exercise())
        if random.chance(60), let more = try exercise() { try device.addEntry(of: more, to: workout, reps: [5]) }
        return "made workout \(workout.id)"
    }

    private func changeWorkout() throws -> String? {
        guard let workout = try workout() else { return nil }
        return try change(workout, called: "workout")
    }

    private func change(_ workout: WorkoutSession, called kind: String) throws -> String? {
        let entries = workout.exercises.sorted { $0.orderIndex < $1.orderIndex }
        switch Int.random(in: 0..<9, using: &random) {
        case 0:
            workout.name = "Renamed \(Int.random(in: 1...99, using: &random))"
        case 1:
            workout.notes = "Note \(Int.random(in: 1...99, using: &random))"
        case 2:
            workout.gym = random.chance(70) ? try gym() : nil
        case 3:
            guard let set = entries.randomElement(using: &random)?.sortedSets.randomElement(using: &random) else { return nil }
            set.values.first?.numberValue = Double(Int.random(in: 1...30, using: &random))
        case 4:
            guard let set = entries.randomElement(using: &random)?.sortedSets.randomElement(using: &random) else { return nil }
            set.isDone.toggle()
        case 5:
            guard let exercise = try exercise(), entries.count < 5 else { return nil }
            try device.addEntry(of: exercise, to: workout, reps: [12])
            if let added = workout.exercises.max(by: { $0.orderIndex < $1.orderIndex }) { added.id = newID() }
        case 6:
            guard entries.count > 1, let entry = entries.randomElement(using: &random) else { return nil }
            workout.exercises.removeAll { $0.id == entry.id }
            context.delete(entry)
            for (index, rest) in entries.filter({ $0.id != entry.id }).enumerated() { rest.orderIndex = index }
        case 7:
            guard entries.count > 1 else { return nil }
            for (index, entry) in entries.reversed().enumerated() { entry.orderIndex = index }
        default:
            guard let entry = entries.randomElement(using: &random) else { return nil }
            entry.machine = random.chance(70) ? try machine() : nil
        }
        return "changed \(kind) \(workout.id)"
    }

    private func deleteWorkout() throws -> String? {
        guard let workout = try workout() else { return nil }
        context.delete(workout)
        return "deleted workout"
    }

    /// Enough at once for the sync to ask about it.
    private func clearOut() throws -> String? {
        let workouts = try device.workouts.filter { mine($0.id) }
        guard workouts.count >= 5 else { return nil }
        for workout in workouts.dropLast() { context.delete(workout) }
        return "deleted \(workouts.count - 1) workouts"
    }

    private func measureWorkout() throws -> String? {
        guard let workout = try workout() else { return nil }
        device.measure(workout, average: Int.random(in: 90...150, using: &random))
        return "measured \(workout.id)"
    }

    // MARK: Templates

    private func makeTemplate() throws -> String? {
        let template = try device.addTemplate("Template \(Int.random(in: 1...99, using: &random))", id: newID())
        return "made template \(template.id)"
    }

    private func changeTemplate() throws -> String? {
        guard let template = try template() else { return nil }
        switch Int.random(in: 0..<5, using: &random) {
        case 0:
            template.deletedAt = template.deletedAt == nil ? Date(timeIntervalSinceReferenceDate: 800_000_000) : nil
            return "moved template \(template.id) to or from Recently Deleted"
        case 1:
            guard template.deletedAt != nil else { return nil }
            context.delete(template)
            return "deleted template"
        default:
            return try change(template, called: "template")
        }
    }

    private func sortTemplates() throws -> String? {
        // The order is one record, which both would touch.
        guard share == nil else { return nil }
        let templates = try device.templates.filter { $0.deletedAt == nil }
        guard templates.count > 1 else { return nil }
        for (index, template) in templates.shuffled(using: &random).enumerated() { template.templateOrder = index }
        return "sorted templates"
    }

    // MARK: Exercises

    private func makeExercise() throws -> String? {
        guard let name = name("Exercise", besides: try device.ownExercises.map(\.name)) else { return nil }
        let fields = random.chance(50) ? [("reps", "Reps")] : [("count", "Reps")]
        let exercise = try device.addExercise(name, id: newID(), fields: fields)
        return "made exercise \(exercise.id) \(name)"
    }

    private func changeExercise() throws -> String? {
        guard let exercise = try own() else { return nil }
        switch Int.random(in: 0..<6, using: &random) {
        case 0, 1:
            guard let name = name("Exercise", besides: try device.ownExercises.map(\.name)) else { return nil }
            try device.rename(exercise, name)
            return "renamed exercise \(exercise.id) \(name)"
        case 2:
            exercise.restSeconds = random.chance(80) ? Int.random(in: 1...9, using: &random) * 15 : nil
        case 3:
            exercise.setPhoto(random.chance(70) ? SyncTestDevice.photo(Int.random(in: 1...6, using: &random)) : nil, in: context)
        case 4:
            guard exercise.fields.count < 2 else { return nil }
            context.insert(FieldDefinition(key: "note", label: "Note", typeRawValue: "text", orderIndex: 1, definition: exercise))
        default:
            context.delete(exercise)
            return "deleted exercise"
        }
        return "changed exercise \(exercise.id)"
    }

    private func setCatalogExercise() throws -> String? {
        let exercises = try device.catalogExercises.prefix(8).filter { share?.holds($0.catalogKey ?? "") ?? true }
        guard let exercise = exercises.randomElement(using: &random) else { return nil }
        if random.chance(60) {
            exercise.restSeconds = random.chance(70) ? Int.random(in: 1...9, using: &random) * 15 : nil
        } else {
            exercise.setPhoto(random.chance(70) ? SyncTestDevice.photo(Int.random(in: 1...6, using: &random)) : nil, in: context)
        }
        return "set \(exercise.catalogKey ?? "")"
    }

    // MARK: Machines and gyms

    private func makeMachine() throws -> String? {
        guard let name = name("Machine", besides: try device.machines.map(\.name)) else { return nil }
        let machine = device.addMachine(name, id: newID(), photo: random.chance(40) ? Int.random(in: 1...6, using: &random) : nil)
        return "made machine \(machine.id) \(name)"
    }

    private func changeMachine() throws -> String? {
        guard let machine = try machine() else { return nil }
        switch Int.random(in: 0..<4, using: &random) {
        case 0, 1:
            guard let name = name("Machine", besides: try device.machines.map(\.name)) else { return nil }
            machine.name = name
        case 2:
            machine.setPhoto(random.chance(70) ? SyncTestDevice.photo(Int.random(in: 1...6, using: &random)) : nil, in: context)
        default:
            context.delete(machine)
            return "deleted machine"
        }
        return "changed machine \(machine.id)"
    }

    private func makeGym() throws -> String? {
        guard let name = name("Gym", besides: try device.gyms.map(\.name)) else { return nil }
        let gym = device.addGym(name, id: newID())
        gym.machines = try device.machines.filter { mine($0.id) }.filter { _ in random.chance(50) }
        return "made gym \(gym.id) \(name)"
    }

    private func changeGym() throws -> String? {
        guard let gym = try gym() else { return nil }
        switch Int.random(in: 0..<4, using: &random) {
        case 0:
            guard let name = name("Gym", besides: try device.gyms.map(\.name)) else { return nil }
            gym.name = name
        case 1, 2:
            gym.machines = try device.machines.filter { mine($0.id) }.filter { _ in random.chance(50) }
        default:
            context.delete(gym)
            return "deleted gym"
        }
        return "changed gym \(gym.id)"
    }
}
