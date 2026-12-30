import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// An own exercise edited with workouts logged from it: what is said before
/// Save, beside what is in the store after it. Some of the values were logged
/// under another title or key than their field has.
@MainActor
struct EditExerciseTests {
    private typealias Samples = ImportSamples

    private static let hold: [Samples.Field] = [("f_1a2b3c4d", "Time", "time", nil), ("f_5e6f7a8b", "Grip", "text", nil)]

    private func own(_ name: String, _ fields: [Samples.Field], on device: ImportTestDevice) throws -> ExerciseDefinition {
        try ExerciseShelf(device.context).insert(Samples.exercise(name, fields), named: name)
    }

    /// What the editor does from opening to Save.
    private func edit(_ definition: ExerciseDefinition, on device: ImportTestDevice, _ change: (inout ExerciseFieldDrafts) -> Void) throws -> FieldChangeImpact {
        let entries = ExerciseHistory.fetch(in: device.context).entries(loggedFrom: definition.id)
        var drafts = ExerciseFieldDrafts(definition.sortedFields.map(FieldDraft.init(stored:)))
        change(&drafts)
        let impact = FieldChangeImpact(
            before: BackupExporter.record(definition), drafts: drafts, tracksSets: definition.tracksSets, logged: entries.map { LoggedEntry($0) }
        )
        ExerciseMerging.edit(definition, to: drafts, loggedIn: entries, in: device.context)
        try device.context.save()
        return impact
    }

    private func filled(_ entry: ExerciseEntry?) -> [String] {
        (entry?.sets.first?.sortedValues ?? []).filter { !$0.isEmpty }
            .map { "\($0.fieldKey) \($0.label) \($0.type.rawValue) \($0.textValue ?? $0.numberValue.map { "\($0)" } ?? "")" }
    }

    // MARK: Deleting

