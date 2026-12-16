import Foundation
import Testing
@testable import HippoTrophy

/// Two versions of a document brought together. The cases are in
/// `DocumentMergeCases`; the web app merges the same ones.
@MainActor
struct DocumentMergeTests {
    typealias Cases = DocumentMergeCases
    typealias Report = DocumentMerge.Report

    private static func merge(_ name: String) throws -> DocumentMerge.Outcome {
        let item = Cases.named(name)
        return try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
    }

    private static func record(_ kind: String, _ id: SyncID) -> String {
        "\(kind)/\(id)"
    }

    // MARK: What holds of every case

    private static var mergeable: [Cases.Case] {
        Cases.all.filter { (try? DocumentMerge.merge(base: $0.base, own: $0.own, server: $0.server)) != nil }
    }

    @Test func theCasesHaveTheirOwnNames() {
        #expect(Set(Cases.all.map(\.name)).count == Cases.all.count)
        #expect(Self.mergeable.count == Cases.all.count - 1, "one case is a document nobody can merge")
    }

    /// The base is a document as a device writes it, in every case: merged
    /// with itself it stays what it is.
    @Test func aDocumentMergedWithItselfIsItself() throws {
        for item in Self.mergeable {
            let outcome = try DocumentMerge.merge(base: item.base, own: item.base, server: item.base)
            #expect(outcome.result == item.base, "\(item.name)")
            #expect(outcome.report == Report(), "\(item.name)")
        }
    }

    /// Nothing done here: the server's document comes out, as far as it is
    /// one — what it says twice or of something deleted is put right.
    @Test func withoutAChangeHereTheServersComesOut() throws {
        for item in Self.mergeable {
            let settled = try DocumentMerge.merge(base: item.server, own: item.server, server: item.server).result
            let outcome = try DocumentMerge.merge(base: item.base, own: item.base, server: item.server)
            #expect(outcome.result == settled, "\(item.name)")
            #expect(outcome.report.conflicts.isEmpty && outcome.report.kept.isEmpty, "\(item.name)")
        }
    }

    /// Nothing done there: this device's comes out, and the report has
    /// nothing to say of the server. A stamp is this device's or the old one:
    /// a workout or template this device only rewrote, for a merge of two
    /// exercises, keeps the stamp it had.
    @Test func withoutAChangeThereThisDevicesComesOut() throws {
        for item in Self.mergeable {
            var settled = try DocumentMerge.merge(base: item.own, own: item.own, server: item.own).result
            var outcome = try DocumentMerge.merge(base: item.base, own: item.own, server: item.base)
            for (id, stamp) in outcome.result.stamps.workouts {
                #expect(stamp == item.own.stamps.workouts[id] || stamp == item.base.stamps.workouts[id], "\(item.name)")
            }
            for (id, stamp) in outcome.result.stamps.templates {
                #expect(stamp == item.own.stamps.templates[id] || stamp == item.base.stamps.templates[id], "\(item.name)")
            }
            settled.stamps.workouts = [:]
            settled.stamps.templates = [:]
            outcome.result.stamps.workouts = [:]
            outcome.result.stamps.templates = [:]
            #expect(outcome.result.writes == item.base.writes, "\(item.name), the server's")
            settled.writes = outcome.result.writes
            #expect(outcome.result == settled, "\(item.name)")
            var silent = outcome.report
            silent.folded = []
            silent.renamed = []
            #expect(silent == Report(), "\(item.name)")
        }
    }

    /// Both sides hold the same: that comes out, with nothing to report but
    /// what the merge itself put right.
    @Test func twoOfTheSameAreThatOne() throws {
        for item in Self.mergeable {
            for both in [item.own, item.server] {
                let settled = try DocumentMerge.merge(base: both, own: both, server: both).result
                let outcome = try DocumentMerge.merge(base: item.base, own: both, server: both)
                #expect(outcome.result == settled, "\(item.name)")
                #expect(outcome.report.conflicts.isEmpty && outcome.report.kept.isEmpty, "\(item.name)")
            }
        }
    }

