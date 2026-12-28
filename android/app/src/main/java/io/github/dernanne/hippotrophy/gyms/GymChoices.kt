package io.github.dernanne.hippotrophy.gyms

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.exerciseKey
import java.text.Collator

/**
 * What the gym and machine menus offer, and what is said about a name or a
 * deletion. A gym and a machine are told apart by [exerciseKey], like
 * exercises: there is one of a name. The rules are those of `GymChoices.swift`.
 */
object GymChoices {
    /** A name as typed, trimmed; null when nothing is left, or when one of [existing] has it already. */
    fun newName(typed: String, existing: Collection<String>): String? = typed.trim().takeIf { it.isNotEmpty() && !isTaken(it, existing) }

    fun isTaken(typed: String, existing: Collection<String>): Boolean = existing.any { it.exerciseKey == typed.exerciseKey }

    /** Why [newName] refuses a name; null when it takes it. */
    fun refusal(typed: String, existing: Collection<String>, kind: PlaceKind): String? = when {
        typed.isBlank() -> "A ${kind.noun} needs a name."
        isTaken(typed, existing) -> "There is a ${kind.noun} of this name already."
        else -> null
    }

    /** [here] are the machines standing in the workout's gym, or all of them where it has none. */
    data class Machines(val here: List<Machine>, val elsewhere: List<Machine>)

    /** The machines to offer for an exercise in a workout at a gym. */
    fun machines(gymId: String?, all: List<Machine>, standing: Collection<GymMachine>): Machines {
        val sorted = all.sortedWith(compareBy(NameOrder()) { it.name })
        if (gymId == null) return Machines(sorted, emptyList())
        val here = standing.filter { it.gymId == gymId }.map { it.machineId }.toSet()
        return sorted.partition { it.id in here }.let { (here, elsewhere) -> Machines(here, elsewhere) }
    }

    /** What deleting one does to the [uses] of it: the workouts at a gym, or the exercises in workouts done at a machine. */
    fun deletionNote(kind: PlaceKind, uses: Int): String = when (kind) {
        PlaceKind.Gym -> {
            val machines = "Its machines stay, in the other gyms they stand in."
            if (uses == 0) machines else "${if (uses == 1) "1 workout was" else "$uses workouts were"} trained here; they keep everything but the gym. $machines"
        }
        PlaceKind.Machine ->
            if (uses == 0) "It was not used in a workout."
            else "${if (uses == 1) "1 exercise in a workout was" else "$uses exercises in workouts were"} done at it; they keep everything but the machine."
    }

    fun machineCount(gym: Gym, standing: Collection<GymMachine>): String = countText(standing.count { it.gymId == gym.id }, "machine")

    /** "Downtown · Home"; empty when it stands nowhere. */
    fun gymNames(machine: Machine, gyms: List<Gym>, standing: Collection<GymMachine>): String {
        val there = standing.filter { it.machineId == machine.id }.map { it.gymId }.toSet()
        return gyms.filter { it.id in there }.map { it.name }.sortedWith(NameOrder()).joinToString(" · ")
    }
}

enum class PlaceKind(val noun: String) { Gym("gym"), Machine("machine") }

/** By name as people read it: "Press 2" before "Press 10", whatever the case. */
class NameOrder : Comparator<String> {
    private val collator = Collator.getInstance()
    private val part = Regex("""[0-9]+|[^0-9]+""")

    override fun compare(a: String, b: String): Int {
        val (left, right) = part.findAll(a).map { it.value }.toList() to part.findAll(b).map { it.value }.toList()
        return left.zip(right).firstNotNullOfOrNull { (one, other) -> compareParts(one, other).takeIf { it != 0 } }
            ?: compareValues(left.size, right.size).takeIf { it != 0 } ?: a.compareTo(b)
    }

    private fun compareParts(a: String, b: String): Int {
        if (!a[0].isDigit() || !b[0].isDigit()) return collator.compare(a, b)
        val (one, other) = a.trimStart('0') to b.trimStart('0')
        return compareValuesBy(one, other, { it.length }, { it })
    }
}
