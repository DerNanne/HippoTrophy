package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.exerciseKey

/** One choice in the muscle menu; [muscle] is null for the exercises filed under none. An exercise counts under its main muscles. */
data class MuscleFilter(val muscle: MuscleGroup?) {
    val title: String get() = muscle?.name ?: "No Muscle Group"

    val stored: String get() = muscle?.raw ?: UNFILED

    fun includes(exercise: Exercise): Boolean = if (muscle == null) exercise.muscles.isEmpty() else muscle.raw in exercise.muscles

    companion object {
        private const val UNFILED = "none"

        val all = MuscleGroup.entries.map(::MuscleFilter) + MuscleFilter(null)

        fun of(stored: String?): MuscleFilter? = all.find { it.stored == stored }
    }
}

/** One category chip; [category] is null for the exercises in none. */
data class CategoryFilter(val category: ExerciseCategory?) {
    val title: String get() = category?.title ?: "No Category"

    companion object {
        val all = ExerciseCategory.entries.map(::CategoryFilter) + CategoryFilter(null)

        fun of(exercise: Exercise) = CategoryFilter(ExerciseCategory.resolve(exercise.category))
    }
}

/** What the exercise list is narrowed to, all at once. The rules are those of `ExerciseFilter.swift`. */
data class ExerciseFilter(
    val query: String = "", val category: CategoryFilter? = null, val muscle: MuscleFilter? = null, val onlyOwn: Boolean = false,
) {
    val isNarrowed: Boolean get() = query.isNotBlank() || category != null || muscle != null || onlyOwn

    fun apply(exercises: List<Exercise>): List<Exercise> = exercises.filter {
        it.name.contains(query.trim(), ignoreCase = true) && (category == null || CategoryFilter.of(it) == category) &&
            muscle?.includes(it) != false && (!onlyOwn || it.catalogKey == null)
    }.sortedBy { it.name.exerciseKey }

    /** With no own exercise it could only lead to nothing, but once on it has to be there to be turned off. */
    fun offersOnlyOwn(exercises: List<Exercise>): Boolean = onlyOwn || exercises.any { it.catalogKey == null }

    /** Those an exercise is in, and the one picked, so that it does not vanish from under the finger. */
    fun categories(exercises: List<Exercise>): List<CategoryFilter> {
        val used = exercises.filter { !onlyOwn || it.catalogKey == null }.map(CategoryFilter::of).toSet()
        return CategoryFilter.all.filter { it in used || it == category }
    }

    /** The search as the name of a new exercise, unless there is one of that name, shown or not. */
    fun newName(exercises: List<Exercise>): String? =
        query.trim().takeIf { name -> name.isNotEmpty() && exercises.none { it.name.exerciseKey == name.exerciseKey } }
}
