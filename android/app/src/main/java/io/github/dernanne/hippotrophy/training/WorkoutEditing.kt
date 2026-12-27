package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant

// What logging does to a workout as a whole.

/** The cards of a workout: an exercise, or the two of a superset where its first one is. */
val WorkoutWithEntries.groups: List<List<Entry>>
    get() = sortedEntries.groupBy { it.supersetId ?: it.id }.values.toList()

private fun List<Entry>.asSuperset(): Superset? = if (size == 2) Superset(this[0], this[1]) else null

fun WorkoutWithEntries.supersetOf(entry: Entry): Superset? = groups.find { group -> group.any { it.id == entry.id } }?.asSuperset()

/** Every set in the order it is trained. */
val WorkoutWithEntries.setsInOrder: List<SetInEntry> get() = groups.flatMap { it.setsOfGroup }

val List<Entry>.setsOfGroup: List<SetInEntry>
    get() = asSuperset()?.setsInOrder ?: flatMap { entry -> entry.setsInOrder.map { SetInEntry(entry, it) } }

private fun WorkoutWithEntries.putting(vararg changed: Entry): WorkoutWithEntries =
    copy(entries = entries.map { entry -> changed.find { it.id == entry.id } ?: entry })

fun WorkoutWithEntries.withEntry(id: String, change: (Entry) -> Entry): WorkoutWithEntries =
    copy(entries = entries.map { if (it.id == id) change(it) else it })

fun WorkoutWithEntries.withSet(id: String, change: (LoggedSet) -> LoggedSet): WorkoutWithEntries =
    copy(entries = entries.map { it.withSet(id, change) })

/** Changes which sets an entry has, and brings its superset's order along. */
private fun WorkoutWithEntries.withSetsOf(entryId: String, after: String? = null, change: (Entry) -> Entry): WorkoutWithEntries {
    val entry = entries.find { it.id == entryId } ?: return this
    val pair = supersetOf(entry)?.with(change(entry), after) ?: return putting(change(entry))
    return putting(pair.a, pair.b)
}

fun WorkoutWithEntries.addingSet(entryId: String, side: SetSide, exercise: Exercise?): WorkoutWithEntries =
    withSetsOf(entryId) { it.addingSet(side, exercise) }

fun WorkoutWithEntries.copyingSet(entryId: String, setId: String): WorkoutWithEntries = withSetsOf(entryId, after = setId) { it.copyingSet(setId) }

fun WorkoutWithEntries.deletingSet(setId: String): WorkoutWithEntries {
    val entry = entries.find { entry -> entry.sets.any { it.id == setId } } ?: return this
    return withSetsOf(entry.id) { it.deletingSet(setId) }
}

private fun List<List<Entry>>.numbered(): List<Entry> = flatten().mapIndexed { index, entry -> entry.copy(orderIndex = index) }

/** Moves a card one place up or down; a superset moves as one. */
fun WorkoutWithEntries.movingGroup(entryId: String, by: Int): WorkoutWithEntries {
    val groups = groups.toMutableList()
    val from = groups.indexOfFirst { group -> group.any { it.id == entryId } }
    if (from < 0 || from + by !in groups.indices) return this
    groups.add(from + by, groups.removeAt(from))
    return copy(entries = groups.numbered())
}

fun WorkoutWithEntries.deletingEntry(id: String): WorkoutWithEntries {
    val partner = entries.find { it.id == id }?.let(::supersetOf)?.let { if (it.a.id == id) it.b else it.a }
    val left = (if (partner == null) this else putting(partner.withoutSuperset()))
    return copy(entries = left.groups.map { group -> group.filter { it.id != id } }.numbered())
}

/** Whether it can join a superset: in none yet, and without sets on both sides, which would have to be merged. */
fun Entry.canJoinSuperset(): Boolean = supersetId == null && !holdsBothSides

