package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit.Kilograms
import io.github.dernanne.hippotrophy.model.WeightUnit.Pounds
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.training.History
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Locale
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** What `coverage-expected.json` does not reach, by the cases of `ExerciseProgressTests.swift`. */
class ExerciseProgressTest {
    private val locale = Locale.getDefault()
    @Before fun inEnglish() = Locale.setDefault(Locale.US)
    @After fun asBefore() = Locale.setDefault(locale)

    private var number = 0
    private fun set(kg: Double?, reps: Int, side: SetSide = SetSide.Both, help: Double? = null, done: Boolean = true) = LoggedSet(
        number = ++number, side = side.raw, done = done,
        values = listOf(
            if (help == null) LoggedValue("weight", "Weight", "weight", number = kg) else LoggedValue("weight", "Assist", "assistance", number = help),
            LoggedValue("reps", "Reps", "reps", number = reps.toDouble()),
        ),
    )

    private fun logged(day: Int, vararg sets: LoggedSet, mode: UnilateralMode = UnilateralMode.Bilateral, workout: String = "$day") = History.Logged(
        Workout(workout, "", Instant.parse("2026-09-%02dT10:00:00Z".format(day)), ""), Entry(workoutId = workout, orderIndex = 0, exerciseId = "E", name = "E", mode = mode, sets = sets.toList()),
    )

    private fun ExerciseProgress.values(metric: ProgressMetric) = points(metric).map { it.value }

    @Test
    fun withoutAWeightThereAreOnlyRepsToFollow() {
        val pushUps = ExerciseProgress(listOf(logged(1, set(null, 12), set(0.0, 15), set(80.0, 0), set(100.0, 5, done = false))))
        assertEquals(listOf(ProgressMetric.MostReps), pushUps.metrics)
        assertEquals(ProgressMetric.MostReps, pushUps.metric(ProgressMetric.Volume))
        val point = pushUps.points(ProgressMetric.MostReps).single()
        assertEquals(Triple(15.0, 2, null), Triple(point.value, point.setCount, point.source(Kilograms)))
        assertNull(ExerciseProgress(emptyList()).metric(ProgressMetric.EstimatedMax))
    }

    @Test
    fun helpIsALoadBelowZero() {
        val pullUps = ExerciseProgress(listOf(logged(1, set(null, 8, help = 35.0), set(null, 6, help = 20.0)), logged(2, set(0.0, 5)), logged(3, set(10.0, 3))))
        assertEquals(listOf(-20.0, 0.0, 10.0), pullUps.values(ProgressMetric.MaxWeight))
        assertEquals(listOf("20 kg assist × 6", null, "10 kg × 3"), pullUps.points(ProgressMetric.MaxWeight).map { it.source(Kilograms) })
        assertEquals(listOf("44.09 lb assist × 6", null, "22.05 lb × 3"), pullUps.points(ProgressMetric.MaxWeight).map { it.source(Pounds) })
        assertEquals(listOf(30.0), pullUps.values(ProgressMetric.Volume))
        val onlyHelp = ExerciseProgress(listOf(logged(1, set(null, 8, help = 35.0))))
        assertEquals(listOf(ProgressMetric.MaxWeight, ProgressMetric.MostReps), onlyHelp.metrics)
        assertTrue(ProgressMetric.MaxWeight.explanation(onlyHelp.countsAssistance, Pounds).endsWith("20 lb of assistance is −20, bodyweight is 0."))
    }

    @Test
    fun aWorkoutThatLoggedItTwiceGivesOnePoint() {
        val progress = ExerciseProgress(listOf(logged(1, set(60.0, 10)), logged(1, set(70.0, 5))))
        assertEquals(listOf(70 * (1 + 5 / 30.0)), progress.values(ProgressMetric.EstimatedMax))
        assertEquals(listOf(950.0), progress.values(ProgressMetric.Volume))
        assertEquals("2 sets", progress.points(ProgressMetric.Volume).single().source(Pounds))
        assertEquals(100.0, ExerciseProgress.Lift(100.0, 1, null).estimatedMax, 0.0)
    }

    @Test
    fun sidesLoggedApartAreTwoLines() {
        val progress = ExerciseProgress(listOf(
            logged(2, set(22.0, 8, SetSide.Right), set(20.0, 8, SetSide.Left), set(99.0, 8), mode = UnilateralMode.PerSide), logged(1, set(40.0, 8)),
        ))
        val points = progress.points(ProgressMetric.MaxWeight)
        assertEquals(listOf(SetSide.Both to 40.0, SetSide.Left to 20.0, SetSide.Right to 22.0), points.map { it.line to it.value })
        assertEquals(points.drop(1), ExerciseProgress.nearest(Instant.parse("2026-09-20T00:00:00Z"), points))
        assertEquals(points.take(1), ExerciseProgress.nearest(Instant.parse("2026-09-01T12:00:00Z"), points))
        assertEquals(emptyList<ExerciseProgress.Point>(), ExerciseProgress.nearest(Instant.EPOCH, emptyList()))
    }

