package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.exerciseKey
import kotlinx.serialization.Serializable

/**
 * An exercise of the user's own as the editor holds it. Two are equal when
 * leaving would lose nothing between them. The rules are those of
 * `ExerciseEditorView.swift`.
 */
@Serializable
data class ExerciseDraft(
    val name: String,
    val kind: ExerciseLogKind,
    val fields: FieldDrafts,
    val tracksSets: Boolean,
    /** An [ExerciseCategory] title, "" for none. */
    val category: String,
    /** Until the user picks one, a new exercise's category is that of its kind. */
    val categoryFollowsKind: Boolean,
    val muscles: MuscleSelection,
    val sides: ExerciseSides,
    val offersAssistance: Boolean,
) {
    val canSave: Boolean get() = name.isNotBlank() && !fields.hasUntitled && fields.active.size in 1..maxOf(Exercise.MAX_FIELDS, fields.all.count { it.isStored })

    /** Help stands in for the weight, set by set. */
    val canOfferAssistance: Boolean get() = tracksSets && fields.active.any { it.type == FieldType.Weight.raw }

    /** Null where there is no room for weight and reps. */
    fun picking(kind: ExerciseLogKind): ExerciseDraft? = when {
        kind == this.kind -> this
        kind == ExerciseLogKind.WeightAndReps && !fields.canBecomeWeightAndReps -> null
        else -> copy(
            kind = kind,
            fields = if (kind == ExerciseLogKind.WeightAndReps) fields.asWeightAndReps() else fields.asCustom(),
            tracksSets = tracksSets || kind == ExerciseLogKind.WeightAndReps,
            category = if (categoryFollowsKind) kind.startingCategory?.title.orEmpty() else category,
        )
    }

    fun pickingCategory(category: String) = copy(category = category, categoryFollowsKind = false)

    /** The exercise as it would be saved. What the editor does not show stays as it is. */
    fun applied(to: Exercise): Exercise = to.copy(
        name = name.trim(), category = ExerciseCategory.resolve(category)?.title.orEmpty(), muscles = muscles.main, secondaryMuscles = muscles.secondary,
        tracksSets = tracksSets, sides = sides, offersAssistance = offersAssistance && canOfferAssistance, fields = fields.fields,
    )

    /** The same as an exercise that is not there yet. */
    fun created(orderIndex: Int): Exercise = applied(
        Exercise(
            name = "", orderIndex = orderIndex, category = "", muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = true,
            sides = sides, offersAssistance = false, fields = emptyList(),
        ),
    )

    companion object {
        fun new(name: String = "") = ExerciseDraft(
            name, ExerciseLogKind.WeightAndReps, FieldDrafts.standard, tracksSets = true, ExerciseCategory.Strength.title, categoryFollowsKind = true,
            MuscleSelection(), ExerciseSides.Both, offersAssistance = false,
        )

        fun of(exercise: Exercise) = ExerciseDraft(
            exercise.name, ExerciseLogKind.of(exercise.fields.map { it.type }, exercise.tracksSets), FieldDrafts.of(exercise.fields), exercise.tracksSets,
            ExerciseCategory.resolve(exercise.category)?.title.orEmpty(), categoryFollowsKind = false,
            MuscleSelection(exercise.muscles, exercise.secondaryMuscles), exercise.sides, exercise.offersAssistance,
        )

        /** A new exercise that starts out as another. */
        fun copying(exercise: Exercise) = of(exercise).copy(fields = FieldDrafts.copying(exercise.fields))
    }
}

/** What the user is told about a name. */
object ExerciseNaming {
    const val CATALOG_NAME_HINT =
        "A catalog exercise has this name. Yours is listed next to it, marked User defined. Use the catalog exercise unless you need other muscle groups or fields."

    /** No other own exercise may have it. A catalog exercise of the name does not stand in the way. */
    fun isFree(name: String, exercises: List<Exercise>, except: String? = null): Boolean =
        exercises.none { it.catalogKey == null && it.id != except && it.name.exerciseKey == name.exerciseKey }

    fun isCatalogs(name: String, exercises: List<Exercise>): Boolean = exercises.any { it.catalogKey != null && it.name.exerciseKey == name.exerciseKey }

    /** Said once the name of a trained exercise has changed. */
    fun renameNote(exercise: Exercise, name: String, logged: List<WorkoutWithEntries>): String? {
        val count = logged.count { !it.workout.isTemplate }
        if (count == 0 || name.isBlank() || name.exerciseKey == exercise.name.exerciseKey) return null
        val follows = if (count == 1) "It is renamed with it" else "They are renamed with it"
        return "${countText(count, "workout")} logged this exercise as \"${exercise.name}\". $follows, so its history stays where you can find it."
    }

    /** What happens to them when it is merged into another. */
    fun movedNote(trained: Int): String =
        if (trained == 1) "The 1 workout logged with it moves over and keeps every value." else "The $trained workouts logged with it move over and keep every value."

    /** What happens to the workouts when an exercise is deleted: nothing. */
    fun deletionNote(trained: Int): String = "It leaves your list. " + when (trained) {
        0 -> "It was never logged."
        1 -> "The 1 workout logged with it keeps its values."
        else -> "The $trained workouts logged with it keep their values."
    }
}
