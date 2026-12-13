import Foundation

/// Format 28, frozen when format 29 gave fields a type for the heart rate and
/// a set its timing. Differs from format 27 by a workout's heart rate.
///
/// Read only to be brought forward: `upgraded()` turns it into format 29.
/// Never edit — a file someone holds is in exactly this shape.
nonisolated struct BackupFileV28: Codable {
    var formatVersion: Int
    var exportedAt: Date
    var exercises: [ExerciseRecord]?
    var workouts: [WorkoutRecord]?
    var templates: [TemplateRecord]?
    var gyms: [GymRecord]?
    var machines: [MachineRecord]?

    struct ExerciseRecord: Codable {
        var name: String
        var category: String
        var muscleGroupNames: [String]
        var secondaryMuscleGroupNames: [String]
        var tracksSets: Bool
        var sides: String
        var offersAssistance: Bool
        var fields: [FieldRecord]
        var catalogKey: String?
        var restSeconds: Int?
        var photo: String?
        var photoFraming: FramingRecord?
    }

    struct FieldRecord: Codable {
        var key: String
        var label: String
        var type: String
    }

    struct WorkoutRecord: Codable {
        var id: UUID
        var name: String
        var date: Date
        var notes: String
        var durationSeconds: Int?
        var gym: String?
        var heartRate: HeartRateRecord?
        var exercises: [EntryRecord]
    }

    struct HeartRateRecord: Codable {
        var average: Int
        var maximum: Int
        var parts: [HeartRatePartRecord]
    }

    struct HeartRatePartRecord: Codable {
        var startedAt: Date
        var secondsPerValue: Int
        var values: [Int]
    }

    struct TemplateRecord: Codable {
        var id: UUID
        var name: String
        var notes: String
        var archived: Bool
        var plannedFor: Date?
        var gym: String?
        var exercises: [EntryRecord]
    }

    struct EntryRecord: Codable {
        var exercise: String
        var catalogKey: String?
        var notes: String
        var instructions: String
        var mode: String
        var assistance: String
        var effortScale: String
        var supersetGroup: Int?
        var machine: String?
        var startSide: String?
        var sets: [SetRecord]
    }

    struct GymRecord: Codable {
        var name: String
        var machines: [String]
    }

    struct MachineRecord: Codable {
        var name: String
        var photo: String?
        var photoFraming: FramingRecord?
    }

    struct FramingRecord: Codable {
        var x: Double
        var y: Double
        var zoom: Double
    }

    struct SetRecord: Codable {
        var side: String
        var effort: Double?
        var supersetPosition: Int?
        var sideOrder: Int?
        var done: Bool
        var doneAt: Date?
        var values: [ValueRecord]
    }

    struct ValueRecord: Codable {
        var key: String
        var label: String
        var type: String
        var text: String?
        var number: Double?
    }

    /// The fields of the catalog that held a heart rate as a plain number.
    /// `AppMigrationPlan.v20ToV21` asks the same for a store.
    static func isHeartRate(label: String, type: String, catalogKey: String?) -> Bool {
        guard let catalogKey, ["exercise-bike", "treadmill"].contains(catalogKey) else { return false }
        return type == "number" && label.trimmingCharacters(in: .whitespaces).lowercased() == "heart rate"
    }

    /// Format 29 brings a field type of its own for the heart rate, which the
    /// catalog's exercises take for the number they logged it as. The user's
    /// own exercises keep what they were given: a number called "Puls" may be
    /// anything. It also brings a set's timing, which no file so far says.
    func upgraded() -> BackupFileV29 {
        func type(_ type: String, label: String, catalogKey: String?) -> String {
            Self.isHeartRate(label: label, type: type, catalogKey: catalogKey) ? "heartRate" : type
        }
        func entries(_ records: [EntryRecord]) -> [BackupFileV29.EntryRecord] {
            records.map { entry in
                BackupFileV29.EntryRecord(
                    exercise: entry.exercise,
                    catalogKey: entry.catalogKey,
                    notes: entry.notes,
                    instructions: entry.instructions,
                    mode: entry.mode,
                    assistance: entry.assistance,
                    effortScale: entry.effortScale,
                    supersetGroup: entry.supersetGroup,
                    machine: entry.machine,
                    startSide: entry.startSide,
                    sets: entry.sets.map { set in
                        BackupFileV29.SetRecord(
                            side: set.side,
                            effort: set.effort,
                            supersetPosition: set.supersetPosition,
                            sideOrder: set.sideOrder,
                            done: set.done,
                            doneAt: set.doneAt,
                            values: set.values.map {
                                let newType = type($0.type, label: $0.label, catalogKey: entry.catalogKey)
                                return BackupFileV29.ValueRecord(
                                    key: $0.key, label: $0.label, type: newType, text: $0.text,
                                    number: newType == $0.type ? $0.number : $0.number?.rounded()
                                )
                            }
                        )
                    }
                )
            }
        }
        func framing(_ record: FramingRecord) -> BackupFileV29.FramingRecord {
            BackupFileV29.FramingRecord(x: record.x, y: record.y, zoom: record.zoom)
        }
        return BackupFileV29(
            formatVersion: 29,
            exportedAt: exportedAt,
            exercises: exercises?.map { exercise in
                BackupFileV29.ExerciseRecord(
                    name: exercise.name,
                    category: exercise.category,
                    muscleGroupNames: exercise.muscleGroupNames,
                    secondaryMuscleGroupNames: exercise.secondaryMuscleGroupNames,
                    tracksSets: exercise.tracksSets,
                    sides: exercise.sides,
                    offersAssistance: exercise.offersAssistance,
                    fields: exercise.fields.map {
                        BackupFileV29.FieldRecord(key: $0.key, label: $0.label, type: type($0.type, label: $0.label, catalogKey: exercise.catalogKey))
                    },
                    catalogKey: exercise.catalogKey,
                    restSeconds: exercise.restSeconds,
                    photo: exercise.photo,
                    photoFraming: exercise.photoFraming.map(framing)
                )
            },
            workouts: workouts?.map { workout in
                BackupFileV29.WorkoutRecord(
                    id: workout.id, name: workout.name, date: workout.date, notes: workout.notes,
                    durationSeconds: workout.durationSeconds, gym: workout.gym,
                    heartRate: workout.heartRate.map { heartRate in
                        BackupFileV29.HeartRateRecord(average: heartRate.average, maximum: heartRate.maximum, parts: heartRate.parts.map {
                            BackupFileV29.HeartRatePartRecord(startedAt: $0.startedAt, secondsPerValue: $0.secondsPerValue, values: $0.values)
                        })
                    },
                    exercises: entries(workout.exercises)
                )
            },
            templates: templates?.map { template in
                BackupFileV29.TemplateRecord(
                    id: template.id, name: template.name, notes: template.notes, archived: template.archived,
                    plannedFor: template.plannedFor, gym: template.gym, exercises: entries(template.exercises)
                )
            },
            gyms: gyms?.map { BackupFileV29.GymRecord(name: $0.name, machines: $0.machines) },
            machines: machines?.map { BackupFileV29.MachineRecord(name: $0.name, photo: $0.photo, photoFraming: $0.photoFraming.map(framing)) }
        )
    }
}
