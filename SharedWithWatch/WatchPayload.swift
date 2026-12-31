import Foundation

/// What the iPhone and the watch say to each other. A workout travels as
/// plain values, since the store stays on the iPhone: the watch holds a copy
/// of what it needs and sends back what was done with it — see `WatchLog`.
///
/// A weight is kilograms and a duration whole seconds here too, as in the
/// store; the unit is only how the watch shows them.

/// One value of a set: `FieldValue` without the store. `kindRawValue` is a
/// `FieldType` raw value.
struct WatchValue: Codable, Equatable, Identifiable, IntervalValue {
    var fieldKey: String
    var label: String
    var kindRawValue: String
    var orderIndex: Int
    var text: String?
    var number: Double?
    /// What this field held in the same set the last time. Where nothing is
    /// entered it is what the watch offers, and what Done logs.
    var hint: Double?

    var id: String { fieldKey }

    var kind: WatchFieldKind {
        WatchFieldKind(rawValue: kindRawValue) ?? .number
    }

    /// Nothing entered: the same rule as `FieldValue.isEmpty`.
    var isEmpty: Bool {
        number == nil && (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

/// `FieldType`, which reaches for UIKit and so stays on the iPhone.
/// `WatchPayloadTests` keeps the two alike.
enum WatchFieldKind: String, CaseIterable {
    case weight
    case reps
    case assistance
    case text
    case number
    case time
    case heartRate
}

struct WatchSet: Codable, Equatable, Identifiable {
    var id: UUID
    var exerciseID: UUID
    var setNumber: Int
    var sideRawValue: String
    var sideOrder: Int?
    var supersetPosition: Int?
    var isDone: Bool
    /// When it was ticked off, on whichever device; see `SetEntry.doneAt`.
    var doneAt: Date?
    /// How it was timed, or the clock running on it; see `SetTiming`.
    var timing: SetTiming?
    var effortValue: Double?
    var values: [WatchValue]

    var side: SetSide {
        SetSide(rawValue: sideRawValue) ?? .both
    }

    /// The set as its clock sees it: `SetEntry.clocked`, on values.
    var clocked: TimedSet {
        get {
            TimedSet(
                timing: timing, isDone: isDone, doneAt: doneAt,
                seconds: number(.time), heartRate: number(.heartRate),
                logsHeartRate: values.contains { $0.kind == .heartRate }
            )
        }
        set {
            timing = newValue.timing
            isDone = newValue.isDone
            doneAt = newValue.doneAt
            write(newValue.seconds, to: .time)
            write(newValue.heartRate, to: .heartRate)
        }
    }

    /// The phase it is of an interval training; nil for any other set.
    var intervalPhase: IntervalPhase? { IntervalPhase(values) }

    private func number(_ kind: WatchFieldKind) -> Int? {
        values.first { $0.kind == kind }?.number.map { Int($0) }
    }

    private mutating func write(_ number: Int?, to kind: WatchFieldKind) {
        guard let index = values.firstIndex(where: { $0.kind == kind }), self.number(kind) != number else { return }
        values[index].number = number.map(Double.init)
    }
}

struct WatchExercise: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var orderIndex: Int
    var definitionID: UUID
    var catalogKey: String?
    var instructions: String
    var supersetID: UUID?
    var modeRawValue: String
    var effortScale: EffortScale
    var assistanceRawValue: String
    var startSideRawValue: String?
    var machineID: UUID?
    /// What to read off it while resting; the watch only shows it.
    var machineName: String?
    var tracksSets: Bool
    /// The exercise's own rest, nil where it follows the setting. In a
    /// superset the one a round rests on: B's.
    var restSeconds: Int?
    /// An `ExerciseCategory` raw value, for what kind of workout Apple Health
    /// is told.
    var categoryRawValue: String?

    var mode: UnilateralMode {
        UnilateralMode(rawValue: modeRawValue) ?? .bilateral
    }
}

/// A workout being trained, or a template to start one from. `sets` are in
/// the order they are trained, which the iPhone works out.
struct WatchWorkout: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var notes: String
    var gymID: UUID?
    /// When the training began; nil for a template, and for a workout whose
    /// date was moved by hand, which is logged and not timed.
    var startedAt: Date?
    /// The planned workout its Finish uses up. On a template, itself if it is one.
    var usesUpID: UUID?
    /// What that one read like when the iPhone sent it; see `PlanMark`. The
    /// watch only hands it back.
    var usesUpMark: String?
    var defaultRestSeconds: Int
    var betweenSidesRestSeconds: Int
    /// Whether sets offer Start, by the setting or by this workout's own.
    var timesSets: Bool?
    var exercises: [WatchExercise]
    var sets: [WatchSet]

    func exercise(of set: WatchSet) -> WatchExercise? {
        exercises.first { $0.id == set.exerciseID }
    }

    func sets(of exerciseID: UUID) -> [WatchSet] {
        sets.filter { $0.exerciseID == exerciseID }
    }

    /// The set with the clock on it, the one started first where both devices
    /// started one.
    var clockedSet: WatchSet? {
        sets.filter { $0.clocked.clock != nil }
            .min { ($0.timing?.startedAt ?? .distantFuture) < ($1.timing?.startedAt ?? .distantFuture) }
    }

    /// Whether `set` offers Start: an open set of an exercise trained for a
    /// time, in a workout being trained, while no clock runs.
    func offersStart(_ set: WatchSet) -> Bool {
        // Without its timer an interval training is only a list.
        if set.intervalPhase != nil { return startedAt != nil && !set.isDone && clockedSet == nil }
        return startedAt != nil && timesSets == true && !set.isDone && clockedSet == nil
            && SetTiming.times(category: exercise(of: set)?.categoryRawValue, fieldKinds: set.values.map(\.kindRawValue))
    }

    /// The sets of an interval exercise on their clocks. Writing changes
    /// nothing else about them.
    func intervalRun(of exerciseID: UUID) -> IntervalRun {
        IntervalRun(sets(of: exerciseID).map(\.clocked))
    }

    /// Where the interval training that runs stands; nil while none does.
    func intervals(at now: Date) -> IntervalStatus? {
        guard let clocked = clockedSet, clocked.intervalPhase != nil else { return nil }
        let phases = sets(of: clocked.exerciseID).compactMap(\.intervalPhase)
        return IntervalStatus(phases: phases, run: intervalRun(of: clocked.exerciseID), at: now)
    }

    /// Rates an exercise's sets on `scale` from now on, without the ratings
    /// they hold: `ExerciseEntry.switchEffortScale`, on values.
    mutating func switchEffortScale(of exerciseID: UUID, to scale: EffortScale) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }), exercises[index].effortScale != scale else { return }
        exercises[index].effortScale = scale
        for set in sets.indices where sets[set].exerciseID == exerciseID {
            sets[set].effortValue = nil
        }
    }

    /// What Apple Health is told while it is trained. The iPhone has the last
    /// word, once it is known what was done.
    var kind: WorkoutKind {
        WorkoutKind(of: exercises.map { WorkoutKind.Exercise(category: $0.categoryRawValue, catalogKey: $0.catalogKey) })
    }

    /// `3 exercises • 12 sets`.
    var summary: String {
        "\(CountFormat.text(exercises.count, "exercise", "exercises")) • \(CountFormat.text(sets.count, "set", "sets"))"
    }

    /// The rest ticking `set` off starts: nil for none. The same rules as the
    /// editor's `startRest(after:)`, on values.
    func rest(after set: WatchSet) -> (seconds: Int, kind: RestKind)? {
        // A cool-down is a rest, and between intervals the timer has the say.
        guard let exercise = exercise(of: set), set.intervalPhase == nil else { return nil }
        if exercise.mode == .perSide {
            let own = sets(of: exercise.id)
            if let index = own.firstIndex(where: { $0.id == set.id }), own.indices.contains(index + 1) {
                let next = own[index + 1]
                if next.side != set.side, next.setNumber == set.setNumber, !next.isDone {
                    return restBetweenSides
                }
            }
        }
        let members = exercise.supersetID.map { id in
            sets.filter { self.exercise(of: $0)?.supersetID == id }.map(\.exerciseID)
        }
        let index = exercise.supersetID.flatMap { id in
            sets.filter { self.exercise(of: $0)?.supersetID == id }.firstIndex { $0.id == set.id }
        } ?? 0
        guard RestAfterSet.rests(afterSetAt: index, in: members),
              let seconds = RestDuration.seconds(exercise: exercise.restSeconds, setting: defaultRestSeconds)
        else { return nil }
        let next = nextSet(after: set).flatMap { self.exercise(of: $0) }
        return (seconds, .after(exercise.supersetID ?? exercise.id, next: next.map { $0.supersetID ?? $0.id }))
    }

    /// The set that comes once `set` is done; nil when nothing is left to do.
    func nextSet(after set: WatchSet) -> WatchSet? {
        guard let index = sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        return WorkoutGuide.next(after: index, done: sets.map(\.isDone)).map { sets[$0] }
    }

    /// The rest before a set's other side; nil when it is turned off.
    var restBetweenSides: (seconds: Int, kind: RestKind)? {
        RestDuration.seconds(exercise: nil, setting: betweenSidesRestSeconds).map { ($0, .betweenSides) }
    }
}

