import Foundation
import Testing
@testable import HippoTrophy

/// A field is known by its title and kind, never by its key: what the cases
/// in `FieldFitCases` come to, spelled out.
@MainActor
struct FieldFitTests {
    private func places(_ name: String) throws -> [FieldFit.Place] {
        let found = try #require(FieldFitCases.fields.first { $0.name == name })
        return FieldFit(found.fields, into: found.target).places
    }

    @Test func aFieldGoesWhereItsTitleAndKindAre() throws {
        #expect(try places("the same fields under each other's keys") == [.sure("f2"), .sure("f1"), .sure("f3")])
        #expect(try places("fewer fields than the target has") == [.sure("reps")])
        #expect(try places("the same title of another kind is another field") == [.nowhere])
    }

    @Test func ofTheSameKindAloneItMayBe() throws {
        #expect(try places("one of the same kind under another title") == [.sure("f2"), .sure("f1"), .maybe(["f3"])])
        #expect(try places("the same key, and the kind too, is not the same field") == [.maybe(["f2"])])
        #expect(try places("weight and reps under another title may be them") == [.maybe(["weight"]), .maybe(["reps"])])
        #expect(try places("two fields it may be") == [.maybe(["f2", "f3"])])
        #expect(try places("one of two is taken by its title") == [.sure("f2"), .maybe(["f3"])])
        #expect(try places("two of a kind for two places") == [.maybe(["f2", "f3"]), .maybe(["f2", "f3"])])
    }

    @Test func withNothingLeftOfItsKindItHasNoPlace() throws {
        #expect(try places("one of a kind the target does not have") == [.sure("f2"), .sure("f1"), .nowhere, .maybe(["f3"])])
        #expect(try places("two of a kind for one place") == [.maybe(["f2"]), .nowhere])
    }

    @Test func twoOfOneTitleAreToldApart() throws {
        #expect(try places("two of one title go by their order") == [.sure("f1"), .sure("f2")])
        #expect(try places("two of one title go by their keys where those are the same") == [.sure("f2")])
    }

    @Test func aDrawnKeyTellsARetitledFieldOfOneExercise() {
        let places = FieldFitCases.ofOneExercise.map { FieldFit($0.fields, into: $0.target, isOneExercise: true).places[0] }
        #expect(places == [.sure("f_1a2b3c4d"), .sure("f_1a2b3c4d"), .nowhere, .maybe(["f1"])])
        let (_, fields, target) = FieldFitCases.ofOneExercise[0]
        #expect(FieldFit(fields, into: target).places == [.maybe(["f_1a2b3c4d"])], "of two exercises it says nothing")
    }

    @Test func oneThatDoesNotFitDecidesForAll() {
        let verdicts = Dictionary(uniqueKeysWithValues: FieldFitCases.file.fields.map { ($0.name, $0.verdict) })
        #expect(verdicts["no fields at all"] == "fits")
        #expect(verdicts["one of the same kind under another title"] == "maybe")
        #expect(verdicts["one of a kind the target does not have"] == "doesNotFit")
    }

    @Test func anExerciseIsTheCatalogsOnlyWithEveryField() {
        let results = FieldFitCases.file.catalog.map { ($0.name, $0.result, $0.reason?.kind, $0.reason?.fields) }
        #expect(results.map(\.0) == FieldFitCases.catalog.map(\.name))
        #expect(results.map(\.1) == ["fits", "maybe", "not", "not", "not", "not", "fits"])
        #expect(results.map(\.2) == [nil, nil, "fields", "fields", "sets", "sides", nil])
        #expect(results[2].3 == ["Route"])
        #expect(results[3].3 == ["Route", "Shoes"])
    }

    @Test func oneNameIsOneOwnExerciseWhereTheTwoCanBeOne() {
        let own = FieldFitCases.file.own
        #expect(own.map(\.becomes) == ["Lauf", "Lauf", "Lauf (2)", "Lauf (2)", "Lauf (2)", "Lauf (2)", "Lauf (3)"])
        #expect(own.map(\.isNew) == [true, false, true, true, true, false, true])
        #expect(own[1].moves == ["f2": "f2"], "Laps and Distance have one key, and are two")
    }

    @Test func whatAnEntryLoggedIsWhatIsFilled() {
        let entries = FieldFitCases.file.entries
        #expect(entries.map { $0.places.map(\.place) } == [
            ["sure", "sure"], ["sure", "sure", "nowhere", "maybe"], ["sure"], ["sure", "nowhere"], ["sure", "sure"], ["sure", "sure"],
        ])
        #expect(entries[1].places.map(\.keys) == [["f2"], ["f1"], [], ["f3"]])
        #expect(Set(entries[4].logged.map(\.key)).count == 2, "one key for two is two fields")
        #expect(entries[5].logged.first == FieldFitCases.field("weight", "Weight", "weight"))
    }
}
