package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.ExerciseLogKind
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.exercises.ExercisePreview
import io.github.dernanne.hippotrophy.exercises.FieldChangeImpact
import io.github.dernanne.hippotrophy.exercises.FieldDraft
import io.github.dernanne.hippotrophy.exercises.FieldDrafts
import io.github.dernanne.hippotrophy.exercises.MuscleSelection
import io.github.dernanne.hippotrophy.exercises.customTypes
import io.github.dernanne.hippotrophy.exercises.following
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Instant
import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

fun ownExercise(name: String, vararg fields: Field, tracksSets: Boolean = false, sides: ExerciseSides = ExerciseSides.Both, catalogKey: String? = null) =
    Exercise(name, name, 0, "", emptyList(), emptyList(), tracksSets, sides, false, fields.toList(), catalogKey)

fun workout(id: String, vararg entries: Entry, isTemplate: Boolean = false) = WorkoutWithEntries(
    Workout(id, id, Instant.EPOCH, "", isTemplate = isTemplate), entries.mapIndexed { index, entry -> entry.copy(id = "$id-$index", workoutId = id, orderIndex = index) },
)

fun Exercise.logged(vararg sets: List<LoggedValue>) =
    Entry(workoutId = "", orderIndex = 0, exerciseId = id, name = name, catalogKey = catalogKey, sets = sets.mapIndexed { index, values -> LoggedSet(number = index + 1, values = values) })

fun Field.number(number: Double?) = LoggedValue(key, label, type, number = number)
fun Field.text(text: String?) = LoggedValue(key, label, type, text = text)

/** What the editor for own exercises offers, says and does. */
class EditExerciseTest {
    private val distance = Field("f_00000001", "Distance", "number")
    private val pace = Field("f_00000002", "Pace", "text")
    private val run = ownExercise("Fox Run", distance, pace)

    private fun ExerciseDraft.changing(key: String, change: (FieldDraft) -> FieldDraft) = copy(fields = fields.updating(change(fields.all.first { it.key == key })))

    // The fields

    @Test
    fun anExerciseOpensAsWhatItIs() {
        assertEquals(ExerciseLogKind.WeightAndReps, ExerciseLogKind.of(listOf("reps", "text", "weight"), tracksSets = true))
        assertEquals(ExerciseLogKind.Custom, ExerciseLogKind.of(listOf("reps", "weight"), tracksSets = false))
        assertEquals(ExerciseLogKind.Custom, ExerciseLogKind.of(listOf("reps"), tracksSets = true))
    }

    @Test
    fun aFieldAddedHereGoesAndAStoredOneIsMarked() {
        val drafts = FieldDrafts.of(run.fields).adding(FieldType.Time)
        val added = drafts.all.last()
        assertEquals(run.fields.map { it.key }, drafts.removing(added.key).all.map { it.key })
        val marked = drafts.removing(added.key).removing(distance.key)
        assertEquals(listOf(true, false), marked.all.map { it.isRemoved })
        assertEquals(listOf(pace), marked.fields)
        assertEquals(run.fields, marked.removing(distance.key).fields)
    }

    @Test
    fun aNewKeyIsNeverOneThatIsThere() {
        val drawn = ArrayDeque(listOf(distance.key, pace.key, "f_00000003"))
        val drafts = FieldDrafts.of(run.fields).removing(distance.key).adding(FieldType.Number) { drawn.removeFirst() }
        assertEquals("f_00000003", drafts.all.last().key)
        assertTrue(FieldDrafts().adding(FieldType.Text).all.single().key.matches(Regex("f_[0-9a-f]{8}")))
    }

    @Test
    fun weightAndRepsLeadAndAreHadOnce() {
        val drafts = FieldDrafts.of(run.fields).adding(FieldType.Reps).adding(FieldType.Weight).adding(FieldType.Weight)
        assertEquals(listOf("Weight", "Reps", "Distance", "Pace"), drafts.inSetOrder.map { it.label })
        assertEquals(customTypes, drafts.addable(ExerciseLogKind.Custom))
        assertEquals(listOf(FieldType.Weight, FieldType.Reps) + customTypes, FieldDrafts().addable(ExerciseLogKind.Custom))
        assertEquals(customTypes, FieldDrafts().addable(ExerciseLogKind.WeightAndReps))
    }

