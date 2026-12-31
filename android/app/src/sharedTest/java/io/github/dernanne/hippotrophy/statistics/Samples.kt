package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

fun exercise(name: String, main: List<String> = emptyList(), secondary: List<String> = emptyList(), category: String = "Strength") = Exercise(
    name = name, orderIndex = 0, category = category, muscles = main, secondaryMuscles = secondary, tracksSets = true, sides = ExerciseSides.Both,
    offersAssistance = false, fields = Exercise.standardFields,
)

fun set(number: Int, kg: Double, reps: Int) = LoggedSet(
    number = number, values = listOf(LoggedValue("weight", "Weight", "weight", number = kg), LoggedValue("reps", "Reps", "reps", number = reps.toDouble())),
)

/** With as many sets of each exercise. */
fun workout(at: Instant, vararg exercises: Pair<Exercise, Int>, kg: Double = 50.0): WorkoutWithEntries {
    val workout = Workout(name = "Workout", date = at, notes = "")
    return WorkoutWithEntries(workout, exercises.mapIndexed { index, (exercise, sets) ->
        Entry(
            workoutId = workout.id, orderIndex = index, exerciseId = exercise.id, name = exercise.name, catalogKey = exercise.catalogKey,
            sets = (1..sets).map { set(it, kg, 5 + (index + it) % 6) },
        )
    })
}

/** Years of training, up to [until]: about four workouts a week of six exercises with four sets each, the same on every run. */
fun manyWorkouts(count: Int, exercises: List<Exercise>, until: LocalDate, zone: ZoneId): List<WorkoutWithEntries> {
    val strength = exercises.filter { it.isPlainSetsAndReps && it.muscles.isNotEmpty() }
    return (0 until count).map { ago ->
        val picked = (0 until 6).map { strength[(ago % 4 * 6 + it) % strength.size] to 4 }.toTypedArray()
        workout(until.minusDays(ago * 7L / 4).atTime(LocalTime.of(18, 0)).atZone(zone).toInstant(), *picked, kg = 40 + (count - ago) * 0.05)
    }
}
