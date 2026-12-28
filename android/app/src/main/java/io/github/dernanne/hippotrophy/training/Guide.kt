package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries

/** Which set comes next in the workout being trained. */
object Guide {
    /**
     * The set to do now: the first not done after the last one done, so that
     * one passed over does not hold it back; else the first not done.
     */
    fun current(order: List<SetInEntry>): SetInEntry? {
        val start = order.indexOfLast { it.set.done } + 1
        return order.drop(start).find { !it.set.done } ?: order.find { !it.set.done }
    }

    /** The one after a set was done: the next not done, else the first not done before it. */
    fun next(after: String, order: List<SetInEntry>): SetInEntry? {
        val index = order.indexOfFirst { it.set.id == after }
        if (index < 0) return current(order)
        return order.drop(index + 1).find { !it.set.done } ?: order.take(index).find { !it.set.done }
    }
}

/** How long to rest, in seconds; 0 for no timer. */
data class RestSettings(val isOn: Boolean = true, val afterSet: Int = 120, val betweenSides: Int = 30) {
    /** An exercise's own rest, or else the setting's. */
    fun after(exercise: Int?): Int? = (exercise ?: afterSet).takeIf { isOn && it > 0 }

    val sides: Int? get() = betweenSides.takeIf { isOn && it > 0 }

    companion object {
        val choices = listOf(0, 30, 45, 60, 75, 90, 105, 120, 150, 180, 210, 240, 300)
    }
}

/** A rest to start: how long, before what, and the exercises to name. */
data class PlannedRest(val seconds: Int, val kind: RestKind, val exercise: String, val next: String?)

/**
 * The rest that ticking a set off starts, null for none. [restSeconds] gives
 * an exercise's own rest by its id. In a superset only a round rests, on the
 * second exercise's rest.
 */
fun WorkoutWithEntries.restAfter(setId: String, settings: RestSettings, restSeconds: (String) -> Int?): PlannedRest? {
    val order = setsInOrder
    val (entry, set) = order.find { it.set.id == setId } ?: return null
    val superset = supersetOf(entry)
    if (superset == null && entry.mode == UnilateralMode.PerSide) {
        val sets = entry.setsInOrder
        val next = sets.getOrNull(sets.indexOfFirst { it.id == setId } + 1)
        // The other side of the same set, still to do.
        if (next != null && next.side != set.side && next.number == set.number && !next.done) return restBetweenSides(setId, settings)
    }
    if (superset != null) {
        val sets = superset.setsInOrder
        val index = sets.indexOfFirst { it.set.id == setId }
        val next = sets.getOrNull(index + 1)
        // Within a round, from the exercise that leads it to the other, there is no rest.
        if (next != null && next.entry.id != entry.id && entry.id == sets.first().entry.id) return null
    }
    val seconds = settings.after(restSeconds((superset?.b ?: entry).exerciseId)) ?: return null
    val next = Guide.next(setId, order)?.entry
    val isElsewhere = next != null && (next.supersetId ?: next.id) != (entry.supersetId ?: entry.id)
    return PlannedRest(seconds, if (isElsewhere) RestKind.NextExercise else RestKind.AfterSet, entry.name, next?.name)
}

/** The rest before the other side of a set. */
fun WorkoutWithEntries.restBetweenSides(setId: String, settings: RestSettings): PlannedRest? {
    val entry = setsInOrder.find { it.set.id == setId }?.entry ?: return null
    return settings.sides?.let { PlannedRest(it, RestKind.BetweenSides, entry.name, null) }
}
