package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/**
 * Says what a store has to change to hold a document, so that
 * [DocumentReader] reads it back. The rules are those of
 * `DocumentApplier.swift`.
 *
 * In place: a workout, its entries and its sets are found by their ids, and
 * keep them. Only what differs: a record that is the same in [target] as in
 * [current] is not looked at. [current] is what the sync takes the device to
 * hold, not a fresh reading, so what was changed here since stays.
 *
 * What it leaves alone: the catalog (the app's own, by build), where an id
 * went and the stamps (the sync's own).
 *
 * Pure: `DocumentStore` writes what it says. What cannot be written ends it
 * with a [StoreProblem].
 */
class DocumentApplier(
    private val target: SyncDocument,
    private val current: SyncDocument,
    private val store: StoreContents,
    /** Where a planned day begins. */
    private val zone: ZoneId,
    /** Whether the bytes of a photo are at hand, by its hash. */
    private val isAtHand: (String) -> Boolean,
) {
    data class Report(
        /**
         * Photos the document names whose bytes were not at hand. Their
         * records stand with the picture they had, or none: the store now
         * says something else than the document. Whoever gets them first has
         * none — see [photosNeeded].
         */
        val awaitedPhotos: Set<String> = emptySet(),
        /** Settings for catalog exercises this app does not have: its catalog is older. */
        val unknownCatalogKeys: Set<String> = emptySet(),
    )

    class Result(val store: StoreContents, val changes: StoreChanges, val report: Report)

    private val exercises = store.exercises.byUnique("exercises") { SyncID.of(it.id) }
    private val machines = store.machines.byUnique("machines") { SyncID.of(it.id) }
    private val gyms = store.gyms.byUnique("gyms") { SyncID.of(it.id) }
    private val gymMachines = store.gymMachines.toMutableSet()
    private val photos = store.photos.toMutableMap()
    private val sessions = store.sessions.byUnique("workouts") { SyncID.of(it.workout.id) }
    private val catalog = store.exercises.filter { it.catalogKey != null }.associate { it.catalogKey!! to SyncID.of(it.id) }

    private val awaitedPhotos = mutableSetOf<String>()
    private val unknownCatalogKeys = mutableSetOf<String>()

    /** Own exercises that are called something else now, or are new here. */
    private val renamed = mutableMapOf<SyncID, String>()

    fun run(): Result {
        check()
        // Machines before the gyms they stand in, both before the workouts
        // done there; exercises before the entries named after them.
        applyMachines()
        applyGyms()
        applyExercises()
        applyCatalogSettings()
        applySessions()
        applyMeasurements()
        applyTemplateOrder()
        renameEntries()
        leaveWhatIsGone()
        val after = StoreContents(
            exercises.values.toList(), gyms.values.toList(), machines.values.toList(), gymMachines, photos, sessions.values.toList(),
        )
        return Result(after, StoreChanges.between(store, after), Report(awaitedPhotos, unknownCatalogKeys))
    }

    /**
     * The photos an apply will ask for: named by a record that differs, and
     * not the picture that record has here. Whoever applies gets them first.
     * The store cannot say "a photo, not here yet": a record applied without
     * its bytes reads as having the old picture, or none, and the next change
     * made to it here would say so to every other device.
     */
    fun photosNeeded(): Set<String> {
        val named = target.machines.differing(current.machines).map { (id, it) -> it.photo to machines[id]?.id } +
            target.exercises.differing(current.exercises).map { (id, it) -> it.photo to ownExercise(id)?.id } +
            target.catalogSettings.differing(current.catalogSettings).filterKeys { it in catalog }.map { (key, it) -> it.photo to exercises.getValue(catalog.getValue(key)).id }
        return named.mapNotNull { (photo, owner) -> photo?.hash?.takeIf { it != photos[owner]?.hash } }.toSet()
    }

    private fun <K, V> Map<K, V>.differing(from: Map<K, V>): Map<K, V> = filter { (key, record) -> from[key] != record }

    private fun ownExercise(id: SyncID): Exercise? = exercises[id]?.takeIf { it.catalogKey == null }

    // Before anything else

    private fun check() {
        val changed = target.templates.differing(current.templates).values.flatMap { it.exercises } +
            target.workouts.differing(current.workouts).values.flatMap { it.exercises }
        changed.find { nameOf(it) == null }?.let { throw StoreProblem.UnnamedEntry(it.id) }
        // The store has them in one table, and could keep only one.
        (target.templates.keys intersect target.workouts.keys).firstOrNull()?.let { throw StoreProblem.Twice("workouts", "$it") }
    }

    /** What an entry is called: what it says itself, or else what its exercise is called. */
    private fun nameOf(entry: SyncDocument.Entry): String? = entry.name ?: when (val exercise = entry.exercise) {
        is ExerciseRef.Own -> target.exercises[exercise.id]?.name
        is ExerciseRef.Catalog -> catalog[exercise.key]?.let(exercises::getValue)?.name
    }

    // Machines and gyms

    private fun applyMachines() {
        for (id in current.machines.keys - target.machines.keys) {
            machines.remove(id)?.let { photos -= it.id }
        }
        for ((id, record) in target.machines.differing(current.machines)) {
            val machine = machines[id]?.copy(name = record.name) ?: Machine(id.stored, record.name)
            machines[id] = machine
            show(record.photo, machine.id)
        }
    }

    private fun applyGyms() {
        gyms -= current.gyms.keys - target.gyms.keys
        for ((id, record) in target.gyms.differing(current.gyms)) {
            val gym = gyms[id]?.copy(name = record.name) ?: Gym(id.stored, record.name)
            gyms[id] = gym
            // A machine that is not there stands in no gym.
            gymMachines.removeAll { it.gymId == gym.id }
            gymMachines += record.machines.mapNotNull { machines[it] }.map { GymMachine(gym.id, it.id) }
        }
    }

    // Exercises

    private fun applyExercises() {
        for (id in current.exercises.keys - target.exercises.keys) {
            // Its entries stay, with what was logged and under their name.
            val exercise = ownExercise(id) ?: continue
            exercises -= id
            photos -= exercise.id
        }
        for ((id, record) in target.exercises.differing(current.exercises).toSortedMap()) {
            val stored = exercises[id]
            // A catalog exercise here: the catalog adopted it on this device
            // already. That is the catalog's to settle.
            if (stored?.catalogKey != null) continue
            // One that is back is new here: the entries logged with it are its own again.
            if (stored?.name != record.name) renamed[id] = record.name
            val exercise = Exercise(
                id = stored?.id ?: id.stored, name = record.name,
                orderIndex = stored?.orderIndex ?: ((exercises.values.maxOfOrNull { it.orderIndex } ?: -1) + 1),
                category = record.category, muscles = record.muscleGroupNames, secondaryMuscles = record.secondaryMuscleGroupNames,
                tracksSets = record.tracksSets, sides = ExerciseSides.entries.find { it.raw == record.sides } ?: ExerciseSides.Both,
                offersAssistance = record.offersAssistance, fields = record.fields.map { Field(it.key, it.label, it.type) }, restSeconds = record.restSeconds,
            )
            exercises[id] = exercise
            show(record.photo, exercise.id)
        }
    }

    private fun applyCatalogSettings() {
        for (key in target.catalogSettings.keys + current.catalogSettings.keys) {
            val setting = target.catalogSettings[key]
            if (setting == current.catalogSettings[key]) continue
            val id = catalog[key]
            if (id == null) {
                if (setting != null) unknownCatalogKeys += key
                continue
            }
            val exercise = exercises.getValue(id).copy(restSeconds = setting?.restSeconds)
            exercises[id] = exercise
            show(setting?.photo, exercise.id)
        }
    }

    /** The same picture framed anew keeps its bytes; another one needs them, and waits with the old picture where they are not at hand. */
    private fun show(photo: SyncDocument.Photo?, owner: String) {
        when {
            photo == null -> photos -= owner
            photos[owner]?.hash == photo.hash || isAtHand(photo.hash) -> photos[owner] = photo
            else -> awaitedPhotos += photo.hash
        }
    }

    // Templates and workouts

    private fun applySessions() {
        sessions -= (current.templates.keys + current.workouts.keys) - target.templates.keys - target.workouts.keys
        for ((id, record) in target.templates.differing(current.templates)) {
            val stored = sessions[id]
            val template = stored?.workout ?: Workout(id.stored, record.name, Instant.EPOCH, record.notes)
            // The day, not the moment: one planned in another time zone keeps
            // the moment it has, as long as the day is the same.
            val plannedFor = template.plannedFor.takeIf { it?.atZone(zone)?.toLocalDate() == record.plannedFor } ?: record.plannedFor?.atStartOfDay(zone)?.toInstant()
            val written = template.copy(
                isTemplate = true, name = record.name, notes = record.notes, deletedAt = template.deletedAt.unlessIn(record.deletedAt),
                plannedFor = plannedFor, gymId = gyms[record.gym]?.id,
            )
            sessions[id] = WorkoutWithEntries(written, entries(record.exercises, stored, written.id))
        }
        for ((id, record) in target.workouts.differing(current.workouts)) {
            val stored = sessions[id]
            val workout = stored?.workout ?: Workout(id.stored, record.name, record.date, record.notes)
            val written = workout.copy(
                isTemplate = false, name = record.name, date = workout.date.unlessIn(record.date)!!, notes = record.notes,
                durationSeconds = record.durationSeconds, plannedFor = null, deletedAt = null, gymId = gyms[record.gym]?.id,
                healthImport = if (workout.healthImport?.inDocument() == record.healthImport) workout.healthImport else record.healthImport?.inStore(),
            )
            sessions[id] = WorkoutWithEntries(written, entries(record.exercises, stored, written.id))
        }
    }

    /** The document says moments to the second, the store more closely: one that is the same to the second stays. */
    private fun Instant?.unlessIn(record: Instant?): Instant? = if (this?.truncatedTo(ChronoUnit.SECONDS) == record) this else record

    /** An id keeps the spelling it has. */
    private fun String?.unlessIn(record: SyncID?): String? = if (this?.let(SyncID::orNull) == record) this else record?.stored

    private fun entries(records: List<SyncDocument.Entry>, stored: WorkoutWithEntries?, sessionId: String): List<Entry> {
        val known = stored?.entries.orEmpty().associateBy { SyncID.of(it.id) }
        return records.mapIndexed { index, record ->
            val entry = known[record.id] ?: Entry(record.id.stored, sessionId, index, exerciseId = "", name = "")
            val (exerciseId, catalogKey) = when (val exercise = record.exercise) {
                is ExerciseRef.Own -> (exercises[exercise.id]?.id ?: exercise.id.stored) to null
                // No such exercise in this app's catalog, and the entry was
                // another's before: it is no longer that one's.
                is ExerciseRef.Catalog ->
                    (catalog[exercise.key]?.let(exercises::getValue)?.id ?: entry.exerciseId.takeIf { entry.catalogKey == exercise.key } ?: newId()) to exercise.key
            }
            entry.copy(
                orderIndex = index, exerciseId = exerciseId, catalogKey = catalogKey, name = nameOf(record) ?: throw StoreProblem.UnnamedEntry(record.id),
                notes = record.notes, instructions = record.instructions, mode = UnilateralMode.of(record.mode),
                assistance = Assistance.of(record.assistance),
                effortScale = EffortScale.of(record.effortScale),
                supersetId = entry.supersetId.unlessIn(record.superset), machineId = machines[record.machine]?.id, startSide = record.startSide, sets = sets(record.sets, entry),
            )
        }
    }

    private fun sets(records: List<SyncDocument.LoggedSet>, entry: Entry): List<LoggedSet> {
        val stored = entry.setsInOrder
        val known = stored.associateBy { SyncID.of(it.id) }
        // Numbered per side, as everywhere: left 1, 2, 3 and right 1, 2, 3.
        val numbers = mutableMapOf<String, Int>()
        val sets = records.map { record ->
            val set = known[record.id]
            LoggedSet(
                id = set?.id ?: record.id.stored, number = numbers.merge(record.side, 1, Int::plus)!!, side = record.side, effort = record.effort,
                supersetPosition = record.supersetPosition, sideOrder = record.sideOrder, done = record.done, doneAt = set?.doneAt.unlessIn(record.doneAt),
                timing = if (set?.timing?.inDocument() == record.timing) set?.timing else record.timing?.inStore(),
                values = record.values.map { LoggedValue(it.key, it.label, it.type, it.text, it.number) },
            )
        }
        // The list may hold them in another order than they are shown and read in.
        return if (sets == stored) entry.sets else sets
    }

    // Measurements, the shelf, names

    private fun applyMeasurements() {
        for (id in target.measurements.keys + current.measurements.keys) {
            val measured = target.measurements[id]
            val session = sessions[id]
            if (measured == current.measurements[id] || session == null || measured == measurements(session.workout)) continue
            sessions[id] = session.copy(workout = session.workout.copy(heartRate = measured?.heartRate?.inStore(), energy = measured?.energy?.inStore()))
        }
    }

    /**
     * Every template on the shelf gets its place: the listed ones in the order
     * of the list, one the list does not know behind them, as it stood.
     * Deleted ones have no place.
     */
    private fun applyTemplateOrder() {
        if (target.templateOrder == current.templateOrder && target.templates == current.templates) return
        val onShelf = sessions.filterValues { it.workout.isTemplate && it.workout.deletedAt == null }
        val listed = target.templateOrder.filter { it in onShelf }.distinct()
        val unlisted = (onShelf - listed.toSet()).entries.sortedWith(compareBy(shelfOrder) { it.value.workout }).map { it.key }
        (listed + unlisted).forEachIndexed { place, id ->
            sessions.computeIfPresent(id) { _, it -> it.copy(workout = it.workout.copy(templateOrder = place)) }
        }
    }

    /**
     * An own exercise's name is said once, on the exercise; the store says it
     * on every entry. So a rename reaches the entries — all but those the
     * document names otherwise.
     */
    private fun renameEntries() {
        if (renamed.isEmpty()) return
        val saidByTheEntry = (target.templates.values.flatMap { it.exercises } + target.workouts.values.flatMap { it.exercises })
            .mapNotNull { entry -> entry.name?.let { entry.id to it } }.toMap()
        changeEntries { entry ->
            val name = if (entry.catalogKey == null) renamed[SyncID.orNull(entry.exerciseId)] else null
            if (name == null) entry else entry.copy(name = saidByTheEntry[SyncID.of(entry.id)] ?: name)
        }
    }

    /** What was trained in a gym or at a machine that is gone stays, without it. */
    private fun leaveWhatIsGone() {
        val (gymIds, machineIds) = gyms.values.map { it.id }.toSet() to machines.values.map { it.id }.toSet()
        gymMachines.removeAll { it.gymId !in gymIds || it.machineId !in machineIds }
        sessions.replaceAll { _, it -> if (it.workout.gymId == null || it.workout.gymId in gymIds) it else it.copy(workout = it.workout.copy(gymId = null)) }
        changeEntries { if (it.machineId == null || it.machineId in machineIds) it else it.copy(machineId = null) }
    }

    private fun changeEntries(change: (Entry) -> Entry) = sessions.replaceAll { _, it -> it.copy(entries = it.entries.map(change)) }
}
