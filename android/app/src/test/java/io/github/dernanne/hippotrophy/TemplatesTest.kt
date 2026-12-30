package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.PlannedDay
import io.github.dernanne.hippotrophy.training.TemplateShelf
import io.github.dernanne.hippotrophy.training.canBeKeptAsTemplate
import io.github.dernanne.hippotrophy.training.planSummary
import io.github.dernanne.hippotrophy.training.templateCopy
import io.github.dernanne.hippotrophy.training.templateName
import io.github.dernanne.hippotrophy.training.trainingCopy
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.Locale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of the iOS app's `TemplateShelfTests` and `PlannedWorkoutsTests`. */
class TemplatesTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private fun day(month: Int, day: Int): Instant = LocalDate.of(2026, month, day).atStartOfDay(zone).toInstant()

    private fun template(name: String, order: Int, plannedFor: Instant? = null, deletedAt: Instant? = null) = Workout(
        id = name, name = name, date = Instant.EPOCH, notes = "", isTemplate = true, templateOrder = order, plannedFor = plannedFor, deletedAt = deletedAt,
    )

    /** What is stored once the changes are. */
    private fun List<Workout>.with(changes: List<Workout>, gone: List<String> = emptyList()) =
        (associateBy { it.id } + changes.associateBy { it.id } - gone.toSet()).values.toList()

    private fun List<Workout>.names() = TemplateShelf(this).templates.map { it.name }
    private fun List<Workout>.orders() = TemplateShelf(this).templates.map { it.templateOrder }

    private val abc = listOf(template("A", 0), template("B", 1), template("C", 2))

    @Test
    fun plannedWorkoutsStandFirstByTheirDay() {
        val shelf = TemplateShelf(
            listOf(
                template("A", 0), template("Friday", 1, day(10, 30)), template("B", 2), template("Monday", 3, day(10, 26)),
                template("Monday too", 4, day(10, 26)), template("Old", 0, deletedAt = day(10, 1)), Workout(name = "Trained", date = Instant.now(), notes = ""),
            ),
        )
        assertEquals(listOf("Monday", "Monday too", "Friday", "A", "B"), shelf.templates.map { it.name })
        assertEquals(listOf("Old"), shelf.deleted.map { it.name })
    }

    @Test
    fun aNewOneStandsFirstAndACopyBehindItsOriginal() {
        val new = abc.with(TemplateShelf(abc).placingFirst(template("New", 0)))
        assertEquals(listOf("New", "A", "B", "C"), new.names())
        assertEquals(listOf(0, 1, 2, 3), new.orders())
        assertEquals(listOf("A", "A Copy", "B", "C"), abc.with(TemplateShelf(abc).placing(template("A Copy", 0), after = "A")).names())
    }

    @Test
    fun onlyTemplatesKeptForGoodArePutInOrder() {
        val ordered = abc.with(TemplateShelf(abc).ordering(listOf("C", "A", "B")))
        assertEquals(listOf("C", "A", "B"), ordered.names())
        assertEquals(listOf(0, 1, 2), ordered.orders())
        assertTrue(TemplateShelf(abc).ordering(listOf("A", "B", "C")).isEmpty())
        val withPlanned = abc + template("Monday", 0, day(10, 26))
        assertEquals(listOf("Monday", "B", "A", "C"), withPlanned.with(TemplateShelf(withPlanned).ordering(listOf("B", "Monday", "A", "C"))).names())
    }

    @Test
    fun oneThatCameWhileAnotherWasDraggedStaysInFront() {
        assertEquals(listOf("A", "C", "B"), abc.with(TemplateShelf(abc).ordering(listOf("C", "B", "gone"))).names())
    }

    @Test
    fun aDeletedOneLeavesNoGapAndComesBackFirst() {
        val deleted = abc.with(TemplateShelf(abc).deleting("B", day(10, 27)))
        assertEquals(listOf("A", "C"), deleted.names())
        assertEquals(listOf(0, 1), deleted.orders())
        assertEquals(listOf("B", "A", "C"), deleted.with(TemplateShelf(deleted).restoring("B", LocalDate.of(2026, 10, 28), zone)).names())
    }

    @Test
    fun aRestoredPlannedWorkoutIsTodaysUnlessItsDayIsStillToCome() {
        val stored = listOf(template("Over", 0, day(9, 1), day(9, 8)), template("To come", 0, day(10, 30), day(10, 26)))
        val today = LocalDate.of(2026, 10, 27)
        assertEquals(day(10, 27), TemplateShelf(stored).restoring("Over", today, zone).single().plannedFor)
        assertEquals(day(10, 30), TemplateShelf(stored).restoring("To come", today, zone).single().plannedFor)
    }

    /** The cases every version of the app has to agree on. */
    @Test
    fun plannedWorkoutsExpireAsTheIosAppSays() {
        val cases = Json.parseToJsonElement(File(System.getProperty("repository")!!, "export/planned-expiry.json").readText()).jsonArray.map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        cases.forEach { case ->
            fun date(key: String) = LocalDate.parse(case.getValue(key).jsonPrimitive.content)
            val expected = case["deletedAt"]?.let { Instant.parse(it.jsonPrimitive.content) }
            val planned = template("P", 0, date("plannedFor").atStartOfDay(zone).toInstant())
            val result = TemplateShelf(listOf(planned)).tidyUp(date("today"), zone)
            assertEquals("$case", expected, result.changed.singleOrNull()?.deletedAt)
        }
    }

    @Test
    fun whatHasHadItsTimeGoesForGood() {
        val stored = abc + listOf(
            template("Week over", 3, day(10, 20)), template("Long over", 4, day(6, 1)), template("Deleted", 5, deletedAt = day(7, 1)), template("Lately", 6, deletedAt = day(10, 1)),
        )
        val result = TemplateShelf(stored).tidyUp(LocalDate.of(2026, 10, 27), zone)
        assertEquals(setOf("Long over", "Deleted"), result.gone.toSet())
        val left = stored.with(result.changed, result.gone)
        assertEquals(listOf("A", "B", "C"), left.names())
        assertEquals(listOf("Week over", "Lately"), TemplateShelf(left).deleted.map { it.name })
        assertTrue(TemplateShelf(left).tidyUp(LocalDate.of(2026, 10, 27), zone).let { it.changed.isEmpty() && it.gone.isEmpty() })
    }

    @Test
    fun theBadgeSaysWhichDay() {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.ENGLISH)
        try {
            val today = LocalDate.of(2026, 10, 27) // a Tuesday
            val labels = listOf(0L, 1, -1, 2, 6, 7, -2, -301).map { PlannedDay.label(today.plusDays(it), today) }
            assertEquals(listOf("Today", "Tomorrow", "Yesterday", "Thu", "Mon", "3 Nov", "25 Oct", "30 Dec 2025"), labels)
        } finally {
            Locale.setDefault(before)
        }
    }

    // What a template takes from a workout

    private fun set(done: Boolean = true, kg: Double? = 60.0, sideOrder: Int? = null) =
        LoggedSet(number = 1, done = done, sideOrder = sideOrder, doneAt = Instant.EPOCH.takeIf { done }, values = listOf(LoggedValue("weight", "Weight", "weight", number = kg)))

    private fun workout(vararg entries: Entry) = WorkoutWithEntries(Workout(id = "w", name = "Push", date = Instant.EPOCH, notes = "", durationSeconds = 60), entries.toList())

    private fun entry(vararg sets: LoggedSet, notes: String = "", instructions: String = "", startSide: String? = null) = Entry(
        workoutId = "w", orderIndex = 0, exerciseId = "x", name = "Bench", notes = notes, instructions = instructions, startSide = startSide,
        mode = if (startSide == null) UnilateralMode.Bilateral else UnilateralMode.OneSided, sets = sets.toList(),
    )

    @Test
    fun aTemplateCopiesTheWorkoutAndStartsWorkoutsOfItsOwn() {
        val source = workout(entry(set(), notes = "Tired", instructions = "Slowly"))
        val template = source.templateCopy("Push Day", Instant.EPOCH)
        assertTrue(template.workout.isTemplate && template.workout.durationSeconds == null)
        val planned = template.entries.single()
        assertEquals(listOf("", "Slowly"), listOf(planned.notes, planned.instructions))
        assertFalse(planned.sets.single().done)
        assertEquals(60.0, planned.sets.single().values.single().number!!, 0.0)
        assertEquals("1 exercise • 1 set", template.planSummary())

        val started = template.trainingCopy(Instant.EPOCH, History(emptyList()))
        assertFalse(started.workout.isTemplate)
        assertEquals("Push Day", started.workout.name)
        assertEquals(3, setOf(source.workout.id, template.workout.id, started.workout.id).size)
        assertNotEquals(template.entries.single().id, started.entries.single().id)
        assertEquals(started.workout.id, started.entries.single().workoutId)
    }

    @Test
    fun onlyACopyOfAPlannedWorkoutKeepsTheDay() {
        val planned = workout(entry(set())).let { it.copy(workout = it.workout.copy(isTemplate = true, plannedFor = day(10, 27))) }
        assertEquals(day(10, 27), planned.templateCopy("Copy", Instant.EPOCH).workout.plannedFor)
        val started = planned.trainingCopy(Instant.EPOCH, History(emptyList()))
        assertEquals(null, started.workout.plannedFor)
        assertEquals(null, started.templateCopy("Again", Instant.EPOCH).workout.plannedFor)
    }

    @Test
    fun theSideAWorkoutStartedWithPrescribesNothing() {
        val last = History(listOf(workout(entry(set(), startSide = "left"))))
        val template = workout(entry(set(), startSide = "right")).templateCopy("T", Instant.EPOCH)
        assertEquals(null, template.entries.single().startSide)
        assertEquals("left", template.trainingCopy(Instant.EPOCH, last).entries.single().startSide)
        // One it was given does, and so does an order chosen freely.
        val prescribed = template.copy(entries = template.entries.map { it.copy(startSide = "right") })
        assertEquals("right", prescribed.trainingCopy(Instant.EPOCH, last).entries.single().startSide)
        assertEquals("right", workout(entry(set(sideOrder = 1), startSide = "right")).templateCopy("T", Instant.EPOCH).entries.single().startSide)
    }

    @Test
    fun aPlannedSetOrAnInstructionIsSomethingToKeepANoteIsNot() {
        assertTrue(workout(entry(set(done = false))).canBeKeptAsTemplate)
        assertTrue(workout(entry(instructions = "10 minutes")).canBeKeptAsTemplate)
        assertFalse(workout(entry(set(kg = null), notes = "Skipped")).canBeKeptAsTemplate)
        assertFalse(workout().canBeKeptAsTemplate)
        assertEquals(listOf("Push A", "New Template"), listOf(templateName("  Push A "), templateName(" ")))
    }

    @Test
    fun daysAreCountedWhereThePhoneIs() {
        // Midnight in Berlin is the day before in UTC.
        val planned = template("P", 0, day(10, 20))
        assertTrue(TemplateShelf(listOf(planned)).tidyUp(LocalDate.of(2026, 10, 26), zone).changed.isEmpty())
        assertFalse(TemplateShelf(listOf(planned)).tidyUp(LocalDate.of(2026, 10, 26), ZoneOffset.UTC).changed.isEmpty())
    }
}