    @Test
    fun valuesAreSaidAsTheMetricMeansThem() {
        val values = listOf(ProgressMetric.EstimatedMax to 1234.6, ProgressMetric.MaxWeight to 62.5, ProgressMetric.Volume to 1234.6, ProgressMetric.MostReps to 1.0)
        assertEquals(listOf("≈ 1235 kg", "62.5 kg", "1,235 kg", "1 rep"), values.map { (metric, value) -> metric.text(value, Kilograms) })
        assertEquals(listOf("≈ 2722 lb", "137.79 lb", "2,722 lb", "1 rep"), values.map { (metric, value) -> metric.text(value, Pounds) })
        assertEquals(ProgressMetric.EstimatedMax, ProgressMetric.of("gone"))
    }

    /** Calculated in kilograms, but round where it is read. Reps have no unit. */
    @Test
    fun theAxisIsRoundInTheUnitShown() {
        val progress = ExerciseProgress(listOf(logged(1, set(Pounds.kilograms(135.0), 5)), logged(2, set(Pounds.kilograms(225.0), 5)), logged(3, set(Pounds.kilograms(185.0), 8))))
        val points = progress.points(ProgressMetric.MaxWeight)
        assertEquals(listOf(100.0, 150.0, 200.0, 250.0), ProgressMetric.MaxWeight.axis(points, Pounds).ticks)
        assertEquals(listOf(60.0, 80.0, 100.0, 120.0), ProgressMetric.MaxWeight.axis(points, Kilograms).ticks)
        assertEquals(listOf("135 lb", "225 lb", "185 lb"), points.map { ProgressMetric.MaxWeight.text(it.value, Pounds) })
        // 100 lb come back as a hair more or less, which is no reason for another step.
        val even = ExerciseProgress(listOf(logged(1, set(Pounds.kilograms(100.0), 5)), logged(2, set(Pounds.kilograms(400.0), 5)))).points(ProgressMetric.MaxWeight)
        assertEquals(listOf(100.0, 200.0, 300.0, 400.0), ProgressMetric.MaxWeight.axis(even, Pounds).ticks)
        val reps = progress.points(ProgressMetric.MostReps)
        assertEquals(ProgressMetric.MostReps.axis(reps, Kilograms).ticks, ProgressMetric.MostReps.axis(reps, Pounds).ticks)
    }

    @Test
    fun aValueAxisHasRoundStepsAroundEveryValue() {
        fun ticks(vararg values: Double, whole: Boolean = false) = ValueAxis.around(values.toList(), whole).ticks
        assertEquals(listOf(80.0, 90.0, 100.0, 110.0), ticks(81.0, 104.0))
        assertEquals(listOf(8.0, 9.0, 10.0), ticks(8.0, 10.0, whole = true))
        // One value alone, above and below zero.
        assertEquals(listOf(90.0, 100.0, 110.0), ticks(100.0))
        assertTrue(ticks(0.0).first() == 0.0 && ticks(-20.0).first() < -20)
        assertEquals(listOf(0.0, 1.0), ValueAxis.counts(0).ticks)
        assertEquals(1, ValueAxis.around(listOf(60.0, 61.0), false).decimals)
        for (high in 1..400) {
            val axis = ValueAxis.around(listOf(-3.0, high * 1.7), false)
            assertTrue("$high: ${axis.ticks}", axis.low <= -3 && axis.high >= high * 1.7 - 1e-6 && axis.ticks.size in 3..5)
        }
    }

    @Test
    fun aDayAxisNamesNoMoreDaysThanFit() {
        val clock = StatisticsClock(LocalDate.of(2026, 9, 14), ZoneOffset.UTC, DayOfWeek.MONDAY)
        val first = LocalDate.of(2024, 2, 29)
        for (span in 0L..4000L) for (most in 2..5) {
            val axis = DayAxis.around(listOf(first, first.plusDays(span)), most, clock)
            assertTrue("$span: ${axis.ticks}", axis.ticks.size in 1..most && axis.ticks.all { it in axis.first..axis.last })
            assertTrue(axis.first <= first && axis.last >= first.plusDays(span))
        }
        val alone = DayAxis.around(listOf(first), 4, clock)
        assertEquals(0.5f, alone.share(first), 0.01f)
        assertEquals(first, alone.day(0.5f))
        val year = DayAxis.around(listOf(LocalDate.of(2025, 7, 15), LocalDate.of(2026, 9, 28)), 5, clock)
        assertEquals(DayAxis.Unit.Month to listOf("2025-10-01", "2026-01-01", "2026-04-01", "2026-07-01"), year.unit to year.ticks.map { "$it" })
    }
}
