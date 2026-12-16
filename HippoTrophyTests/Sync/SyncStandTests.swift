import Foundation
import Testing
@testable import HippoTrophy

/// What the server's page shows before the user answers a question.
@MainActor
struct SyncStandTests {
    private typealias Cases = DocumentMergeCases

    private func workout(_ name: String, day: Int) -> SyncDocument.Workout {
        SyncDocument.Workout(name: name, date: date(day), notes: "", exercises: [])
    }

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: 810_000_000 + Double(day) * 86_400)
    }

    @Test func aStandCountsWhatIsThereAndNotWhatWasThrownAway() {
        var document = SyncDocument()
        #expect(SyncStand(of: document).lastWorkout == nil)
        document.workouts = [Cases.d(1): workout("A", day: 1), Cases.d(2): workout("B", day: 2)]
        document.templates = [
            Cases.t(1): SyncDocument.Template(name: "Kept", notes: "", exercises: []),
            Cases.t(2): SyncDocument.Template(name: "Thrown away", notes: "", deletedAt: date(1), exercises: []),
        ]
        document.exercises = [Cases.e(1): Cases.exercise("Mine")]
        let stand = SyncStand(of: document)
        #expect(stand.workouts == 2)
        #expect(stand.templates == 1)
        #expect(stand.exercises == 1)
        #expect(stand.lastWorkout == date(2))
    }

    @Test func whatWouldGoIsNamedByKind() {
        var document = SyncDocument()
        document.workouts = [Cases.d(1): workout("A", day: 1), Cases.d(2): workout("", day: 2)]
        document.gyms = [Cases.c(1): SyncDocument.Gym(name: "Gym", machines: [])]
        document.machines = [Cases.a(1): Cases.machine("B"), Cases.a(2): Cases.machine("A")]
        let workouts: Set = [SyncRecord(.workouts, Cases.d(1)), SyncRecord(.workouts, Cases.d(2))]
        let machines: Set = [SyncRecord(.machines, Cases.a(1)), SyncRecord(.machines, Cases.a(2))]
        let gym = SyncRecord(.gyms, Cases.c(1))

        #expect(DeletionList([], in: document).summary == "")
        #expect(DeletionList(workouts, in: document).summary == "2 workouts")
        #expect(DeletionList(workouts.union([gym]), in: document).summary == "2 workouts and 1 gym")
        let all = DeletionList(workouts.union(machines).union([gym]), in: document)
        #expect(all.summary == "2 workouts, 2 machines and 1 gym")
        #expect(all.count == 5)
        #expect(all.groups.map { $0.items.map(\.name) } == [["Workout", "A"], ["A", "B"], ["Gym"]],
                "workouts newest first, one without a name as everywhere in the app, the others by name")
    }
}
