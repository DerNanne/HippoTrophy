import Foundation
import SwiftData

/// Templates and workouts, with their entries, sets and values.
extension DocumentApplier {
    mutating func applySessions() {
        let wanted = Set(target.templates.keys).union(target.workouts.keys)
        for id in Set(current.templates.keys).union(current.workouts.keys) where !wanted.contains(id) {
            guard let session = sessions.removeValue(forKey: id.uuid) else { continue }
            context.delete(session)
        }
        for (id, record) in target.templates where current.templates[id] != record {
            let template = session(id, isTemplate: true)
            put(record.name, \.name, on: template)
            put(record.notes, \.notes, on: template)
            put(record.deletedAt, \.deletedAt, on: template)
            // The day, not the moment: one planned in another time zone
            // keeps the moment it has, as long as the day is the same.
            if template.plannedFor.map({ SyncDay($0, calendar: calendar) }) != record.plannedFor {
                template.plannedFor = record.plannedFor.flatMap { $0.start(calendar: calendar) }
            }
            put(template, in: record.gym)
            write(record.exercises, into: template)
        }
        for (id, record) in target.workouts where current.workouts[id] != record {
            let workout = session(id, isTemplate: false)
            put(record.name, \.name, on: workout)
            put(record.date, \.date, on: workout)
            put(record.notes, \.notes, on: workout)
            put(record.durationSeconds, \.durationSeconds, on: workout)
            put(nil, \.plannedFor, on: workout)
            put(nil, \.deletedAt, on: workout)
            if workout.healthImport.map(DocumentReader.healthImport) != record.healthImport {
                workout.healthImport = record.healthImport.map(Self.healthImport)
            }
            put(workout, in: record.gym)
            write(record.exercises, into: workout)
        }
    }

    /// The session under an id: the one that is there, or a new one.
    private mutating func session(_ id: SyncID, isTemplate: Bool) -> WorkoutSession {
        if let found = sessions[id.uuid] {
            put(isTemplate, \.isTemplate, on: found)
            return found
        }
        let made = WorkoutSession()
        made.id = id.uuid
        made.isTemplate = isTemplate
        context.insert(made)
        sessions[id.uuid] = made
        return made
    }

    /// A gym that is not there is none.
    private func put(_ session: WorkoutSession, in gym: SyncID?) {
        let gym = gym.flatMap { gyms[$0.uuid] }
        if session.gym?.id != gym?.id {
            session.gym = gym
        }
    }

    static func healthImport(_ record: SyncDocument.HealthImport) -> HealthImport {
        HealthImport(
            createdWorkout: record.createdWorkout,
            entries: record.entries.map {
                HealthImportEntry(
                    id: $0.id.uuid, activity: $0.activity, isIndoor: $0.isIndoor, source: $0.source,
                    startedAt: $0.startedAt, seconds: $0.seconds, gaveHeartRate: $0.gaveHeartRate, gaveEnergy: $0.gaveEnergy
                )
            }
        )
    }

    // MARK: Entries

    private func write(_ records: [SyncDocument.Entry], into session: WorkoutSession) {
        var stored = Pool(session.exercises, by: \.id)
        for (index, record) in records.enumerated() {
            let entry: ExerciseEntry
            if let found = stored.take(record.id.uuid) {
                entry = found
            } else {
                entry = ExerciseEntry(name: "", orderIndex: index, definitionID: UUID(), effortScale: .off, session: session)
                entry.id = record.id.uuid
                context.insert(entry)
                session.exercises.append(entry)
            }
            write(record, at: index, onto: entry)
        }
        for entry in stored.rest {
            session.exercises.removeAll { $0 === entry }
            context.delete(entry)
        }
    }

    private func write(_ record: SyncDocument.Entry, at index: Int, onto entry: ExerciseEntry) {
        switch record.exercise {
        case .own(let id):
            put(nil, \.catalogKey, on: entry)
            put(id.uuid, \.definitionID, on: entry)
        case .catalog(let key):
            if let known = catalog[key] {
                put(known.id, \.definitionID, on: entry)
            } else if entry.catalogKey != key {
                // No such exercise in this app's catalog, and the entry was
                // another's before: it is no longer that one's.
                entry.definitionID = UUID()
            }
            put(key, \.catalogKey, on: entry)
        }
        // `check` saw to it that there is a name.
        put(name(of: record) ?? "", \.name, on: entry)
        put(index, \.orderIndex, on: entry)
        put(record.notes, \.notes, on: entry)
        put(record.instructions, \.instructions, on: entry)
        if entry.unilateralMode.rawValue != record.mode {
            entry.unilateralMode = UnilateralMode(rawValue: record.mode) ?? .bilateral
        }
        if entry.assistance.rawValue != record.assistance {
            entry.assistance = Assistance(rawValue: record.assistance) ?? .unassisted
        }
        if entry.effortScale.rawValue != record.effortScale {
            entry.effortScale = EffortScale(rawValue: record.effortScale) ?? .off
        }
        put(record.superset?.uuid, \.supersetID, on: entry)
        // A machine that is not there is none.
        let machine = record.machine.flatMap { machines[$0.uuid] }
        if entry.machine?.id != machine?.id {
            entry.machine = machine
        }
        put(record.startSide, \.startSideRawValue, on: entry)
        write(record.sets, onto: entry)
    }