/// How the watch offers a set's ratings. A way of looking at the same ratings.
nonisolated enum WatchEffortLayout: String, CaseIterable, Identifiable, Codable {
    /// One to a row, with what each means.
    case list
    /// All at once without scrolling, for someone who knows the scale.
    case grid

    /// What the setting is until it is changed: it explains itself.
    static let standard = WatchEffortLayout.list

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: return "List"
        case .grid: return "Grid"
        }
    }
}

/// All the iPhone tells the watch. Only the latest counts, so it arrives as
/// the application context, however often it changed meanwhile.
struct WatchContext: Codable, Equatable {
    var weightUnitRawValue: String
    var effortLayout = WatchEffortLayout.standard
    var templates: [WatchWorkout]
    /// The workout being trained on the iPhone.
    var running: WatchWorkout?
    /// A workout the watch started while the iPhone was training another.
    var watchWorkout: WatchWorkout?
    /// The last operation taken in, per workout: everything up to it may be
    /// forgotten on the watch.
    var applied: [UUID: Int]
    /// Whether the watch measures the heart rate; nil as long as nobody was
    /// asked, which the watch does at the first workout.
    var measuresHeartRate: Bool?
    /// Whether workouts are kept in Apple Health too; nil as long as nobody
    /// said, and then they are where the watch measures.
    var savesToHealth: Bool?
    /// How the last workouts ended that ended on the iPhone.
    var endings: [WorkoutEnding]?
    /// The last times of every exercise above, newest first, by its
    /// definition. Nil where it did not fit, and then the watch goes on with
    /// what it has.
    var history: [UUID: [WatchPastTime]]?
    /// When the iPhone first had this to say. An answer to a message overtakes
    /// the application context, and that one is read again at every look.
    /// Optional, so the word of an iPhone on an earlier build reads.
    var madeAt: Date?

