import Foundation

/// Format 30, frozen when format 31 gave templates a trash in place of the
/// archive. Differs from format 29 by a workout's calories and what it has
/// from Apple Health.
///
/// Read only to be brought forward: `upgraded()` turns it into format 31.
/// Never edit — a file someone holds is in exactly this shape.
nonisolated struct BackupFileV30: Codable {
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
        var energy: EnergyRecord?
        var healthImport: HealthImportRecord?
        var exercises: [EntryRecord]
    }

    struct EnergyRecord: Codable {
        var active: Int
        var resting: Int?
    }

    struct HealthImportRecord: Codable {
        var createdWorkout: Bool
        var entries: [HealthImportEntryRecord]
    }

    struct HealthImportEntryRecord: Codable {
        var id: UUID
        var activity: Int
        var isIndoor: Bool?
        var source: String
        var startedAt: Date
        var seconds: Int
        var gaveHeartRate: Bool
        var gaveEnergy: Bool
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

    /// Format 31 takes the archive away and gives templates a trash. A
    /// template kept for good was archived to keep it, so it comes back,
    /// behind the ones on the shelf; a day variant was archived because its
    /// day was over, so it goes into the trash, its 90 days counted from
    /// `now`. `AppMigrationPlan.v22ToV23` does the same for a store.
    func upgraded(at now: Date = .now) -> BackupFile {
        func entries(_ records: [EntryRecord]) -> [HippoTrophy.EntryRecord] {
            records.map { entry in
                HippoTrophy.EntryRecord(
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
                        HippoTrophy.SetRecord(
                            side: set.side,
                            effort: set.effort,
                            supersetPosition: set.supersetPosition,
                            sideOrder: set.sideOrder,
                            done: set.done,
                            doneAt: set.doneAt,
                            timing: set.timing.map { timing in
                                HippoTrophy.TimingRecord(
                                    startedAt: timing.startedAt,
                                    pauses: timing.pauses.map { HippoTrophy.TimingRecord.Pause(from: $0.from, to: $0.to) },
                                    seconds: timing.seconds,
                                    heartRate: timing.heartRate
                                )
                            },
                            values: set.values.map {
                                HippoTrophy.ValueRecord(key: $0.key, label: $0.label, type: $0.type, text: $0.text, number: $0.number)
                            }
                        )
                    }
                )
            }
        }
        func framing(_ record: FramingRecord) -> HippoTrophy.FramingRecord {
            HippoTrophy.FramingRecord(x: record.x, y: record.y, zoom: record.zoom)
        }
        let all = templates ?? []
        let comingBack = all.filter { $0.archived && $0.plannedFor == nil }
        let inOrder = all.filter { !($0.archived && $0.plannedFor == nil) } + comingBack
        return BackupFile(
            exportedAt: exportedAt,
            exercises: exercises?.map { exercise in
                HippoTrophy.ExerciseRecord(
                    name: exercise.name,
                    category: exercise.category,
                    muscleGroupNames: exercise.muscleGroupNames,
                    secondaryMuscleGroupNames: exercise.secondaryMuscleGroupNames,
                    tracksSets: exercise.tracksSets,
                    sides: exercise.sides,
                    offersAssistance: exercise.offersAssistance,
                    fields: exercise.fields.map { HippoTrophy.FieldRecord(key: $0.key, label: $0.label, type: $0.type) },
                    catalogKey: exercise.catalogKey,
                    restSeconds: exercise.restSeconds,
                    photo: exercise.photo,
                    photoFraming: exercise.photoFraming.map(framing)
                )
            },
            workouts: workouts?.map { workout in
                HippoTrophy.WorkoutRecord(
                    id: workout.id, name: workout.name, date: workout.date, notes: workout.notes,
                    durationSeconds: workout.durationSeconds, gym: workout.gym,
                    heartRate: workout.heartRate.map { heartRate in
                        HeartRate(average: heartRate.average, maximum: heartRate.maximum, parts: heartRate.parts.map {
                            HeartRatePart(startedAt: $0.startedAt, secondsPerValue: $0.secondsPerValue, values: $0.values)
                        })
                    },
                    energy: workout.energy.map { BurnedEnergy(active: $0.active, resting: $0.resting) },
                    healthImport: workout.healthImport.map { healthImport in
                        HealthImport(createdWorkout: healthImport.createdWorkout, entries: healthImport.entries.map {
                            HealthImportEntry(
                                id: $0.id, activity: $0.activity, isIndoor: $0.isIndoor, source: $0.source, startedAt: $0.startedAt,
                                seconds: $0.seconds, gaveHeartRate: $0.gaveHeartRate, gaveEnergy: $0.gaveEnergy
                            )
                        })
                    },
                    exercises: entries(workout.exercises)
                )
            },
            templates: templates == nil ? nil : inOrder.map { template in
                HippoTrophy.TemplateRecord(
                    id: template.id, name: template.name, notes: template.notes,
                    deletedAt: template.archived && template.plannedFor != nil ? now : nil,
                    plannedFor: template.plannedFor, gym: template.gym, exercises: entries(template.exercises)
                )
            },
            gyms: gyms?.map { HippoTrophy.GymRecord(name: $0.name, machines: $0.machines) },
            machines: machines?.map { HippoTrophy.MachineRecord(name: $0.name, photo: $0.photo, photoFraming: $0.photoFraming.map(framing)) }
        )
    }
}