    @Test func aDeletedFieldCountsValuesUnderItsOldTitle() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", Self.hold, on: device)
        let entry = try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "time", 45.0), ("f_5e6f7a8b", "Grip", "text", "Hook")], on: hang, in: device.context)
        let impact = try edit(hang, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 1 logged value in 1 workout."])
        #expect(impact.losesData)
        #expect(filled(entry) == ["f_5e6f7a8b Grip text Hook"])
    }

    @Test func aDeletedFieldCountsValuesUnderAnotherKey() throws {
        let device = try ImportTestDevice()
        let lauf = try own("Lauf", [("f1", "Distance (km)", "number", nil), ("f2", "Duration", "time", nil)], on: device)
        let odd = try ExtraValuesTests.leave([("f3", "Distance (km)", "number", 5.2), ("f2", "Duration", "time", 900.0)], on: lauf, in: device.context)
        let clean = try ExtraValuesTests.leave([("f1", "Distance (km)", "number", 7.0)], on: lauf, in: device.context)
        let impact = try edit(lauf, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 2 logged values in 2 workouts."])
        #expect(filled(odd) == ["f2 Duration time 900.0"])
        #expect(filled(clean) == [])
    }

    /// What is not the field's for sure is not counted, and stays: tidying up
    /// later brings a field for it.
    @Test func aValueWithNeitherKeyNorTitleStaysAndGetsAFieldLater() throws {
        let device = try ImportTestDevice()
        let lauf = try own("Lauf", [("f1", "Laps", "number", nil), ("f2", "Duration", "time", nil)], on: device)
        let entry = try ExtraValuesTests.leave([("f1", "Distance (km)", "number", 5.2)], on: lauf, in: device.context)
        let impact = try edit(lauf, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted. Nothing logged it yet."])
        #expect(filled(entry) == ["f1 Distance (km) number 5.2"])
        #expect(try ExtraValues.settle(in: device.context))
        #expect(lauf.sortedFields.map(\.label) == ["Duration", "Distance (km)"])
        #expect(filled(entry).map { $0.contains("Distance (km) number 5.2") } == [true])
    }

    @Test func aDeletedWeightTakesTheHelpAlong() throws {
        let device = try ImportTestDevice()
        let dips = try own("Otter Dips", [("weight", "Weight", "weight", nil), ("reps", "Reps", "reps", nil)], on: device)
        let entry = try ExtraValuesTests.leave([("weight", "Assist", "assistance", 20.0), ("reps", "Reps", "reps", 8.0)], on: dips, in: device.context)
        entry.assistance = .machine
        #expect(try edit(dips, on: device) { _ in }.isEmpty)
        #expect(filled(entry) == ["weight Assist assistance 20.0", "reps Reps reps 8.0"])
        let impact = try edit(dips, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 1 logged value in 1 workout."])
        #expect(filled(entry) == ["reps Reps reps 8.0"])
    }

    // MARK: Deleting one and adding one

    @Test func aNewFieldPromisesNothingThatGoesWithTheOldOne() throws {
        let device = try ImportTestDevice()
        let lauf = try own("Lauf", [("f1", "Route", "text", nil), ("f2", "Duration", "time", nil)], on: device)
        let entry = try ExtraValuesTests.leave([("f3", "Route", "text", "Old Mill"), ("f2", "Duration", "time", 900.0)], on: lauf, in: device.context)
        let impact = try edit(lauf, on: device) {
            $0.remove($0.all[0].id)
            $0.addNew("Route", .text)
        }
        #expect(impact.lines.map(\.text) == [
            "Will be deleted, and with it 1 logged value in 1 workout.",
            "New. Added empty to 1 logged workout — nothing was measured there.",
        ])
        #expect(filled(entry) == ["f2 Duration time 900.0"])
    }

    @Test func aNewFieldPromisesNothingThatStaysWithTheRetitledOne() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", Self.hold, on: device)
        let entry = try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, in: device.context)
        let impact = try edit(hang, on: device) { $0.addNew("Hold", .time) }
        #expect(impact.lines.map(\.text) == ["New. Added empty to 1 logged workout — nothing was measured there."])
        #expect(filled(entry) == ["f_1a2b3c4d Time time 45.0"])
    }

    // MARK: Another kind, another title

    @Test func anotherKindCountsValuesUnderTheOldTitle() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", Self.hold, on: device)
        let entry = try ExtraValuesTests.leave([("f_1a2b3c4d", "Time", "time", 45.0), ("f_5e6f7a8b", "Grip style", "text", "Hook")], on: hang, in: device.context)
        let impact = try edit(hang, on: device) { $0.change(1) { $0.type = .number } }
        #expect(impact.lines.map(\.text) == ["Text → Number. 1 logged value converted, 1 of them cannot be read and will be cleared."])
        #expect(filled(entry) == ["f_1a2b3c4d Time time 45.0"])
    }

    @Test func anotherTitleLosesNothing() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", Self.hold, on: device)
        let retitled = try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, in: device.context)
        let foreign = try ExtraValuesTests.leave([("f9", "Pause", "time", 30.0)], on: hang, in: device.context)
        let impact = try edit(hang, on: device) { $0.change(0) { $0.label = "Seconds" } }
        #expect(impact.isEmpty)
        #expect(filled(retitled) == ["f_1a2b3c4d Seconds time 45.0"])
        #expect(filled(foreign) == ["f9 Pause time 30.0"])
    }

    // MARK: Where an old title comes from

    /// A workout opened for editing, a field retitled from its picker, and
    /// the workout's changes discarded.
    @Test func whatDiscardingAWorkoutBroughtBackIsCounted() throws {
        let device = try ImportTestDevice()
        let hang = try own("Dead Hang", [("f_1a2b3c4d", "Hold", "time", nil), ("f_5e6f7a8b", "Grip", "text", nil)], on: device)
        let entry = try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, in: device.context)
        let session = try #require(entry.session)
        let opened = WorkoutSnapshot(session: session)
        #expect(try edit(hang, on: device) { $0.change(0) { $0.label = "Time" } }.isEmpty)
        opened.restore(session, in: device.context)
        try device.context.save()
        #expect(filled(session.exercises.first) == ["f_1a2b3c4d Hold time 45.0"])

        let impact = try edit(hang, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 1 logged value in 1 workout."])
        #expect(filled(session.exercises.first) == [])
    }

    /// The watch starts a template it was told of before a field got another
    /// title on the iPhone.
    @Test func whatTheWatchLoggedUnderTheOldTitleIsCounted() throws {
        let device = try ImportTestDevice()
        let defaults = try #require(UserDefaults(suiteName: "EditExerciseTests-\(UUID().uuidString)"))
        let hang = try own("Dead Hang", [("f_1a2b3c4d", "Hold", "time", nil), ("f_5e6f7a8b", "Grip", "text", nil)], on: device)
        try ExtraValuesTests.leave([("f_1a2b3c4d", "Hold", "time", 45.0)], on: hang, isTemplate: true, in: device.context)
        var log = WatchLog()
        log.receive(try WatchContextBuilder(context: device.context, defaults: defaults).make(running: nil, watchWorkoutID: nil, applied: [:]))
        #expect(try edit(hang, on: device) { $0.change(0) { $0.label = "Time" } }.isEmpty)
        log.start(try #require(log.templates.first), at: .now)
        let operations = WatchOperations(context: device.context, running: RunningWorkoutCenter(defaults: defaults), defaults: defaults) { _ in }
        _ = try #require(operations.apply(log.pending, after: [:]))
        let trained = try #require(try device.entries.first { !$0.isInTemplate })
        #expect(filled(trained) == ["f_1a2b3c4d Hold time 45.0"])

        let impact = try edit(hang, on: device) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 2 logged values in 1 workout and 1 template."])
        #expect(filled(trained) == [])
    }

    // MARK: Whatever is changed

    /// The lines as they would have to be, told from the store before and
    /// after Save alone, are the lines that were shown.
    @Test func whatIsSaidIsWhatHappens() throws {
        let device = try ImportTestDevice()
        let context = device.context
        var losses = 0
        for seed in 1...400 {
            var random = SyncTestRandom(seed: seed)
            func pick<T>(_ items: [T]) -> T { items.randomElement(using: &random)! }
            func chance(_ of: Int) -> Bool { Int.random(in: 0..<of, using: &random) == 0 }
            let titles = ["Distance", "Pace", "Mood", "Level"]
            let keys = ["f1", "f2", "f_00000001", "f_00000002", "f_00000003"]
            func anyField() -> Samples.Field { (pick(keys), pick(titles), pick(FieldType.custom).rawValue, nil) }

            var fields = (0..<Int.random(in: 1...3, using: &random)).map { _ in anyField() }
            for type in FieldType.standard where chance(3) { fields.append((type.rawValue, type.displayName, type.rawValue, nil)) }
            var known = Set<String>()
            fields = fields.filter { known.insert($0.key).inserted }
            let exercise = try own("Fox Run \(seed)", fields, on: device)

            /// Some were logged before the field had its title, or under none.
            func value() -> Samples.Field {
                var field = chance(4) ? anyField() : pick(fields)
                if chance(5) { field.label = pick(titles) }
                field.value = field.type == "text" ? pick(["12", "easy", "1:30", "3 of 4", nil]) : pick([7.0, 90.0, 142.0, nil])
                return field
            }
            var entries: [ExerciseEntry] = []
            for number in 0..<3 {
                let sets = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                    var used = Set<String>()
                    return (0..<Int.random(in: 1...4, using: &random)).map { _ in value() }.filter { used.insert($0.key).inserted }
                }
                entries.append(try ExtraValuesTests.leave(sets, on: exercise, id: UUID(), isTemplate: number == 2, in: context))
            }

            struct Before { let isInTemplate: Bool; let workout: UUID; let value: FieldValue }
            let before = entries.flatMap { entry in
                entry.sets.flatMap(\.values).filter { !$0.isEmpty }.map { Before(isInTemplate: entry.isInTemplate, workout: entry.session!.id, value: $0) }
            }
            let ids = before.map(\.value.id)
            var drafts = ExerciseFieldDrafts([])
            let impact = try edit(exercise, on: device) { edited in
                for _ in 0..<Int.random(in: 1...4, using: &random) {
                    let index = edited.all.indices.randomElement(using: &random)
                    switch Int.random(in: 0..<4, using: &random) {
                    case 0: edited.addNew(pick(titles), pick(FieldType.custom))
                    case 1: if let index { edited.remove(edited.all[index].id) }
                    case 2: if let index, !edited.all[index].type.isStandard { edited.change(index) { $0.label = pick(titles) } }
                    default: if let index, !edited.all[index].type.isStandard { edited.change(index) { $0.type = pick(FieldType.custom) } }
                    }
                }
                drafts = edited
            }

            let after = Dictionary(uniqueKeysWithValues: entries.flatMap { $0.sets.flatMap(\.values) }.map { ($0.id, $0) })
            let deleted = zip(ids, before).filter { after[$0.0] == nil }.map(\.1)
            let missing = ids.filter { after[$0]?.isEmpty ?? true }.count
            losses += missing
            #expect(impact.lines.map(\.lost).reduce(0, +) == missing, "Seed \(seed)")

            let removed = drafts.all.filter(\.isRemoved)
            #expect(removed.compactMap { impact.line(for: $0)?.lost }.reduce(0, +) == deleted.count, "Seed \(seed)")
            if removed.count == 1, !deleted.isEmpty {
                let workouts = Set(deleted.filter { !$0.isInTemplate }.map(\.workout)).count
                let places = [
                    workouts == 0 ? nil : workouts == 1 ? "1 workout" : "\(workouts) workouts", deleted.contains(where: \.isInTemplate) ? "1 template" : nil,
                ].compactMap(\.self).joined(separator: " and ")
                let text = "Will be deleted, and with it \(deleted.count) logged value\(deleted.count == 1 ? "" : "s") in \(places)."
                #expect(impact.line(for: removed[0])?.text == text, "Seed \(seed)")
            }

            for draft in drafts.active {
                let arrived = zip(ids, before).filter { after[$0.0]?.fieldKey == draft.key }
                let cleared = arrived.filter { after[$0.0]!.isEmpty }.count
                let text = impact.line(for: draft)?.text
                if draft.storedID == nil {
                    let without = 2 - Set(arrived.map(\.1).filter { !$0.isInTemplate }.map(\.workout)).count
                    let takes = arrived.isEmpty ? "" : " Takes in \(arrived.count) value\(arrived.count == 1 ? "" : "s") logged under this title."
                    let empty = without == 0 ? "" : " Added empty to \(without) logged workout\(without == 1 ? "" : "s") — nothing was measured there."
                    #expect(text == "New.\(takes)\(empty)", "Seed \(seed)")
                } else if draft.type != draft.originalType {
                    let converted = arrived.isEmpty ? "" : " \(arrived.count) logged value\(arrived.count == 1 ? "" : "s") converted"
                    let end = arrived.isEmpty ? "" : cleared == 0 ? "." : ", \(cleared) of them cannot be read and will be cleared."
                    #expect(text == "\(draft.originalType!.displayName) → \(draft.type.displayName).\(converted)\(end)", "Seed \(seed)")
                } else {
                    #expect(text == nil && cleared == 0, "Seed \(seed)")
                }
            }
            // So that the store stays small.
            for session in entries.compactMap(\.session) { context.delete(session) }
            try context.save()
        }
        #expect(losses > 200, "the edits lose something now and then")
    }
}