    // MARK: Sets

    private func write(_ records: [SyncDocument.LoggedSet], onto entry: ExerciseEntry) {
        var stored = Pool(entry.sets, by: \.id)
        // Numbered per side, the way the editor numbers them: a left/right
        // log counts left 1, 2, 3 and right 1, 2, 3.
        var numbers: [String: Int] = [:]
        for record in records {
            let number = numbers[record.side, default: 0] + 1
            numbers[record.side] = number
            let set: SetEntry
            if let found = stored.take(record.id.uuid) {
                set = found
            } else {
                set = SetEntry(setNumber: number, sideRawValue: record.side, exercise: entry)
                set.id = record.id.uuid
                context.insert(set)
                entry.sets.append(set)
            }
            put(number, \.setNumber, on: set)
            put(record.side, \.sideRawValue, on: set)
            put(record.effort, \.effortValue, on: set)
            put(record.supersetPosition, \.supersetPosition, on: set)
            put(record.sideOrder, \.sideOrder, on: set)
            put(record.done, \.isDone, on: set)
            put(record.doneAt, \.doneAt, on: set)
            time(set, as: record.timing)
            write(record.values, onto: set)
        }
        for set in stored.rest {
            entry.sets.removeAll { $0 === set }
            context.delete(set)
        }
    }

    /// The clock as the document has it. One that still runs is not in a
    /// document and is left running: it is this device's until it stops.
    private func time(_ set: SetEntry, as record: SyncDocument.Timing?) {
        let stored = set.timing
        if let stored, stored.seconds == nil, record == nil { return }
        guard stored.flatMap(DocumentReader.timing) != record else { return }
        set.timing = record.map { record in
            SetTiming(
                startedAt: record.startedAt,
                pauses: record.pauses.filter { $0.from <= $0.to }.map { DateInterval(start: $0.from, end: $0.to) },
                seconds: record.seconds,
                heartRate: record.heartRate
            )
        }
    }

    /// The values in place, by the keys of their fields.
    private func write(_ records: [SyncDocument.Value], onto set: SetEntry) {
        var stored = Pool(set.values, by: \.fieldKey)
        for (index, record) in records.enumerated() {
            if let found = stored.take(record.key) {
                put(record.label, \.label, on: found)
                put(record.type, \.typeRawValue, on: found)
                put(index, \.orderIndex, on: found)
                put(record.text, \.textValue, on: found)
                put(record.number, \.numberValue, on: found)
            } else {
                let made = FieldValue(
                    fieldKey: record.key, label: record.label, typeRawValue: record.type, orderIndex: index,
                    textValue: record.text, numberValue: record.number, set: set
                )
                context.insert(made)
                set.values.append(made)
            }
        }
        for value in stored.rest {
            set.values.removeAll { $0 === value }
            context.delete(value)
        }
    }

    // MARK: Measurements and the shelf

    func applyMeasurements() {
        guard target.measurements != current.measurements else { return }
        let ids = Set(target.measurements.keys).union(current.measurements.keys)
        for id in ids where target.measurements[id] != current.measurements[id] {
            guard let workout = sessions[id.uuid] else { continue }
            let measured = target.measurements[id]
            if workout.heartRate != measured?.heartRate {
                workout.heartRate = measured?.heartRate
            }
            if workout.energy != measured?.energy {
                workout.energy = measured?.energy
            }
        }
    }

    /// Every template on the shelf gets its place: the listed ones in the
    /// order of the list, one the list does not know behind them, as it
    /// stood. Deleted ones have no place.
    func applyTemplateOrder() {
        guard target.templateOrder != current.templateOrder || target.templates != current.templates else { return }
        func onShelf(_ session: WorkoutSession) -> Bool { session.isTemplate && session.deletedAt == nil }
        var placed: Set<UUID> = []
        var place = 0
        for id in target.templateOrder {
            guard let template = sessions[id.uuid], onShelf(template), placed.insert(id.uuid).inserted else { continue }
            put(place, \.templateOrder, on: template)
            place += 1
        }
        let unlisted = sessions.values
            .filter { onShelf($0) && !placed.contains($0.id) }
            .sorted { ($0.templateOrder, $1.date, $0.id.uuidString) < ($1.templateOrder, $0.date, $1.id.uuidString) }
        for template in unlisted {
            put(place, \.templateOrder, on: template)
            place += 1
        }
    }
}