    @Test
    fun aStoredStandardFieldThatWasRemovedComesBack() {
        val stored = FieldDrafts.of(Exercise.standardFields).removing("weight")
        assertEquals(FieldDrafts.of(Exercise.standardFields), stored.adding(FieldType.Weight))
        assertEquals(FieldDrafts.of(Exercise.standardFields), stored.asWeightAndReps())
    }

    @Test
    fun aStandardFieldLeavesAKeyThatIsTakenAlone() {
        val odd = FieldDrafts.of(listOf(Field("weight", "Ballast", "text"))).adding(FieldType.Weight) { "f_0000000a" }
        assertEquals(listOf("weight" to "text", "f_0000000a" to "weight"), odd.all.map { it.key to it.type })
    }

    @Test
    fun sixFieldsAreTheMost() {
        val full = (1..6).fold(FieldDrafts()) { drafts, _ -> drafts.adding(FieldType.Text) }
        assertTrue(full.isFull)
        assertEquals(full, full.adding(FieldType.Text))
        assertFalse(full.canBecomeWeightAndReps)
        assertEquals(full, full.asWeightAndReps())
        // Nor does one that was removed come back into a full exercise.
        val stored = FieldDrafts.of(full.fields)
        val refilled = stored.removing(stored.all[0].key).adding(FieldType.Number)
        assertEquals(refilled, refilled.removing(stored.all[0].key))
    }

    @Test
    fun customStartsWithoutTheStandardFieldsUnlessTheyAreStored() {
        val new = ExerciseDraft.new("Fox Run")
        assertEquals("Strength" to true, new.category to new.canSave)
        val custom = new.picking(ExerciseLogKind.Custom)!!
        assertTrue(custom.fields.all.isEmpty())
        assertEquals("" to false, custom.category to custom.canSave)
        assertEquals(new, custom.copy(tracksSets = false).picking(ExerciseLogKind.WeightAndReps))
        assertEquals("Cardio", custom.pickingCategory("Cardio").picking(ExerciseLogKind.WeightAndReps)!!.category)
        val stored = ExerciseDraft.of(ownExercise("Squat", *Exercise.standardFields.toTypedArray(), tracksSets = true))
        assertEquals(stored.fields, stored.picking(ExerciseLogKind.Custom)!!.fields)
        assertNull(stored.copy(kind = ExerciseLogKind.Custom, fields = (1..5).fold(FieldDrafts()) { drafts, _ -> drafts.adding(FieldType.Text) }).picking(ExerciseLogKind.WeightAndReps))
    }

    @Test
    fun aFieldNeedsATitle() {
        val draft = ExerciseDraft.of(run)
        assertTrue(draft.canSave)
        assertFalse(draft.changing(pace.key) { it.copy(label = " ") }.canSave)
        assertTrue(draft.changing(pace.key) { it.copy(label = " ") }.let { it.copy(fields = it.fields.removing(pace.key)) }.canSave)
        assertFalse(draft.copy(name = " ").canSave)
    }

    @Test
    fun whatTheEditorDoesNotShowStaysAsItIs() {
        val stored = run.copy(orderIndex = 7, restSeconds = 90, sides = ExerciseSides.Either, offersAssistance = false)
        assertEquals(stored, ExerciseDraft.of(stored).applied(stored))
        assertEquals("Fox Trail", ExerciseDraft.of(stored).copy(name = " Fox Trail ").applied(stored).name)
        // Help stands in for a weight, so there is none without.
        assertFalse(ExerciseDraft.of(stored).copy(offersAssistance = true, tracksSets = true).applied(stored).offersAssistance)
    }

    @Test
    fun aCopyHasTheFieldsUnderKeysOfItsOwn() {
        val copy = ExerciseDraft.copying(ownExercise("Loaded Carry", *Exercise.standardFields.toTypedArray(), distance, tracksSets = true, catalogKey = "loaded-carry")).created(3)
        assertNull(copy.catalogKey)
        assertEquals(listOf("Weight", "Reps", "Distance"), copy.fields.map { it.label })
        assertEquals(listOf("weight", "reps"), copy.fields.take(2).map { it.key })
        assertTrue(copy.fields[2].key != distance.key)
    }

