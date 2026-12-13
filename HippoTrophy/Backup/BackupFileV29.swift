import Foundation

/// Format 29, frozen when format 30 gave a workout its calories and said what
/// came from Apple Health. Differs from format 28 by the field type for the
/// heart rate and a set's timing.
///
/// Read only to be brought forward: `upgraded()` turns it into format 30.
/// Never edit — a file someone holds is in exactly this shape.
nonisolated struct BackupFileV29: Codable {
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
        var timing: TimingRecord?
        var values: [ValueRecord]
    }

    struct TimingRecord: Codable {
        struct Pause: Codable {
            var from: Date
            var to: Date
        }

        var startedAt: Date
        var pauses: [Pause]
        var seconds: Int
        var heartRate: Int?
    }

    struct ValueRecord: Codable {
        var key: String
        var label: String
        var type: String
        var text: String?
        var number: Double?
    }

    /// Format 30 brings a workout's calories and what it has from Apple
    /// Health. Nothing was brought in from there before.
    func upgraded() -> BackupFileV30 {
        func entries(_ records: [EntryRecord]) -> [BackupFileV30.EntryRecord] {
            records.map { entry in
                BackupFileV30.EntryRecord(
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
                        BackupFileV30.SetRecord(
                            side: set.side,
                            effort: set.effort,
                            supersetPosition: set.supersetPosition,
                            sideOrder: set.sideOrder,
                            done: set.done,
                            doneAt: set.doneAt,
                            timing: set.timing.map { timing in
                                BackupFileV30.TimingRecord(
                                    startedAt: timing.startedAt,
                                    pauses: timing.pauses.map { BackupFileV30.TimingRecord.Pause(from: $0.from, to: $0.to) },
                                    seconds: timing.seconds,
                                    heartRate: timing.heartRate
                                )
                            },
                            values: set.values.map {
                                BackupFileV30.ValueRecord(key: $0.key, label: $0.label, type: $0.type, text: $0.text, number: $0.number)
                            }
                        )
                    }
                )
            }
        }
        func framing(_ record: FramingRecord) -> BackupFileV30.FramingRecord {
            BackupFileV30.FramingRecord(x: record.x, y: record.y, zoom: record.zoom)
        }
        return BackupFileV30(
            formatVersion: 30,
            exportedAt: exportedAt,
            exercises: exercises?.map { exercise in
                BackupFileV30.ExerciseRecord(
                    name: exercise.name,
                    category: exercise.category,
                    muscleGroupNames: exercise.muscleGroupNames,
                    secondaryMuscleGroupNames: exercise.secondaryMuscleGroupNames,
                    tracksSets: exercise.tracksSets,
                    sides: exercise.sides,
                    offersAssistance: exercise.offersAssistance,
                    fields: exercise.fields.map { BackupFileV30.FieldRecord(key: $0.key, label: $0.label, type: $0.type) },
                    catalogKey: exercise.catalogKey,
                    restSeconds: exercise.restSeconds,
                    photo: exercise.photo,
                    photoFraming: exercise.photoFraming.map(framing)
                )
            },
            workouts: workouts?.map { workout in
                BackupFileV30.WorkoutRecord(
                    id: workout.id, name: workout.name, date: workout.date, notes: workout.notes,
                    durationSeconds: workout.durationSeconds, gym: workout.gym,
                    heartRate: workout.heartRate.map { heartRate in
                        BackupFileV30.HeartRateRecord(average: heartRate.average, maximum: heartRate.maximum, parts: heartRate.parts.map {
                            BackupFileV30.HeartRatePartRecord(startedAt: $0.startedAt, secondsPerValue: $0.secondsPerValue, values: $0.values)
                        })
                    },
                    exercises: entries(workout.exercises)
                )
            },
            templates: templates?.map { template in
                BackupFileV30.TemplateRecord(
                    id: template.id, name: template.name, notes: template.notes, archived: template.archived,
                    plannedFor: template.plannedFor, gym: template.gym, exercises: entries(template.exercises)
                )
            },
            gyms: gyms?.map { BackupFileV30.GymRecord(name: $0.name, machines: $0.machines) },
            machines: machines?.map { BackupFileV30.MachineRecord(name: $0.name, photo: $0.photo, photoFraming: $0.photoFraming.map(framing)) }
        )
    }
}
