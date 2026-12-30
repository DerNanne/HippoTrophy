#if DEBUG
import Foundation

extension WatchLog {
    /// A workout to look at without an iPhone: the longest names and numbers
    /// the screen has to take.
    static func demo(_ state: String) -> WatchLog {
        var log = WatchLog()
        func value(_ key: String, _ label: String, _ kind: WatchFieldKind, _ number: Double?, hint: Double? = nil) -> WatchValue {
            WatchValue(fieldKey: key, label: label, kindRawValue: kind.rawValue, orderIndex: 0, text: nil, number: number, hint: hint)
        }
        func exercise(_ name: String, scale: EffortScale, mode: UnilateralMode = .bilateral) -> WatchExercise {
            WatchExercise(id: UUID(), name: name, orderIndex: 0, definitionID: UUID(), catalogKey: nil, instructions: "", supersetID: nil, modeRawValue: mode.rawValue, effortScale: scale, assistanceRawValue: "unassisted", startSideRawValue: nil, machineID: nil, tracksSets: true, restSeconds: nil)
        }
        var bench = exercise("Bench Press", scale: .levels)
        // The longest a machine is likely to be called.
        bench.machineName = "Flat Bench by the Window"
        var row = exercise("Single Arm Dumbbell Row", scale: .rir, mode: .oneSided)
        row.machineName = "Dumbbells by the Mirror"
        let press = exercise("Machine Shoulder Press", scale: .off)
        func sets(_ exercise: WatchExercise, count: Int, weight: Double?, reps: Double?) -> [WatchSet] {
            (1...count).map { number in
                WatchSet(id: UUID(), exerciseID: exercise.id, setNumber: number, sideRawValue: "both", sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: [
                    value("weight", "Weight", .weight, weight, hint: 62.5),
                    value("reps", "Reps", .reps, reps, hint: 8)
                ])
            }
        }
        let curl = exercise("Cable Curl", scale: .levels, mode: .perSide)
        let curlSets = sets(curl, count: 2, weight: 12.5, reps: 12).flatMap { both -> [WatchSet] in
            [SetSide.left, .right].map { side in
                var set = both
                set.id = UUID()
                set.sideRawValue = side.rawValue
                return set
            }
        }
        let template = WatchWorkout(id: UUID(), name: "Push Day", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, exercises: [bench, row, curl, press], sets: sets(bench, count: 3, weight: 62.5, reps: 8) + sets(row, count: 3, weight: 27.5, reps: nil) + curlSets + sets(press, count: 2, weight: nil, reps: nil))
        log.receive(WatchContext(weightUnitRawValue: "kg", effortLayout: state.hasSuffix("grid") ? .grid : .list, templates: [template, { var pull = template; pull.id = UUID(); pull.name = "Pull Day with a rather long name"; return pull }()], running: nil, watchWorkout: nil, applied: [:], measuresHeartRate: state == "ask" ? nil : state == "measure", history: pastTimes(bench: bench, row: row, curl: curl)))
        guard state != "templates" else { return log }
        if state.hasPrefix("cardio") {
            return cardio(state, in: log) { value("f1", "Duration", .time, 600) }
        }
        if state.hasPrefix("intervals") { return intervals(state, in: log) }
        log.start(template, at: .now.addingTimeInterval(-1260))
        if let first = log.currentSetID { log.tick(first, at: .now) }
        if state != "rest", state != "pulserest" { log.endRest() }
        if state == "rated", let current = log.currentSetID { log.rate(current, .level(.hard)) }
        // On the exercise logged left and right apart.
        if state.hasPrefix("side"), let set = log.workout?.sets.first(where: { $0.side == .left }) {
            log.select(set.id)
            if state == "siderest" { log.tick(set.id, at: .now) }
        }
        // Everything done, on an exercise that is rated.
        if state.hasPrefix("alldone") {
            for set in (log.workout?.sets ?? []).reversed() {
                while log.workout?.sets.first(where: { $0.id == set.id })?.isDone == false { log.tick(set.id, at: .now) }
            }
        }
        // On the way to an exercise with a long name, before the goal and past it.
        if state.hasPrefix("restlong") {
            let doneAt = Date.now.addingTimeInterval(state == "restlongover" ? -140 : -93)
            for set in log.workout?.sets.prefix(3) ?? [] where !set.isDone { log.tick(set.id, at: doneAt) }
        }
        // On the exercise that rates in reps in reserve.
        if state.hasPrefix("rir"), let set = log.workout?.sets.first(where: { log.workout?.exercise(of: $0)?.effortScale == .rir }) {
            log.select(set.id)
        }
        return log
    }

