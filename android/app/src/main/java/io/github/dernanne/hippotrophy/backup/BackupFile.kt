package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.HealthImport
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.InstantSerializer
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Timing
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.sync.SyncID
import io.github.dernanne.hippotrophy.sync.workoutLabel
import java.time.Instant
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * The iOS app's backup file, format [FORMAT] — see `BackupFile.swift` there,
 * which says what each key means and since when. A property without a default
 * has to be in the file. Whatever changes there needs a new format, and so a
 * change here.
 */
@Serializable
data class BackupFile(
    val formatVersion: Int,
    @Serializable(InstantSerializer::class) val exportedAt: Instant,
    val exercises: List<ExerciseRecord>? = null,
    val workouts: List<WorkoutRecord>? = null,
    val templates: List<TemplateRecord>? = null,
    val gyms: List<GymRecord>? = null,
    val machines: List<MachineRecord>? = null,
) {
    /** Catalog exercises are in the file too, but every app brings its own. */
    val ownExerciseCount: Int
        get() = exercises.orEmpty().filter { it.catalogKey == null }.map { it.name.exerciseKey }.filter { it.isNotEmpty() }.toSet().size

    val photoNames: List<String>
        get() = exercises.orEmpty().mapNotNull { it.photo } + machines.orEmpty().mapNotNull { it.photo }

    val bringsNothing: Boolean
        get() = ownExerciseCount == 0 && workouts.isNullOrEmpty() && templates.isNullOrEmpty() &&
            gyms.isNullOrEmpty() && machines.isNullOrEmpty()

    companion object {
        const val FORMAT = 31
    }
}

@Serializable
data class ExerciseRecord(
    val name: String,
    val category: String,
    val muscleGroupNames: List<String>,
    val secondaryMuscleGroupNames: List<String>,
    val tracksSets: Boolean,
    val sides: String,
    val offersAssistance: Boolean,
    val fields: List<Field>,
    val catalogKey: String? = null,
    val restSeconds: Int? = null,
    val photo: String? = null,
    val photoFraming: FramingRecord? = null,
) {
    val identity: ExerciseIdentity get() = ExerciseIdentity.of(name, catalogKey)
    val shape: ExerciseShape get() = ExerciseShape.of(tracksSets, fields)
    val muscleFiling: MuscleFiling get() = MuscleFiling(muscleGroupNames.toSet(), secondaryMuscleGroupNames.toSet())
}

/**
 * What two exercises must agree on to be taken as one: whether they log sets,
 * and which fields, in whatever order.
 */
data class ExerciseShape(val tracksSets: Boolean, val fields: Map<Pair<String, String>, Int>) {
    companion object {
        fun of(tracksSets: Boolean, fields: List<Field>) =
            ExerciseShape(tracksSets, fields.groupingBy { it.label.exerciseKey to it.type }.eachCount())
    }
}

data class MuscleFiling(val primary: Set<String>, val secondary: Set<String>)

@Serializable
data class WorkoutRecord(
    val id: String,
    val name: String,
    @Serializable(InstantSerializer::class) val date: Instant,
    val notes: String,
    val durationSeconds: Int? = null,
    val gym: String? = null,
    val heartRate: HeartRate? = null,
    val energy: BurnedEnergy? = null,
    val healthImport: HealthImport? = null,
    val exercises: List<EntryRecord>,
)

@Serializable
data class TemplateRecord(
    val id: String,
    val name: String,
    val notes: String,
    @Serializable(InstantSerializer::class) val deletedAt: Instant? = null,
    @Serializable(InstantSerializer::class) val plannedFor: Instant? = null,
    val gym: String? = null,
    val exercises: List<EntryRecord>,
)

@Serializable
data class EntryRecord(
    val exercise: String,
    val catalogKey: String? = null,
    val notes: String,
    val instructions: String,
    val mode: String,
    val assistance: String,
    val effortScale: String,
    /** Entries sharing a number within this workout are one superset. */
    val supersetGroup: Int? = null,
    val machine: String? = null,
    val startSide: String? = null,
    val sets: List<SetRecord>,
) {
    val identity: ExerciseIdentity get() = ExerciseIdentity.of(exercise, catalogKey)
}

@Serializable
data class SetRecord(
    val side: String,
    val effort: Double? = null,
    val supersetPosition: Int? = null,
    val sideOrder: Int? = null,
    val done: Boolean,
    @Serializable(InstantSerializer::class) val doneAt: Instant? = null,
    val timing: Timing? = null,
    val values: List<LoggedValue>,
)

@Serializable
data class GymRecord(val name: String, val machines: List<String>)

@Serializable
data class MachineRecord(val name: String, val photo: String? = null, val photoFraming: FramingRecord? = null)

/** The centre of the shown part as fractions from the top left, and the zoom, 1 to 4. */
@Serializable
data class FramingRecord(val x: Double, val y: Double, val zoom: Double)

/** A file that cannot be imported; the message is for the user. */
class BackupReadException(message: String, cause: Throwable? = null) : Exception(message, cause)

object BackupCoding {
    @OptIn(ExperimentalSerializationApi::class)
    val json = Json {
        ignoreUnknownKeys = true
        // Swift leaves out what is nil, and wants every other key there.
        explicitNulls = false
        encodeDefaults = true
        prettyPrint = true
        prettyPrintIndent = "  "
    }

    @Serializable
    private data class Version(val formatVersion: Int)

    /**
     * The version is read before anything else: a file of another format might
     * decode, and import as something else than what was written.
     */
    fun read(text: String): BackupFile = try {
        val version = json.decodeFromString<Version>(text).formatVersion
        if (version < BackupFile.FORMAT) {
            throw BackupReadException(
                "This backup was written by an older version of HippoTrophy (format $version). " +
                    "Update the app on the iPhone and export the backup again.",
            )
        }
        if (version > BackupFile.FORMAT) {
            throw BackupReadException("This backup was written by a newer version of HippoTrophy (format $version) and cannot be read by this one.")
        }
        json.decodeFromString<BackupFile>(text).also(::refuseOtherIds)
    } catch (e: SerializationException) {
        throw BackupReadException("This file is not a HippoTrophy backup, or it is damaged.", e)
    } catch (e: IllegalArgumentException) {
        throw BackupReadException("This file is not a HippoTrophy backup, or it is damaged.", e)
    }

    /**
     * An id has to be a UUID, as the iPhone app has it: under any other, what
     * comes in here could never go to another device.
     */
    private fun refuseOtherIds(file: BackupFile) {
        val workouts = file.workouts.orEmpty().flatMap { workout ->
            val name = "the workout ${workoutLabel(workout.name.ifBlank { "without a name" }, workout.date)}"
            listOf(name to workout.id) + workout.healthImport?.entries.orEmpty().map { "what $name has from Apple Health" to it.id }
        }
        val templates = file.templates.orEmpty().map { "the template ${it.name.ifBlank { "without a name" }}" to it.id }
        val (name, id) = (workouts + templates).firstOrNull { (_, id) -> SyncID.orNull(id) == null } ?: return
        throw BackupReadException("This backup is damaged, and nothing was imported: $name has no valid ID (“${id.take(40)}”).")
    }
}
