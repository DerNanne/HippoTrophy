package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.HealthImport
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.TextStyle
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rules of `ActivityGridTests.swift`, `ActivityYearsTests.swift` and `ActivityGraphsTests.swift`, on Monday, 14 September 2026. */
class ActivityTest {
    private val clock = StatisticsClock(LocalDate.of(2026, 9, 14), ZoneOffset.UTC, DayOfWeek.MONDAY)
    private val monthName = { day: LocalDate -> day.month.getDisplayName(TextStyle.SHORT, Locale.US) }
    private fun day(year: Int, month: Int, day: Int) = LocalDate.of(year, month, day)

    private fun grid(vararg counts: Pair<LocalDate, Int>) = ActivityGrid(ActivityTally(counts.toList(), clock.today), ActivityGrid.WEEKS, clock, monthName)
    private fun years(vararg counts: Pair<LocalDate, Int>, since: LocalDate? = null, clock: StatisticsClock = this.clock) =
        ActivityYears(ActivityTally(counts.toList(), clock.today), since, clock, monthName)

    @Test
    fun theGridIsFiftyThreeWeeksAndEndsWithThisOne() {
        val weeks = grid().weeks
        assertEquals(53, weeks.size)
        assertEquals(day(2025, 9, 15) to day(2026, 9, 14), weeks.first().start to weeks.last().start)
        assertTrue(weeks.all { it.days.size == 7 && it.start.dayOfWeek == DayOfWeek.MONDAY })
        assertEquals(listOf(true) + List(6) { false }, weeks.last().days.map { it!!.isToday })
        assertEquals(listOf(false) + List(6) { true }, weeks.last().days.map { it!!.isFuture })
        assertNull(grid().day(day(2026, 9, 21)))
    }

    @Test
    fun workoutsOfADayAddUpAndOneWithoutKnownSetsHasTheLightestShade() {
        val grid = grid(day(2026, 9, 8) to 0, day(2026, 9, 9) to 12, day(2026, 9, 9) to 8, day(2026, 9, 10) to 0, day(2026, 9, 10) to 20)
        val days = grid.weeks.single { it.start == day(2026, 9, 7) }.days.map { it!! }.take(4)
        assertEquals(listOf(0, 1, 4, 4), days.map { it.level(grid.highest) })
        assertEquals(listOf("0 sets", "1 workout", "20 sets", "20 sets"), days.map { it.text })
        assertEquals("40 sets on 3 days", grid.summary)
    }

    @Test
    fun aMonthThatBeginsTooSoonAfterANameWaitsAColumn() {
        val weeks = grid().weeks
        assertEquals(listOf("Sep", null, null, null, "Oct"), weeks.take(5).map { it.month })
        val named = weeks.withIndex().filter { it.value.month != null }
        named.zipWithNext().forEach { (one, next) ->
            assertTrue(next.index - one.index >= 4)
            assertEquals(one.value.start.month.plus(1), next.value.start.month)
        }
    }

    @Test
    fun shadesAreQuartersOfTheBusiestDay() {
        assertEquals(listOf(0, 1, 2, 2, 3, 3, 4, 4), listOf(0, 1, 2, 3, 4, 5, 6, 8).map { QuartileLevel.of(it.toDouble(), 8.0) })
        assertEquals(4, QuartileLevel.of(1.0, 1.0))
    }

    @Test
    fun everyYearSinceTheFirstWorkoutIsThereTheNewestFirst() {
        val data = years(day(2024, 5, 2) to 3, since = day(2024, 5, 2))
        assertEquals(listOf(2026, 2025, 2024), data.years.map { it.year })
        assertEquals(listOf("nothing logged", "nothing logged", "3 sets on 1 day"), data.years.map { it.summary })
        assertEquals(listOf(365, 365, 366), data.years.map { year -> year.weeks.flatMap { it.days }.count { it != null } })
        assertEquals(listOf(2026), years().years.map { it.year })
        // One dated ahead does not open a year that has not begun.
        assertEquals(listOf(2026), years(since = day(2028, 1, 1)).years.map { it.year })
        assertEquals(listOf("5 sets on 1 day", "1 day"), years(day(2025, 12, 31) to 0, day(2026, 1, 1) to 5, since = day(2025, 12, 31)).years.map { it.summary })
    }

    @Test
    fun aYearHoldsItsOwnDaysFromTheFirstWeekdayOn() {
        val year = years().years.single()
        // The 1st of January 2026 was a Thursday.
        assertEquals(listOf(true, true, true, false, false, false, false), year.weeks.first().days.map { it == null })
        assertEquals(12, year.weeks.count { it.month != null })
        assertEquals(day(2026, 9, 28), year.weeks.single { it.month == "Oct" }.start)
        assertEquals(day(2026, 9, 14), year.weeks[year.currentWeek!!].start)
        val fromSunday = years(clock = clock.copy(firstWeekday = DayOfWeek.SUNDAY)).years.single()
        assertEquals(day(2026, 1, 4), fromSunday.weeks[1].days.first()!!.date)
        assertEquals(54, years(since = day(2012, 1, 1)).columns)
        assertEquals(53, years().columns)
    }

