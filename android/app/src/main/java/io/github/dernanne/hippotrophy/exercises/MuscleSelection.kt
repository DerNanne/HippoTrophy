package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.MuscleGroup
import kotlinx.serialization.Serializable

/**
 * The muscles picked for an exercise, by their raw values and in the order they
 * were picked. One is main or secondary or neither, never both. The rules are
 * those of `MuscleSelection.swift`.
 */
@Serializable
data class MuscleSelection(val main: List<String> = emptyList(), val secondary: List<String> = emptyList()) {
    enum class Level { Main, Secondary }

    fun level(muscle: MuscleGroup): Level? = when (muscle.raw) {
        in main -> Level.Main
        in secondary -> Level.Secondary
        else -> null
    }

    /** Picking the level it has takes it out. */
    fun toggling(muscle: MuscleGroup, level: Level): MuscleSelection {
        val without = MuscleSelection(main - muscle.raw, secondary - muscle.raw)
        return when (level.takeIf { it != level(muscle) }) {
            Level.Main -> without.copy(main = without.main + muscle.raw)
            Level.Secondary -> without.copy(secondary = without.secondary + muscle.raw)
            null -> without
        }
    }

    /** Whether saving asks first: a strength exercise is what the muscle views count, and one filed under nothing is missing there. */
    fun isMissing(category: String): Boolean = main.isEmpty() && secondary.isEmpty() && ExerciseCategory.resolve(category) == ExerciseCategory.Strength
}
