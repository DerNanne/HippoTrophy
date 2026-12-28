import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// Values without a field, as imports up to build 38 left them behind, and
/// what the app makes of them after the update.
@MainActor
struct ExtraValuesTests {
    private typealias Samples = ImportSamples

    /// An entry as such an import left it: on an exercise, with the values
    /// just as the file had them.
    @discardableResult
    static func leave(_ sets: [ImportSamples.Field]..., on exercise: ExerciseDefinition, id: UUID = UUID(), isTemplate: Bool = false, in context: ModelContext) throws -> ExerciseEntry {
        try leave(sets, on: exercise, id: id, isTemplate: isTemplate, in: context)
    }

    @discardableResult
    static func leave(_ sets: [[ImportSamples.Field]], on exercise: ExerciseDefinition, id: UUID, isTemplate: Bool, in context: ModelContext) throws -> ExerciseEntry {
        let session = WorkoutSession(name: "Outside", date: Samples.date)
        session.id = id
        session.isTemplate = isTemplate
        context.insert(session)
        let entry = ExerciseEntry(name: exercise.name, orderIndex: 0, definitionID: exercise.id, effortScale: .off, catalogKey: exercise.catalogKey, session: session)
        context.insert(entry)
        session.exercises.append(entry)
        for (number, fields) in sets.enumerated() {
            let set = SetEntry(setNumber: number + 1, exercise: entry)
            context.insert(set)
            entry.sets.append(set)
            for (index, field) in fields.enumerated() {
                let value = FieldValue(
                    fieldKey: field.key, label: field.label, typeRawValue: field.type, orderIndex: index,
                    textValue: field.value as? String, numberValue: field.value as? Double, set: set
                )
                context.insert(value)
                set.values.append(value)
            }
        }
        try context.save()
        return entry
    }