    /// Every kind of line the history page has. The press has no history.
    private static func pastTimes(bench: WatchExercise, row: WatchExercise, curl: WatchExercise) -> [UUID: [WatchPastTime]] {
        func time(_ daysAgo: Double, _ scale: EffortScale, _ sets: [WatchPastSet]) -> WatchPastTime {
            WatchPastTime(date: .now.addingTimeInterval(-daysAgo * 86_400), effortScale: scale, sets: sets)
        }
        func set(_ load: String, _ reps: Int, _ effort: Double?, side: SetSide? = nil, details: String? = nil) -> WatchPastSet {
            WatchPastSet(sideRawValue: side?.rawValue, load: load, count: "\(reps) reps", details: details, effortValue: effort)
        }
        return [
            bench.definitionID: [
                time(3, .levels, [set("60 kg", 8, 1), set("60 kg", 8, 1), set("62,5 kg", 6, 2)]),
                time(7, .levels, [set("60 kg", 8, 0), set("60 kg", 8, nil), set("102,25 kg", 12, 2, details: "Seat 4")]),
                time(15, .off, [set("—", 15, nil), set("22,5 kg assist", 12, nil)]),
                time(22, .levels, [WatchPastSet(load: "10:00", details: "Level 4", effortValue: 1)]),
                time(80, .levels, [WatchPastSet(load: "10:00", details: "Level 4 · Distance (km) 3,2 · 132 bpm", effortValue: 0)])
            ],
            row.definitionID: [time(1, .rir, [set("27,5 kg", 10, 2), set("27,5 kg", 10, 0.5), set("27,5 kg", 9, 0)])],
            curl.definitionID: [time(2, .levels, [set("12,5 kg", 12, 1, side: .left), set("15 kg", 12, 0, side: .right), set("12,5 kg", 10, 2, side: .left), set("15 kg", 11, 1, side: .right)])]
        ]
    }

    /// Intervals before Start, in the middle, and paused in the warm-up.
    private static func intervals(_ state: String, in received: WatchLog) -> WatchLog {
        var log = received
        let run = WatchExercise(id: UUID(), name: "Exercise Bike Intervals", orderIndex: 0, definitionID: UUID(), catalogKey: "exercise-bike-intervals", instructions: "", supersetID: nil, modeRawValue: "bilateral", effortScale: .off, assistanceRawValue: "unassisted", startSideRawValue: nil, machineID: nil, tracksSets: true, restSeconds: nil, categoryRawValue: WorkoutKind.cardioCategory)
        let plan = IntervalPlan(warmUp: IntervalPlan.standardWarmUp, block: [.init(.medium, seconds: 60, setting: 7, target: 140), .init(.allOut, seconds: 20, setting: 12.5, target: 172), .init(.easy, seconds: 100, setting: 3)], rounds: 8, coolDown: IntervalPlan.standardCoolDown)
        let sets = plan.phases.enumerated().map { index, phase in
            func value(_ key: String, _ label: String, _ kind: WatchFieldKind, _ number: Double?, text: String? = nil) -> WatchValue {
                WatchValue(fieldKey: key, label: label, kindRawValue: kind.rawValue, orderIndex: index, text: text, number: number, hint: nil)
            }
            return WatchSet(id: UUID(), exerciseID: run.id, setNumber: index + 1, sideRawValue: "both", sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: [
                value("f1", "Round", .number, phase.round.map(Double.init)), value("f2", "Intensity", .text, nil, text: phase.intensity),
                value("f3", "Duration", .time, phase.seconds.map(Double.init)), value("f5", "Level", .number, phase.setting), value("f7", "Target HR", .number, phase.target.map(Double.init)), value("f6", "Heart Rate", .heartRate, nil)
            ])
        }
        let start = Date.now.addingTimeInterval(state == "intervalspause" ? -47 : -365)
        log.start(WatchWorkout(id: UUID(), name: "Intervals", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, exercises: [run], sets: sets), at: start)
        guard state != "intervals", let id = log.currentSetID else { return log }
        log.startClock(on: id, at: start)
        if state == "intervalspause" { log.pauseClock(at: .now) } else { log.advanceIntervals(to: .now) }
        return log
    }

    /// A ride to time: before Start, with the clock running, paused, past its
    /// plan, and long past it, where the watch asks.
    private static func cardio(_ state: String, in received: WatchLog, duration: () -> WatchValue) -> WatchLog {
        var log = received
        let bike = WatchExercise(id: UUID(), name: "Exercise Bike", orderIndex: 0, definitionID: UUID(), catalogKey: "exercise-bike", instructions: "", supersetID: nil, modeRawValue: "bilateral", effortScale: .off, assistanceRawValue: "unassisted", startSideRawValue: nil, machineID: nil, tracksSets: false, restSeconds: nil, categoryRawValue: WorkoutKind.cardioCategory)
        func number(_ key: String, _ label: String, _ kind: WatchFieldKind) -> WatchValue {
            WatchValue(fieldKey: key, label: label, kindRawValue: kind.rawValue, orderIndex: 1, text: nil, number: nil, hint: nil)
        }
        let set = WatchSet(id: UUID(), exerciseID: bike.id, setNumber: 1, sideRawValue: "both", sideOrder: nil, supersetPosition: nil, isDone: false, doneAt: nil, effortValue: nil, values: [duration(), number("f2", "Distance (km)", .number), number("f3", "Level", .number), number("f4", "Heart Rate", .heartRate)])
        let ago: [String: TimeInterval] = ["cardiorun": 372, "cardiopause": 372, "cardioover": 701, "cardioask": 910]
        let start = Date.now.addingTimeInterval(-(ago[state] ?? 0))
        log.start(WatchWorkout(id: UUID(), name: "Warm-Up", notes: "", gymID: nil, startedAt: nil, usesUpID: nil, defaultRestSeconds: 120, betweenSidesRestSeconds: 30, timesSets: true, exercises: [bike], sets: [set]), at: start)
        guard state != "cardio", let id = log.currentSetID else { return log }
        log.startClock(on: id, at: start)
        if state == "cardiopause" { log.pauseClock(at: .now) }
        return log
    }
}
#endif
