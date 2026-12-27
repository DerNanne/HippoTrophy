package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.text.Collator
import java.time.Instant
import kotlinx.serialization.Serializable

fun Exercise.record() = ExerciseRecord(
    name = name, category = category, muscleGroupNames = muscles, secondaryMuscleGroupNames = secondaryMuscles,
    tracksSets = tracksSets, sides = sides.raw, offersAssistance = offersAssistance, fields = fields,
    catalogKey = catalogKey, restSeconds = restSeconds,
)

/** What goes into a backup. Everything unless said otherwise: a backup that silently leaves something out is none. */
@Serializable
data class ExportSelection(
    val exercises: Boolean = true, val workouts: Boolean = true, val templates: Boolean = true,
    /** Of the exercises and the machines. With them the file is a ZIP. */
    val photos: Boolean = true,
    /** The heart rate and the calories of the workouts. */
    val healthData: Boolean = true,
) {
    val isEmpty: Boolean get() = !exercises && !workouts && !templates
}

/** How much there is to export: counts, and the photos' sizes in bytes. */
class ExportContents(
    /** The user's own. The catalog's go along, but are not the user's to count. */
    val exercises: Int,
    val workouts: Int, val measured: Int, val templates: Int, val exercisePhotos: List<Long>, val machinePhotos: List<Long>,
)

/** What the app holds, as a backup package the iOS app reads. */
class BackupExporter(
    private val exercises: List<Exercise>,
    private val workouts: List<WorkoutWithEntries>,
    private val gyms: List<Gym>,
    private val machines: List<Machine>,
    private val gymMachines: Collection<GymMachine>,
    private val photos: List<Photo>,
    private val selection: ExportSelection = ExportSelection(),
) {
    private val gymNames = gyms.associate { it.id to it.name }
    private val machineNames = machines.associate { it.id to it.name }

    fun run(at: Instant): BackupPackage {
        val pictures = LinkedHashMap<String, ByteArray>()
        val photoOf = photos.associateBy { it.ownerId }
        fun add(photo: Photo): Pair<String, FramingRecord?> {
            val name = "${BackupPackage.PHOTO_FOLDER}${pictures.size + 1}.jpg"
            pictures[name] = photo.data
            val isCentered = photo.x == 0.5 && photo.y == 0.5 && photo.zoom == 1.0
            return name to if (isCentered) null else FramingRecord(photo.x, photo.y, photo.zoom)
        }

        val collator = Collator.getInstance()
        val (templates, trained) = workouts.partition { it.workout.isTemplate }
        val file = BackupFile(
            formatVersion = BackupFile.FORMAT,
            exportedAt = at,
            exercises = exercises.takeIf { selection.exercises }?.sortedBy { it.orderIndex }?.map { exercise ->
                // A catalog exercise shows the catalog's picture, also where an own one with a photo became one.
                val photo = photoOf[exercise.id]?.takeIf { exercise.catalogKey == null }?.let(::add)
                exercise.record().copy(photo = photo?.first, photoFraming = photo?.second)
            },
            workouts = trained.takeIf { selection.workouts }?.sortedByDescending { it.workout.date }?.map {
                val workout = it.workout
                WorkoutRecord(
                    id = workout.id, name = workout.name, date = workout.date, notes = workout.notes,
                    durationSeconds = workout.durationSeconds, gym = gymNames[workout.gymId],
                    heartRate = workout.heartRate.takeIf { selection.healthData }, energy = workout.energy.takeIf { selection.healthData },
                    // Stays, or it would be offered for import again.
                    healthImport = workout.healthImport,
                    exercises = entries(it),
                )
            },
            templates = templates.takeIf { selection.templates }?.sortedBy { it.workout.templateOrder }?.map {
                TemplateRecord(
                    id = it.workout.id, name = it.workout.name, notes = it.workout.notes, deletedAt = it.workout.deletedAt,
                    plannedFor = it.workout.plannedFor, gym = gymNames[it.workout.gymId], exercises = entries(it),
                )
            },
            // The lists workouts and templates pick from always go along.
            gyms = gyms.sortedWith(compareBy(collator) { it.name }).map { gym ->
                val standing = gymMachines.filter { it.gymId == gym.id }.mapNotNull { machineNames[it.machineId] }
                GymRecord(gym.name, standing.sortedWith(collator))
            },
            machines = machines.sortedWith(compareBy(collator) { it.name }).map { machine ->
                val photo = photoOf[machine.id]?.let(::add)
                MachineRecord(machine.name, photo?.first, photo?.second)
            },
        )
        return BackupPackage(file, pictures)
    }

    private fun entries(workout: WorkoutWithEntries): List<EntryRecord> {
        val groups = mutableMapOf<String, Int>()
        return workout.sortedEntries.map { entry ->
            record(entry, entry.supersetId?.let { groups.getOrPut(it) { groups.size + 1 } })
        }
    }

    private fun record(entry: Entry, supersetGroup: Int?) = EntryRecord(
        exercise = entry.name, catalogKey = entry.catalogKey, notes = entry.notes, instructions = entry.instructions,
        mode = entry.mode.raw, assistance = entry.assistance.raw, effortScale = entry.effortScale.raw,
        supersetGroup = supersetGroup, machine = machineNames[entry.machineId], startSide = entry.startSide,
        sets = entry.sortedSets.map {
            SetRecord(it.side, it.effort, it.supersetPosition, it.sideOrder, it.done, it.doneAt, it.timing, it.values)
        },
    )
}