    /// With its moment, given the word before it. The same again keeps the
    /// moment it had: it is no news, and the system need not hand it over.
    func dated(_ now: Date, after last: WatchContext?) -> WatchContext {
        var context = self
        context.madeAt = last?.madeAt
        guard context != last else { return context }
        // A clock set back does not make it older.
        context.madeAt = max(now, last?.madeAt?.addingTimeInterval(0.001) ?? now)
        return context
    }

    var withoutHistory: WatchContext {
        var context = self
        context.history = nil
        return context
    }
}

/// One thing done on the watch. Operations are numbered and sent again until
/// the iPhone says it has them, and it takes each once: they stand in order
/// and repeat harmlessly, whichever way they arrive.
struct WatchOp: Codable, Equatable {
    var seq: Int
    var workoutID: UUID
    var kind: Kind
    /// Only a heart rate filled in, which nobody did: no sign that the watch
    /// is where the training goes on. Optional, so an operation kept by an
    /// earlier build reads.
    var isMeasurement: Bool?

    enum Kind: Codable, Equatable {
        /// A workout started on the watch, complete: the template may have
        /// changed or gone by the time it arrives.
        case start(WatchWorkout)
        /// A set as it now stands.
        case update(WatchSet)
        /// A copy of the set `after`, as it now stands.
        case addSet(WatchSet, after: UUID)
        /// An exercise rated on another scale from now on; its ratings so far
        /// are dropped, as on the iPhone.
        case switchScale(exerciseID: UUID, to: EffortScale)
        case finish(durationSeconds: Int?, openSets: OpenSets)
        /// A workout that ended by itself on the watch, at `endedAt`, after
        /// nothing had changed there since `idleSince`. Its open sets stay.
        case finishIdle(endedAt: Date, idleSince: Date)
        /// The user said, asked on the watch, that the workout goes on.
        case goOn(at: Date)
        /// What was measured since the workout started, or since it was taken
        /// up again. Comes before the end of it, or after one on the iPhone.
        case heartRate(HeartRate)
        /// The calories of the same stretch, likewise.
        case energy(BurnedEnergy)
        /// The answer to whether to measure, asked on the watch.
        case measureHeartRate(Bool)
        case discard
    }

    /// What Finish does with the sets not ticked off: the editor's three
    /// choices.
    enum OpenSets: String, Codable {
        case keep
        case markDone
        case remove
    }
}

/// How the two travel: compressed JSON, as a heavy user's templates would
/// otherwise pass what the application context takes. Nothing is versioned:
/// what fails to decode is left alone, and the watch sends its operations
/// again until the updated iPhone can read them.
enum WatchWire {
    static let contextKey = "context"
    static let operationsKey = "operations"
    static let requestKey = "request"
    /// Which app the watch runs, for Settings → About on the iPhone.
    static let buildKey = "build"
    /// The iPhone shows the heart rate now, or no longer.
    static let showsHeartRateKey = "showsHeartRate"
    /// A reading for it, a `LiveHeartRate`.
    static let heartRateKey = "heartRate"

    static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        try (JSONEncoder().encode(value) as NSData).compressed(using: .lzfse) as Data
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try JSONDecoder().decode(type, from: (data as NSData).decompressed(using: .lzfse) as Data)
    }
}
