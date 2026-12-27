package io.github.dernanne.hippotrophy.model

import androidx.room.Embedded
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey
import androidx.room.Relation
import java.time.Instant
import java.util.UUID
import kotlinx.serialization.Serializable

// What the app stores. Lists that are only ever read and written with their
// owner — an exercise's fields, an entry's sets with their values — are one
// JSON column of it, as they are in the backup file and in the sync document.

/** Upper case, as the iOS app writes them. */
fun newId(): String = UUID.randomUUID().toString().uppercase()

@Entity
data class Exercise(
    @PrimaryKey val id: String = newId(),
    val name: String,
    val orderIndex: Int,
    /** An [ExerciseCategory] title, "" for none. */
    val category: String,
    val muscles: List<String>,
    val secondaryMuscles: List<String>,
    val tracksSets: Boolean,
    val sides: ExerciseSides,
    val offersAssistance: Boolean,
    /** In display order. */
    val fields: List<Field>,
    /** The catalog exercise this is; null for the user's own. */
    val catalogKey: String? = null,
    /** Rest after a set in seconds, 0 for no timer; null follows the setting. */
    val restSeconds: Int? = null,
) {
    val identity: ExerciseIdentity get() = ExerciseIdentity.of(name, catalogKey)

    /** Weight and reps, logged as sets, and nothing else. */
    val isPlainSetsAndReps: Boolean
        get() = tracksSets && ExerciseCategory.resolve(category) == ExerciseCategory.Strength &&
            fields.size == 2 && fields.map { it.type }.toSet() == setOf(FieldType.Weight.raw, FieldType.Reps.raw)

    companion object {
        /** The most fields an exercise can hold. */
        const val MAX_FIELDS = 6

        val standardFields = listOf(FieldType.Weight, FieldType.Reps).map { Field(it.standardKey!!, it.displayName, it.raw) }
    }
}

/** A field's key is stable across renames, and what a logged value refers to. `type` is a [FieldType] raw value. */
@Serializable
data class Field(val key: String, val label: String, val type: String)

@Entity
data class Gym(@PrimaryKey val id: String = newId(), val name: String)

@Entity
data class Machine(@PrimaryKey val id: String = newId(), val name: String)

@Entity(
    primaryKeys = ["gymId", "machineId"],
    foreignKeys = [
        ForeignKey(Gym::class, ["id"], ["gymId"], onDelete = ForeignKey.CASCADE),
        ForeignKey(Machine::class, ["id"], ["machineId"], onDelete = ForeignKey.CASCADE),
    ],
    indices = [Index("machineId")],
)
data class GymMachine(val gymId: String, val machineId: String)

/** The picture of an own exercise or a machine, a JPEG, and the part of it a tile shows. */
@Entity
class Photo(@PrimaryKey val ownerId: String, val data: ByteArray, val x: Double = 0.5, val y: Double = 0.5, val zoom: Double = 1.0)

/** A trained workout, or with [isTemplate] a template or a planned workout, whose date means nothing. */
@Entity(
    foreignKeys = [ForeignKey(Gym::class, ["id"], ["gymId"], onDelete = ForeignKey.SET_NULL)],
    indices = [Index("gymId"), Index("isTemplate", "date")],
)
data class Workout(
    @PrimaryKey val id: String = newId(),
    val name: String,
    val date: Instant,
    val notes: String,
    val durationSeconds: Int? = null,
    val gymId: String? = null,
    val heartRate: HeartRate? = null,
    val energy: BurnedEnergy? = null,
    val healthImport: HealthImport? = null,
    val isTemplate: Boolean = false,
    val templateOrder: Int = 0,
    val plannedFor: Instant? = null,
    val deletedAt: Instant? = null,
)

/** An exercise in a workout. It keeps the name it was logged under. */
@Entity(
    foreignKeys = [
        ForeignKey(Workout::class, ["id"], ["workoutId"], onDelete = ForeignKey.CASCADE),
        ForeignKey(Machine::class, ["id"], ["machineId"], onDelete = ForeignKey.SET_NULL),
    ],
    indices = [Index("workoutId"), Index("machineId"), Index("exerciseId")],
)
data class Entry(
    @PrimaryKey val id: String = newId(),
    val workoutId: String,
    val orderIndex: Int,
    /** The [Exercise]; no foreign key, since an entry outlives a deleted exercise. */
    val exerciseId: String,
    val name: String,
    val catalogKey: String? = null,
    val notes: String = "",
    val instructions: String = "",
    val mode: UnilateralMode = UnilateralMode.Bilateral,
    val assistance: Assistance = Assistance.Unassisted,
    val effortScale: EffortScale = EffortScale.Off,
    /** Shared by the two entries of a superset. */
    val supersetId: String? = null,
    val machineId: String? = null,
    val startSide: String? = null,
    val sets: List<LoggedSet> = emptyList(),
) {
    val loggedSetCount: Int get() = sets.count { it.hasLoggedData }

    val belongsInHistory: Boolean get() = loggedSetCount > 0 || notes.isNotBlank()

    /** By number, left before right. */
    val sortedSets: List<LoggedSet> get() = sets.sortedWith(compareBy({ it.number }, { it.side }))
}

@Serializable
data class LoggedSet(
    val id: String = newId(),
    /** Counted per side. */
    val number: Int,
    /** A [SetSide] raw value. */
    val side: String = SetSide.Both.raw,
    val effort: Double? = null,
    val supersetPosition: Int? = null,
    val sideOrder: Int? = null,
    val done: Boolean = true,
    @Serializable(InstantSerializer::class) val doneAt: Instant? = null,
    val timing: Timing? = null,
    /** In display order. */
    val values: List<LoggedValue> = emptyList(),
) {
    val hasLoggedData: Boolean get() = done && values.any { !it.isEmpty }
}

/**
 * A logged value with the label and type it was logged with. A weight is
 * kilograms, and so is the help logged in its place; a duration whole seconds.
 */
@Serializable
data class LoggedValue(val key: String, val label: String, val type: String, val text: String? = null, val number: Double? = null) {
    val isEmpty: Boolean get() = number == null && text.isNullOrBlank()
}

data class WorkoutWithEntries(
    @Embedded val workout: Workout,
    @Relation(parentColumn = "id", entityColumn = "workoutId") val entries: List<Entry>,
) {
    val sortedEntries: List<Entry> get() = entries.sortedBy { it.orderIndex }
}
