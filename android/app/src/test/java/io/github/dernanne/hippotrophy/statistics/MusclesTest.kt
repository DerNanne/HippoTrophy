package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.repository
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MusclesTest {
    private val clock = StatisticsClock(LocalDate.of(2026, 9, 16), ZoneOffset.UTC, DayOfWeek.MONDAY)
    private val squat = exercise("Squat", main = listOf("quads", "glutes"), secondary = listOf("adductors", "quads"))
    private val curl = exercise("Leg Curl", main = listOf("hamstrings"))
    private fun on(day: String) = Instant.parse("${day}T18:00:00Z")

    @Test
    fun aSetCountsForEveryMuscleAndAHelpingOneIsKeptApart() {
        val heat = MuscleHistory(listOf(workout(on("2026-09-15"), squat to 4)), listOf(squat), clock).heat(HeatMapPeriod.All)
        // Main and secondary at once is main.
        assertEquals(MuscleSets(main = 4), heat.sets(MuscleGroup.Quads))
        assertEquals(MuscleSets(secondary = 4), heat.sets(MuscleGroup.Adductors))
        assertEquals(1.0 to 0.5, heat.share(MuscleGroup.Quads) to heat.share(MuscleGroup.Adductors))
        assertEquals(listOf("4 sets", "1 secondary set", "3 sets · 2 secondary", "0 sets"), listOf(MuscleSets(4), MuscleSets(0, 1), MuscleSets(3, 2), MuscleSets()).map { it.text })
        assertTrue(heat.summary, heat.summary.startsWith("Most trained: Glutes, Quads. Not trained: Chest,"))
    }

    @Test
    fun aPeriodBeginsTheSameDayMonthsAgo() {
        val history = MuscleHistory(listOf("2026-08-15", "2026-08-16", "2025-01-01").map { workout(on(it), curl to 1) }, listOf(curl), clock)
        assertEquals(listOf(3, 2, 2, 2, 1), HeatMapPeriod.entries.map { history.heat(it).sets(MuscleGroup.Hamstrings).main })
        assertEquals(LocalDate.of(2025, 1, 1), history.heat(HeatMapPeriod.All).start)
        // The end of a short month stands for a day it does not have.
        assertEquals(LocalDate.of(2026, 2, 28), HeatMapPeriod.Month.start(LocalDate.of(2026, 3, 31), null))
    }

    @Test
    fun nothingLoggedIsNothingShaded() {
        val heat = MuscleHistory(emptyList(), listOf(curl), clock).heat(HeatMapPeriod.All)
        assertNull(heat.start)
        assertEquals(0.0, heat.share(MuscleGroup.Chest), 0.0)
        assertEquals("Nothing trained in this period.", heat.summary)
    }

    @Test
    fun weeksWithoutASetAreThereAndANoteAloneIsNoMuscleTrained() {
        val noted = workout(on("2026-09-16"), curl to 0).let { it.copy(entries = it.entries.map { entry -> entry.copy(notes = "Skipped") }) }
        val history = MuscleHistory(listOf(workout(on("2026-09-06"), curl to 2), workout(on("2026-09-01"), curl to 1), noted), listOf(curl), clock)
        val weeks = history.weeks(MuscleGroup.Hamstrings)
        assertEquals(12, weeks.size)
        assertEquals(LocalDate.of(2026, 9, 14), weeks.last().start)
        assertEquals(listOf(0, 3, 0, 0), weeks.takeLast(4).map { it.sets.main })
        assertEquals(LocalDate.of(2026, 9, 6), history.lastTrained(MuscleGroup.Hamstrings))
        assertEquals(listOf(0, 2, 1), history.workouts(MuscleGroup.Hamstrings).map { it.sets.main })
        assertEquals(emptyList<MuscleHistory.Trained>(), history.workouts(MuscleGroup.Chest))
    }

    @Test
    fun whatIsFiledUnderNoMuscleIsNamedOnceAsItsLatestEntrySpellsIt() {
        val run = exercise("Run", category = "Cardio")
        val workouts = listOf(workout(on("2026-09-01"), exercise("plank") to 1, run to 1), workout(on("2026-09-02"), exercise(" Plank ") to 1, curl to 1))
        assertEquals(listOf("Plank", "Run"), MuscleHistory(workouts, listOf(curl, run), clock).unfiled)
        // An exercise that is gone has no category either.
        assertEquals(emptyList<String>(), MuscleHistory(workouts, listOf(curl, run), clock, CountedCategories.standard).unfiled)
    }

    @Test
    fun theColoursRunFromGreenToPurple() {
        assertNull(HeatScale.color(0.0))
        assertEquals(HeatScale.Rgb(0xFFCC00), HeatScale.color(0.25))
        assertEquals(HeatScale.Rgb(0xAF52DE), HeatScale.color(1.0))
        val between = HeatScale.color(0.375)!!
        assertEquals((0xCC + 0x95) / 2 / 255.0, between.green, 0.003)
    }

    private val outlines = BodyOutlines.read(repository.resolve("export/outlines.json").readText())

    @Test
    fun everyMuscleIsOnEveryFigureAndFoundWhereItIsDrawn() {
        assertEquals(200f to 440f, outlines.width to outlines.height)
        for (figure in BodyFigure.entries) {
            val sides = BodySide.entries.map { outlines.of(figure, it) }
            assertEquals(MuscleGroup.entries.toSet(), sides.flatMap { side -> side.muscles.map { it.first } }.toSet())
        }
        val (front, back) = BodySide.entries.map { outlines.of(BodyFigure.Male, it) }
        assertEquals(listOf(MuscleGroup.Chest, MuscleGroup.Chest, MuscleGroup.Quads), listOf(80f to 118f, 120f to 118f, 70f to 300f).map { (x, y) -> front.muscle(x, y) })
        assertEquals(listOf(MuscleGroup.Glutes, MuscleGroup.Traps), listOf(85f to 262f, 90f to 90f).map { (x, y) -> back.muscle(x, y) })
        // In the cut down the middle, on the face, and beside the figure.
        assertEquals(MuscleGroup.Chest, front.muscle(100f, 115f))
        assertNull(front.muscle(100f, 36f))
        assertNull(front.muscle(5f, 20f))
    }

    @Test
    fun anOutlineHoldsWhatItsCurvesGoAround() {
        val round = Outline.of("M0 5Q0 0 5 0C7.5 0 10 2.5 10 5L10 10L0 10Z")
        assertTrue(round.contains(5f, 5f) && round.contains(9f, 9f) && round.contains(5f, 0.5f))
        assertTrue(listOf(0.5f to 0.5f, 9.8f to 0.5f, 11f to 5f, 5f to -1f).none { (x, y) -> round.contains(x, y) })
    }
}