    private func device() throws -> (ImportTestDevice, running: ExerciseDefinition) {
        let device = try ImportTestDevice()
        return (device, try #require(try device.definitions.first { $0.catalogKey == "running" }))
    }

    private func own(_ name: String, _ fields: [Samples.Field], tracksSets: Bool = false, on device: ImportTestDevice) throws -> ExerciseDefinition {
        try ExerciseShelf(device.context).insert(Samples.exercise(name, fields, tracksSets: tracksSets), named: name)
    }

    private func settle(_ device: ImportTestDevice) throws -> Bool {
        let before = try device.logged
        let changed = try ExtraValues.settle(in: device.context)
        try device.context.save()
        #expect(try device.logged == before, "no value is lost, converted or called something else")
        try device.expectEveryValueHasItsField()
        return changed
    }

    @Test func whatFitsGoesUnderItsField() throws {
        let (device, running) = try device()
        let entry = try Self.leave([("f1", "Distance (km)", "number", 5.2), ("f3", "Duration", "time", 1745.0)], on: running, in: device.context)
        #expect(try settle(device))
        #expect(entry.definitionID == running.id)
        #expect(entry.sets.first?.sortedValues.map(\.label) == ["Duration", "Distance (km)", "Heart Rate"])
        #expect(entry.sets.first?.sortedValues.map(\.numberValue) == [1745, 5.2, nil])
        #expect(try device.own.isEmpty)
    }

    /// The whole entry, with what the catalog's has a field for: a run is
    /// one run.
    @Test func whatDoesNotFitTakesItsEntryToAnOwnExercise() throws {
        let (device, running) = try device()
        let entry = try Self.leave(Samples.run(), on: running, in: device.context)
        let template = try Self.leave(Samples.run(), on: running, isTemplate: true, in: device.context)
        let other = try Self.leave([("f1", "Duration", "time", 600.0)], on: running, in: device.context)
        #expect(try settle(device))
        let own = try #require(try device.own.first)
        #expect(try device.own.count == 1)
        #expect(own.name == "Running")
        #expect(own.categoryName == running.categoryName && own.muscleGroupNames == running.muscleGroupNames && own.sides == running.sides)
        #expect(own.sortedFields.map(\.label) == ["Distance (km)", "Duration", "Route", "Avg. Pulse"])
        #expect([entry, template].allSatisfy { $0.definitionID == own.id && $0.catalogKey == nil })
        #expect(other.definitionID == running.id)
    }

    /// Nobody is asked here, and nothing guessed: 500 metres up stay that.
    @Test func whatOnlyMayFitDoesNot() throws {
        let (device, running) = try device()
        let entry = try Self.leave([("f1", "Duration", "time", 600.0), ("f2", "Elevation (m)", "number", 500.0)], on: running, in: device.context)
        #expect(try settle(device))
        #expect(entry.definitionID != running.id)
    }

    /// Free in every set, or it is not free: 0:05 stays beside the real one.
    @Test func aPlaceThatIsTakenIsNotFree() throws {
        let (device, running) = try device()
        try Self.leave([("f1", "Duration", "time", 5.0), ("f3", "Duration", "time", 1745.0)], on: running, in: device.context)
        #expect(try settle(device))
        #expect(try device.own.first?.sortedFields.map(\.label) == ["Duration", "Duration"])
    }

    @Test func theOwnExerciseOfThatNameGainsTheFields() throws {
        let (device, running) = try device()
        let own = try own("Running", [("f1", "Laps", "number", nil), ("f2", "Duration", "time", nil)], on: device)
        try Self.leave(Samples.run(), on: running, in: device.context)
        // One of its own that lacks a field gains it itself.
        try Self.leave([("f1", "Laps", "number", 12.0), ("f9", "Shoes", "text", "Red")], on: own, in: device.context)
        #expect(try settle(device))
        #expect(try device.own.map(\.id) == [own.id])
        #expect(Set(own.fields.map(\.label)) == ["Laps", "Duration", "Distance (km)", "Route", "Avg. Pulse", "Shoes"])
    }

    @Test func whereTheTwoCannotBeOneItIsTheSecondOfThatName() throws {
        let (device, running) = try device()
        _ = try own("Running", [("f1", "Laps", "number", nil)], tracksSets: true, on: device)
        try Self.leave(Samples.run(), on: running, in: device.context)
        #expect(try settle(device))
        #expect(try device.own.map(\.name) == ["Running", "Running (2)"])
    }

    /// More than an exercise can hold: nothing is left out for that.
    @Test func anEntryWithSevenValuesKeepsThem() throws {
        let (device, running) = try device()
        let seven: [Samples.Field] = (1...7).map { ("g\($0)", "Lap \($0)", "time", Double($0 * 60)) }
        try Self.leave(seven, on: running, in: device.context)
        try Self.leave(seven, on: running, in: device.context)
        #expect(try settle(device))
        #expect(try device.own.map(\.fields.count) == [7])
    }

    /// Another device logged a workout before it heard that a field of the
    /// user's own exercise has another title: the key, drawn at random, says
    /// it is that one still.
    @Test func aRetitledFieldIsNoSecondOne() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", [("f_1a2b3c4d", "Time", "time", nil)], on: device)
        let entry = try Self.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, in: device.context)
        let more = try Self.leave([("f_1a2b3c4d", "Hold", "time", 50.0), ("f_5e6f7a8b", "Grip", "text", "Hook")], on: hang, in: device.context)
        #expect(try ExtraValues.settle(in: device.context))
        try device.context.save()
        try device.expectEveryValueHasItsField()
        #expect(hang.sortedFields.map(\.label) == ["Time", "Grip"])
        #expect(entry.sets.first?.values.filter { !$0.isEmpty }.map { "\($0.label) \($0.numberValue ?? 0)" } == ["Time 45.0"])
        #expect(more.sets.first?.sortedValues.map(\.numberValue) == [50, nil])
        #expect(try ExtraValues.settle(in: device.context) == false)
    }

    /// Also where another field has the old title now.
    @Test func aRetitledFieldKeepsItsValuesBesideOneOfItsOldTitle() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", [("f_1a2b3c4d", "Time", "time", nil), ("f_5e6f7a8b", "Hold", "time", nil)], on: device)
        let entry = try Self.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, in: device.context)
        #expect(try ExtraValues.settle(in: device.context))
        #expect(entry.sets.first?.sortedValues.map(\.numberValue) == [45, nil])
    }

    /// Only a drawn key says that, only of the same kind, and only in an
    /// exercise of the user's own: `f1` is Laps here and a distance there.
    @Test func aCountedKeyOrAnotherKindIsNoSuchField() throws {
        let (device, running) = try device()
        let lauf = try own("Lauf", [("f1", "Laps", "number", nil), ("f_1a2b3c4d", "Route", "text", nil)], on: device)
        try Self.leave([("f1", "Distance (km)", "number", 5.2)], on: lauf, in: device.context)
        try Self.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: lauf, in: device.context)
        running.fields.first { $0.key == "f2" }?.key = "f_00000002"
        let under = try Self.leave([("f_00000002", "Elevation (m)", "number", 500.0)], on: running, in: device.context)
        #expect(try settle(device))
        #expect(Set(lauf.fields.map(\.label)) == ["Laps", "Route", "Distance (km)", "Hold"])
        #expect(under.catalogKey == nil)
    }

    @Test func anEmptyOneGoes() throws {
        let (device, running) = try device()
        let entry = try Self.leave([("f1", "Duration", "time", 600.0), ("f4", "Route", "text", nil), ("f5", "Avg. Pulse", "heartRate", nil)], on: running, in: device.context)
        #expect(try settle(device))
        #expect(entry.definitionID == running.id)
        #expect(entry.sets.first?.sortedValues.map(\.label) == ["Duration", "Distance (km)", "Heart Rate"])
    }

    @Test func helpIsNoValueWithoutAField() throws {
        let device = try ImportTestDevice()
        let pullUp = try #require(try device.definitions.first { $0.catalogKey == "pull-up" })
        let entry = try Self.leave([("weight", "Assist", "assistance", 25.0), ("reps", "Reps", "reps", 8.0)], on: pullUp, in: device.context)
        entry.assistance = .machine
        #expect(try ExtraValues.settle(in: device.context) == false)
    }

    @Test func aSecondTimeThereIsNothingToDo() throws {
        let (device, running) = try device()
        for run in [Samples.run(), Samples.run(keys: ["f1", "f3", "f4", "f5"]), [("f2", "Elevation (m)", "number", 500.0)]] {
            try Self.leave(run, on: running, in: device.context)
        }
        try Self.leave(Samples.backSquat, on: try #require(try device.definitions.first { $0.catalogKey == "back-squat" }), in: device.context)
        #expect(try settle(device))
        let after = try device.export()
        #expect(try settle(device) == false)
        #expect(!device.context.hasChanges)
        #expect(try device.export().exercises == after.exercises)
    }

    /// Looked for once after the update, and again only when something came.
    @Test func itIsLookedForOnlyWhenItIsDue() throws {
        let defaults = try #require(UserDefaults(suiteName: "ExtraValuesTests-\(UUID().uuidString)"))
        let (device, running) = try device()
        #expect(ExtraValues.areDue(defaults: defaults))
        #expect(try ExtraValues.settleIfDue(in: device.context, defaults: defaults) == false)
        try Self.leave(Samples.run(), on: running, in: device.context)
        #expect(try ExtraValues.settleIfDue(in: device.context, defaults: defaults) == false)
        ExtraValues.setDue(true, defaults: defaults)
        #expect(try ExtraValues.settleIfDue(in: device.context, defaults: defaults))
        #expect(!ExtraValues.areDue(defaults: defaults))
    }

    // MARK: Before that is done

    /// With a server it may take a while until they are settled. What the
    /// user does meanwhile takes none of them for something else.
    @Test func mergingLeavesAValueWithoutAFieldAsItIs() throws {
        let device = try ImportTestDevice()
        let laps: [Samples.Field] = [("f1", "Laps", "number", nil), ("f2", "Duration", "time", nil)]
        let (from, to) = (try own("Lauf", laps, on: device), try own("Runden", laps + [("f7", "Route", "text", nil)], on: device))
        let entry = try Self.leave(Samples.run(), on: from, in: device.context)
        let before = try device.logged
        try ExerciseMerging.merge(from, into: to, mapping: .suggested(from: BackupExporter.record(from), into: BackupExporter.record(to)), in: device.context)
        try device.context.save()
        #expect(try device.logged == before)
        let set = try #require(entry.sets.first)
        #expect(set.values.first { $0.fieldKey == "f1" }?.isEmpty == true, "Laps, which nobody counted")
        #expect(set.values.first { $0.fieldKey == "f7" }?.textValue == "Old Mill", "found by its title")
        #expect(Set(set.values.map(\.fieldKey)).count == set.values.count)
        #expect(try settle(device))
        #expect(try device.own.map(\.name) == ["Runden"])
    }

    /// The editor deletes what was logged under a field that goes, and
    /// nothing else; it converts what was logged under one that changes.
    @Test func editingLeavesAValueWithoutAFieldAsItIs() throws {
        let device = try ImportTestDevice()
        let lauf = try own("Lauf", [("f1", "Laps", "number", nil), ("f2", "Duration", "time", nil), ("f5", "Shoes", "text", nil)], on: device)
        let mixed = try Self.leave(Samples.run(), on: lauf, in: device.context)
        let clean = try Self.leave([("f1", "Laps", "number", 12.0), ("f2", "Duration", "time", 900.0), ("f5", "Shoes", "text", "Red")], on: lauf, in: device.context)
        let before = BackupExporter.record(lauf).fields

        // Laps are text now, Duration is called Time, Shoes go and Route is new.
        lauf.fields.first { $0.key == "f1" }?.type = .text
        lauf.fields.first { $0.key == "f2" }?.label = "Time"
        let shoes = try #require(lauf.fields.first { $0.key == "f5" })
        lauf.fields.removeAll { $0.key == "f5" }
        device.context.delete(shoes)
        let route = FieldDefinition(key: "f_1a2b3c4d", label: "Route", typeRawValue: "text", orderIndex: 3, definition: lauf)
        device.context.insert(route)
        lauf.fields.append(route)
        for entry in [mixed, clean] { ExerciseMerging.follow(lauf, with: entry, from: before, in: device.context) }
        try device.context.save()

        func values(_ entry: ExerciseEntry) -> [String] {
            (entry.sets.first?.sortedValues ?? []).filter { !$0.isEmpty }.map { "\($0.label) \($0.textValue ?? $0.numberValue.map { "\($0)" } ?? "")" }
        }
        #expect(values(clean) == ["Laps 12", "Time 900.0"])
        #expect(values(mixed) == ["Time 1745.0", "Route Old Mill", "Distance (km) 5.2", "Avg. Pulse 151.0"])
        #expect(try settle(device))
    }
}

