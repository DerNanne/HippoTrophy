package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.sync.applying
import io.github.dernanne.hippotrophy.sync.coverageStore
import io.github.dernanne.hippotrophy.sync.read
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.SetPlan
import io.github.dernanne.hippotrophy.training.Stretch
import io.github.dernanne.hippotrophy.training.WorkoutIdle.Verdict
import io.github.dernanne.hippotrophy.training.ending
import io.github.dernanne.hippotrophy.training.givingUp
import io.github.dernanne.hippotrophy.training.marked
import io.github.dernanne.hippotrophy.training.measured
import io.github.dernanne.hippotrophy.training.seconds
import io.github.dernanne.hippotrophy.training.starting
import io.github.dernanne.hippotrophy.training.withSet
import java.time.Duration
import java.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `SetTimingTests.swift`, and every case the iPhone app works out for `export/`. */
class SetClockTest {
    private val start = Instant.parse("2026-05-04T18:00:00Z")
    private fun at(seconds: Int): Instant = start.plusSeconds(seconds.toLong())

    private fun open(seconds: Int? = null, heartRate: Int? = null, logsHeartRate: Boolean = true) = LoggedSet(
        id = "s", number = 1, side = SetSide.Both.raw, done = false,
        values = listOfNotNull(
            LoggedValue("time", "Duration", "time", number = seconds?.toDouble()),
            LoggedValue("beats", "Heart Rate", "heartRate", number = heartRate?.toDouble()).takeIf { logsHeartRate },
        ),
    )

    private fun LoggedSet.with(key: String, number: Int?) = copy(values = values.map { if (it.key == key) it.copy(number = number?.toDouble()) else it })
    private val LoggedSet.beats get() = values.find { it.key == "beats" }?.number?.toInt()

    private fun clock(planned: Int? = null, heartRate: Int? = null) = SetClock("s", start, SetPlan(planned, heartRate))

    /** 100 for the first ten minutes, 140 after them. */
    private val beating = beats(start, List(60) { 100 } + List(60) { 140 })
    private fun beats(from: Instant, values: List<Int>) = HeartRate(120, 150, listOf(HeartRate.Part(from, 10, values)))

    // The cases in export/

    @Serializable
    private data class Case(val workout: String, val set: String, val seconds: Int? = null, val typed: Int? = null, val heartRate: Int? = null, val noted: Int? = null)

    @Test
    fun aCorrectedDurationTakesTheHeartRateAlongAsOnTheIPhone() {
        val cases = exported<List<Case>>("coverage-timed-sets.json")
        assertTrue(cases.size > 10)
        for (case in cases) {
            val workout = coverageStore.sessions.single { it.workout.id.equals(case.workout, ignoreCase = true) }
            val set = workout.entries.flatMap { it.sets }.single { it.id.equals(case.set, ignoreCase = true) }
            val corrected = set.copy(
                values = set.values.map { value ->
                    if (value.type == "time") value.copy(number = case.seconds?.toDouble())
                    else if (value.type == "heartRate" && case.typed != null) value.copy(number = case.typed.toDouble()) else value
                },
            )
            val after = corrected.measured(workout.workout.heartRate)
            assertEquals("$case", case.heartRate, after.values.find { it.type == "heartRate" }?.number?.toInt())
            assertEquals("$case", case.noted, after.timing!!.heartRate)
        }
    }

    @Test
    fun whatAClockLeavesIsInTheDocumentAsItIs() {
        val workout = coverageStore.sessions.first { workout -> workout.entries.any { entry -> entry.sets.any { it.timing != null } } }
        val set = workout.entries.flatMap { it.sets }.first { it.timing != null }
        val (planned, clock) = set.copy(done = false, doneAt = null, timing = null).starting(at(0).plusMillis(400), null)
        val ended = planned.ending(clock.paused(at(20)).resumed(at(35)), at(60).plusMillis(100))
        val changed = coverageStore.copy(sessions = coverageStore.sessions.map { if (it === workout) it.withSet(set.id) { ended } else it })
        val document = changed.read()
        assertEquals(document, changed.applying(document).store.read())
        assertEquals(45, ended.timing!!.seconds)
        assertEquals(1, ended.timing.pauses.size)
    }

    // Which exercises

    @Test
    fun onlyWhatIsTrainedForATimeIsTimed() {
        for (category in ExerciseCategory.entries) {
            val isTimed = category == ExerciseCategory.Cardio || category == ExerciseCategory.Isometrics
            assertEquals(isTimed, SetClock.times(category.title, listOf("weight", "time")))
            assertEquals(isTimed, SetClock.times(category.title, listOf("heartRate")))
            assertFalse("nothing to fill", SetClock.times(category.title, listOf("weight", "number")))
        }
    }