    @Test
    fun aMuscleIsMainOrSecondaryNeverBoth() {
        val (main, secondary) = MuscleSelection.Level.Main to MuscleSelection.Level.Secondary
        val picked = MuscleSelection().toggling(MuscleGroup.Core, main).toggling(MuscleGroup.Back, main).toggling(MuscleGroup.Core, secondary)
        assertEquals(MuscleSelection(listOf("back"), listOf("core")), picked)
        assertEquals(MuscleSelection(listOf("back")), picked.toggling(MuscleGroup.Core, secondary))
        assertTrue(MuscleSelection().isMissing("Strength"))
        assertFalse(MuscleSelection().isMissing("Cardio") || picked.isMissing("Strength"))
    }

    @Test
    fun thePreviewShowsWhatASetLooksLike() {
        val fields = FieldDrafts.standard.adding(FieldType.Time).all
        val rows = ExercisePreview(fields, tracksSets = true, WeightUnit.Kilograms).rows
        assertEquals(listOf(1, 2, 3), rows.map { it.number })
        assertEquals(listOf(ExercisePreview.Cell(null, "75 kg"), ExercisePreview.Cell(null, "10 reps"), ExercisePreview.Cell("Duration", "1:15")), rows.last().cells)
        assertEquals(listOf(null), ExercisePreview(fields, tracksSets = false, WeightUnit.Kilograms).rows.map { it.number })
        assertTrue(ExercisePreview(emptyList(), tracksSets = true, WeightUnit.Kilograms).rows.isEmpty())
    }

    @Test
    fun onlyOwnExercisesCompeteForAName() {
        val all = listOf(run, ownExercise("Heron Curl", catalogKey = "heron-curl"))
        assertFalse(ExerciseNaming.isFree(" fox run", all))
        assertTrue(ExerciseNaming.isFree("fox run", all, except = run.id) && ExerciseNaming.isFree("Heron Curl", all))
        assertTrue(ExerciseNaming.isCatalogs("heron curl", all))
        assertFalse(ExerciseNaming.isCatalogs("Fox Run", all))
    }

    @Test
    fun aRenameSaysHowManyWorkoutsComeAlong() {
        val logged = listOf(workout("a", run.logged(listOf(distance.number(5.0)))), workout("t", run.logged(), isTemplate = true))
        assertEquals(
            "1 workout logged this exercise as \"Fox Run\". It is renamed with it, so its history stays where you can find it.", ExerciseNaming.renameNote(run, "Fox Trail", logged),
        )
        assertNull(ExerciseNaming.renameNote(run, "fox run ", logged))
        assertNull(ExerciseNaming.renameNote(run, "Fox Trail", logged.drop(1)))
    }

    // What it does to the workouts

    private val logged = listOf(
        workout("a", run.logged(listOf(distance.number(5.0), pace.text("6:10"))), run.logged(listOf(distance.number(2.5), pace.text("easy")))),
        workout("b", run.logged(listOf(distance.number(null), pace.text("5")))),
        workout("t", run.logged(listOf(distance.number(10.0), pace.text(null))), isTemplate = true),
    )

    private fun impact(draft: ExerciseDraft) = FieldChangeImpact(run, draft, logged)

    private fun values(draft: ExerciseDraft) = logged.flatMap { it.following(run, draft.applied(run)).entries }.flatMap { it.sets }.map { it.values }

    @Test
    fun aTitleAndAnOrderCostNothing() {
        val draft = ExerciseDraft.of(run).changing(distance.key) { it.copy(label = "Kilometres") }
        assertTrue(impact(draft).lines.isEmpty())
        assertEquals(listOf(5.0, 2.5, null, 10.0), values(draft).map { it[0].number })
        assertTrue(values(draft).all { it[0].label == "Kilometres" })
    }

