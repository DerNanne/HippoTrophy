package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportResult
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.backup.SetRecord
import io.github.dernanne.hippotrophy.backup.WorkoutRecord
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.exercises.FieldMapping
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
        return BackupImporter(ImportState(listOf(local), emptyList(), emptyList(), emptySet(), emptySet()), setOf("bench"), plan, decide(plan)).run()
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
    fun oneOfMineWithOtherFieldsGainsThem() {
        val mine = exercise("Press", weight, reps)
        val result = import(mine, file(exercise("Press", tempo, reps), LoggedValue("w", "Tempo", "text", text = "slow")))
        // "w" is taken by the weight here, so Tempo gets a key of its own.
        assertEquals(listOf("Weight", "Reps", "Tempo"), result.exercises.single().fields.map { it.label })
        assertEquals(listOf(null, null, "slow"), result.entry.sets.single().values.map { it.text })
        assertEquals(3, result.exercises.single().fields.map { it.key }.toSet().size)
        assertEquals(1, result.summary.exercisesMerged)
    }

    @Test
    fun theUserSaysWhichFieldsAreTheSame() {
        val mine = exercise("Press", weight, reps, Field("t", "Rhythm", "text"))
        val file = file(exercise("Press", tempo, reps), LoggedValue("w", "Tempo", "text", text = "slow"))
        fun imported(vararg destinations: Pair<String, String?>) =
            import(mine, file) { ImportDecisions(mappings = mapOf(it.exercises.single().id to FieldMapping(destinations.toMap()))) }

        val result = imported("w" to "t", "r" to "r")
        assertEquals(mine.fields, result.exercises.single().fields)
        assertEquals(LoggedValue("t", "Rhythm", "text", text = "slow"), result.entry.sets.single().values.last())
        assertEquals(1, result.summary.exercisesMerged)
        // One that does not hold up is none: the tempo is no weight.
        assertEquals(listOf("Weight", "Reps", "Rhythm", "Tempo"), imported("w" to "w", "r" to "r").exercises.single().fields.map { it.label })
    }

    @Test
    fun orItIsAnotherOneUnderAnotherName() {
        val mine = exercise("Press", weight, reps)
        val value = LoggedValue("w", "Tempo", "text", text = "slow")
        val result = import(mine, file(exercise("Press", tempo), value)) { plan ->
            val item = plan.exercises.single()
            assertEquals("Press (2)", plan.suggestedName(item, ImportDecisions()))
            assertTrue(listOf("  ", "press").all { plan.refusal(it, item, ImportDecisions()) != null })
            ImportDecisions(renames = mapOf(item.id to " Slow Press "))
        }
        assertEquals(listOf(mine.fields, listOf(tempo)), result.exercises.map { it.fields })
        assertEquals("Slow Press" to listOf(value), result.entry.name to result.entry.sets.single().values)
        assertEquals(1 to 0, result.summary.exercisesRenamed to result.summary.exercisesAdded)
    }

    @Test
    fun theCatalogsGainsNoField() {
        val catalogs = exercise("Bench", weight, reps, catalogKey = "bench")
        val result = import(catalogs, file(exercise("Bench", weight, reps, Field("f1", "Tempo", "text")), LoggedValue("w", "Weight", "weight", number = 80.0)))
        assertEquals(listOf("Bench" to "bench", "Bench" to null), result.exercises.map { it.name to it.catalogKey })
        assertEquals(catalogs, result.exercises.first())
        assertNull(result.entry.catalogKey)
    }

    @Test
    fun theCatalogsFiledOtherwiseIsTheCatalogsUnlessItIsKept() {
        val catalogs = exercise("Bench", weight, reps, catalogKey = "bench")
        val file = file(exercise("Bench", weight, reps, category = "Mobility"), LoggedValue("w", "Weight", "weight", number = 80.0))
        val matched = import(catalogs, file)
        assertEquals("bench", matched.entry.catalogKey)
        assertEquals(1, matched.summary.exercisesMatchedToCatalog)
        val kept = import(catalogs, file) { ImportDecisions(keepsOwn = setOf(it.openItems().single().id)) }
        assertEquals(listOf("Strength", "Mobility"), kept.exercises.map { it.category })
        assertEquals(kept.exercises.last().id, kept.entry.exerciseId)
        // Said once, and the review does not ask again.
        assertEquals(setOf(kept.exercises.last().id), kept.summary.keptAsOwn)
        assertTrue(matched.summary.keptAsOwn.isEmpty())
    }

    @Test
    fun valuesConvert() {
        fun text(text: String, to: String) = LoggedValue("k", "", "text", text = text).converted(to).number
        assertEquals(510.0, text("8:30", "time"))
        assertEquals(510.0, text("830", "time"))
        assertEquals(12.5, text("12,5 kg", "number"))
        assertNull(text("3 x 8", "number"))
        // A half goes up, as in the iOS app.
        assertEquals(listOf(3.0, 4.0), listOf(2.5, 3.5).map { LoggedValue("k", "", "number", number = it).converted("heartRate").number })
        assertNull(text("slow", "time"))
        assertEquals("8:30", LoggedValue("k", "", "time", number = 510.0).converted("text").text)
    }
}