    // Two sides, one set

    @Test
    fun theFirstSideLeavesTheSetOpenAndIsThePlanOfTheOther() {
        val (set, clock) = open(45).starting(start, null)
        val first = set.ending(clock, at(30), mode = UnilateralMode.OneSided)
        assertEquals(listOf(false, null, null, 30), listOf(first.done, first.doneAt, first.timing, first.seconds))
        val (again, other) = first.starting(at(60), null)
        assertEquals(30, other.plannedSeconds)
        for ((trained, logged) in listOf(20 to 20, 50 to 30)) {
            val both = again.ending(other, at(60 + trained), isOneSideDone = true, mode = UnilateralMode.OneSided)
            assertTrue(both.done)
            assertEquals("the shorter of the two", logged, both.seconds)
            assertEquals(trained, both.timing?.seconds)
        }
    }

    @Test
    fun aSideOfASetLoggedLeftAndRightIsASetOfItsOwn() {
        val (set, clock) = open(45).starting(start, null)
        val ended = set.ending(clock, at(50), mode = UnilateralMode.PerSide)
        assertEquals(true to 50, ended.done to ended.seconds)
    }

    // Counting

    @Test
    fun pausesDoNotCount() {
        val paused = clock().paused(at(60))
        assertEquals(60, paused.countedSeconds(at(500)))
        val resumed = paused.resumed(at(100))
        assertEquals(90, resumed.countedSeconds(at(130)))
        assertEquals(at(40), resumed.countsFrom(at(130)))
        assertEquals(90, resumed.ended(at(130)).seconds)
        assertEquals(at(130), resumed.dateAfter(90))
    }

    @Test
    fun endedWhilePausedItWasOverAtThePause() {
        val clock = clock().paused(at(60))
        val timing = clock.ended(at(400))
        assertEquals(60, timing.seconds)
        assertTrue(timing.pauses.isEmpty())
        assertEquals(at(60), open().ending(clock, at(400)).doneAt)
    }

    @Test
    fun anAnswerIsNeverLongerThanTheClock() = assertEquals(900, clock(600).ended(at(900), answer = 5_000).seconds)

    @Test
    fun aPauseAfterTheEndIsForgotten() {
        val clock = clock().paused(at(300)).resumed(at(400))
        assertTrue(clock.ended(at(1_000), answer = 200).pauses.isEmpty())
        assertEquals(listOf(Stretch(start, at(200))), SetClock.stretches(start, clock.pauses.map { Stretch(it.from, it.to) }, 200))
    }

    @Test
    fun itIsTheSameAfterItWasStored() {
        val clock = clock(600, 140).paused(at(60).plusMillis(250)).resumed(at(90)).keptGoing(at(1_200))
        assertEquals(clock, Json.decodeFromString<SetClock>(Json.encodeToString(clock)))
    }

    // Asking

    @Test
    fun itAsksLongPastThePlan() {
        val hours = Duration.ofHours(2)
        for ((planned, asks) in listOf(2 to 7, 10 to 15, 50 to 75)) {
            val timed = clock(planned * 60)
            val moment = at(asks * 60)
            assertEquals(moment, timed.asksAt)
            assertEquals(
                listOf(Verdict.Active, Verdict.Ask, Verdict.Ask, Verdict.End),
                listOf(moment.minusSeconds(1), moment, moment + hours - Duration.ofSeconds(1), moment + hours).map(timed::verdict),
            )
            assertEquals(listOf(moment, moment + hours, null), listOf(start, moment, moment + hours).map(timed::nextChange))
        }
        assertEquals(at(3600), clock().asksAt)
        assertNull("a plan of nothing is none", open(0).starting(start, null).second.plannedSeconds)
    }

    @Test
    fun aPauseMovesTheQuestion() {
        val paused = clock(600).paused(at(60))
        assertNull(paused.asksAt)
        assertEquals(Verdict.Active, paused.verdict(at(100_000)))
        val resumed = paused.resumed(at(160))
        assertEquals(at(1_000) to at(700), resumed.asksAt to resumed.plannedEnd)
    }

    @Test
    fun keptGoingItAsksAgainAfterAnHour() {
        val once = clock(600).keptGoing(at(1_000))
        assertEquals(at(1_000 + 3600), once.asksAt)
        assertEquals(at(4_700 + 3600), once.keptGoing(at(4_700)).asksAt)
        assertEquals("asked early, it still asks when it would have", at(900), clock(600).keptGoing(at(100)).asksAt)
    }

    @Test
    fun theQuestionSaysWhatIsOnTheClock() {
        assertEquals("15:00 on the clock, 10:00 planned.", clock(600).question(900))
        assertEquals("1:00:00 on the clock.", clock().question(3600))
    }

    // Done