/** Makes two exercises a superset, in the place of the first and in the order they have. */
fun WorkoutWithEntries.pairing(first: String, second: String, exercises: Map<String, Exercise>): WorkoutWithEntries {
    val pair = sortedEntries.filter { it.id == first || it.id == second }
    if (pair.size != 2) return this
    val supersetId = newId()
    val (a, b) = pair.map { entry ->
        val mode = exercises[entry.exerciseId]?.sides?.supersetMode ?: UnilateralMode.Bilateral
        (if (entry.mode == UnilateralMode.PerSide) entry.withMode(mode) else entry).copy(supersetId = supersetId)
    }
    val superset = Superset(a, b).interleaved()
    val groups = groups.mapNotNull { group ->
        when {
            group.any { it.id == a.id } -> listOf(superset.a, superset.b)
            group.any { it.id == b.id } -> null
            else -> group
        }
    }
    return copy(entries = groups.numbered())
}

/**
 * Adds an exercise the way it was logged the last time: its mode, its help,
 * the side it starts with, and at a gym the machine used there.
 */
fun WorkoutWithEntries.adding(exercise: Exercise, scale: EffortScale, history: History, withSet: Boolean): WorkoutWithEntries {
    val last = history.last(exercise.identity)?.entry
    val mode = if (exercise.tracksSets) exercise.sides.startMode(last?.mode) else UnilateralMode.Bilateral
    val entry = Entry(
        workoutId = workout.id, orderIndex = entries.size, exerciseId = exercise.id, name = exercise.name, catalogKey = exercise.catalogKey,
        mode = mode, effortScale = scale,
        assistance = last?.assistance?.takeIf { exercise.tracksSets && exercise.offersAssistance } ?: Assistance.Unassisted,
        startSide = if (mode == UnilateralMode.Bilateral) null else last?.startSide ?: SetSide.Left.raw,
        machineId = history.machine(exercise.identity, workout.gymId),
    )
    val first = if (withSet || !exercise.tracksSets) entry.addingSet(entry.firstSide, exercise) else entry
    return copy(entries = groups.numbered() + first)
}

/** Where a first set goes. */
val Entry.firstSide: SetSide get() = if (mode == UnilateralMode.PerSide) startsWith else SetSide.Both

/**
 * A new workout with this one's exercises, sets and values to train again,
 * nothing of it done. An exercise's note stays behind: it says what happened
 * then. A superset gets an id of its own.
 */
fun WorkoutWithEntries.trainingCopy(at: Instant, history: History): WorkoutWithEntries {
    val copy = workout.copy(
        id = newId(), date = at, durationSeconds = null, heartRate = null, energy = null, healthImport = null,
        isTemplate = false, templateOrder = 0, plannedFor = null, deletedAt = null,
    )
    val supersets = entries.mapNotNull { it.supersetId }.distinct().associateWith { newId() }
    return WorkoutWithEntries(
        copy,
        sortedEntries.map { entry ->
            val last = history.last(entry.identity)?.entry?.startSide
            val startSide = when {
                entry.mode == UnilateralMode.Bilateral || entry.hasChosenOrder -> entry.startSide
                // A template prescribes a side; a workout only says what happened once.
                workout.isTemplate -> entry.startSide ?: last ?: SetSide.Left.raw
                else -> last ?: entry.startSide ?: SetSide.Left.raw
            }
            entry.copy(
                id = newId(), workoutId = copy.id, notes = "", supersetId = entry.supersetId?.let(supersets::get), startSide = startSide,
                sets = entry.sortedSets.map { it.copy(id = newId(), done = false, doneAt = null, timing = null) },
            )
        },
    )
}

/** The sets not ticked off. */
val WorkoutWithEntries.openSets: List<LoggedSet> get() = setsInOrder.map { it.set }.filter { !it.done }

enum class OpenSets { Keep, MarkDone, Remove }

/** What Finish makes of the sets not ticked off. They get no time: when they were done, nobody said. */
fun WorkoutWithEntries.settling(choice: OpenSets): WorkoutWithEntries = openSets.fold(this) { workout, set ->
    when (choice) {
        OpenSets.Keep -> workout
        OpenSets.MarkDone -> workout.withSet(set.id) { it.marked(true, null) }
        OpenSets.Remove -> workout.deletingSet(set.id)
    }
}
