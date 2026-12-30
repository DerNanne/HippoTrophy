package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.backup.listText
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field

// The rules are those of `FieldMapping.swift`; `export/coverage-document-merges.json`
// holds what has to come out in every app.

/**
 * Where each field of an exercise goes when it is folded into another: its key
 * → the key of the field it is there, or null where it comes along as a new
 * one. Nothing is dropped.
 */
data class FieldMapping(val destinations: Map<String, String?>) {
    fun with(field: String, destination: String?) = FieldMapping(destinations + (field to destination))

    /** How many come along as new fields. */
    val newCount: Int get() = destinations.values.count { it == null }

    companion object {
        /** Every field that has its place for sure goes there, and the rest becomes new fields. */
        fun suggested(source: List<Field>, target: List<Field>): FieldMapping {
            val sure = sureKeys(source, FieldFit(source, target).places)
            return FieldMapping(source.associate { it.key to sure[it.key] })
        }
    }
}

/** What comes of a mapping. */
sealed interface FieldMerge {
    /** The fields of the merged exercise, and where each of the merged one's went. */
    class Merged(val fields: List<Field>, val keyRewrite: Map<String, String>) : FieldMerge

    /** Why it does not hold up. */
    data class Problem(val text: String) : FieldMerge
}

/** The fields of [target], and behind them the ones of [source] that come along as new ones. */
fun mergedFields(source: List<Field>, target: List<Field>, mapping: FieldMapping = FieldMapping.suggested(source, target)): FieldMerge {
    val fields = target.toMutableList()
    val rewrite = mutableMapOf<String, String>()
    val used = mutableSetOf<String>()
    for (field in source) {
        if (field.key !in mapping.destinations) return FieldMerge.Problem("\"${field.label}\" has nowhere to go yet.")
        val key = mapping.destinations[field.key]
        if (key == null) {
            // A key the target uses for something else cannot be kept.
            val taken = fields.map { it.key }.toSet()
            val free = if (field.key in taken) freeKey(taken.size + 1, taken) else field.key
            fields += field.copy(key = free)
            rewrite[field.key] = free
        } else {
            val there = target.find { it.key == key } ?: return FieldMerge.Problem("\"${field.label}\" has nowhere to go yet.")
            if (there.type != field.type) return FieldMerge.Problem("\"${field.label}\" and \"${there.label}\" are different kinds of value.")
            if (!used.add(key)) return FieldMerge.Problem("Two fields point at \"${there.label}\".")
            rewrite[field.key] = key
        }
    }
    // One that has more already may stay so: an import leaves nothing out.
    if (fields.size > maxOf(Exercise.MAX_FIELDS, target.size)) return FieldMerge.Problem(tooManyFields(fields.size))
    return FieldMerge.Merged(fields, rewrite)
}

private fun tooManyFields(count: Int) =
    "The merged exercise would have ${countText(count, "field")}; ${Exercise.MAX_FIELDS} is the most an exercise can hold."

/** The fields of [source] that none of [target] could take, one each and of the same kind. */
fun fieldsWithoutCounterpart(source: List<Field>, target: List<Field>): List<String> {
    val free = target.groupingBy { it.type }.eachCount().toMutableMap()
    return source.filter { field ->
        val count = free[field.type] ?: 0
        free[field.type] = count - 1
        count <= 0
    }.map { it.label }
}

/** Whether one of the user's exercises can go into another. */
class ExerciseMerge(source: ExerciseRecord, target: ExerciseRecord, mapping: FieldMapping) {
    /** Why the two cannot be one, whatever goes where; null where they can. */
    val misfit: String?

    /** Why it does not work the way the fields are mapped. */
    val problem: String?

    init {
        val without = if (target.catalogKey == null) emptyList() else fieldsWithoutCounterpart(source.fields, target.fields)
        misfit = when {
            source.tracksSets != target.tracksSets ->
                "One of these tracks sets and the other does not. An exercise can only be merged into one of the same kind."
            !ExerciseSides.of(source.sides).canMerge(into = ExerciseSides.of(target.sides)) ->
                "One of these is bilateral and the other unilateral. Their weights are not comparable, so they keep separate histories."
            without.isNotEmpty() ->
                "\"${target.name}\" comes with the app and keeps its fields. It has no field for ${listText(without.map { "\"$it\"" })}, so these two cannot be merged."
            else -> null
        }
        problem = when {
            misfit != null -> misfit
            target.catalogKey != null && source.fields.any { mapping.destinations[it.key] == null } ->
                "\"${target.name}\" comes with the app and keeps its fields. Map every field to one it has."
            else -> (mergedFields(source.fields, target.fields, mapping) as? FieldMerge.Problem)?.text
        }
    }
}
