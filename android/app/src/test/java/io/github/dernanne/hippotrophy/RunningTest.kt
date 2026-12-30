package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.EditorOverrides
import io.github.dernanne.hippotrophy.training.EditorRules
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.training.FinishedWorkout
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.RestSettings
import io.github.dernanne.hippotrophy.training.Running
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.SetPlan
import io.github.dernanne.hippotrophy.training.Superset
import io.github.dernanne.hippotrophy.training.TickOff
import io.github.dernanne.hippotrophy.training.TrainingQuestion
import io.github.dernanne.hippotrophy.training.WorkoutIdle
import io.github.dernanne.hippotrophy.training.WorkoutIdle.Verdict
import io.github.dernanne.hippotrophy.training.loggedSets
import io.github.dernanne.hippotrophy.training.openSets
import io.github.dernanne.hippotrophy.training.settlingWithoutTicks
import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `TickOffTests`, `WorkoutIdleTests` and `RunningWorkoutTests.swift` that are rules; what is stored of it, `TrainingTest` looks at. */
class RunningTest {
    private val start = Instant.parse("2026-05-04T18:00:00Z")
    private fun at(seconds: Int): Instant = start.plusSeconds(seconds.toLong())
    private val hour = 3600

    private fun set(id: String, number: Int, reps: Int? = null, doneAt: Instant? = null, done: Boolean = doneAt != null) = LoggedSet(
        id = id, number = number, side = SetSide.Both.raw, done = done, doneAt = doneAt, values = listOf(LoggedValue("reps", "Reps", "reps", number = reps?.toDouble())),
    )

    private fun entry(name: String, vararg sets: LoggedSet) = Entry(id = name, workoutId = "w", orderIndex = 0, exerciseId = name, name = name, sets = sets.toList())

    private fun workout(vararg entries: Entry) =
        WorkoutWithEntries(Workout(id = "w", name = "Push", date = start, notes = ""), entries.mapIndexed { index, entry -> entry.copy(orderIndex = index) })

    /** Two sets, the first with a value, neither ticked. */
    private val entered = workout(entry("Bench", set("1", 1, reps = 8), set("2", 2)))
    private fun running(workout: WorkoutWithEntries, startedEmpty: Boolean = false) = Running(workout, start, startedEmpty = startedEmpty, lastActivityAt = at(900))

    private val defaults = EditorSettings()
    private val never = EditorSettings(tickOff = TickOff.Never)
    private val tracksSets = { _: String -> true }

    // Ticks

    @Test
    fun whichWorkoutsHaveTicks() {
        for ((tickOff, planned, rests, ticks) in listOf(
            Ticks(TickOff.Automatic, true, true, true), Ticks(TickOff.Automatic, true, false, true),
            Ticks(TickOff.Automatic, false, true, true), Ticks(TickOff.Automatic, false, false, false),
            Ticks(TickOff.Always, false, false, true), Ticks(TickOff.Always, true, true, true),
            Ticks(TickOff.Never, true, true, false), Ticks(TickOff.Never, false, false, false),
        )) assertEquals("$tickOff planned $planned rests $rests", ticks, tickOff.ticksSets(planned, rests))
    }

    private data class Ticks(val tickOff: TickOff, val isPlanned: Boolean, val usesRestTimer: Boolean, val ticks: Boolean)

    @Test
    fun withoutTicksNothingRests() {
        assertEquals(defaults, defaults.inEffect(ticksSets = true))
        val without = defaults.inEffect(ticksSets = false)
        assertFalse(without.rest.isOn)
        assertTrue(without.timesSets)
    }

    @Test
    fun settingsHoldUntilTheWorkoutChangesThem() {
        val empty = running(entered, startedEmpty = true)
        assertTrue(empty.ticksSets(defaults))
        val restless = defaults.copy(rest = RestSettings(isOn = false))
        assertFalse(empty.ticksSets(restless))
        assertTrue(empty.copy(overrides = EditorOverrides(tickOff = TickOff.Always)).ticksSets(restless))
        assertTrue("a plan has something to tick", running(entered).ticksSets(restless))
        assertFalse(running(entered).copy(overrides = EditorOverrides(tickOff = TickOff.Never)).settings(defaults).rest.isOn)
    }

