package io.github.dernanne.hippotrophy.catalog

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** An exercise the app ships with, from the iOS app's `Catalog.json`. */
@Serializable
data class CatalogExercise(
    /** Never changes, whatever the exercise is called. */
    val key: String,
    val name: String,
    val muscleGroupNames: List<String>,
    val secondaryMuscleGroupNames: List<String> = emptyList(),
    val sides: String = ExerciseSides.Both.raw,
    val offersAssistance: Boolean = false,
    /** The two-sided exercise this is the one-sided one of. */
    val unilateralOf: String? = null,
    val category: String? = null,
    val fields: List<Field>? = null,
    val tracksSets: Boolean? = null,
) {
    fun exercise(orderIndex: Int) = settle(
        Exercise(
            name = name, orderIndex = orderIndex, category = category ?: ExerciseCategory.Strength.title,
            muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = tracksSets ?: true,
            sides = ExerciseSides.Both, offersAssistance = false, fields = fields ?: Exercise.standardFields,
        ),
    )

    /** The exercise with what the catalog says of it. */
    fun settle(exercise: Exercise) = exercise.copy(
        catalogKey = key, name = name, muscles = muscleGroupNames, secondaryMuscles = secondaryMuscleGroupNames,
        sides = ExerciseSides.of(sides), offersAssistance = offersAssistance,
    )
}

class Catalog(val exercises: List<CatalogExercise>) {
    val byKey: Map<String, CatalogExercise> = exercises.associateBy { it.key }

    companion object {
        @Serializable
        private data class File(val exercises: List<CatalogExercise>)

        private val json = Json { ignoreUnknownKeys = true }

        fun read(text: String) = Catalog(json.decodeFromString<File>(text).exercises)
    }
}