// MARK: - On two devices

/// Two iPhones with one server, both with the same workouts from an import
/// of before.
@MainActor
struct ExtraValuesSyncTests {
    private typealias Device = SyncTestDevice
    private let server = MemorySyncServer()
    private let clock = SyncTestClock()

    private func pair() async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock) { device in
            let running = try #require(try device.catalogExercises.first { $0.catalogKey == "running" })
            for number in 1...3 {
                let id = try #require(UUID(uuidString: "00000000-0000-4000-8000-00000000000\(number)"))
                try ExtraValuesTests.leave(ImportSamples.run(keys: number == 2 ? ["f1", "f3", "f4", "f5"] : ["f1", "f2", "f3", "f4"]), on: running, id: id, in: device.context)
            }
        }
    }

    private func expectOneRunning(_ device: Device, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(try device.ownExercises.map(\.name) == ["Running"], sourceLocation: sourceLocation)
        let own = try #require(try device.ownExercises.first, sourceLocation: sourceLocation)
        #expect(own.sortedFields.map(\.label) == ["Distance (km)", "Duration", "Route", "Avg. Pulse"], sourceLocation: sourceLocation)
        for workout in try device.workouts {
            #expect(workout.exercises.map(\.definitionID) == [own.id], sourceLocation: sourceLocation)
        }
        #expect(try ExtraValues.settle(in: device.context) == false, "every value has its field", sourceLocation: sourceLocation)
    }

    /// Both settle what they have before either hears of the other: one
    /// Running of the user's own comes of it, and no "Running 2".
    @Test func twoDevicesComeToOneExercise() async throws {
        let (one, other) = try await pair()
        for device in [one, other] {
            #expect(try ExtraValues.settle(in: device.context))
            try device.save()
            clock.advance()
        }
        for device in [one, other, one] {
            #expect(try await device.run.run() == .synced)
            clock.advance()
        }
        try Device.expectSame(one, other)
        for device in [one, other] { try expectOneRunning(device) }
        let reports = one.told + other.told
        #expect(reports.allSatisfy { $0.renamed.isEmpty && $0.conflicts.isEmpty })
    }

    /// One gives a field another title while the other logs a workout under
    /// the old one: it is one field after that, not two.
    @Test func aFieldRetitledMeanwhileStaysOne() async throws {
        let (one, other) = try await Device.pair(on: server, clock: clock) { try $0.addExercise("Dead Hang", fields: [("f_1a2b3c4d", "Hold")]) }
        try #require(one.ownExercises.first?.fields.first).label = "Time"
        try one.save()
        clock.advance()
        let hang = try #require(try other.ownExercises.first)
        try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "number", 45.0)], on: hang, in: other.context)
        for device in [one, other, one] { #expect(try await device.run.run() == .synced) }
        for device in [one, other] {
            #expect(try ExtraValues.settle(in: device.context))
            try device.save()
            clock.advance()
        }
        for device in [one, other, one] { #expect(try await device.run.run() == .synced) }
        try Device.expectSame(one, other)
        for device in [one, other] {
            #expect(try device.ownExercises.map { $0.fields.map(\.label) } == [["Time"]])
            #expect(try device.workouts.first?.exercises.first?.sets.first?.values.map(\.label) == ["Time"])
        }
    }

    /// The usual case: the second one gets what the first one did.
    @Test func whatOneSettledTheOtherGets() async throws {
        let (one, other) = try await pair()
        #expect(try ExtraValues.settle(in: one.context))
        try one.save()
        for device in [one, other] { #expect(try await device.run.run() == .synced) }
        try Device.expectSame(one, other)
        for device in [one, other] { try expectOneRunning(device) }
    }
}
