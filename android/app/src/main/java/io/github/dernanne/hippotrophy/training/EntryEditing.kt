package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant

// What logging does to one entry's sets. Set numbers count per side, from 1,
// without gaps; every change here leaves them that way.

fun Entry.setsOn(side: SetSide): List<LoggedSet> = sortedSets.filter { it.side == side.raw }

/** The side it starts with; left where nothing was said. */
val Entry.startsWith: SetSide get() = if (startSide == SetSide.Right.raw) SetSide.Right else SetSide.Left

/** Whether the order of left and right was chosen freely rather than following on its own. */
val Entry.hasChosenOrder: Boolean get() = sets.isNotEmpty() && sets.all { it.sideOrder != null }

/** The sets as they are trained: the sides take turns, and one with more sets runs on alone. */
val Entry.setsInOrder: List<LoggedSet>
    get() = if (hasChosenOrder) sets.sortedBy { it.sideOrder } else sets.sortedWith(compareBy({ it.number }, { it.side != startsWith.raw }))

fun Entry.withSet(id: String, change: (LoggedSet) -> LoggedSet): Entry = copy(sets = sets.map { if (it.id == id) change(it) else it })

/** An empty set on [side], not done. Without the exercise, its fields are those of the last set. */
fun Entry.addingSet(side: SetSide, exercise: Exercise?): Entry {
    val values = exercise?.fields?.map { LoggedValue(it.key, assistance.loggedLabel(it.type, it.label), assistance.loggedType(it.type)) }
        ?: sortedSets.lastOrNull()?.values?.map { LoggedValue(it.key, it.label, it.type) }
        ?: emptyList()
    val set = LoggedSet(
        number = (setsOn(side).lastOrNull()?.number ?: 0) + 1, side = side.raw, done = false,
        sideOrder = if (hasChosenOrder) sets.maxOf { it.sideOrder!! } + 1 else null, values = values,
    )
    return copy(sets = sets + set)
}

/** A copy right behind its source, rating and values included, to be done. */
fun Entry.copyingSet(id: String, copyId: String = newId()): Entry {
    val source = sets.find { it.id == id } ?: return this
    val moved = sets.map { set ->
        set.copy(
            number = if (set.side == source.side && set.number > source.number) set.number + 1 else set.number,
            sideOrder = set.sideOrder?.let { if (source.sideOrder != null && it > source.sideOrder) it + 1 else it },
        )
    }
    val copy = LoggedSet(
        id = copyId, number = source.number + 1, side = source.side, effort = source.effort,
        sideOrder = source.sideOrder?.plus(1), done = false, values = source.values,
    )
    return copy(sets = moved + copy)
}

fun Entry.deletingSet(id: String): Entry {
    val side = sets.find { it.id == id }?.side ?: return this
    val left = copy(sets = sets.filter { it.id != id })
    val numbers = left.setsOn(SetSide.of(side)).withIndex().associate { (index, set) -> set.id to index + 1 }
    return left.copy(sets = left.sets.map { it.copy(number = numbers[it.id] ?: it.number) }).withStartOfChosenOrder()
}

/** In an order chosen freely, the side it starts with is the first set's. */
private fun Entry.withStartOfChosenOrder(): Entry {
    val first = if (hasChosenOrder) setsInOrder.first() else return this
    return if (first.side == SetSide.Both.raw) this else copy(startSide = first.side)
}

/** Says which side starts. In an order chosen freely that side's first set moves to the top. */
fun Entry.startingWith(side: SetSide): Entry {
    val changed = copy(startSide = side.raw)
    val first = if (hasChosenOrder) setsInOrder.find { it.side == side.raw } else null
    if (first == null) return changed
    val places = (listOf(first) + setsInOrder.filter { it.id != first.id }).withIndex().associate { (index, set) -> set.id to index + 1 }
    return changed.copy(sets = sets.map { it.copy(sideOrder = places[it.id]) })
}

val Entry.holdsBothSides: Boolean get() = sets.any { it.side == SetSide.Left.raw } && sets.any { it.side == SetSide.Right.raw }

/**
 * Moves the sets along with the mode, as each mode shows another side. Nothing
 * is deleted: left and right become one list, left first; one list becomes the
 * left side.
 */
fun Entry.withMode(mode: UnilateralMode): Entry {
    val sets = when {
        this.mode == mode -> sets
        this.mode == UnilateralMode.PerSide ->
            (setsOn(SetSide.Left) + setsOn(SetSide.Right) + setsOn(SetSide.Both))
                .mapIndexed { index, set -> set.copy(side = SetSide.Both.raw, number = index + 1, sideOrder = null) }
        mode == UnilateralMode.PerSide -> sets.map { if (it.side == SetSide.Both.raw) it.copy(side = SetSide.Left.raw) else it }
        else -> sets
    }
    return copy(mode = mode, startSide = if (mode == UnilateralMode.Bilateral) null else startSide, sets = sets)
}

/** Switches the help, and each set's weight with it. The number stays, so this can be taken back. */
fun Entry.withAssistance(assistance: Assistance): Entry = copy(
    assistance = assistance,
    sets = sets.map { set ->
        set.copy(
            values = set.values.map { value ->
                if (value.type != FieldType.Weight.raw && value.type != FieldType.Assistance.raw) return@map value
                val type = assistance.loggedType(FieldType.Weight.raw)
                if (value.type == type) value else value.copy(type = type, label = assistance.loggedLabel(FieldType.Weight.raw, FieldType.Weight.displayName))
            },
        )
    },
)

/** Rates on another scale from now on. No rating carries over: "hard" is no number of reps. */
fun Entry.withEffortScale(scale: EffortScale): Entry =
    if (scale == effortScale) this else copy(effortScale = scale, sets = sets.map { it.copy(effort = null) })

/** A set ticked off, or its tick taken back. [at] is null where no workout is being timed. */
fun LoggedSet.marked(done: Boolean, at: Instant?): LoggedSet = if (done == this.done) this else copy(done = done, doneAt = if (done) at else null)

val LoggedSet.hasValues: Boolean get() = values.any { !it.isEmpty }

/** The modes an entry offers: those that fit the exercise, and the one it has. Empty when there is no choice. */
fun ExerciseSides.choices(current: UnilateralMode): List<UnilateralMode> =
    UnilateralMode.entries.filter { it in modes || it == current }.takeIf { it.size > 1 }.orEmpty()

private val ExerciseSides.modes: List<UnilateralMode>
    get() = when (this) {
        ExerciseSides.Both -> listOf(UnilateralMode.Bilateral)
        ExerciseSides.Either -> UnilateralMode.entries
        ExerciseSides.One -> listOf(UnilateralMode.OneSided, UnilateralMode.PerSide)
    }

/** How a new entry is logged: as the last time, where that still fits. */
fun ExerciseSides.startMode(last: UnilateralMode?): UnilateralMode = last?.takeIf { it in modes } ?: modes.first()

/** What left and right apart becomes in a superset, whose sets already alternate between two exercises. */
val ExerciseSides.supersetMode: UnilateralMode
    get() = if (this == ExerciseSides.One) UnilateralMode.OneSided else UnilateralMode.Bilateral
