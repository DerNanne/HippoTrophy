import Foundation
import Testing
@testable import HippoTrophy

/// What Apple Health is told of a workout, and how that changes with it.
struct HealthEntryTests {
    private let start = Date(timeIntervalSinceReferenceDate: 10_000)

    private func entry(_ minutes: Double = 60, kind: WorkoutKind = .strength, pauses: [DateInterval] = []) -> HealthEntry {
        HealthEntry(kind: kind, start: start, end: start + minutes * 60, pauses: pauses)
    }

    // MARK: - Kind

    private func kind(_ exercises: (ExerciseCategory?, String?)...) -> WorkoutKind {
        WorkoutKind(of: exercises.map { WorkoutKind.Exercise(category: $0.0?.rawValue, catalogKey: $0.1) })
    }

    @Test func onlyTheBikeIsCycling() {
        #expect(kind((.cardio, "exercise-bike")) == .indoorCycling)
        #expect(kind((.cardio, "exercise-bike"), (.cardio, "exercise-bike")) == .indoorCycling)
    }

    @Test func otherCardioStaysMixed() {
        #expect(kind((.cardio, "treadmill")) == .mixedCardio)
        #expect(kind((.cardio, nil)) == .mixedCardio)
        #expect(kind((.cardio, "exercise-bike"), (.cardio, "treadmill")) == .mixedCardio)
    }

    @Test func onlyMobilityIsFlexibility() {
        #expect(kind((.mobility, nil), (.mobility, nil)) == .flexibility)
    }

    @Test func anythingElseIsStrength() {
        #expect(kind() == .strength)
        #expect(kind((.strength, nil)) == .strength)
        #expect(kind((.isometrics, nil)) == .strength)
        #expect(kind((nil, nil)) == .strength)
        #expect(kind((.cardio, "exercise-bike"), (.strength, nil)) == .strength)
        #expect(kind((.mobility, nil), (.strength, nil)) == .strength)
    }

    @Test func theBikeIsInTheCatalogUnderThatKey() {
        #expect(Catalog.exercises.contains { $0.key == WorkoutKind.bikeKey })
    }

    @Test func everyKindHasAnActivityOfItsOwnInHealth() {
        for kind in WorkoutKind.allCases {
            #expect(WorkoutKind(kind.activityType) == kind)
        }
    }

    // MARK: - Time

    @Test func aPauseIsNoTraining() {
        let pause = DateInterval(start: start + 1200, duration: 600)
        #expect(entry(60, pauses: [pause]).seconds == 3000)
        #expect(entry(60, pauses: [pause]).stretches == [
            DateInterval(start: start, duration: 1200), DateInterval(start: start + 1800, duration: 1800),
        ])
    }

    /// Taken up again and then forgotten, it ends where it was taken up.
    @Test func aPauseAtTheEndIsNone() {
        let entry = entry(60, pauses: [DateInterval(start: start + 3000, duration: 600)])
        #expect(entry.end == start + 3000)
        #expect(entry.pauses.isEmpty)
    }

    @Test func aFewSecondsAreNoDifference() {
        let late = HealthEntry(kind: .strength, start: start + 12, end: start + 3600)
        #expect(entry().matches(late))
        #expect(!entry().matches(HealthEntry(kind: .strength, start: start + 300, end: start + 3600)))
        #expect(!entry().matches(entry(50)))
        #expect(!entry().matches(entry(kind: .mixedCardio)))
        #expect(!entry().matches(entry(pauses: [DateInterval(start: start + 1200, duration: 600)])))
    }

    @Test func movedToAnotherDayItKeepsItsPauses() {
        let pause = DateInterval(start: start + 1200, duration: 600)
        let moved = entry(60, pauses: [pause]).following(kind: .strength, date: start - 86_400, seconds: 3000)
        #expect(moved.start == start - 86_400)
        #expect(moved.end == start - 86_400 + 3600)
        #expect(moved.pauses == [DateInterval(start: start - 86_400 + 1200, duration: 600)])
    }

    @Test func anotherDurationCountsFromTheStart() {
        let longer = entry(60, pauses: [DateInterval(start: start + 1200, duration: 600)])
            .following(kind: .mixedCardio, date: start, seconds: 4200)
        #expect(longer == entry(70, kind: .mixedCardio))
    }

    @Test func aChangeOfSetsChangesNothing() {
        #expect(entry().following(kind: .strength, date: start + 2, seconds: 3605) == entry())
        #expect(entry().following(kind: .strength, date: start, seconds: nil) == entry())
    }
}