    /// What comes out is uploaded and becomes the base. Merged again — with
    /// the server it came from, or with itself once it is there — it stays.
    @Test func aSecondMergeChangesNothing() throws {
        for item in Self.mergeable {
            let first = try DocumentMerge.merge(base: item.base, own: item.own, server: item.server).result
            let beforeUpload = try DocumentMerge.merge(base: item.server, own: first, server: item.server)
            #expect(beforeUpload.result == first, "\(item.name), before the upload")
            let afterUpload = try DocumentMerge.merge(base: first, own: first, server: first)
            #expect(afterUpload.result == first, "\(item.name), after the upload")
            #expect(afterUpload.report == Report(), "\(item.name)")
            // The device the server's document came from ends up there too,
            // and so does one that has done nothing since the base.
            let other = try DocumentMerge.merge(base: item.server, own: item.server, server: first)
            #expect(other.result == first, "\(item.name), on the other device")
            let third = try DocumentMerge.merge(base: item.base, own: item.base, server: first)
            #expect(third.result == first, "\(item.name), on a third device")
        }
    }

    /// Whichever of the two is the server: the same records come out, unless
    /// two stamps are the same. The stamps are left out here — see
    /// `whatBothHaveTheSameCarriesTheServersStamp`.
    @Test func swappingTheSidesGivesTheSame() throws {
        for item in Self.mergeable where item.swaps {
            var one = try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
            var other = try DocumentMerge.merge(base: item.base, own: item.server, server: item.own)
            one.result.stamps = SyncDocument.Stamps()
            other.result.stamps = SyncDocument.Stamps()
            #expect(one.result == other.result, "\(item.name)")
            #expect(one.report.conflicts.map(\.record) == other.report.conflicts.map(\.record), "\(item.name)")
            #expect(zip(one.report.conflicts, other.report.conflicts).allSatisfy { $0.winner != $1.winner }, "\(item.name)")
            #expect(one.report.folded == other.report.folded && one.report.renamed == other.report.renamed, "\(item.name)")
        }
    }

    // MARK: The table

    @Test func nothingChanged() throws {
        let item = Cases.named("nothing changed")
        let outcome = try Self.merge(item.name)
        #expect(outcome.result == item.base)
        #expect(outcome.report == Report())
    }

