import Foundation
import Testing
@testable import HippoTrophy

/// What the exercise editor says before Save: which field changes reach into
/// logged values, and which of them lose something. That it is also what then
/// happens is in `EditExerciseTests`.
@MainActor
struct FieldChangeImpactTests {
    private typealias Samples = ImportSamples

    private static let distance: Samples.Field = ("f_00000001", "Distance", "number", nil)
    private static let pace: Samples.Field = ("f_00000002", "Pace", "text", nil)

    private func number(_ number: Double?) -> Samples.Field {
        (Self.distance.key, Self.distance.label, Self.distance.type, number)
    }

    private func text(_ text: String?) -> Samples.Field {
        (Self.pace.key, Self.pace.label, Self.pace.type, text)
    }

    /// One workout or template with an entry for each list of sets.
    private func logged(_ entries: [[Samples.Field]]..., isTemplate: Bool = false) -> [LoggedEntry] {
        let id = UUID()
        return entries.map { sets in
            var record = Samples.entry("Fox Run")
            record.sets = sets.flatMap { Samples.entry("Fox Run", $0).sets }
            return LoggedEntry(workoutID: id, isInTemplate: isTemplate, record: record)
        }
    }

    private func impact(
        _ logged: [LoggedEntry], from tracked: Bool = false, tracksSets: Bool = false,
        _ change: (inout ExerciseFieldDrafts) -> Void = { _ in }
    ) -> FieldChangeImpact {
        let before = Samples.exercise("Fox Run", [Self.distance, Self.pace], tracksSets: tracked)
        var drafts = ExerciseFieldDrafts(before.fields.map { field in
            let type = FieldType(rawValue: field.type)!
            return FieldDraft(key: field.key, label: field.label, type: type, storedID: UUID(), originalType: type)
        })
        change(&drafts)
        return FieldChangeImpact(before: before, drafts: drafts, tracksSets: tracksSets, logged: logged)
    }

    @Test func aTitleCostsNothing() {
        let impact = impact(logged([[number(5)]])) { $0.change(0) { $0.label = "Distance (km)" } }
        #expect(impact.isEmpty)
        #expect(!impact.losesData)
    }

    @Test func aRemovedFieldSaysWhatGoesWithItAndWhereFrom() {
        let all = logged([[number(5), text("6:10")]], [[number(6)]]) + logged([[number(7)]]) + logged([[number(nil)]]) + logged([[number(8)]], isTemplate: true)
        let impact = impact(all) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 4 logged values in 2 workouts and 1 template."])
        #expect(impact.lines.map(\.label) == ["Distance"])
        #expect(impact.lines.map(\.lost) == [4])
        #expect(impact.losesData)
    }

    @Test func aTemplateAloneIsNoWorkout() {
        let impact = impact(logged([[number(8)]], isTemplate: true)) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted, and with it 1 logged value in 1 template."])
    }

    @Test func removingAFieldNothingLoggedLosesNothing() {
        let impact = impact(logged([[number(nil)]])) { $0.remove($0.all[0].id) }
        #expect(impact.lines.map(\.text) == ["Will be deleted. Nothing logged it yet."])
        #expect(!impact.losesData)
    }

    @Test func aNewFieldIsAddedEmptyToEveryLoggedWorkout() {
        let all = logged([[number(5)]]) + logged([[]]) + logged([[number(5)]], isTemplate: true)
        let impact = impact(all) { $0.addNew("Incline", .number) }
        #expect(impact.lines.map(\.label) == ["Incline"])
        #expect(impact.lines.map(\.text) == ["New. Added empty to 2 logged workouts — nothing was measured there."])
        #expect(!impact.losesData)
    }

    @Test func aNewFieldOnAnUntrainedExerciseIsJustNew() {
        for all in [[], logged([[number(5)]], isTemplate: true)] {
            let impact = impact(all) { $0.addNew("", .number) }
            #expect(impact.lines.map(\.label) == ["Untitled field"])
            #expect(impact.lines.map(\.text) == ["New field."])
        }
    }