    @Test
    fun aRemovedFieldSaysWhatGoesWithIt() {
        val draft = ExerciseDraft.of(run).let { it.copy(fields = it.fields.removing(distance.key)) }
        assertEquals(listOf(FieldChangeImpact.Line(distance.key, "Distance", "Will be deleted, and with it 3 logged values in 1 workout and 1 template.", 3)), impact(draft).lines)
        assertEquals(listOf(listOf("6:10"), listOf("easy"), listOf("5"), listOf(null)), values(draft).map { set -> set.map { it.text } })
        val never = FieldChangeImpact(run, draft, emptyList())
        assertEquals("Distance: Will be deleted. Nothing logged it yet." to false, never.message to never.losesData)
    }

    @Test
    fun aChangedKindConvertsWhatItCanRead() {
        val toText = ExerciseDraft.of(run).changing(distance.key) { it.copy(type = "text") }
        assertEquals("Number → Text. 3 logged values converted." to false, impact(toText)[distance.key]!!.text to impact(toText).losesData)
        assertEquals(listOf("5", "2.5", null, "10"), values(toText).map { it[0].text })
        val toNumber = ExerciseDraft.of(run).changing(pace.key) { it.copy(type = "number") }
        assertEquals("Text → Number. 3 logged values converted, 2 of them cannot be read and will be cleared.", impact(toNumber)[pace.key]!!.text)
        assertEquals(listOf(null, null, 5.0, null), values(toNumber).map { it[1].number })
    }

    @Test
    fun aNewFieldArrivesEmptyAndTakesInWhatWasLoggedUnderItsTitle() {
        val mood = Field("f1", "Mood", "text")
        val stray = listOf(workout("a", run.logged(listOf(distance.number(5.0), pace.text("6:10"), mood.text("fine")))), workout("b", run.logged(listOf(distance.number(4.0)))))
        val draft = ExerciseDraft.of(run).let { it.copy(fields = it.fields.adding(FieldType.Text) { "f_00000003" }) }.changing("f_00000003") { it.copy(label = "Mood") }
        assertEquals("New. Takes in 1 value logged under this title. Added empty to 1 logged workout — nothing was measured there.", FieldChangeImpact(run, draft, stray).lines.single().text)
        assertEquals("New field.", FieldChangeImpact(run, draft, logged.drop(2)).lines.single().text)
        val after = stray.map { it.following(run, draft.applied(run)).entries.single().sets.single().values }
        assertEquals(listOf("fine", null), after.map { it[2].text })
        assertEquals(listOf(3, 3), after.map { it.size })
    }

    @Test
    fun aRemovedWeightTakesTheHelpAlong() {
        val dips = ownExercise("Otter Dips", *Exercise.standardFields.toTypedArray(), tracksSets = true)
        val assisted = workout("a", dips.logged(listOf(LoggedValue("weight", "Assist", "assistance", number = 20.0), dips.fields[1].number(8.0))).copy(assistance = Assistance.Machine))
        val same = assisted.following(dips, ExerciseDraft.of(dips).applied(dips))
        assertEquals(assisted, same)
        val draft = ExerciseDraft.of(dips).picking(ExerciseLogKind.Custom)!!.let { it.copy(fields = it.fields.removing("weight")) }
        assertEquals(1, FieldChangeImpact(dips, draft, listOf(assisted)).lines.sumOf { it.lost })
        assertEquals(listOf("reps"), assisted.following(dips, draft.applied(dips)).entries.single().sets.single().values.map { it.key })
    }

