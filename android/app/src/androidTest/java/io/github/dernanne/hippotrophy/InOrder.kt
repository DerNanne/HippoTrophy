package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.EntryRecord

/** An import follows the exercise in the order of a set's values, and the catalog has the weight of a pull-up first. */
fun BackupFile.inOrder(): BackupFile {
    fun List<EntryRecord>.inOrder() = map { entry -> entry.copy(sets = entry.sets.map { set -> set.copy(values = set.values.sortedBy { it.key }) }) }
    return copy(workouts = workouts?.map { it.copy(exercises = it.exercises.inOrder()) }, templates = templates?.map { it.copy(exercises = it.exercises.inOrder()) })
}