    @Test
    fun allYearsAreShadedOnOneScale() {
        val data = years(day(2025, 3, 3) to 20, day(2026, 3, 3) to 10, since = day(2025, 3, 3))
        assertEquals(listOf(4, 3), listOf(2025, 2026).map { data.day(day(it, 3, 3))!!.level(data.highest) })
        assertNull(data.years.last().currentWeek)
    }

    @Test
    fun aTapMeansTheCellOrTheGapBehindIt() {
        val (year, cells) = years().years.single() to ActivityCells(19f)
        assertEquals(day(2026, 1, 7), cells.day(19f + 5, 38f + 5, year.weeks)?.date)
        assertEquals(day(2026, 1, 7), cells.day(19f + cells.size + 1, 38f + cells.size + 1, year.weeks)?.date)
        listOf(1f to 1f, -1f to 5f, 5000f to 5f, 25f to 500f).forEach { (x, y) -> assertNull(cells.day(x, y, year.weeks)) }
    }

    @Test
    fun itOpensOnTheCurrentWeekWithoutScrollingPastAnEnd() {
        assertEquals(listOf(0f, 300f, 720f), listOf(2, 30, 52).map { ActivityCells(20f).offset(it, 53, 340f) })
        assertEquals(0f, ActivityCells(340 / 53f).offset(49, 53, 340f), 0.01f)
    }

    @Test
    fun aWorkoutCountsUnderTheCategoryItsExercisesHaveToday() {
        val (squat, run) = exercise("Squat") to exercise("Run", category = "Cardio")
        val noon = Instant.parse("2026-09-10T12:00:00Z")
        val mixed = workout(noon, squat to 3, run to 1, exercise("Gone") to 2)
        val fromHealth = workout(noon).let {
            it.copy(workout = it.workout.copy(healthImport = HealthImport(true, listOf(HealthImport.Entry("H", 50, null, "Watch", noon, 60, false, false)))))
        }
        val activity = Activity(listOf(mixed, fromHealth, workout(noon, run to 0)), listOf(squat, run), clock)
        fun sets(category: ExerciseCategory?) = activity.of(CategoryFilter(category)).map { it.sets }
        assertEquals(listOf(3, 0), sets(ExerciseCategory.Strength))
        assertEquals(listOf(1), sets(ExerciseCategory.Cardio))
        assertEquals(listOf(2), sets(null))
        assertEquals(emptyList<Int>(), sets(ExerciseCategory.Mobility))
    }

    @Test
    fun aDayBeginsWhereTheClockSays() {
        val late = workout(Instant.parse("2026-09-09T22:30:00Z"), exercise("Squat") to 1)
        fun day(zone: String) = Activity(listOf(late), emptyList(), clock.copy(zone = ZoneId.of(zone))).firstDay
        assertEquals(day(2026, 9, 9) to day(2026, 9, 10), day("UTC") to day("Europe/Berlin"))
    }

    private val strength = CategoryFilter(ExerciseCategory.Strength)
    private val cardio = CategoryFilter(ExerciseCategory.Cardio)
    private val none = CategoryFilter(null)

    @Test
    fun theGraphsKeepTheirOrderAndNoCategoryTwice() {
        val standard = ActivityGraphs.standard
        assertEquals("""["strength","cardio"]""", standard.stored)
        assertEquals(listOf(null, "", "nonsense", "[]", """["yoga"]""", """{"a":1}""").map { standard }, listOf(null, "", "nonsense", "[]", """["yoga"]""", """{"a":1}""").map(ActivityGraphs::of))
        assertEquals(listOf(cardio, none), ActivityGraphs.of("""["cardio","","cardio","yoga"]""").categories)
        val three = standard.adding(none, after = 0)
        assertEquals(listOf(strength, none, cardio), three.categories)
        assertEquals(three, ActivityGraphs.of(three.stored))
        assertEquals(three, three.adding(cardio, after = 0))
        assertEquals(listOf(none, strength, cardio), three.moving(1, by = -1).categories)
        assertEquals(three, three.moving(2, by = 1))
        assertEquals(three, three.replacing(0, with = none))
        assertFalse(cardio in three.choices(0))
        assertEquals(listOf(none), three.removing(0).removing(1).removing(0).categories)
    }

    @Test
    fun theHeatMapAlwaysCountsSomething() {
        val standard = CountedCategories.standard
        assertEquals("Strength", standard.title)
        assertEquals(standard, standard.toggling(strength))
        val two = standard.toggling(none)
        assertEquals("Strength, No Category" to """["strength",""]""", two.title to two.stored)
        assertEquals(two, CountedCategories.of(two.stored))
        assertEquals("3 Categories", two.toggling(cardio).title)
        assertEquals("All Categories", CountedCategories(CategoryFilter.all.toSet()).title)
        assertNotNull(CountedCategories.of("nonsense"))
    }
}
