import Foundation
import HealthKit
import Testing
@testable import HippoTrophy

struct HealthImportPlanTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    private func found(
        _ type: HKWorkoutActivityType = .traditionalStrengthTraining, from start: Date, minutes: Int = 60,
        source: String = "Apple Watch", id: UUID = UUID()
    ) -> HealthImportCandidate {
        HealthImportCandidate(
            id: id, activityRawValue: Int(type.rawValue), source: source,
            start: start, end: start + TimeInterval(minutes * 60), trainedSeconds: minutes * 60
        )
    }

    private func here(
        _ name: String = "Push", at date: Date, minutes: Int? = 60, kind: WorkoutKind = .strength, entries: [HealthImportEntry] = []
    ) -> HealthImportWorkout {
        HealthImportWorkout(id: UUID(), name: name, date: date, durationSeconds: minutes.map { $0 * 60 }, kind: kind, entries: entries)
    }

    private func destination(_ candidate: HealthImportCandidate, among workouts: [HealthImportWorkout]) -> HealthImportPlan.Destination? {
        HealthImportPlan(candidates: [candidate], workouts: workouts, calendar: calendar).rows.first?.destination
    }

    // MARK: - What belongs together

    @Test func aWorkoutAtTheSameTimeGetsTheData() {
        let push = here(at: at(24, 18))
        #expect(destination(found(from: at(24, 18, 4), minutes: 50), among: [here(at: at(23, 18)), push]) == .workout(push.id, .time))
    }

    /// The times say it, whatever it was: a ride on the bike as part of it.
    @Test func aRideWithinAWorkoutBelongsToIt() {
        let legs = here(at: at(24, 18), minutes: 80)
        #expect(destination(found(.cycling, from: at(24, 18, 50), minutes: 25), among: [legs]) == .workout(legs.id, .time))
    }

    @Test func theWalkToTheGymIsAWorkoutOfItsOwn() {
        let push = here(at: at(24, 18))
        #expect(destination(found(.walking, from: at(24, 17, 35), minutes: 30), among: [push]) == .newWorkout)
        let untimed = here(at: at(24, 18), minutes: nil)
        #expect(destination(found(.walking, from: at(24, 17, 35), minutes: 30), among: [untimed]) == .newWorkout)
    }

    @Test func ofTwoAtTheTimeTheOneThatSharesMoreGetsIt() {
        let short = here("A", at: at(24, 18), minutes: 25)
        let long = here("B", at: at(24, 18, 25), minutes: 60)
        #expect(destination(found(from: at(24, 18), minutes: 80), among: [short, long]) == .workout(long.id, .time))
    }

    /// When it was opened in the app, somewhere in the training.
    @Test func aWorkoutNobodyTimedIsFoundByItsTime() {
        let pull = here(at: at(24, 18, 40), minutes: nil)
        #expect(destination(found(from: at(24, 18)), among: [pull]) == .workout(pull.id, .time))
        let after = here(at: at(24, 19, 10), minutes: nil)
        #expect(destination(found(from: at(24, 18)), among: [after]) == .workout(after.id, .time))
    }

    @Test func withOnlyTheDayItIsAGuess() {
        let morning = here("A", at: at(24, 7), minutes: nil)
        let noon = here("B", at: at(24, 12), minutes: nil)
        #expect(destination(found(from: at(24, 18)), among: [morning, noon]) == .workout(noon.id, .day))
        #expect(destination(found(from: at(25, 18)), among: [morning, noon]) == .newWorkout)
    }

    /// One that was timed was at its time and no other.
    @Test func aTimedWorkoutAtAnotherTimeIsAnother() {
        #expect(destination(found(from: at(24, 18)), among: [here(at: at(24, 12))]) == .newWorkout)
    }

    @Test func byTheDayOnlyTheSameKindIsTaken() {
        let bike = here(at: at(24, 12), minutes: nil, kind: .indoorCycling)
        #expect(destination(found(.cycling, from: at(24, 18)), among: [bike]) == .workout(bike.id, .day))
        #expect(destination(found(.walking, from: at(24, 18)), among: [bike]) == .newWorkout)
        #expect(destination(found(.yoga, from: at(24, 18)), among: [bike]) == .newWorkout)
        #expect(destination(found(from: at(24, 18)), among: [bike]) == .newWorkout)
    }

    // MARK: - What is offered

    @Test func whatWasImportedIsNotOfferedAgain() {
        let first = found(.cycling, from: at(24, 18))
        let workout = here(at: at(24, 18), entries: [first.entry()])
        #expect(HealthImportPlan(candidates: [first], workouts: [workout], calendar: calendar).rows.isEmpty)
        // The same one on a new iPhone, where Health gave it another id.
        var again = first
        again.id = UUID()
        #expect(HealthImportPlan(candidates: [again], workouts: [workout], calendar: calendar).rows.isEmpty)
    }

    /// Recorded by a second app too: its entry goes to the workout the first
    /// one made.
    @Test func theSameRideFromAnotherAppGoesToTheSameWorkout() {
        let workout = here(at: at(24, 18), entries: [found(.cycling, from: at(24, 18)).entry()])
        let other = found(.cycling, from: at(24, 18, 1), minutes: 58, source: "Ride Log")
        #expect(destination(other, among: [workout]) == .workout(workout.id, .time))
    }

    @Test func aKindWithoutAnExerciseIsShownAndNotOffered() {
        let plan = HealthImportPlan(candidates: [found(.swimming, from: at(24, 18))], workouts: [here(at: at(24, 18))], calendar: calendar)
        #expect(plan.rows.map(\.destination) == [nil])
        #expect(plan.rows.first?.candidate.activity.title == "Swimming")
        #expect(plan.selectable(in: .all).isEmpty)
        #expect(plan.filters == [.all, .unsupported])
    }

    @Test func theNewestComesFirst() {
        let plan = HealthImportPlan(candidates: [found(from: at(3, 9)), found(from: at(24, 9)), found(from: at(10, 9))], workouts: [], calendar: calendar)
        #expect(plan.rows.map(\.candidate.start) == [at(24, 9), at(10, 9), at(3, 9)])
    }

    @Test func selectAllLeavesEmptyStrengthTrainingOutUnlessItIsMeant() {
        let push = here(at: at(24, 18))
        let matched = found(from: at(24, 18)), alone = found(from: at(20, 18)), ride = found(.cycling, from: at(21, 18))
        let plan = HealthImportPlan(candidates: [matched, alone, ride], workouts: [push], calendar: calendar)
        #expect(plan.selectable(in: .all) == [matched.id, ride.id])
        #expect(plan.selectable(in: .activity(.strength)) == [matched.id, alone.id])
        #expect(plan.filters == [.all, .activity(.strength), .activity(.cycling)])
    }

    @Test func theUserHasTheLastWord() {
        let push = here(at: at(24, 18)), other = here("Legs", at: at(23, 20)), old = here("Pull", at: at(20, 18))
        let ride = found(from: at(24, 18))
        var plan = HealthImportPlan(candidates: [ride], workouts: [old, other, push], calendar: calendar)
        #expect(plan.choices(for: ride).map(\.id) == [push.id, other.id])
        plan.send(ride.id, to: .workout(other.id, .chosen))
        #expect(plan.rows.first?.destination == .workout(other.id, .chosen))
        plan.send(ride.id, to: .newWorkout)
        #expect(plan.rows.first?.destination == .newWorkout)
    }

    // MARK: - Kinds

    @Test func indoorsIsTheMachineAndTheRestIsOutside() {
        #expect(HealthActivity.cycling.catalogKey(isIndoor: true) == "exercise-bike")
        #expect(HealthActivity.cycling.catalogKey(isIndoor: nil) == "cycling")
        #expect(HealthActivity.running.catalogKey(isIndoor: true) == "treadmill")
        #expect(HealthActivity.walking.catalogKey(isIndoor: false) == "walking")
        #expect(HealthActivity.strength.catalogKey(isIndoor: true) == nil)
    }

    @Test func everyKindBroughtInWithAnExerciseHasItInTheCatalog() {
        for activity in [HealthActivity.cycling, .walking, .running, .yoga] {
            for isIndoor in [true, false] {
                let key = activity.catalogKey(isIndoor: isIndoor)
                #expect(key.flatMap(Catalog.exercise(forKey:))?.logsSets == false, "\(activity)")
            }
        }
    }

    @Test func bothKindsOfStrengthTrainingAreStrength() {
        #expect(HealthActivity(Int(HKWorkoutActivityType.functionalStrengthTraining.rawValue)) == .strength)
        #expect(HealthActivity(Int(HKWorkoutActivityType.traditionalStrengthTraining.rawValue)) == .strength)
        #expect(HealthActivity(-1) == .other(-1))
    }
}