    @Test func onlyTheServerChanged() throws {
        let item = Cases.named("only the server changed")
        let outcome = try Self.merge(item.name)
        #expect(outcome.result == item.server)
        #expect(outcome.report == Report(
            serverCreated: [Self.record("machines", Cases.a(1)), Self.record("templates", Cases.t(2))],
            serverChanged: [Self.record("workouts", Cases.d(1)), "templateOrder"],
            serverDeleted: [Self.record("exercises", Cases.e(2))]
        ))
    }

    @Test func onlyThisDeviceChanged() throws {
        let item = Cases.named("only this device changed")
        let outcome = try Self.merge(item.name)
        #expect(outcome.result == item.own)
        #expect(outcome.report == Report())
    }

    @Test func differentRecordsChangedOnBothSides() throws {
        let outcome = try Self.merge("different records changed on both sides")
        #expect(outcome.result.workouts[Cases.d(1)]?.notes == "Changed here.")
        #expect(outcome.result.workouts[Cases.d(2)]?.notes == "Changed on the web.")
        #expect(outcome.result.exercises[Cases.e(1)]?.name == "Sled Push, Heavy")
        #expect(outcome.result.stamps.workouts[Cases.d(1)] == Cases.at(10))
        #expect(outcome.result.stamps.workouts[Cases.d(2)] == Cases.at(5))
        #expect(outcome.report.conflicts.isEmpty)
        #expect(outcome.report.serverChanged == [Self.record("exercises", Cases.e(1)), Self.record("workouts", Cases.d(2))])
    }

    @Test func theLaterOfTwoChangesToOneWorkoutStands() throws {
        let here = try Self.merge("the same workout changed on both sides, this device later")
        #expect(here.result.workouts[Cases.d(1)]?.notes == "Changed here.")
        #expect(here.result.stamps.workouts[Cases.d(1)] == Cases.at(20))
        #expect(here.report.conflicts == [Report.Conflict(record: Self.record("workouts", Cases.d(1)), winner: .own)])

        let there = try Self.merge("the same workout changed on both sides, the server later")
        #expect(there.result.workouts[Cases.d(1)]?.notes == "Changed on the web.")
        #expect(there.result.stamps.workouts[Cases.d(1)] == Cases.at(20))
        #expect(there.report.conflicts == [Report.Conflict(record: Self.record("workouts", Cases.d(1)), winner: .server)])
    }

    @Test func atTheSameMomentTheServersStands() throws {
        let outcome = try Self.merge("the same workout changed on both sides at the same moment")
        #expect(outcome.result.workouts[Cases.d(1)]?.notes == "Changed on the web.")
        #expect(outcome.report.conflicts == [Report.Conflict(record: Self.record("workouts", Cases.d(1)), winner: .server)])
    }

    /// Deliberate: the record is the server's already, so its stamp is too,
    /// and there is nothing to upload — though the change here was later.
    @Test func whatBothHaveTheSameCarriesTheServersStamp() throws {
        let outcome = try Self.merge("both sides made the same change")
        #expect(outcome.result.workouts[Cases.d(1)]?.notes == "Felt heavy.")
        #expect(outcome.result.stamps.workouts[Cases.d(1)] == Cases.at(10))
        #expect(outcome.result == Cases.named("both sides made the same change").server)
        #expect(outcome.report == Report())
    }

    @Test func twoTemplatesMadeUnderOneIdAreAConflict() throws {
        let outcome = try Self.merge("both sides made a template under one id, each its own way")
        #expect(outcome.result.templates[Cases.t(2)]?.name == "Core, short")
        #expect(outcome.result.templateOrder == [Cases.t(2), Cases.t(1)])
        #expect(outcome.report.conflicts == [Report.Conflict(record: Self.record("templates", Cases.t(2)), winner: .own)])
    }

    @Test func aCatalogSettingIsARecordLikeAnyOther() throws {
        let outcome = try Self.merge("a catalog setting set on both sides")
        #expect(outcome.result.catalogSettings["back-squat"]?.restSeconds == 120)
        #expect(outcome.result.catalogSettings["pull-up"]?.restSeconds == 60)
        #expect(outcome.report.conflicts == [Report.Conflict(record: "catalogSettings/back-squat", winner: .server)])
        #expect(outcome.report.serverCreated == ["catalogSettings/pull-up"])
    }

    @Test func aWorkoutAndWhatWasMeasuredAreTwoRecords() throws {
        let outcome = try Self.merge("what was measured goes its own way")
        #expect(outcome.result.workouts[Cases.d(1)]?.notes == "Changed on the web.")
        #expect(outcome.result.measurements[Cases.d(1)]?.energy?.active == 320)
        #expect(outcome.report.conflicts.isEmpty)
    }

    // MARK: Deleted on one side

    @Test func aChangedRecordOutlivesItsDeletion() throws {
        let here = try Self.merge("deleted here, changed there")
        #expect(here.result.workouts[Cases.d(1)]?.notes == "Changed on the web.")
        #expect(here.result.stamps.workouts[Cases.d(1)] == Cases.at(10))
        #expect(here.report.kept == [Report.Kept(record: Self.record("workouts", Cases.d(1)), deletedBy: .own)])

        let there = try Self.merge("changed here, deleted there")
        #expect(there.result.workouts[Cases.d(1)]?.notes == "Changed here.")
        #expect(there.report.kept == [Report.Kept(record: Self.record("workouts", Cases.d(1)), deletedBy: .server)])
        #expect(there.report.serverDeleted.isEmpty)
    }

    @Test func deletedOnBothSidesIsGone() throws {
        let outcome = try Self.merge("deleted on both sides")
        #expect(outcome.result.workouts[Cases.d(1)] == nil)
        #expect(outcome.result.stamps.workouts[Cases.d(1)] == nil)
        #expect(outcome.report == Report())
    }

    @Test func whatWasMeasuredGoesWithItsWorkout() throws {
        let outcome = try Self.merge("a workout deleted there takes what was measured here with it")
        #expect(outcome.result.workouts[Cases.d(1)] == nil)
        #expect(outcome.result.measurements[Cases.d(1)] == nil)
        #expect(outcome.result.stamps.measurements[Cases.d(1)] == nil)
        #expect(outcome.report.kept.isEmpty, "nothing was kept, so nothing is said to be")
        #expect(outcome.report.serverDeleted == [Self.record("workouts", Cases.d(1))])
    }

    // MARK: Redirects

    /// The merge here rewrote two workouts. That is not a change to them:
    /// what the web did to the first one stands, though it was stamped
    /// earlier, and the exercise the web renamed is gone all the same.
    @Test func aMergeOfExercisesIsNoChangeToTheirWorkouts() throws {
        let outcome = try Self.merge("an exercise merged here while the web changed a workout with it")
        let first = try #require(outcome.result.workouts[Cases.d(1)])
        #expect(first.notes == "Changed on the web.")
        #expect(first.exercises.map(\.exercise) == [.own(Cases.e(1))])
        #expect(outcome.result.workouts[Cases.d(2)]?.exercises.map(\.exercise) == [.own(Cases.e(1))])
        let template = try #require(outcome.result.templates[Cases.t(1)])
        #expect(template.notes == "Changed on the web.")
        #expect(template.exercises.map(\.exercise) == [.own(Cases.e(1))])
        #expect(outcome.result.exercises[Cases.e(2)] == nil)
        #expect(outcome.result.redirects.exercises[Cases.e(2)]?.into == .own(Cases.e(1)))
        #expect(outcome.report.conflicts.isEmpty)
        #expect(outcome.report.kept.isEmpty, "an exercise that went into another is not kept for a rename")
        #expect(outcome.report.serverChanged == [Self.record("templates", Cases.t(1)), Self.record("workouts", Cases.d(1))])
    }

    @Test func redirectsAreFollowedToTheirEnd() throws {
        let outcome = try Self.merge("redirects in a chain")
        #expect(outcome.result.redirects.exercises[Cases.e(1)]?.into == .own(Cases.e(3)))
        #expect(outcome.result.redirects.exercises[Cases.e(2)]?.into == .own(Cases.e(3)))
        #expect(Set(outcome.result.exercises.keys) == [Cases.e(3)])
        #expect(outcome.result.workouts[Cases.d(1)]?.exercises.map(\.exercise) == [.own(Cases.e(3))])
        #expect(outcome.result.workouts[Cases.d(1)]?.exercises.first?.name == nil)
    }

    @Test func anExerciseTheCatalogTookOverIsTheCatalogsEverywhere() throws {
        let outcome = try Self.merge("an exercise that went into a catalog exercise")
        for id in [Cases.d(1), Cases.d(2)] {
            let entry = try #require(outcome.result.workouts[id]?.exercises.first)
            #expect(entry.exercise == .catalog("sled-drive"))
            #expect(entry.name == "Sled Drive")
        }
        #expect(outcome.result.workouts[Cases.d(2)]?.notes == "Changed on the web.")
        #expect(outcome.result.catalog.writtenByBuild == 37)
        #expect(outcome.report.conflicts.isEmpty)
    }

    @Test func aRedirectThatLeadsBackIsNoDocument() {
        let item = Cases.named("a redirect that leads back")
        #expect(throws: DocumentMerge.Problem.redirectCycle(Self.record("exercises", Cases.e(1)))) {
            try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
        }
    }

    // MARK: One name, one record

    @Test func twoGymsOfOneNameAreOne() throws {
        let outcome = try Self.merge("two gyms of one name")
        #expect(Set(outcome.result.gyms.keys) == [Cases.c(1)])
        #expect(outcome.result.gyms[Cases.c(1)]?.machines == [Cases.a(1), Cases.a(2)])
        #expect(outcome.result.redirects.gyms == [Cases.c(2): Cases.c(1)])
        #expect(outcome.result.workouts[Cases.d(3)]?.gym == Cases.c(1))
        #expect(outcome.result.workouts[Cases.d(4)]?.gym == Cases.c(1))
        #expect(outcome.result.stamps.gyms == [Cases.c(1): Cases.at(5)], "folding stamps nothing")
        #expect(outcome.report.folded == [Report.Fold(record: Self.record("gyms", Cases.c(2)), into: "\(Cases.c(1))")])
    }

    @Test func twoMachinesOfOneNameAreOne() throws {
        let outcome = try Self.merge("two machines of one name")
        #expect(Set(outcome.result.machines.keys) == [Cases.a(1)])
        #expect(outcome.result.machines[Cases.a(1)]?.photo == Cases.photo("b"), "the photo of the one that went")
        #expect(outcome.result.gyms[Cases.c(1)]?.machines == [Cases.a(1)])
        #expect(outcome.result.workouts[Cases.d(3)]?.exercises.first?.machine == Cases.a(1))
        #expect(outcome.result.redirects.machines == [Cases.a(2): Cases.a(1)])
        #expect(outcome.report.folded == [Report.Fold(record: Self.record("machines", Cases.a(2)), into: "\(Cases.a(1))")])
    }

    @Test func twoExercisesOfOneNameThatLogTheSameAreOne() throws {
        let outcome = try Self.merge("two exercises of one name that log the same")
        #expect(outcome.result.exercises[Cases.e(3)] == nil)
        let kept = try #require(outcome.result.exercises[Cases.e(2)])
        #expect(kept.name == "dead hang")
        #expect(kept.photo == Cases.photo("c"))
        #expect(outcome.result.redirects.exercises[Cases.e(3)] == SyncDocument.ExerciseRedirect(
            into: .own(Cases.e(2)), fields: [SyncDocument.FieldMove(from: "f_1a2b3c4d", to: "f_9e8d7c6b")]
        ))
        let entry = try #require(outcome.result.workouts[Cases.d(3)]?.exercises.first)
        #expect(entry.exercise == .own(Cases.e(2)))
        #expect(entry.name == nil)
        #expect(entry.sets.first?.values.map(\.key) == ["f_9e8d7c6b"])
        #expect(entry.sets.first?.values.first?.number == 45)
        #expect(outcome.report.folded == [Report.Fold(record: Self.record("exercises", Cases.e(3)), into: "\(Cases.e(2))")])
    }

    /// Nobody can say here which value would mean what, so both stay and
    /// the second one is told apart by its name.
    @Test func twoExercisesOfOneNameThatLogDifferentThingsBothStay() throws {
        let outcome = try Self.merge("two exercises of one name that log different things")
        #expect(outcome.result.exercises[Cases.e(2)]?.name == "Dead Hang")
        #expect(outcome.result.exercises[Cases.e(3)]?.name == "Dead Hang 2")
        #expect(outcome.result.redirects.exercises.isEmpty)
        let entry = try #require(outcome.result.workouts[Cases.d(3)]?.exercises.first)
        #expect(entry.exercise == .own(Cases.e(3)))
        #expect(entry.sets.first?.values.map(\.key) == ["f_1a2b3c4d"])
        #expect(outcome.report.renamed == [Report.Rename(record: Self.record("exercises", Cases.e(3)), name: "Dead Hang 2")])
        #expect(outcome.report.folded.isEmpty)
    }

    /// A second "… 2" does not take a name that is taken.
    @Test func theNewNameIsOneNobodyHas() throws {
        let item = Cases.make("three of one name", base: { document in
            document.put(Cases.e(1), Cases.exercise("Dead Hang 2"), at: 0)
        }, own: { own in
            own.put(Cases.e(3), Cases.exercise("Dead Hang", fields: Cases.hold), at: 10)
        }, server: { server in
            server.put(Cases.e(2), Cases.exercise("Dead Hang"), at: 5)
        })
        let outcome = try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
        #expect(outcome.result.exercises.mapValues(\.name) == [Cases.e(1): "Dead Hang 2", Cases.e(2): "Dead Hang", Cases.e(3): "Dead Hang 3"])
    }

    // MARK: The catalog

    /// The newer app renamed a catalog exercise and its store says so on
    /// every entry. None of that is a change: the web's note stands.
    /// By its mark there a device sees that its write got to the server. Its
    /// own document says so before it did.
    @Test func whoWroteIsTheServersToSay() throws {
        let item = Cases.named("who wrote is the servers to say")
        let outcome = try Self.merge(item.name)
        #expect(outcome.result.writes == item.server.writes)
        #expect(outcome.result.machines == item.own.machines)
    }

    @Test func theNewerCatalogStandsAndRenamesNothingByItself() throws {
        let outcome = try Self.merge("the catalog of the newer app stands")
        #expect(outcome.result.catalog.writtenByBuild == 37)
        #expect(outcome.result.catalog.exercises["pull-up"]?.name == "Pull-Up, Wide")
        #expect(outcome.result.workouts[Cases.d(3)]?.notes == "Changed on the web.")
        for id in [Cases.d(2), Cases.d(3)] {
            #expect(outcome.result.workouts[id]?.exercises.first?.name == "Pull-Up, Wide")
        }
        #expect(outcome.report.conflicts.isEmpty)
        #expect(outcome.report.serverChanged == [Self.record("workouts", Cases.d(3))])
    }

    @Test func anEntryOfAnExerciseTheCatalogLetGoIsTheUsersOwn() throws {
        let outcome = try Self.merge("an entry whose catalog exercise was let go")
        let workout = try #require(outcome.result.workouts[Cases.d(2)])
        #expect(workout.notes == "Changed on the web.")
        #expect(workout.exercises.map(\.exercise) == [.own(Cases.e(5))])
        #expect(workout.exercises.first?.name == nil)
        #expect(outcome.report.conflicts.isEmpty)
    }

    // MARK: What has to hold

    @Test func anEntryKeepsTheNameOfAnExerciseDeletedElsewhere() throws {
        let outcome = try Self.merge("an entry of an exercise deleted elsewhere keeps its name")
        #expect(outcome.result.exercises.isEmpty)
        let entry = try #require(outcome.result.workouts[Cases.d(1)]?.exercises.first)
        #expect(entry.exercise == .own(Cases.e(1)))
        #expect(entry.name == "Sled Push")
        #expect(entry.sets.first?.values.map(\.number) == [60, 8])
    }

    /// The name the web wrote onto the entry, when it deleted the exercise,
    /// is no change to the workout once the exercise is there again.
    @Test func anExerciseThatStaysNamesItsEntriesAgain() throws {
        let outcome = try Self.merge("an exercise kept despite its deletion says the name of its entries again")
        #expect(outcome.result.exercises[Cases.e(1)]?.restSeconds == 90)
        let entry = try #require(outcome.result.workouts[Cases.d(1)]?.exercises.first)
        #expect(entry.exercise == .own(Cases.e(1)))
        #expect(entry.name == nil)
        #expect(outcome.report.kept == [Report.Kept(record: Self.record("exercises", Cases.e(1)), deletedBy: .server)])
        #expect(outcome.report.serverChanged.isEmpty && outcome.report.conflicts.isEmpty)
    }

    @Test func aDeletedGymAndMachineLeaveTheWorkout() throws {
        let outcome = try Self.merge("a gym and a machine deleted elsewhere leave the workout")
        let workout = try #require(outcome.result.workouts[Cases.d(3)])
        #expect(workout.gym == nil)
        #expect(workout.exercises.first?.machine == nil)
        #expect(outcome.result.gyms.isEmpty && outcome.result.machines.isEmpty)
        #expect(outcome.result.stamps.workouts[Cases.d(3)] == Cases.at(10))
    }

    @Test func aTemplateTheShelfDoesNotListStandsFirst() throws {
        let outcome = try Self.merge("a new template stands first on a shelf sorted elsewhere")
        #expect(outcome.result.templateOrder == [Cases.t(4), Cases.t(3), Cases.t(2), Cases.t(1)])
        #expect(outcome.result.stamps.templateOrder == Cases.at(20))
        #expect(outcome.report.conflicts == [Report.Conflict(record: "templateOrder", winner: .server)])
    }

    @Test func theShelfListsNothingDeletedAndNothingTwice() throws {
        let outcome = try Self.merge("the shelf lists nothing deleted and nothing twice")
        #expect(outcome.result.templateOrder == [Cases.t(3), Cases.t(1)])
        #expect(outcome.result.templates[Cases.t(2)]?.deletedAt == Cases.at(10))
    }

    @Test func theShelfIsOneValue() throws {
        let outcome = try Self.merge("the shelf sorted on both sides")
        #expect(outcome.result.templateOrder == [Cases.t(2), Cases.t(1), Cases.t(3)])
        #expect(outcome.result.stamps.templateOrder == Cases.at(20))
    }

    /// Several the shelf does not list: the one changed last stands first.
    @Test func unlistedTemplatesStandInTheOrderTheyWereChanged() throws {
        let item = Cases.make("three off the shelf", base: Cases.threeTemplates, own: { own in
            own.put(Cases.t(5), Cases.template("Core"), at: 10)
            own.put(Cases.t(4), Cases.template("Arms"), at: 12)
            own.put(Cases.t(6), Cases.template("Neck"), at: 12)
        })
        let outcome = try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
        #expect(outcome.result.templateOrder == [Cases.t(4), Cases.t(6), Cases.t(5), Cases.t(1), Cases.t(2), Cases.t(3)])
    }

    @Test func anEntryNobodyHasANameForIsAProblem() {
        let item = Cases.make("no name anywhere", base: { _ in }, own: { own in
            own.put(Cases.d(1), Cases.workout("Legs", [Cases.entry(1, .own(Cases.e(9)))]), at: 10)
        })
        #expect(throws: DocumentMerge.Problem.unnamedEntry(Cases.id("f", 1))) {
            try DocumentMerge.merge(base: item.base, own: item.own, server: item.server)
        }
    }

    // MARK: Redirects, by themselves

    @Test func twoRedirectsOfOneIdAreSettledTheSameWayOnBothSides() throws {
        var one = SyncDocument.Redirects()
        one.gyms[Cases.c(3)] = Cases.c(2)
        var other = SyncDocument.Redirects()
        other.gyms[Cases.c(3)] = Cases.c(1)
        #expect(DocumentMerge.union([one, other]) == DocumentMerge.union([other, one]))
        #expect(DocumentMerge.union([one, other]).gyms[Cases.c(3)] == Cases.c(1))
    }

    /// `A → B` moved a field; `B → C` moved it on.
    @Test func fieldsFollowAChainOfRedirects() throws {
        var redirects = SyncDocument.Redirects()
        redirects.exercises[Cases.e(1)] = SyncDocument.ExerciseRedirect(into: .own(Cases.e(2)), fields: [
            SyncDocument.FieldMove(from: "a", to: "b"),
            SyncDocument.FieldMove(from: "kept", to: nil),
        ])
        redirects.exercises[Cases.e(2)] = SyncDocument.ExerciseRedirect(into: .catalog("pull-up"), fields: [
            SyncDocument.FieldMove(from: "b", to: "weight"),
            SyncDocument.FieldMove(from: "kept", to: "reps"),
        ])
        let end = try #require(try DocumentMerge.resolved(redirects).exercises[Cases.e(1)])
        #expect(end.into == .catalog("pull-up"))
        #expect(end.fields == [SyncDocument.FieldMove(from: "a", to: "weight"), SyncDocument.FieldMove(from: "kept", to: "reps")])
    }

    // MARK: What it should not do

    /// Not wanted. The title of a field is copied onto every value, so a new
    /// title changes every workout with the exercise — and beats what was
    /// done to one of them elsewhere before. It is reported as a conflict;
    /// the cure is a document that leaves the title to the exercise, as it
    /// does the name.
    @Test func aFieldRetitledHereOverwritesWhatTheWebChangedEarlier() throws {
        let outcome = try Self.merge("a field retitled here rewrites its workouts")
        #expect(outcome.result.workouts[Cases.d(1)]?.notes == "")
        #expect(outcome.result.workouts[Cases.d(1)]?.exercises.first?.sets.first?.values.map(\.label) == ["Time"])
        #expect(outcome.report.conflicts == [Report.Conflict(record: Self.record("workouts", Cases.d(1)), winner: .own)])
    }

    // MARK: The files

    @Test func everyCaseHasAFileOfItsOwn() {
        #expect(Set(Cases.all.map(\.fileName)).count == Cases.all.count)
        #expect(Cases.named("the same workout changed on both sides, this device later").fileName
            == "the-same-workout-changed-on-both-sides-this-device-later.json")
    }

    /// The cases survive the trip through the files the web app reads them
    /// from: what is merged there is what is merged here.
    @Test func aFileSaysWhatTheAppMakesOfItsCase() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for item in Cases.all {
            let file = try decoder.decode(Cases.File.self, from: encoder.encode(Cases.file(item)))
            do {
                let outcome = try DocumentMerge.merge(base: file.base, own: file.own, server: file.server)
                #expect(outcome.result == file.result, "\(file.name)")
                #expect(outcome.report == file.report, "\(file.name)")
                #expect(file.problem == nil, "\(file.name)")
            } catch {
                #expect(file.problem == Cases.problem(error), "\(file.name)")
                #expect(file.result == nil && file.report == nil, "\(file.name)")
            }
        }
    }
}
