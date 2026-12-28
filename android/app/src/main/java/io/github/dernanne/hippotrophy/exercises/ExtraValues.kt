package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries

/**
 * Settles the values in workouts and templates that their exercise has no
 * field for, as imports once left them. The rules are those of
 * `ExtraValues.swift`; `export/coverage-extra-values.json` holds what has to
 * come out.
 *
 * Where every such value has a field of its title and kind that is free in
 * every set, it goes there. Else the whole entry goes to the user's own
 * exercise of that name, which is made if need be and gains the fields it
 * lacks. No filled value is deleted or converted; an empty one goes.
 */
class ExtraValues(private val exercises: List<Exercise>, private val workouts: List<WorkoutWithEntries>, private val catalogKeys: Set<String>) {
    /** What differs from the store. */
    class Changes(val exercises: List<Exercise>, val entries: List<Entry>) {
        val isEmpty: Boolean get() = exercises.isEmpty() && entries.isEmpty()
    }

    fun settle(): Changes {
        val shelf = ExerciseShelf(exercises, catalogKeys)
        val changed = mutableListOf<Entry>()
        // By id, so that every device begins with the same one.
        for (entry in workouts.sortedBy { it.workout.id.uppercase() }.flatMap { it.sortedEntries }) {
            val exercise = shelf[entry.exerciseId] ?: continue
            val known = exercise.fields.map { LoggedId.of(it) }.toSet()
            if (entry.sets.all { set -> set.values.all { LoggedId.of(it) in known } }) continue
            changed += shelf.hang(
                entry, exercise, exercise.fields, exercise.fields.associate { it.key to it.key }, isOwn = !shelf.isCatalogs(exercise),
            ).entry
        }
        val before = exercises.associateBy { it.id }
        return Changes(shelf.exercises.filter { it != before[it.id] }, changed)
    }
}