    @Test
    fun doneTakesTheTimeAndTheHeartRateInPlaceOfThePlan() {
        val (set, clock) = open(480, 150).starting(start, null)
        assertEquals("nothing changes until Done", open(480, 150), set)
        val done = set.ending(clock, at(600), measured = beating)
        assertEquals(listOf(true, at(600), 600, 100), listOf(done.done, done.doneAt, done.seconds, done.beats))
        assertEquals("a planned heart rate is no measurement", 600 to null, set.ending(clock, at(600)).let { it.seconds to it.beats })
    }

    @Test
    fun whatWasTypedSinceStartStays() {
        val (set, clock) = open(480, 150).starting(start, null)
        val done = set.with("time", 420).with("beats", 133).ending(clock, at(600), measured = beating)
        assertEquals(420 to 133, done.seconds to done.beats)
    }

    @Test
    fun aTimeGivenAsTheAnswerWinsOverAllOthers() {
        val (set, clock) = open(480).starting(start, null)
        val done = set.with("time", 420).ending(clock, at(1_200), answer = 300, measured = beating)
        assertEquals(listOf(300, at(300), 100), listOf(done.seconds, done.doneAt, done.beats))
    }

    @Test
    fun startedOnceMoreThePlanIsThePlanOfBefore() {
        for (planned in listOf(open(480, 150), open())) {
            val (set, clock) = planned.starting(start, null)
            val untick = set.ending(clock, at(600), measured = beating).marked(false, null)
            assertEquals("the tick taken back keeps what was trained", 600 to 100, untick.seconds to untick.beats)
            val (again, second) = untick.starting(at(700), clock.plan)
            assertEquals(planned, again)
            assertEquals(clock.plan, second.plan)
        }
    }

    @Test
    fun aDurationTypedWhileTheTickWasOffIsTheNewPlan() {
        val (set, clock) = open(480).starting(start, null)
        val changed = set.ending(clock, at(600), measured = beating).marked(false, null).with("time", 900)
        assertEquals(900, changed.starting(at(700), clock.plan).second.plannedSeconds)
        assertEquals("and with the tick back the heart rate goes along", 113, changed.marked(true, at(1_300)).measured(beats(start, List(60) { 100 } + List(60) { 140 })).beats)
    }

    // Nobody answers

    @Test
    fun givenUpItTookAsLongAsPlanned() {
        val (set, clock) = open(600).starting(start, null)
        val done = set.givingUp(clock, at(900 + 7_200))
        assertEquals(listOf(true, 600, at(600)), listOf(done.done, done.seconds, done.doneAt))
        val paused = set.givingUp(clock.paused(at(200)), at(8_000))
        assertEquals("standing still, what was trained", listOf(true, 200, at(200)), listOf(paused.done, paused.seconds, paused.doneAt))
        val (without, unplanned) = open().starting(start, null)
        assertEquals("without a plan it was not done", open(), without.givingUp(unplanned, at(3600 + 7_200)))
    }

    // The heart rate

    private fun trained(seconds: Int, heartRate: HeartRate? = beating, planned: Int? = null): LoggedSet =
        open(heartRate = planned).starting(start, null).let { (set, clock) -> set.ending(clock, at(seconds), measured = heartRate) }

    @Test
    fun aMeasurementGoesByTheDurationAndLeavesWhatWasTyped() {
        val done = trained(1_200)
        assertEquals(120, done.beats)
        assertEquals(100, done.with("time", 600).measured(beating).beats)
        assertEquals("one that comes later", 100, trained(600, heartRate = null, planned = 150).measured(beating).beats)
        assertEquals("typed in", 111, done.with("beats", 111).with("time", 600).measured(beating).beats)
        assertNull("cleared", done.with("beats", null).measured(beating).beats)
        assertEquals("of another time", 120, done.measured(beats(at(5_000), listOf(90, 90))).beats)
    }

    @Test
    fun aPatchyMeasurementLeavesTheFieldEmpty() {
        val patchy = trained(600, beats(start, List(29) { 100 }))
        assertEquals(true to null, patchy.done to patchy.beats)
        assertEquals(100, patchy.measured(beats(start, List(30) { 100 })).beats)
    }

    @Test
    fun aPauseIsLeftOutOfTheAverage() {
        val done = open().ending(clock().paused(at(600)).resumed(at(1_100)), at(1_200), measured = beating)
        // Ten minutes at 100 and a minute and forty seconds at 140.
        assertEquals(700 to 106, done.seconds to done.beats)
    }

    @Test
    fun withoutAFieldForItNothingIsWritten() {
        val (set, clock) = open(logsHeartRate = false).starting(start, null)
        assertNull(set.ending(clock, at(600), measured = beating).timing?.heartRate)
    }
}