    @Test
    fun withoutSetsEachSetIsAnEntryOfItsOwn() {
        val hold = ownExercise("Heron Hold", distance, tracksSets = true)
        val other = ownExercise("Fox Run", pace)
        val pair = workout(
            "a", hold.logged(listOf(distance.number(1.0)), listOf(distance.number(2.0)), listOf(distance.number(3.0))).copy(supersetId = "s", notes = "slow", mode = UnilateralMode.OneSided),
            other.logged(listOf(pace.text("easy"))).copy(supersetId = "s"),
        ).let { it.copy(entries = it.entries.map { entry -> entry.copy(sets = entry.sets.map { set -> set.copy(supersetPosition = 1, sideOrder = 1) }) }) }
        val template = workout("t", hold.logged(listOf(distance.number(1.0))), isTemplate = true)
        val draft = ExerciseDraft.of(hold).copy(tracksSets = false)
        assertEquals("No sets: 1 workout holds several sets of this exercise. Each set becomes an entry of its own, in the same order.", FieldChangeImpact(hold, draft, listOf(pair, template)).message)

        val split = pair.following(hold, draft.applied(hold)).sortedEntries
        assertEquals(listOf(0, 1, 2, 3), split.map { it.orderIndex })
        assertEquals(listOf(1.0, 2.0, 3.0, null), split.map { it.sets.single().values.single().number })
        assertEquals(listOf("slow", "", "", ""), split.map { it.notes })
        assertEquals(List(3) { UnilateralMode.OneSided }, split.take(3).map { it.mode })
        assertTrue(split.all { it.supersetId == null && it.sets.single().supersetPosition == null && it.sets.single().number == 1 })
        assertEquals(4, split.map { it.id }.toSet().size)
        assertEquals(pair.entries[0].id, split[0].id)
        assertEquals(template, template.following(hold, draft.applied(hold)))
    }

    /** Whatever is changed: as much is gone afterwards as was said before, and what changes its kind was announced. */
    @Test
    fun nothingIsLostWithoutHavingBeenSaid() {
        var losses = 0
        repeat(3000) { seed ->
            val random = Random(seed)
            fun title() = listOf("Distance", "Pace", "Mood", "Level").random(random)
            fun kind() = customTypes.random(random).raw
            fun key() = listOf("f1", "f2", "f_00000001", "f_00000002", "f_00000003").random(random)
            val fields = (List(random.nextInt(1, 4)) { Field(key(), title(), kind()) } + Exercise.standardFields.filter { random.nextInt(3) == 0 }).distinctBy { it.key }
            val exercise = ownExercise("Fox Run", *fields.toTypedArray(), tracksSets = true)
            fun value(): LoggedValue {
                val field = if (random.nextInt(4) > 0) fields.random(random) else Field(key(), title(), kind())
                // Some were logged before the field had its title.
                val label = if (random.nextInt(5) == 0) title() else field.label
                return if (field.type == "text") LoggedValue(field.key, label, field.type, text = listOf("12", "easy", "1:30", "", "3 of 4").random(random))
                else LoggedValue(field.key, label, field.type, number = listOf(null, 7.0, 90.0, 142.0).random(random))
            }
            val workouts = List(3) { index ->
                workout("$index", exercise.logged(*Array(random.nextInt(1, 4)) { List(random.nextInt(1, 5)) { value() }.distinctBy { it.key } }), isTemplate = index == 2)
            }
            var draft = ExerciseDraft.of(exercise).copy(kind = ExerciseLogKind.Custom, tracksSets = random.nextBoolean())
            repeat(random.nextInt(1, 5)) {
                val field = draft.fields.all.randomOrNull(random)
                draft = when (random.nextInt(4)) {
                    0 -> draft.copy(fields = draft.fields.adding(customTypes.random(random)))
                    1 -> if (field == null) draft else draft.copy(fields = draft.fields.removing(field.key))
                    2 -> if (field == null || field.isStandard) draft else draft.changing(field.key) { it.copy(label = title()) }
                    else -> if (field == null || field.isStandard) draft else draft.changing(field.key) { it.copy(type = kind()) }
                }
            }
            val impact = FieldChangeImpact(exercise, draft, workouts)
            fun filled(of: List<WorkoutWithEntries>) = of.flatMap { it.entries }.flatMap { it.sets }.flatMap { it.values }.filter { !it.isEmpty }
            val after = workouts.map { it.following(exercise, draft.applied(exercise)) }
            assertEquals("Seed $seed", filled(workouts).size - filled(after).size, impact.lines.sumOf { it.lost })
            losses += impact.lines.sumOf { it.lost }
            if (impact.lines.none { "→" in it.text || it.lost > 0 }) {
                assertEquals("Seed $seed", filled(workouts).map { listOf(it.type, it.text, it.number) }.sortedBy { "$it" }, filled(after).map { listOf(it.type, it.text, it.number) }.sortedBy { "$it" })
            }
        }
        assertTrue("The edits lose something now and then.", losses > 1000)
    }
}
