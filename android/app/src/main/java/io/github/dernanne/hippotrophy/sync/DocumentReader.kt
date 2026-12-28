package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.ZoneId

/**
 * Reads the store into a document: every record under the id the store has for
 * it, references as ids, a planned day as a day.
 *
 * What it returns is a reading — the store's part of a document. Where an id
 * went and when a record was last changed is not in the store; the sync keeps
 * both and adds them.
 *
 * Whatever cannot be read ends the reading. A record left out would read as
 * "it was deleted", and the sync would pass that on to every device.
 */
class DocumentReader(
    private val store: StoreContents,
    /** The build of the iPhone app the catalog here is from: the newest one's counts. */
    private val catalogBuild: Int,
    /** Where a planned day is at home. */
    private val zone: ZoneId,
) {
    /** The names of the user's own exercises, for the entries. */
    private val ownNames = store.exercises.filter { it.catalogKey == null }.associate { SyncID.of(it.id) to it.name }

    fun read(): SyncDocument {
        val (catalogs, own) = store.exercises.partition { it.catalogKey != null }
        val (templates, workouts) = store.sessions.partition { it.workout.isTemplate }
        val standing = store.gymMachines.groupBy({ it.gymId }, { SyncID.of(it.machineId) })
        return SyncDocument(
            exercises = own.byUnique("exercises") { SyncID.of(it.id) }.mapValues { exercise(it.value) },
            machines = store.machines.byUnique("machines") { SyncID.of(it.id) }.mapValues { (_, it) -> SyncDocument.Machine(it.name, store.photos[it.id]) },
            gyms = store.gyms.byUnique("gyms") { SyncID.of(it.id) }.mapValues { (_, it) -> SyncDocument.Gym(it.name, standing[it.id].orEmpty().sorted()) },
            templates = templates.byUnique("templates") { SyncID.of(it.workout.id) }.mapValues { template(it.value) },
            templateOrder = templates.map { it.workout }.filter { it.deletedAt == null }.sortedWith(shelfOrder).map { SyncID.of(it.id) },
            workouts = workouts.byUnique("workouts") { SyncID.of(it.workout.id) }.mapValues { workout(it.value) },
            measurements = workouts.mapNotNull { measurements(it.workout)?.let { measured -> SyncID.of(it.workout.id) to measured } }.toMap(),
            catalog = SyncDocument.Catalog(catalogBuild, catalogs.byUnique("catalog") { it.catalogKey!! }.mapValues { catalogExercise(it.value) }),
            catalogSettings = catalogs.associate { it.catalogKey!! to SyncDocument.CatalogSetting(it.restSeconds, store.photos[it.id]) }
                .filterValues { it != SyncDocument.CatalogSetting() },
        ).canonical()
    }

    private fun exercise(exercise: Exercise) = SyncDocument.Exercise(
        name = exercise.name, category = exercise.category, muscleGroupNames = exercise.muscles, secondaryMuscleGroupNames = exercise.secondaryMuscles,
        tracksSets = exercise.tracksSets, sides = exercise.sides.raw, offersAssistance = exercise.offersAssistance, fields = fields(exercise.fields),
        restSeconds = exercise.restSeconds, photo = store.photos[exercise.id],
    )

    private fun catalogExercise(exercise: Exercise) = SyncDocument.CatalogExercise(
        name = exercise.name, category = exercise.category, muscleGroupNames = exercise.muscles, secondaryMuscleGroupNames = exercise.secondaryMuscles,
        tracksSets = exercise.tracksSets, sides = exercise.sides.raw, offersAssistance = exercise.offersAssistance, fields = fields(exercise.fields),
    )

    private fun fields(fields: List<Field>) = fields.map { SyncDocument.Field(it.key, it.label, it.type) }

    private fun template(session: WorkoutWithEntries) = SyncDocument.Template(
        name = session.workout.name, notes = session.workout.notes, gym = session.workout.gymId?.let(SyncID::of),
        plannedFor = session.workout.plannedFor?.atZone(zone)?.toLocalDate(), deletedAt = session.workout.deletedAt,
        exercises = session.entriesInOrder.map(::entry),
    )

    private fun workout(session: WorkoutWithEntries) = SyncDocument.Workout(
        name = session.workout.name, date = session.workout.date, notes = session.workout.notes, durationSeconds = session.workout.durationSeconds,
        gym = session.workout.gymId?.let(SyncID::of), healthImport = session.workout.healthImport?.inDocument(),
        exercises = session.entriesInOrder.map(::entry),
    )

    /**
     * An entry whose exercise is one of the user's own, under the name the
     * entry has, leaves its name to the exercise; any other says it itself.
     */
    private fun entry(entry: Entry): SyncDocument.Entry {
        val exercise = entry.catalogKey?.let(ExerciseRef::Catalog) ?: ExerciseRef.Own(SyncID.of(entry.exerciseId))
        val isNamedByItsExercise = exercise is ExerciseRef.Own && entry.name.isSameText(ownNames[exercise.id])
        return SyncDocument.Entry(
            id = SyncID.of(entry.id), exercise = exercise, name = entry.name.takeUnless { isNamedByItsExercise }, notes = entry.notes,
            instructions = entry.instructions, mode = entry.mode.raw, assistance = entry.assistance.raw, effortScale = entry.effortScale.raw,
            superset = entry.supersetId?.let(SyncID::of), machine = entry.machineId?.let(SyncID::of), startSide = entry.startSide,
            sets = entry.setsInOrder.map(::loggedSet),
        )
    }

    private fun loggedSet(set: LoggedSet) = SyncDocument.LoggedSet(
        id = SyncID.of(set.id), side = set.side, effort = set.effort, supersetPosition = set.supersetPosition, sideOrder = set.sideOrder,
        done = set.done, doneAt = set.doneAt, timing = set.timing?.inDocument(),
        values = set.values.map { SyncDocument.Value(it.key, it.label, it.type, it.text, it.number) },
    )
}

/** Null where nothing was measured. */
internal fun measurements(workout: Workout): SyncDocument.Measurements? = SyncDocument.Measurements(
    workout.heartRate?.let { rate -> SyncDocument.HeartRate(rate.average, rate.maximum, rate.parts.map { SyncDocument.HeartRatePart(it.startedAt, it.secondsPerValue, it.values) }) },
    workout.energy?.let { SyncDocument.Energy(it.active, it.resting) },
).takeIf { it != SyncDocument.Measurements() }

internal fun SyncDocument.HeartRate.inStore() = HeartRate(average, maximum, parts.map { HeartRate.Part(it.startedAt, it.secondsPerValue, it.values) })

internal fun SyncDocument.Energy.inStore() = BurnedEnergy(active, resting)
