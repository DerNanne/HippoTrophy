package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.FramingRecord
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.HealthImport
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.InstantSerializer
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Timing
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals

val repository = File(System.getProperty("repository")!!)
val catalog = Catalog.read(repository.resolve("HippoTrophy/Catalog/Catalog.json").readText())

/** The catalog as a new store has it. */
val catalogExercises: List<Exercise> = CatalogSync(catalog, emptyList(), emptyList()).run().exercises

/** A file of `export/`, as far as [T] says what is in it. */
inline fun <reified T> exported(name: String): T = BackupCoding.json.decodeFromString(repository.resolve("export/$name").readText())

/** What a store holds, but for the photos, of which it is only said how they are framed. */
class Store(
    val exercises: List<Exercise>, val gyms: List<Gym> = emptyList(), val machines: List<Machine> = emptyList(), val gymMachines: Collection<GymMachine> = emptyList(),
    val photos: Map<String, FramingRecord?> = emptyMap(), val workouts: List<WorkoutWithEntries> = emptyList(),
) {
    val forImport get() = ImportState(exercises, gyms, machines, gymMachines.toSet(), photos.keys)
    val own get() = exercises.filter { it.catalogKey == null }
    fun ids(templates: Boolean) = workouts.map { it.workout }.filter { it.isTemplate == templates }.map { it.id }.toSet()
}

/**
 * The iOS app's document of everything (`SyncDocument.swift`), as far as the
 * test cases of the import in `export/` need it. The whole of it is `SyncDocument`.
 */
