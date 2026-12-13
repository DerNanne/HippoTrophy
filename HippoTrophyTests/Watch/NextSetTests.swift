import Foundation
import Testing
@testable import HippoTrophy

/// What the watch says comes next while a rest runs.
@MainActor
struct NextSetTests {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func value(_ kind: WatchFieldKind, _ number: Double?, hint: Double? = nil, label: String = "", text: String? = nil) -> WatchValue {
        WatchValue(fieldKey: kind.rawValue + label, label: label, kindRawValue: kind.rawValue, orderIndex: 0, text: text, number: number, hint: hint)
    }

    private func exercise(_ name: String, machine: String? = nil, mode: UnilateralMode = .bilateral, tracksSets: Bool = true) -> WatchExercise {
        WatchExercise(id: UUID(), name: name, orderIndex: 0, definitionID: UUID(), catalogKey: nil, instructions: "", supersetID: nil, modeRawValue: mode.rawValue, effortScale: .off, assistanceRawValue: Assistance.unassisted.rawValue, startSideRawValue: nil, machineID: nil, machineName: machine, tracksSets: tracksSets, restSeconds: nil, lastTime: nil)
    }

    private func set(_ number: Int, of exercise: WatchExercise, side: SetSide = .both, _ values: [WatchValue]) -> WatchSet {
        WatchSet(id: UUID(), exerciseID: exercise.id, setNumber: number, sideRawValue: side.rawValue, sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: values)
    }

    private func started(_ exercises: [WatchExercise], _ sets: [WatchSet]) -> WatchLog {
        var log = WatchLog()
        log.start(WatchWorkout(id: UUID(), name: "Push", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, exercises: exercises, sets: sets), at: now)
        return log
    }

    private func load(_ values: WatchValue...) -> String? {
        set(1, of: exercise("Any"), values).load(unit: .kilograms)
    }

    @Test func afterASetItIsTheNextOneWithItsMachine() throws {
        let press = exercise("Press", machine: "Machine 4")
        let curl = exercise("Curl")
        var log = started([press, curl], [
            set(1, of: press, [value(.weight, 60), value(.reps, 8)]),
            set(2, of: press, [value(.weight, 62), value(.reps, 6)]),
            set(1, of: curl, [value(.weight, 10), value(.reps, 12)]),
        ])
        let ids = try #require(log.workout).sets.map(\.id)

        log.tick(ids[0], at: now)
        #expect(log.nextSet == NextSet(exerciseName: "Press", machineName: "Machine 4", place: "Set 2 of 2", load: "62 kg × 6"))
        log.tick(ids[1], at: now)
        #expect(log.nextSet == NextSet(exerciseName: "Curl", place: "Set 1 of 1", load: "10 kg × 12"))
        log.tick(ids[2], at: now)
        #expect(log.nextSet == nil, "all done, nothing comes")
    }

    @Test func betweenSidesItIsTheOtherSideCountedOnItsOwn() throws {
        let curl = exercise("Curl", mode: .perSide)
        var log = started([curl], [
            set(1, of: curl, side: .left, [value(.reps, 12)]),
            set(1, of: curl, side: .right, [value(.reps, 10)]),
        ])
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.nextSet == NextSet(exerciseName: "Curl", place: "Set 1 of 1", side: "Right", load: "10 reps"))
    }

    @Test func withOneSideOfASameWeightSetDoneItIsTheSameSet() throws {
        let row = exercise("Row", mode: .oneSided)
        var log = started([row], [set(1, of: row, [value(.weight, 20)]), set(2, of: row, [value(.weight, 25)])])
        log.tick(try #require(log.currentSetID), at: now)
        #expect(log.nextSet?.place == "Set 1 of 2")
        #expect(log.nextSet?.load == "20 kg")
    }

    @Test func loggedOnceItHasNoPlace() {
        let bike = exercise("Bike", tracksSets: false)
        #expect(started([bike], [set(1, of: bike, [value(.time, 600)])]).nextSet?.place == nil)
    }

    @Test func aLoadReadsAsItIsSaid() {
        #expect(load(value(.weight, 60), value(.reps, 8)) == "60 kg × 8")
        #expect(load(value(.weight, 20), value(.time, 45)) == "20 kg · 0:45")
        #expect(load(value(.assistance, 15), value(.reps, 8)) == "15 kg assist × 8")
        #expect(load(value(.reps, 12)) == "12 reps")
        #expect(load(value(.weight, nil, hint: 50), value(.reps, nil, hint: 8)) == "50 kg × 8", "offered from the last time")
        #expect(load(value(.weight, nil), value(.reps, nil)) == nil)
    }

    @Test func otherFieldsAreNamedAndTheHeartRateIsNotAimedAt() {
        let values = [value(.number, 4, label: "Seat"), value(.text, nil, label: "Grip", text: "wide"), value(.number, nil, label: "Level"), value(.heartRate, 140)]
        let set = set(1, of: exercise("Any"), values)
        #expect(set.details(unit: .kilograms) == "Seat 4 · Grip wide")
        #expect(set.load(unit: .kilograms) == nil)
    }
}
