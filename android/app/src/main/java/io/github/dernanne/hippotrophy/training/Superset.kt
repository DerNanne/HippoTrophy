package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet

/** A set and the entry it is in. */
data class SetInEntry(val entry: Entry, val set: LoggedSet)

/**
 * Two exercises trained by turns, [a] above [b]. Which set came when is one
 * sequence across both, kept as each set's `supersetPosition`; the set numbers
 * are counted from it.
 */
data class Superset(val a: Entry, val b: Entry) {
    /** Sets without a position read as rounds: A, B, A, B. */
    val setsInOrder: List<SetInEntry>
        get() {
            val all = a.sets.map { SetInEntry(a, it) } + b.sets.map { SetInEntry(b, it) }
            return if (all.all { it.set.supersetPosition != null }) all.sortedBy { it.set.supersetPosition } else rounds
        }

    private val rounds: List<SetInEntry>
        get() {
            val (ofA, ofB) = a.sortedSets to b.sortedSets
            return (0 until maxOf(ofA.size, ofB.size)).flatMap { round ->
                listOfNotNull(ofA.getOrNull(round)?.let { SetInEntry(a, it) }, ofB.getOrNull(round)?.let { SetInEntry(b, it) })
            }
        }

    /** Both with positions and numbers as in [order], which names every set there is. */
    private fun numbered(order: List<String>): Superset {
        val positions = order.withIndex().associate { (index, id) -> id to index + 1 }
        fun Entry.numbered() = copy(
            sets = sets.sortedBy { positions[it.id] }.mapIndexed { index, set -> set.copy(supersetPosition = positions[set.id], number = index + 1) },
        )
        return Superset(a.numbered(), b.numbered())
    }

    private val order: List<String> get() = setsInOrder.map { it.set.id }

    /** How the sets of two exercises come together when they become a superset. */
    fun interleaved(): Superset = numbered(rounds.map { it.set.id })

    /** After a change to one entry's sets. A new one goes behind [after], or to the end. */
    fun with(changed: Entry, after: String? = null): Superset {
        val old = order
        val pair = Superset(if (a.id == changed.id) changed else a, if (b.id == changed.id) changed else b)
        val ids = (pair.a.sets + pair.b.sets).map { it.id }
        val kept = old.filter { it in ids }.toMutableList()
        val at = kept.indexOf(after).let { if (it < 0) kept.size else it + 1 }
        kept.addAll(at, ids.filter { it !in old })
        return pair.numbered(kept)
    }
}

/** The entry left when its partner goes is an exercise of its own again. */
fun Entry.withoutSuperset(): Entry = copy(supersetId = null, sets = sets.map { it.copy(supersetPosition = null) })