    @Test func aTypeChangeThatReadsEveryValueLosesNothing() {
        let impact = impact(logged([[number(5)]]) + logged([[number(2.5)]])) { $0.change(0) { $0.type = .text } }
        #expect(impact.lines.map(\.text) == ["Number → Text. 2 logged values converted."])
        #expect(!impact.losesData)
    }

    @Test func aTypeChangeThatCannotReadAValueSaysHowMany() {
        let impact = impact(logged([[text("12")]]) + logged([[text("easy")]])) { $0.change(1) { $0.type = .number } }
        #expect(impact.lines.map(\.text) == ["Text → Number. 2 logged values converted, 1 of them cannot be read and will be cleared."])
        #expect(impact.lines.map(\.lost) == [1])
    }

    /// Saving leaves a value under no field as it is, so there is nothing to
    /// say of it.
    @Test func aValueUnderNoFieldCostsNothing() {
        #expect(impact(logged([[number(5), ("f9", "Shoes", "text", "Red")]])).isEmpty)
    }

    /// Unless a new field is the one it was meant for.
    @Test func aNewFieldTakesInWhatWasLoggedUnderItsTitle() {
        let all = logged([[("f8", "route", "text", "Old Mill")]]) + logged([[("f9", "Route", "number", 1.0)]])
        let impact = impact(all) { $0.addNew("Route", .text) }
        #expect(impact.lines.map(\.text) == [
            "New. Takes in 1 value logged under this title. Added empty to 1 logged workout — nothing was measured there."
        ])
        #expect(!impact.losesData)
    }

    /// More templates than workouts have a value for it: the workouts left
    /// empty are still counted by themselves.
    @Test func whatATemplateBringsFillsNoWorkout() {
        let edge: Samples.Field = ("f9", "Edge", "number", 20.0)
        let templates = logged([[edge]], isTemplate: true) + logged([[edge]], isTemplate: true)
        #expect(impact(logged([[edge]]) + templates) { $0.addNew("Edge", .number) }.lines.map(\.text) == [
            "New. Takes in 3 values logged under this title."
        ])
        #expect(impact(logged([[number(5)]]) + templates) { $0.addNew("Edge", .number) }.lines.map(\.text) == [
            "New. Takes in 2 values logged under this title. Added empty to 1 logged workout — nothing was measured there."
        ])
    }

    @Test func turningTrackSetsOffSaysWhatSplitsLastAndLosesNothing() {
        let sets = [[number(1)], [number(2)]]
        func text(_ all: [LoggedEntry], tracksSets: Bool = false) -> String? {
            impact(all, from: true, tracksSets: tracksSets).splitLine?.text
        }
        let rest = "several sets of this exercise. Each set becomes an entry of its own, in the same order."
        let one = logged(sets) + logged([[number(3)]])
        #expect(impact(one, from: true).message == "No sets: 1 workout holds \(rest)")
        #expect(!impact(one, from: true).losesData)
        #expect(text(one + logged(sets, isTemplate: true)) == "1 workout and 1 template hold \(rest)")
        #expect(text(logged(sets, isTemplate: true)) == "1 template holds \(rest)")
        #expect(text(logged([[number(3)]])) == nil)
        #expect(text(one, tracksSets: true) == nil)
        #expect(impact(one, from: false).splitLine == nil)
        #expect(impact(one, from: true) { $0.remove($0.all[0].id) }.lines.map(\.label) == ["Distance", "No sets"])
    }
}

/// What is done to the fields in the editor, for the tests of that.
extension ExerciseFieldDrafts {
    mutating func change(_ index: Int, _ change: (inout FieldDraft) -> Void) {
        var draft = all[index]
        change(&draft)
        update(draft)
    }

    mutating func addNew(_ label: String, _ type: FieldType) {
        guard var draft = add(type) else { return }
        draft.label = label
        update(draft)
    }
}