    @Test
    fun backAtItsDefaultASettingFollowsItAgain() {
        val wanted = defaults.copy(effortScale = EffortScale.Rir, showTexts = false, rest = defaults.rest.copy(afterSet = 90))
        val overrides = EditorOverrides.between(defaults, wanted)
        assertEquals(EditorOverrides(restAfterSet = 90, effortScale = EffortScale.Rir, showTexts = false), overrides)
        assertEquals(wanted, overrides.applied(defaults))
        assertEquals("the others move with the settings", false, overrides.applied(defaults.copy(showLastTime = false)).showLastTime)
        assertTrue(EditorOverrides.between(defaults, defaults).isEmpty)
        val rules = EditorRules(defaults, overrides, ticksSets = false)
        assertTrue("on the page it is as chosen", rules.chosen.rest.isOn && !rules.settings.rest.isOn)
    }

    // Ending without ticks

    @Test
    fun aSetWithAValueCountsAndAnEmptyOneGoes() {
        val settled = entered.settlingWithoutTicks(tracksSets)
        assertEquals(listOf("1" to true), settled.entries.single().sets.map { it.id to it.done })
        assertEquals("what Discard would delete", 1 to 0, entered.loggedSets(ticksSets = false) to entered.loggedSets(ticksSets = true))
    }

    /** Its only row cannot be added again. */
    @Test
    fun anExerciseLoggedOnceKeepsItsEmptyRow() {
        val once = workout(entry("Bouldering", set("1", 1)))
        assertEquals(1, once.settlingWithoutTicks { false }.entries.single().sets.size)
        assertEquals("gone from the library, one row says so", 1, once.settlingWithoutTicks { null }.entries.single().sets.size)
        assertEquals(0, once.settlingWithoutTicks { true }.entries.single().sets.size)
    }

    @Test
    fun inASupersetOnlyTheEmptySetGoes() {
        val pair = Superset(
            entry("Bench", set("1", 1, reps = 8), set("2", 2)).copy(supersetId = "s"), entry("Row", set("3", 1, reps = 10), set("4", 2, reps = 10)).copy(supersetId = "s"),
        ).interleaved()
        val settled = workout(pair.a, pair.b).settlingWithoutTicks(tracksSets)
        assertEquals(listOf(1, 2), settled.sortedEntries.map { it.sets.size })
        assertTrue(settled.openSets.isEmpty())
    }

    @Test
    fun finishAsksOnlyAboutSetsThatHaveATick() {
        val clock = SetClock("1", at(100), SetPlan())
        assertEquals(listOf("1", "2"), running(entered).openSets(defaults).map { it.id })
        assertEquals("the one with the clock on it is done with the workout", listOf("2"), running(entered).copy(clock = clock).openSets(defaults).map { it.id })
        assertTrue(running(entered).openSets(never).isEmpty())
        val ended = running(entered).copy(clock = clock).finished(at(160), OpenSets.Remove, defaults, tracksSets).workout.entries.single().sets.single()
        assertEquals(true to 60, ended.done to ended.timing?.seconds)
    }

    // Forgotten

    @Test
    fun itAsksAfterAnHourAndEndsAfterTwo() {
        assertEquals(listOf(Verdict.Active, Verdict.Ask, Verdict.End), listOf(hour - 1, hour, 2 * hour).map { WorkoutIdle.verdict(start, at(it)) })
        assertEquals(listOf(at(hour), at(2 * hour), null), listOf(10, hour, 2 * hour).map { WorkoutIdle.nextChange(start, at(it)) })
        val workout = running(entered)
        assertEquals(listOf(null, TrainingQuestion.StillTraining), listOf(at(900 + hour - 1), at(900 + hour)).map(workout::question))
        assertNull("one logged afterwards has no clock to forget", workout.copy(startedAt = null).question(at(900 + hour)))
    }

