package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportResult
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.backup.Resolution
import io.github.dernanne.hippotrophy.backup.SetRecord
import io.github.dernanne.hippotrophy.backup.WorkoutRecord
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.converted
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ImportDecisionsTest {
    private fun exercise(name: String, vararg fields: Field, category: String = "Strength", catalogKey: String? = null) = Exercise(
        name = name, orderIndex = 0, category = category, muscles = listOf("chest"), secondaryMuscles = emptyList(), tracksSets = true,
        sides = ExerciseSides.Both, offersAssistance = false, fields = fields.toList(), catalogKey = catalogKey,
    )

    private val weight = Field("w", "Weight", "weight")
    private val reps = Field("r", "Reps", "reps")
    private val tempo = Field("w", "Tempo", "text")

    private fun file(exercise: Exercise, vararg values: LoggedValue) = BackupFile(
        BackupFile.FORMAT, Instant.EPOCH, listOf(exercise.record()),
        listOf(
            WorkoutRecord(
                "a", "Day", Instant.EPOCH, "",
                exercises = listOf(
                    EntryRecord(
                        exercise.name, exercise.catalogKey, "", "", "bilateral", "unassisted", "levels",
                        sets = listOf(SetRecord("both", effort = 7.0, done = true, values = values.toList())),
                    ),
                ),
            ),
        ),
    )

    private fun import(local: Exercise, file: BackupFile, decide: (ImportPlan) -> ImportDecisions = { ImportDecisions() }): ImportResult {
        val plan = ImportPlan.of(file, listOf(local), emptySet(), emptySet(), setOf("bench"))
        return BackupImporter(ImportState(listOf(local), emptyList(), emptyList(), emptySet(), emptySet()), plan, decide(plan)).run()
    }

    private val ImportResult.entry get() = workouts.single().entries.single()

    @Test
    fun aFieldIsFoundByItsTitle() {
        val mine = exercise("Press", Field("a", "Weight", "weight"), Field("b", "Reps", "reps"))
        val result = import(mine, file(exercise("press ", weight, reps), LoggedValue("w", "Weight", "weight", number = 80.0)))
        assertEquals(mine.id, result.entry.exerciseId)
        assertEquals("Press", result.entry.name)
        val set = result.entry.sets.single()
        assertEquals(listOf(LoggedValue("a", "Weight", "weight", number = 80.0), LoggedValue("b", "Reps", "reps")), set.values)
        assertNull("The levels scale has no 7.", set.effort)
    }

    @Test
    fun aDifferenceKeepsMineUnlessTheFileIsTaken() {
        val mine = exercise("Press", weight, reps)
        val file = file(exercise("Press", weight, reps, category = "Mobility"))
        assertEquals("Strength", import(mine, file).exercises.single().category)
        val taken = import(mine, file) { plan ->
            val outcome = plan.exercises.single().outcome as ImportPlan.Outcome.Review
            ImportDecisions(fromFile = mapOf(plan.exercises.single().id to outcome.differences.toSet()))
        }
        assertEquals("Mobility", taken.exercises.single().category)
        assertEquals(1, taken.summary.exercisesUpdated)
    }

    @Test
    fun aSkippedConflictLeavesTheValuesAsLogged() {
        val mine = exercise("Press", weight, reps)
        val value = LoggedValue("w", "Tempo", "text", text = "slow")
        val result = import(mine, file(exercise("Press", tempo), value))
        assertEquals(listOf(mine), result.exercises)
        assertEquals(listOf(value), result.entry.sets.single().values)
        assertEquals(1, result.summary.exercisesSkipped)
    }

    @Test
    fun aMergedConflictBringsItsFields() {
        val mine = exercise("Press", weight, reps)
        val result = import(mine, file(exercise("Press", tempo, reps), LoggedValue("w", "Tempo", "text", text = "slow"))) {
            ImportDecisions(conflicts = mapOf(it.exercises.single().id to Resolution.Merge))
        }
        // "w" is taken by the weight here, so Tempo gets a key of its own.
        assertEquals(listOf("Weight", "Reps", "Tempo"), result.exercises.single().fields.map { it.label })
        assertEquals(listOf(null, null, "slow"), result.entry.sets.single().values.map { it.text })
        assertEquals(3, result.exercises.single().fields.map { it.key }.toSet().size)
    }

    @Test
    fun aRenamedConflictIsAnExerciseOfItsOwn() {
        val catalogs = exercise("Bench", weight, reps, catalogKey = "bench")
        val file = file(exercise("Bench", tempo))
        val result = import(catalogs, file) { plan ->
            val item = plan.exercises.single()
            assertEquals("Bench (Mine)", plan.suggestedName(item, ImportDecisions()))
            assertTrue(plan.refusal("  ", item, ImportDecisions()) != null)
            ImportDecisions(conflicts = mapOf(item.id to Resolution.Rename("Bench (Mine)")))
        }
        assertEquals(listOf("Bench", "Bench (Mine)"), result.exercises.map { it.name })
        assertEquals("Bench (Mine)", result.entry.name)
    }

    @Test
    fun valuesConvert() {
        fun text(text: String, to: String) = LoggedValue("k", "", "text", text = text).converted(to).number
        assertEquals(510.0, text("8:30", "time"))
        assertEquals(510.0, text("830", "time"))
        assertEquals(12.5, text("12,5 kg", "number"))
        assertNull(text("3 x 8", "number"))
        assertNull(text("slow", "time"))
        assertEquals("8:30", LoggedValue("k", "", "time", number = 510.0).converted("text").text)
    }
}
