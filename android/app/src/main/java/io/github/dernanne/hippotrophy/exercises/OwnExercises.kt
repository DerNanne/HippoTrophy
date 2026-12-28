package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.exerciseKey

/** Why an exercise cannot go into another as it is. */
sealed interface Misfit {
    /** One has sets, and the other is logged once per workout. */
    data object Sets : Misfit

    /** One is bilateral, and the other unilateral. */
    data object Sides : Misfit

    /** These have no field to go to. */
    data class Fields(val labels: List<String>) : Misfit

    /** Together they would have this many. */
    data class TooManyFields(val count: Int) : Misfit
}

/** Sets and no sets are different kinds of entry, and the histories of a bilateral and a unilateral exercise are kept apart. */
private fun misfitOfKind(exercise: ExerciseRecord, target: ExerciseRecord): Misfit? = when {
    exercise.tracksSets != target.tracksSets -> Misfit.Sets
    !ExerciseSides.of(exercise.sides).canMerge(into = ExerciseSides.of(target.sides)) -> Misfit.Sides
    else -> null
}

/** Whether an exercise is the one of the catalog: only where every field has its place there, and sets and sides are the same. */
sealed interface CatalogFit {
    data object Fits : CatalogFit

    /** Fields of the same kind under other titles: the user's to say. */
    data class Maybe(val places: List<FieldFit.Place>) : CatalogFit
    data class Not(val misfit: Misfit) : CatalogFit

    companion object {
        fun of(exercise: ExerciseRecord, catalogs: ExerciseRecord): CatalogFit {
            misfitOfKind(exercise, catalogs)?.let { return Not(it) }
            val fit = FieldFit(exercise.fields, catalogs.fields)
            return when (fit.verdict) {
                FieldFit.Verdict.Fits -> Fits
                FieldFit.Verdict.Maybe -> Maybe(fit.places)
                FieldFit.Verdict.DoesNotFit ->
                    Not(Misfit.Fields(exercise.fields.zip(fit.places).filter { it.second == FieldFit.Place.Nowhere }.map { it.first.label }))
            }
        }
    }
}

/** The fields of a merged exercise, and where each of the merged one's went. */
class MergedFields(val fields: List<Field>, val keyRewrite: Map<String, String>)

/** Those of [target], and behind them the ones of [source] it lacks. */
fun mergedFields(source: List<Field>, target: List<Field>): MergedFields {
    val sure = sureKeys(source, FieldFit(source, target).places)
    val fields = target.toMutableList()
    val rewrite = source.associate { field ->
        field.key to (sure[field.key] ?: run {
            // A key the target uses for something else cannot be kept.
            val taken = fields.map { it.key }.toSet()
            val key = if (field.key in taken) freeKey(taken.size + 1, taken) else field.key
            fields += field.copy(key = key)
            key
        })
    }
    return MergedFields(fields, rewrite)
}

/**
 * Which of the user's own exercises something becomes that is to be one: an
 * exercise a backup brings, or what was logged under a catalog exercise that
 * has no field for it. One name is one own exercise, so the one of its name
 * takes it in, with the fields it lacks. Where the two cannot be one, it is the
 * next under that name: "Lauf (2)". The rules are those of `OwnExercises.swift`.
 */
object OwnExercises {
    sealed interface Place {
        data class New(val name: String) : Place

        /** Into the one at this index. */
        data class Into(val index: Int) : Place
    }

    fun place(exercise: ExerciseRecord, own: List<ExerciseRecord>): Place {
        val plain = exercise.name.trim()
        for (name in generateSequence(2) { it + 1 }.map { "$plain ($it)" }.let { sequenceOf(plain) + it }) {
            val index = own.indexOfFirst { it.name.exerciseKey == name.exerciseKey }
            if (index < 0) return Place.New(name)
            if (misfit(exercise, own[index]) == null) return Place.Into(index)
        }
        error("There is always a next name.")
    }

    /** Why the one cannot go into the other, which would take over the fields it lacks; null where it can. */
    fun misfit(exercise: ExerciseRecord, target: ExerciseRecord): Misfit? {
        misfitOfKind(exercise, target)?.let { return it }
        val count = mergedFields(exercise.fields, target.fields).fields.size
        // One that has more already may stay so: an import leaves nothing out.
        return if (count > maxOf(Exercise.MAX_FIELDS, target.fields.size)) Misfit.TooManyFields(count) else null
    }
}
