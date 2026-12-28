@file:UseSerializers(MomentSerializer::class, DaySerializer::class, NumberSerializer::class)

package io.github.dernanne.hippotrophy.sync

import java.time.Instant
import java.time.LocalDate
import kotlinx.serialization.Required
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

/**
 * The document: everything one person's devices share, as one file on the
 * server, sync format [FORMAT]. The iOS app's `SyncDocument.swift` says what
 * each key means; whatever changes there needs a new format, and only the
 * iPhone raises it.
 *
 * It mirrors the store: a record — a workout with all its entries and sets, a
 * template, an own exercise, a gym, a machine, a catalog setting, a workout's
 * measurements — is compared, and wins or loses, as a whole.
 *
 * A key without a default has to be in the file, and so does a [Required]
 * one: a table that is missing would read as "everything was deleted".
 */
@Serializable
data class SyncDocument(
    @Required val syncFormat: Int = FORMAT,
    /** The user's own exercises. Catalog exercises are in [catalog]. */
    @Required val exercises: Map<SyncID, Exercise> = emptyMap(),
    @Required val machines: Map<SyncID, Machine> = emptyMap(),
    @Required val gyms: Map<SyncID, Gym> = emptyMap(),
    /** Those in Recently Deleted too. */
    @Required val templates: Map<SyncID, Template> = emptyMap(),
    /** The templates on the shelf, in their order; none that is deleted. */
    @Required val templateOrder: List<SyncID> = emptyList(),
    @Required val workouts: Map<SyncID, Workout> = emptyMap(),
    /** Heart rate and calories, by workout, apart from the workout. */
    @Required val measurements: Map<SyncID, Measurements> = emptyMap(),
    @Required val catalog: Catalog = Catalog(),
    /** What the user set on a catalog exercise, by catalog key. */
    @Required val catalogSettings: Map<String, CatalogSetting> = emptyMap(),
    /** Where an id went. Not read from the store: the sync keeps them. */
    @Required val redirects: Redirects = Redirects(),
    /** When each record was last changed. Not read from the store either. */
    @Required val stamps: Stamps = Stamps(),
    /** The last write of each device that got here, by the device's id. From the sync, too. */
    @Required val writes: Map<SyncID, SyncID> = emptyMap(),
) {
    @Serializable
    data class Exercise(
        val name: String,
        val category: String,
        /** In the order they were picked. */
        val muscleGroupNames: List<String>,
        val secondaryMuscleGroupNames: List<String>,
        val tracksSets: Boolean,
        val sides: String,
        val offersAssistance: Boolean,
        /** In display order. */
        val fields: List<Field>,
        /** Absent while it follows the setting; 0 for no rest timer. */
        val restSeconds: Int? = null,
        val photo: Photo? = null,
    )

    @Serializable
    data class Field(val key: String, val label: String, val type: String)

    /** A photo by the SHA-256 of its bytes, in lower-case hex. The framing is absent for the middle, unzoomed. */
    @Serializable
    data class Photo(val hash: String, val framing: Framing? = null)

    @Serializable
    data class Framing(val x: Double, val y: Double, val zoom: Double)

    @Serializable
    data class Machine(val name: String, val photo: Photo? = null)

    /** The machines standing in it, sorted: they have no order. */
    @Serializable
    data class Gym(val name: String, val machines: List<SyncID>)

    @Serializable
    data class Template(
        val name: String,
        val notes: String,
        val gym: SyncID? = null,
        /** Set on a planned workout only. */
        val plannedFor: LocalDate? = null,
        /** Since when it lies in Recently Deleted. */
        val deletedAt: Instant? = null,
        val exercises: List<Entry>,
    )

    @Serializable
    data class Workout(
        val name: String,
        val date: Instant,
        val notes: String,
        val durationSeconds: Int? = null,
        val gym: SyncID? = null,
        /** Stays with the workout, not with its measurements: without it an iPhone would offer the workout for import again. */
        val healthImport: HealthImport? = null,
        val exercises: List<Entry>,
    )

    @Serializable
    data class HealthImport(val createdWorkout: Boolean, val entries: List<HealthEntry>)

    @Serializable
    data class HealthEntry(
        val id: SyncID,
        val activity: Int,
        val isIndoor: Boolean? = null,
        val source: String,
        val startedAt: Instant,
        val seconds: Int,
        val gaveHeartRate: Boolean,
        val gaveEnergy: Boolean,
    )

    /** What was measured over a workout. There only where something was. */
    @Serializable
    data class Measurements(val heartRate: HeartRate? = null, val energy: Energy? = null)

    @Serializable
    data class HeartRate(val average: Int, val maximum: Int, val parts: List<HeartRatePart>)

    @Serializable
    data class HeartRatePart(val startedAt: Instant, val secondsPerValue: Int, val values: List<Int>)

    @Serializable
    data class Energy(val active: Int, val resting: Int? = null)

    /** One exercise in a workout or a template. */
    @Serializable
    data class Entry(
        val id: SyncID,
        val exercise: ExerciseRef,
        /**
         * Its name, only where nobody else knows it: on an entry of a catalog
         * exercise, and on one whose own exercise is gone or is called
         * something else. Otherwise the name is the exercise's.
         */
        val name: String? = null,
        val notes: String,
        val instructions: String,
        val mode: String,
        val assistance: String,
        val effortScale: String,
        /** Shared by the entries of one superset. */
        val superset: SyncID? = null,
        val machine: SyncID? = null,
        val startSide: String? = null,
        /** In set order. */
        val sets: List<LoggedSet>,
    )

    @Serializable
    data class LoggedSet(
        val id: SyncID,
        val side: String,
        val effort: Double? = null,
        val supersetPosition: Int? = null,
        val sideOrder: Int? = null,
        val done: Boolean,
        val doneAt: Instant? = null,
        val timing: Timing? = null,
        /** In display order. */
        val values: List<Value>,
    )

    @Serializable
    data class Timing(val startedAt: Instant, val pauses: List<Pause>, val seconds: Int, val heartRate: Int? = null)

    @Serializable
    data class Pause(val from: Instant, val to: Instant)

    @Serializable
    data class Value(val key: String, val label: String, val type: String, val text: String? = null, val number: Double? = null)

    /** The catalog as the newest app among the devices ships it. */
    @Serializable
    data class Catalog(
        /** The build of the iPhone app the catalog is from — see `BuildConfig.CATALOG_BUILD`. */
        @Required val writtenByBuild: Int = 0,
        @Required val exercises: Map<String, CatalogExercise> = emptyMap(),
    )

    @Serializable
    data class CatalogExercise(
        val name: String,
        val category: String,
        val muscleGroupNames: List<String>,
        val secondaryMuscleGroupNames: List<String>,
        val tracksSets: Boolean,
        val sides: String,
        val offersAssistance: Boolean,
        val fields: List<Field>,
    )

    /** There only where something is set. The photo is the one of an own exercise the catalog adopted, kept unseen. */
    @Serializable
    data class CatalogSetting(val restSeconds: Int? = null, val photo: Photo? = null)

    @Serializable
    data class Redirects(
        @Required val exercises: Map<SyncID, ExerciseRedirect> = emptyMap(),
        @Required val gyms: Map<SyncID, SyncID> = emptyMap(),
        @Required val machines: Map<SyncID, SyncID> = emptyMap(),
    )

    /** An own exercise folded into another, or into a catalog exercise. */
    @Serializable
    data class ExerciseRedirect(val into: ExerciseRef, val fields: List<FieldMove>)

    /** Where the values of one field went: under [to], or, that absent, onto the target as a field of its own. */
    @Serializable
    data class FieldMove(val from: String, val to: String? = null)

    /** A table for each kind: a workout and its measurements share an id and are stamped apart. */
    @Serializable
    data class Stamps(
        @Required val exercises: Map<SyncID, Instant> = emptyMap(),
        @Required val machines: Map<SyncID, Instant> = emptyMap(),
        @Required val gyms: Map<SyncID, Instant> = emptyMap(),
        @Required val templates: Map<SyncID, Instant> = emptyMap(),
        @Required val workouts: Map<SyncID, Instant> = emptyMap(),
        @Required val measurements: Map<SyncID, Instant> = emptyMap(),
        @Required val catalogSettings: Map<String, Instant> = emptyMap(),
        val templateOrder: Instant? = null,
    )

    fun encoded(): ByteArray = SyncCoding.write(this)

    /**
     * As it reads after a trip through the format: moments to the second. What
     * a device read from its store compares with what it got from the server
     * only so.
     */
    fun canonical(): SyncDocument = SyncCoding.json.decodeFromString(encoded().decodeToString())

    companion object {
        const val FORMAT = 3

        /** The one way into a document. Throws a [SyncReadException] for anything but this format, whole. */
        fun read(bytes: ByteArray): SyncDocument = SyncCoding.read(bytes)
    }
}

/**
 * Which exercise an entry is of: the user's own, by its id, or a catalog
 * exercise, by its key. A catalog exercise has a different id in every store,
 * and the same key in all of them.
 */
@Serializable(ExerciseRefSerializer::class)
sealed interface ExerciseRef {
    data class Own(val id: SyncID) : ExerciseRef
    data class Catalog(val key: String) : ExerciseRef
}
