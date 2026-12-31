package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries

// Exercises and sets put in another order by hand. An order that does not name
// just what is there is of a list that has changed since, and changes nothing.

fun <T> List<T>.moving(from: Int, to: Int): List<T> = toMutableList().apply { add(to, removeAt(from)) }

private fun <T> List<T>.inOrder(ids: List<String>, id: (T) -> String): List<T>? {
    val byId = associateBy(id)
    return ids.mapNotNull(byId::get).takeIf { it.size == size && ids.size == size && ids.toSet().size == size }
}

/** The cards in the order of [firstIds], each named by its first exercise. A superset moves as one. */
fun WorkoutWithEntries.orderingGroups(firstIds: List<String>): WorkoutWithEntries {
    val ordered = groups.inOrder(firstIds) { it.first().id } ?: return this
    return copy(entries = ordered.flatten().mapIndexed { index, entry -> entry.copy(orderIndex = index) })
}

/** The sets of the card an exercise is in, in the order of [ids]. */
fun WorkoutWithEntries.orderingSets(entryId: String, ids: List<String>): WorkoutWithEntries {
    val entry = entries.find { it.id == entryId } ?: return this
    val superset = supersetOf(entry) ?: return withEntry(entryId) { it.orderingSets(ids) }
    val sets = superset.setsInOrder.inOrder(ids) { it.set.id } ?: return this
    val ordered = superset.numbered(sets.map { it.set.id })
    return withEntry(ordered.a.id) { ordered.a }.withEntry(ordered.b.id) { ordered.b }
}

/** With left and right apart, a set stays on its side and the side's numbers follow; the first one says which side starts. */
private fun Entry.orderingSets(ids: List<String>): Entry {
    val ordered = setsInOrder.inOrder(ids) { it.id } ?: return this
    if (mode != UnilateralMode.PerSide) return copy(sets = ordered.mapIndexed { index, set -> set.copy(number = index + 1) })
    val numbers = mutableMapOf<String, Int>()
    val sets = ordered.mapIndexed { index, set -> set.copy(sideOrder = index + 1, number = numbers.merge(set.side, 1, Int::plus)!!) }
    return copy(sets = sets, startSide = sets.firstOrNull()?.side?.takeIf { it != SetSide.Both.raw } ?: startSide)
}
