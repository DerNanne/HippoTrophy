import Foundation
import SwiftData

/// Writes what `HealthImportPlan` brought together into the store. Adds
/// workouts and fills in measurements; exercises, sets, names and notes of a
/// workout that is here are never touched.
struct HealthImporter {
    let context: ModelContext

    struct Outcome: Equatable {
        var created = 0
        var updated = 0
    }

    /// The workouts here, for the plan; not the one being trained.
    func workouts(besides runningID: UUID?) throws -> [HealthImportWorkout] {
        let categories = try context.fetch(FetchDescriptor<ExerciseDefinition>()).categoriesByID
        return try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { !$0.isTemplate }))
            .filter { $0.id != runningID }
            .map { session in
                HealthImportWorkout(
                    id: session.id, name: session.name, date: session.date, durationSeconds: session.durationSeconds,
                    kind: session.kind(categories: categories), entries: session.healthImport?.entries ?? []
                )
            }
    }

    /// Saves nothing: that is the caller's, who has to say when it fails.
    func carryOut(_ batches: [HealthImportPlan.Batch], heartRates: [UUID: HeartRate]) throws -> Outcome {
        let wanted = Set(batches.compactMap(\.workoutID))
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>()).filter { wanted.contains($0.id) }
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var outcome = Outcome()
        for batch in batches {
            let finds = batch.candidates.map { HealthImportFind(candidate: $0, heartRate: heartRates[$0.id]) }
            if let session = batch.workoutID.flatMap({ byID[$0] }) {
                write(session.measurement.adding(finds, creating: false), to: session)
                outcome.updated += 1
            } else if let first = finds.first {
                try create(from: finds, like: first.candidate)
                outcome.created += 1
            }
        }
        return outcome
    }

    private func create(from finds: [HealthImportFind], like candidate: HealthImportCandidate) throws {
        let session = WorkoutSession(name: candidate.activity.title, date: candidate.start)
        context.insert(session)
        let measurement = HealthImportMeasurement().adding(finds, creating: true)
        write(measurement, to: session)

        let isIndoor = finds.compactMap(\.candidate.isIndoor).first
        guard let key = candidate.activity.catalogKey(isIndoor: isIndoor), let definition = try definition(forKey: key) else { return }
        let entry = ExerciseEntry(
            name: definition.name, orderIndex: 0, definitionID: definition.id,
            effortScale: .off, catalogKey: definition.catalogKey, session: session
        )
        context.insert(entry)
        session.exercises.append(entry)
        // Without a time of its own: nobody ticked it off.
        let set = SetEntry(setNumber: 1, isDone: true, exercise: entry)
        context.insert(set)
        entry.sets.append(set)
        for field in definition.sortedFields {
            let value = FieldValue(
                fieldKey: field.key, label: field.label, typeRawValue: field.typeRawValue, orderIndex: field.orderIndex,
                numberValue: number(for: field, from: finds, measurement), set: set
            )
            context.insert(value)
            set.values.append(value)
        }
    }

    /// A field of one of the catalog's cardio exercises. Anything else it logs
    /// stays empty, as Apple does not know it either.
    private func number(for field: FieldDefinition, from finds: [HealthImportFind], _ measurement: HealthImportMeasurement) -> Double? {
        switch field.type {
        case .time: measurement.durationSeconds.map(Double.init)
        case .heartRate: measurement.heartRate.map { Double($0.average) }
        case .number where field.label.exerciseKey == "Distance (km)".exerciseKey:
            HealthImportFind.fullestFirst(finds).compactMap(\.candidate.kilometers).first.map { ($0 * 100).rounded() / 100 }
        default: nil
        }
    }

    private func definition(forKey key: String) throws -> ExerciseDefinition? {
        try context.fetch(FetchDescriptor<ExerciseDefinition>(predicate: #Predicate { $0.catalogKey == key })).first
    }

    private func write(_ measurement: HealthImportMeasurement, to session: WorkoutSession) {
        if let date = measurement.date { session.date = date }
        session.durationSeconds = measurement.durationSeconds
        session.heartRate = measurement.heartRate
        session.energy = measurement.energy
        session.healthImport = measurement.healthImport
    }
}

extension WorkoutSession {
    fileprivate var measurement: HealthImportMeasurement {
        HealthImportMeasurement(
            date: date, durationSeconds: durationSeconds, heartRate: heartRate, energy: energy, healthImport: healthImport
        )
    }
}
