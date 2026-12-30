import Foundation
import SwiftData

/// What the watch did, carried out on the store. A workout is the same one on
/// both ends, so a set is found by its id, whatever else happened to the
/// workout meanwhile on the iPhone. The last word on a set wins.
struct WatchOperations {
    let context: ModelContext
    let running: RunningWorkoutCenter
    var defaults = UserDefaults.standard
    /// Takes away a discarded workout, after the editor that may be showing it
    /// had the time to close: an editor on a deleted workout crashes.
    let deleteAfterEditorClosed: (WorkoutSession) -> Void

    /// Carries out what was not carried out yet, in order, and saves. Returns
    /// the last operation taken in per workout, nil where the save failed and
    /// nothing counts: the watch sends it all again.
    func apply(_ operations: [WatchOp], after applied: [UUID: Int]) -> [UUID: Int]? {
        var applied = applied
        for op in operations.sorted(by: { $0.seq < $1.seq }) where op.seq > applied[op.workoutID, default: 0] {
            apply(op)
            applied[op.workoutID] = op.seq
        }
        do {
            try context.save()
            return applied
        } catch {
            context.rollback()
            return nil
        }
    }

    private func apply(_ op: WatchOp) {
        switch op.kind {
        case .start(let workout):
            start(workout)
        case .update(let payload):
            if let set = set(withID: payload.id) { write(payload, onto: set) }
            if let doneAt = payload.doneAt { running.revive(op.workoutID, trainedOnAt: doneAt) }
        case .addSet(let payload, let sourceID):
            addSet(payload, after: sourceID)
        case .switchScale(let exerciseID, let scale):
            fetchFirst(ExerciseEntry.self) { $0.id == exerciseID }?.switchEffortScale(to: scale)
        case .finish(let durationSeconds, let openSets):
            finish(op.workoutID, durationSeconds: durationSeconds, openSets: openSets)
        case .finishIdle(let endedAt, let idleSince):
            finishIdle(op.workoutID, endedAt: endedAt, idleSince: idleSince)
        case .goOn(let date):
            running.revive(op.workoutID, trainedOnAt: date)
        case .heartRate(let measured):
            guard let session = session(withID: op.workoutID) else { return }
            session.heartRate = session.heartRate?.joined(with: measured) ?? measured
            session.measureTimedSets()
        case .energy(let burned):
            guard let session = session(withID: op.workoutID) else { return }
            session.energy = session.energy?.joined(with: burned) ?? burned
        case .measureHeartRate(let measures):
            defaults.set(measures, forKey: SettingsKey.measuresHeartRate)
        case .discard:
            discard(op.workoutID)
        }
    }

    // MARK: - Starting

    /// The workout, made from what the watch says it is. It becomes the one
    /// being trained, unless the iPhone is training another: then it is just
    /// a workout in the list, still taking what the watch sends.
    private func start(_ payload: WatchWorkout) {
        guard session(withID: payload.id) == nil else { return }
        let session = WorkoutSession(name: payload.name, date: payload.startedAt ?? .now, notes: payload.notes)
        session.id = payload.id
        session.gym = fetchFirst(Gym.self) { $0.id == payload.gymID }
        context.insert(session)

        for exercise in payload.exercises {
            let entry = ExerciseEntry(
                name: exercise.name,
                instructions: exercise.instructions,
                orderIndex: exercise.orderIndex,
                definitionID: exercise.definitionID,
                supersetID: exercise.supersetID,
                effortScale: exercise.effortScale,
                catalogKey: exercise.catalogKey,
                session: session
            )
            entry.id = exercise.id
            entry.unilateralMode = exercise.mode
            entry.assistanceRawValue = exercise.assistanceRawValue
            entry.startSideRawValue = exercise.startSideRawValue
            entry.machine = fetchFirst(Machine.self) { $0.id == exercise.machineID }
            context.insert(entry)
            session.exercises.append(entry)
            for payloadSet in payload.sets(of: exercise.id) {
                insert(payloadSet, into: entry)
            }
        }

        if running.running == nil {
            // No start to compare with, so Discard on the iPhone asks.
            running.start(session.id, at: payload.startedAt ?? .now, usesUpID: planUsedUp(by: payload), initialSnapshot: nil)
        }
    }

    /// The planned workout this one uses up, unless it was changed since the
    /// watch got it: then that change was not trained, and it stays.
    private func planUsedUp(by payload: WatchWorkout) -> UUID? {
        guard let id = payload.usesUpID, let plan = session(withID: id) else { return nil }
        let ownNames = DocumentReader.ownNames((try? context.fetch(FetchDescriptor<ExerciseDefinition>())) ?? [])
        return PlanMark.usesUp(plan, readAs: payload.usesUpMark, ownNames: ownNames) ? id : nil
    }

    private func insert(_ payload: WatchSet, into entry: ExerciseEntry) {
        let set = SetEntry(
            setNumber: payload.setNumber,
            sideRawValue: payload.sideRawValue,
            effortValue: payload.effortValue,
            supersetPosition: payload.supersetPosition,
            sideOrder: payload.sideOrder,
            isDone: payload.isDone,
            doneAt: payload.doneAt,
            timing: payload.timing,
            exercise: entry
        )
        set.id = payload.id
        context.insert(set)
        entry.sets.append(set)
        for payloadValue in payload.values {
            let value = FieldValue(
                fieldKey: payloadValue.fieldKey,
                label: payloadValue.label,
                typeRawValue: payloadValue.kindRawValue,
                orderIndex: payloadValue.orderIndex,
                textValue: payloadValue.text,
                numberValue: payloadValue.number,
                set: set
            )
            context.insert(value)
            set.values.append(value)
        }
    }

