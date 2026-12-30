import Foundation
import Testing
@testable import HippoTrophy

/// The plan of an interval training, the phases it comes to, and which
/// exercises have one.
struct IntervalPlanTests {
    private func roles(_ fields: (String, String)...) -> [IntervalField.Role]? {
        IntervalField.roles(of: fields.map { (label: $0.0, kind: $0.1) })
    }

    // MARK: - Which exercises

    /// The four of the catalog, and nothing else in it.
    @Test func theCatalogsIntervalsAreTheFourVariants() throws {
        let found = Catalog.exercises.filter { exercise in
            IntervalField.roles(of: exercise.fieldRecords.map { ($0.label, $0.type) }) != nil
        }
        #expect(found.map(\.key) == ["exercise-bike-intervals", "treadmill-intervals", "cycling-intervals", "running-intervals"])
        for exercise in found {
            #expect(exercise.logsSets, "\(exercise.key)")
            #expect(exercise.fieldRecords.count <= 6, "\(exercise.key)")
            let base = try #require(Catalog.exercise(forKey: exercise.key.replacing("-intervals", with: "")))
            #expect(exercise.name == "\(base.name) Intervals")
            #expect(exercise.muscleGroupNames == base.muscleGroupNames && exercise.secondaryMuscleGroupNames == base.secondaryMuscleGroupNames)
            #expect(exercise.categoryName == base.categoryName)
            #expect(Array(exercise.fieldRecords.dropFirst(2).map(\.label)) == base.fieldRecords.map(\.label))
            #expect(exercise.fieldRecords.last?.type == "heartRate")
        }
    }

    @Test func aFieldIsKnownByItsTitleAndKind() {
        #expect(roles(("round", "number"), (" Intensity ", "text"), ("Time", "time")) == [.round, .intensity, .duration])
        #expect(roles(("Round", "text"), ("Intensity", "text"), ("Duration", "time")) == nil)
        #expect(roles(("Intensity", "text"), ("Duration", "time")) == nil)
        #expect(roles(("Round", "number"), ("Intensity", "text")) == nil)
    }

    @Test func theLevelIsPlannedAndTheDistanceIsNot() {
        #expect(roles(("Round", "number"), ("Intensity", "text"), ("Duration", "time"), ("Distance (km)", "number"), ("Level", "number"), ("Heart Rate", "heartRate"))
            == [.round, .intensity, .duration, .result, .setting, .result])
    }

    // MARK: - The plan

    @Test func theBlockRepeatsBetweenWarmUpAndCoolDown() {
        let plan = IntervalPlan(
            warmUp: IntervalPlan.standardWarmUp,
            block: [.init(.medium, seconds: 60), .init(.allOut, seconds: 20, setting: 14), .init(.easy, seconds: 100)],
            rounds: 2, coolDown: IntervalPlan.standardCoolDown
        )
        #expect(plan.phases.map(\.round) == [nil, 1, 1, 1, 2, 2, 2, nil])
        #expect(plan.phases.map(\.intensity) == ["Warm-Up", "Medium", "All Out", "Easy", "Medium", "All Out", "Easy", "Cool-Down"])
        #expect(plan.phases[5].setting == 14)
        #expect(plan.totalSeconds == 960)
        #expect(plan.text == "Warm-Up 5:00 · 2 × Medium 1:00, All Out 0:20, Easy 1:40 · Cool-Down 5:00")
        #expect(IntervalPlan(plan.phases) == plan)
    }

    @Test func aPlanIsReadBackFromItsPhases() {
        for warmUp in [nil, IntervalPlan.standardWarmUp] {
            for coolDown in [nil, IntervalPlan.standardCoolDown] {
                // Two intervals alike are still two.
                for block in [IntervalPlan.standard.block, [.init(.hard, seconds: 30), .init(.hard, seconds: 30)], [.init(.easy, seconds: 0)]] {
                    for rounds in [1, 2, 6] {
                        let plan = IntervalPlan(warmUp: warmUp, block: block, rounds: rounds, coolDown: coolDown)
                        #expect(IntervalPlan(plan.phases) == plan)
                    }
                }
            }
        }
    }

    @Test func withoutARoundThereIsNoPlan() {
        #expect(IntervalPlan([]) == nil)
        #expect(IntervalPlan([IntervalPhase(intensity: "Warm-Up", seconds: 300)]) == nil)
    }

    /// One phase changed by hand is not in the plan, which the difference says.
    @Test func aChangedPhaseIsNoPlanAnyMore() throws {
        var phases = IntervalPlan.standard.phases
        phases[4].seconds = 45
        let plan = try #require(IntervalPlan(phases))
        #expect(plan == .standard)
        #expect(plan.phases != phases)
    }

    // MARK: - What was trained

    @Test func onlyARoundDoneToItsEndCounts() {
        let phases = IntervalPlan(warmUp: IntervalPlan.standardWarmUp, block: IntervalPlan.standard.block, rounds: 3).phases
        let result = IntervalResult(phases: phases, isDone: [true, true, true, true, false, false, false])
        #expect(result.roundsText == "1 of 3 rounds")
        #expect(result.seconds == 300 + 30 + 90 + 30)
        #expect(result.block == "Hard 0:30, Easy 1:30")
        #expect(IntervalResult(phases: phases, isDone: phases.map { _ in true }).roundsText == "3 rounds")
    }
}