    @Test
    fun itEndsWithTheLastSetAndNotAtAllWithNothingDone() {
        fun end(vararg sets: LoggedSet) = WorkoutIdle.end(workout(entry("Bench", *sets)), at(5), countsEntered = false)
        assertEquals(start, end(set("1", 1, doneAt = start), set("2", 2)))
        assertEquals(at(5), end(set("1", 1, done = true)))
        assertNull(end(set("1", 1, reps = 8)))
    }

    @Test
    fun forgottenItEndsWithItsLastSetAndTheOthersStayPlanned() {
        val ending = running(workout(entry("Bench", set("1", 1, doneAt = at(700)), set("2", 2)))).forgotten(at(900 + 2 * hour), false, defaults, tracksSets)!!
        assertEquals(at(700), ending.at)
        assertEquals(listOf(true, false), ending.workout.entries.single().sets.map { it.done })
    }

    @Test
    fun forgottenItCountsWhatWasEnteredWithoutAPlan() {
        val ending = running(entered, startedEmpty = true).forgotten(at(900 + 2 * hour), false, never, tracksSets)!!
        assertEquals(at(900), ending.at)
        assertEquals(1, ending.workout.entries.single().loggedSetCount)
    }

    /** The values may all be the plan's: nobody said it was trained. */
    @Test
    fun aForgottenPlanStaysOpenUntilSomeoneSaysFinish() {
        assertNull(running(entered).forgotten(at(900 + 2 * hour), false, never, tracksSets))
        val answered = running(entered).forgotten(at(900 + hour), true, never, tracksSets)!!
        assertEquals(1, answered.workout.entries.single().loggedSetCount)
    }

    @Test
    fun takenUpAgainAndLeftAloneItEndsWhereItWasTakenUp() {
        val workout = workout(entry("Bench", set("1", 1, doneAt = at(1500))))
        val resumed = Running(workout, at(9000 - 1800), lastActivityAt = at(9000), resumedAt = at(9000))
        assertEquals(at(9000), resumed.forgotten(at(9000 + 2 * hour), false, defaults, tracksSets)!!.at)
    }

    // With a clock on a set

    @Test
    fun aClockIsAskedAboutInPlaceOfTheWorkout() {
        val clock = SetClock("1", at(1000), SetPlan(seconds = 2 * hour))
        val timed = running(entered).copy(clock = clock)
        assertNull("two hours on the bike are planned", timed.question(at(1000 + 2 * hour)))
        assertEquals(TrainingQuestion.StillGoing, timed.question(at(1000 + 3 * hour)))
        assertFalse(timed.isForgotten(at(1000 + 4 * hour)))
        assertTrue(timed.isForgotten(at(1000 + 5 * hour)))
        assertEquals("another set was ticked", TrainingQuestion.StillGoing, timed.copy(askedByTickOn = "2").question(at(1010)))
        val paused = timed.copy(clock = clock.paused(at(1100)))
        assertEquals("one that stands still says nothing", TrainingQuestion.StillTraining, paused.question(at(900 + hour)))
    }

    @Test
    fun aForgottenClockTookAsLongAsPlanned() {
        val timed = workout(entry("Bike", set("1", 1).copy(values = listOf(LoggedValue("time", "Duration", "time", number = 600.0)))))
        val ending = Running(timed, start, clock = SetClock("1", at(100), SetPlan(600)), lastActivityAt = at(100)).forgotten(at(5 * hour), false, defaults, tracksSets)!!
        assertEquals(at(700), ending.at)
        assertEquals(1, ending.workout.entries.single().loggedSetCount)
    }

    @Test
    fun yesterdaysWorkoutStaysFinishedButMidnightEndsNoEvening() {
        val finished = FinishedWorkout("w", Instant.parse("2026-05-04T23:30:00Z"))
        assertTrue(finished.canResume(Instant.parse("2026-05-05T00:30:00Z"), ZoneOffset.UTC))
        assertFalse(finished.canResume(Instant.parse("2026-05-05T07:30:00Z"), ZoneOffset.UTC))
        val morning = FinishedWorkout("w", Instant.parse("2026-05-04T07:00:00Z"))
        assertTrue(morning.canResume(Instant.parse("2026-05-04T22:00:00Z"), ZoneOffset.UTC))
    }
}