    // MARK: - Changing

    /// Only what differs is written, so a repeat touches nothing. A field the
    /// set no longer has is left out, silently: the exercise was changed on
    /// the iPhone, whose word that is.
    private func write(_ payload: WatchSet, onto set: SetEntry) {
        for payloadValue in payload.values {
            guard let value = set.values.first(where: { $0.fieldKey == payloadValue.fieldKey }) else { continue }
            if value.numberValue != payloadValue.number { value.numberValue = payloadValue.number }
            if value.textValue != payloadValue.text { value.textValue = payloadValue.text }
        }
        if set.effortValue != payload.effortValue { set.effortValue = payload.effortValue }
        if set.isDone != payload.isDone { set.setDone(payload.isDone, at: payload.doneAt) }
        // After the tick, which takes the clock along when it is taken back.
        if set.timing != payload.timing { set.timing = payload.timing }
        if set.isDone, set.doneAt != payload.doneAt { set.doneAt = payload.doneAt }
    }

    private func addSet(_ payload: WatchSet, after sourceID: UUID) {
        guard self.set(withID: payload.id) == nil, let source = set(withID: sourceID), let entry = source.exercise else { return }
        let pair = entry.supersetID.flatMap { id in
            SupersetPair((entry.session?.exercises ?? []).filter { $0.supersetID == id })
        }
        guard let copy = pair?.copySet(source, in: context) ?? entry.copySet(source, in: context) as SetEntry? else { return }
        copy.id = payload.id
        write(payload, onto: copy)
    }

    // MARK: - Ending

    private func finish(_ workoutID: UUID, durationSeconds: Int?, openSets: WatchOp.OpenSets) {
        guard let session = session(withID: workoutID) else { return }
        // One started here the watch had not heard of when it finished.
        session.stopIntervals(at: .now)
        session.clockedSets.forEach { $0.clocked.finish(at: .now) }
        // Without ticks and a plan the watch showed what was entered as done.
        if let training = running.running, training.sessionID == workoutID, training.countsEnteredSets(defaults: defaults) {
            TrainingEnd.settleWithoutTicks(session, in: context)
        }
        switch openSets {
        case .keep:
            break
        case .markDone:
            session.plannedSets.forEach { $0.setDone(true, at: nil) }
        case .remove:
            for set in session.plannedSets {
                guard let entry = set.exercise else { continue }
                TrainingEnd.delete(set, from: entry, of: session, in: context)
            }
        }
        session.durationSeconds = durationSeconds
        let startedAt = running.running?.startedAt ?? session.date
        // Ended by itself here before the watch said so: no news any more.
        if running.lastFinished?.sessionID == workoutID { running.closeEndedNotice() }
        guard running.isRunning(workoutID) else { return finishedBesides(session) }
        TrainingEnd.finish(session, at: durationSeconds.map { startedAt.addingTimeInterval(TimeInterval($0)) } ?? .now, running: running, in: context)
    }

    /// Nothing happened on the watch for so long that it took the workout for
    /// over. The iPhone knows better if something changed here since: then it
    /// goes on, and the watch picks it up again with the next answer.
    private func finishIdle(_ workoutID: UUID, endedAt: Date, idleSince: Date) {
        // Over here too already, with the same last set.
        guard let session = session(withID: workoutID), running.lastFinished?.sessionID != workoutID else { return }
        guard let training = running.running, training.sessionID == workoutID else {
            // Trained on the watch besides the one on the iPhone.
            session.durationSeconds = max(0, Int(endedAt.timeIntervalSince(session.date).rounded()))
            finishedBesides(session)
            return
        }
        if training.lastActivityOnWatch != true, let here = training.lastActivityAt, here > idleSince { return }
        TrainingEnd.finishForgotten(session, at: endedAt, running: running, defaults: defaults, in: context)
    }

    /// The end of one the iPhone was not training: nothing there to stop.
    private func finishedBesides(_ session: WorkoutSession) {
        guard let seconds = session.durationSeconds else { return }
        // Ended by itself here before: the gaps it had are known.
        let pauses = running.lastFinished.flatMap { $0.sessionID == session.id ? $0.pauses : nil } ?? []
        let length = pauses.reduce(TimeInterval(seconds)) { $0 + $1.duration }
        HealthKeeper.shared.finished(session, at: session.date.addingTimeInterval(length), pauses: pauses)
    }

    private func discard(_ workoutID: UUID) {
        guard let session = session(withID: workoutID) else { return }
        HealthKeeper.shared.remove([workoutID])
        if running.isRunning(workoutID) {
            TrainingEnd.stopTimers()
            running.end()
        }
        deleteAfterEditorClosed(session)
    }

    // MARK: - Finding

    private func session(withID id: UUID) -> WorkoutSession? {
        fetchFirst(WorkoutSession.self) { $0.id == id }
    }

    private func set(withID id: UUID) -> SetEntry? {
        var descriptor = FetchDescriptor<SetEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// In memory: a predicate cannot be handed around as one for every model,
    /// and gyms, machines and workouts are few enough.
    private func fetchFirst<Model: PersistentModel>(_ type: Model.Type, where matches: (Model) -> Bool) -> Model? {
        (try? context.fetch(FetchDescriptor<Model>()))?.first(where: matches)
    }
}