@Serializable
data class Document(
    val catalogSettings: Map<String, Setting>, val exercises: Map<String, OwnExercise>, val gyms: Map<String, Place>, val machines: Map<String, Device>,
    val measurements: Map<String, Measured>, val templateOrder: List<String>, val templates: Map<String, Session>, val workouts: Map<String, Session>,
) {
    @Serializable data class Setting(val restSeconds: Int? = null)
    @Serializable data class Picture(val framing: FramingRecord? = null)
    @Serializable data class Place(val name: String, val machines: List<String>)
    @Serializable data class Device(val name: String, val photo: Picture? = null)
    @Serializable data class Measured(val heartRate: HeartRate? = null, val energy: BurnedEnergy? = null)

    @Serializable
    data class OwnExercise(
        val name: String, val category: String, val muscleGroupNames: List<String>, val secondaryMuscleGroupNames: List<String>, val tracksSets: Boolean,
        val sides: String, val offersAssistance: Boolean, val fields: List<Field>, val restSeconds: Int? = null, val photo: Picture? = null,
    )

    @Serializable
    data class Session(
        val name: String, val notes: String, @Serializable(InstantSerializer::class) val date: Instant? = null, val durationSeconds: Int? = null,
        val gym: String? = null, val healthImport: HealthImport? = null, @Serializable(InstantSerializer::class) val deletedAt: Instant? = null,
        val plannedFor: String? = null, val exercises: List<Logged>,
    )

    @Serializable data class Reference(val own: String? = null, val catalog: String? = null)

    @Serializable
    data class Logged(
        val exercise: Reference, val name: String? = null, val notes: String, val instructions: String, val mode: String, val assistance: String,
        val effortScale: String, val superset: String? = null, val machine: String? = null, val startSide: String? = null, val sets: List<OneSet>,
    )

    @Serializable
    data class OneSet(
        val side: String, val effort: Double? = null, val supersetPosition: Int? = null, val sideOrder: Int? = null, val done: Boolean,
        @Serializable(InstantSerializer::class) val doneAt: Instant? = null, val timing: Timing? = null, val values: List<LoggedValue>,
    )

    /** With names in place of the ids, which are drawn at random. */
    fun byNames(): Document {
        fun named(session: Session): Session {
            val supersets = session.exercises.mapNotNull { it.superset }.distinct()
            return session.copy(
                gym = session.gym?.let { gyms.getValue(it).name },
                exercises = session.exercises.map { entry ->
                    entry.copy(
                        exercise = entry.exercise.copy(own = entry.exercise.own?.let { exercises.getValue(it).name }),
                        superset = entry.superset?.let { "${supersets.indexOf(it)}" }, machine = entry.machine?.let { machines.getValue(it).name },
                    )
                },
            )
        }
        assertDistinct(exercises.values.map { it.name })
        return copy(
            exercises = exercises.values.associateBy { it.name }.toSortedMap(), machines = machines.values.associateBy { it.name }.toSortedMap(),
            gyms = gyms.values.map { gym -> gym.copy(machines = gym.machines.map { machines.getValue(it).name }.sorted()) }.associateBy { it.name }.toSortedMap(),
            templates = templates.mapValues { named(it.value) }.toSortedMap(), workouts = workouts.mapValues { named(it.value) }.toSortedMap(),
        )
    }

    /** The store it was read from, on a device with the catalog. */
    fun store() = Store(
        exercises = catalogExercises.map { it.copy(restSeconds = catalogSettings[it.catalogKey]?.restSeconds) } + exercises.entries.mapIndexed { index, (id, it) ->
            Exercise(
                id, it.name, 1000 + index, it.category, it.muscleGroupNames, it.secondaryMuscleGroupNames, it.tracksSets, ExerciseSides.of(it.sides),
                it.offersAssistance, it.fields, restSeconds = it.restSeconds,
            )
        },
        gyms = gyms.map { Gym(it.key, it.value.name) }, machines = machines.map { Machine(it.key, it.value.name) },
        gymMachines = gyms.flatMap { (id, gym) -> gym.machines.map { GymMachine(id, it) } },
        photos = (exercises.mapValues { it.value.photo } + machines.mapValues { it.value.photo }).filterValues { it != null }.mapValues { it.value?.framing },
        workouts = workouts.map { (id, it) -> stored(id, it, isTemplate = false) } + templates.map { (id, it) -> stored(id, it, isTemplate = true) },
    )

    private fun stored(id: String, session: Session, isTemplate: Boolean) = WorkoutWithEntries(
        Workout(
            id.uppercase(), session.name, session.date ?: Instant.EPOCH, session.notes, session.durationSeconds, session.gym, measurements[id]?.heartRate,
            measurements[id]?.energy, session.healthImport, isTemplate, templateOrder.indexOf(id),
            session.plannedFor?.let { LocalDate.parse(it).atStartOfDay(ZoneOffset.UTC).toInstant() }, session.deletedAt,
        ),
        session.exercises.mapIndexed { index, entry ->
            val numbers = mutableMapOf<String, Int>()
            Entry(
                workoutId = id.uppercase(), orderIndex = index, exerciseId = entry.exercise.own ?: catalogExercises.first { it.catalogKey == entry.exercise.catalog }.id,
                name = entry.name ?: exercises.getValue(entry.exercise.own!!).name, catalogKey = entry.exercise.catalog, notes = entry.notes,
                instructions = entry.instructions, mode = UnilateralMode.of(entry.mode), assistance = Assistance.of(entry.assistance),
                effortScale = EffortScale.of(entry.effortScale), supersetId = entry.superset, machineId = entry.machine, startSide = entry.startSide,
                sets = entry.sets.map {
                    LoggedSet(
                        number = numbers.merge(it.side, 1, Int::plus)!!, side = it.side, effort = it.effort, supersetPosition = it.supersetPosition,
                        sideOrder = it.sideOrder, done = it.done, doneAt = it.doneAt, timing = it.timing, values = it.values,
                    )
                },
            )
        },
    )

    companion object {
        private fun assertDistinct(names: List<String>) = check(names.toSet().size == names.size) { "Two own exercises of one name: $names" }

        fun of(store: Store): Document {
            val (templates, trained) = store.workouts.partition { it.workout.isTemplate }
            val byId = store.exercises.associateBy { it.id }
            fun session(of: WorkoutWithEntries): Pair<String, Session> = of.workout.id.lowercase() to Session(
                of.workout.name, of.workout.notes, of.workout.date.takeIf { !of.workout.isTemplate }, of.workout.durationSeconds, of.workout.gymId,
                // A backup spells ids in capitals, a document does not.
                of.workout.healthImport?.let { from -> from.copy(entries = from.entries.map { it.copy(id = it.id.lowercase()) }) }, of.workout.deletedAt, of.workout.plannedFor?.atZone(ZoneOffset.UTC)?.toLocalDate()?.toString(),
                of.sortedEntries.map { entry ->
                    val exercise = byId.getValue(entry.exerciseId)
                    check(entry.catalogKey == exercise.catalogKey && entry.name == exercise.name)
                    Logged(
                        if (exercise.catalogKey == null) Reference(own = exercise.id) else Reference(catalog = exercise.catalogKey),
                        entry.name.takeIf { exercise.catalogKey != null }, entry.notes, entry.instructions, entry.mode.raw, entry.assistance.raw,
                        entry.effortScale.raw, entry.supersetId, entry.machineId, entry.startSide,
                        entry.sortedSets.map { OneSet(it.side, it.effort, it.supersetPosition, it.sideOrder, it.done, it.doneAt, it.timing, it.values) },
                    )
                },
            )
            return Document(
                catalogSettings = store.exercises.filter { it.catalogKey != null && it.restSeconds != null }.associate { it.catalogKey!! to Setting(it.restSeconds) },
                exercises = store.own.associate {
                    it.id to OwnExercise(
                        it.name, it.category, it.muscles, it.secondaryMuscles, it.tracksSets, it.sides.raw, it.offersAssistance, it.fields, it.restSeconds,
                        if (it.id in store.photos) Picture(store.photos[it.id]) else null,
                    )
                },
                gyms = store.gyms.associate { gym -> gym.id to Place(gym.name, store.gymMachines.filter { it.gymId == gym.id }.map { it.machineId }) },
                machines = store.machines.associate { it.id to Device(it.name, if (it.id in store.photos) Picture(store.photos[it.id]) else null) },
                measurements = trained.map { it.workout }.filter { it.heartRate != null || it.energy != null }.associate { it.id.lowercase() to Measured(it.heartRate, it.energy) },
                // One in Recently Deleted has no place in it.
                templateOrder = templates.filter { it.workout.deletedAt == null }.sortedBy { it.workout.templateOrder }.map { it.workout.id.lowercase() },
                templates = templates.associate(::session), workouts = trained.associate(::session),
            )
        }
    }
}

fun assertSame(expected: Document, actual: Document) {
    val (a, b) = expected.byNames() to actual.byNames()
    // Part by part, so a difference says where it is.
    assertEquals(a.exercises.keys, b.exercises.keys)
    a.exercises.forEach { (name, exercise) -> assertEquals(exercise, b.exercises[name]) }
    a.workouts.forEach { (id, workout) -> workout.exercises.zip(b.workouts.getValue(id).exercises).forEach { (one, other) -> assertEquals(one, other) } }
    assertEquals(a.gyms to a.machines, b.gyms to b.machines)
    assertEquals(a.templateOrder to a.templates, b.templateOrder to b.templates)
    assertEquals(a.catalogSettings to a.measurements, b.catalogSettings to b.measurements)
    a.workouts.forEach { (id, workout) -> assertEquals(workout.copy(exercises = emptyList()), b.workouts[id]?.copy(exercises = emptyList())) }
    assertEquals(a, b)
}
