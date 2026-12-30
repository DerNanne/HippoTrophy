package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import io.github.dernanne.hippotrophy.training.withoutSuperset

// What changing or merging an exercise does to the workouts and templates it
// was logged in. The rules are those of `ExerciseMerging.swift` and
// `ExerciseSplitting.swift`.

/** Where the values of an entry go when its exercise is edited: a field that stays keeps its key. */
fun Entry.fit(before: Exercise, after: Exercise): EntryFit {
    val keys = after.fields.map { it.key }.toSet()
    val kept = before.fields.map { it.key }.filter { it in keys }.associateWith { it }
    return EntryFit(sets.map { it.values }, before.fields, kept, isOwn = before.catalogKey == null, after.fields)
}

/**
 * The entry after its exercise was edited: renamed, retitled and converted with
 * it, with an empty value where a field was added, and without what was logged
 * under one that was deleted.
 */
private fun Entry.following(before: Exercise, after: Exercise): Entry {
    val fit = fit(before, after)
    return copy(sets = sets.map { set -> set.copy(values = set.values.filter { LoggedId.of(it) !in fit.dropped }) }).on(after, fit.sureMoves)
}

/** The workout after one of its exercises was edited. */
fun WorkoutWithEntries.following(before: Exercise, after: Exercise): WorkoutWithEntries {
    val changed = changing(before.id) { it.following(before, after) }
    return if (before.tracksSets && !after.tracksSets) changed.splitting(before.id) else changed
}

/** What merging [source] into another exercise leaves behind: that one, and the workouts. */
class MergedExercise(val exercise: Exercise, val workouts: List<WorkoutWithEntries>)

/** Merges an exercise into another, which keeps its name and all else but gains the fields that come along. Null where the mapping does not hold up. */
fun merged(source: Exercise, target: Exercise, mapping: FieldMapping, workouts: List<WorkoutWithEntries>): MergedExercise? {
    if (source.id == target.id || source.catalogKey != null || ExerciseMerge(source.record(), target.record(), mapping).problem != null) return null
    val fields = mergedFields(source.fields, target.fields, mapping) as? FieldMerge.Merged ?: return null
    val exercise = target.copy(fields = fields.fields)
    return MergedExercise(exercise, workouts.map { it.merging(source, exercise, fields.keyRewrite) })
}

/** Nothing is dropped. */
private fun WorkoutWithEntries.merging(source: Exercise, target: Exercise, keyRewrite: Map<String, String>): WorkoutWithEntries = changing(source.id) { entry ->
    val fit = EntryFit(entry.sets.map { it.values }, source.fields, keyRewrite, isOwn = source.catalogKey == null, target.fields)
    entry.on(target, fit.sureMoves)
}

private fun WorkoutWithEntries.changing(exerciseId: String, change: (Entry) -> Entry) =
    copy(entries = entries.map { if (it.exerciseId == exerciseId) change(it) else it })

/**
 * An exercise without sets is logged once an entry. Nothing is lost: each set
 * becomes an entry of its own, in the same order, right behind the first.
 */
private fun WorkoutWithEntries.splitting(exerciseId: String): WorkoutWithEntries {
    fun Entry.isSplit() = this.exerciseId == exerciseId && sets.size > 1
    if (entries.none { it.isSplit() }) return this
    // What logs once is not trained by turns.
    val dissolved = entries.filter { it.isSplit() }.mapNotNull { it.supersetId }.toSet()
    val split = sortedEntries.map { if (it.supersetId in dissolved) it.withoutSuperset() else it }.flatMap { entry ->
        if (!entry.isSplit()) return@flatMap listOf(entry)
        entry.sortedSets.mapIndexed { index, set ->
            val one = entry.copy(sets = listOf(set.copy(number = 1, sideOrder = null)))
            if (index == 0) one else one.copy(id = newId(), notes = "")
        }
    }
    return copy(entries = split.mapIndexed { index, entry -> entry.copy(orderIndex = index) })
}
