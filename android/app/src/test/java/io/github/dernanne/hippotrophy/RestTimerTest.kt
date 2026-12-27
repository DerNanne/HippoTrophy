package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.training.PlannedRest
import io.github.dernanne.hippotrophy.training.RestKind
import io.github.dernanne.hippotrophy.training.RestTimer
import java.time.Instant
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RestTimerTest {
    private val start: Instant = Instant.parse("2026-12-20T18:00:00.250Z")

    private fun timer(kind: RestKind = RestKind.AfterSet, next: String? = null) = RestTimer.start(PlannedRest(120, kind, "Bench Press", next), "s", start)

    private fun at(seconds: Long) = start.plusSeconds(seconds)

    @Test
    fun countsDownToItsEndAndNotBelow() {
        assertEquals(listOf(120, 90, 0, 0), listOf(0L, 30, 120, 500).map { timer().shownSeconds(at(it)) })
        assertEquals(120, timer().shownSeconds(start.plusMillis(1)))
        assertFalse(timer().isOver(at(119)))
        assertTrue(timer().isOver(at(120)))
    }

    @Test
    fun aPausedRestKeepsWhatWasLeft() {
        val paused = timer().paused(at(30))
        assertEquals(90, paused.shownSeconds(at(500)))
        assertEquals(paused, paused.paused(at(60)))
        assertEquals(at(590), paused.resumed(at(500)).endsAt)
        assertEquals(105, paused.adjusted(15, at(500)).shownSeconds(at(900)))
    }

    @Test
    fun plusAndMinusMoveTheEndAndTheWhole() {
        val more = timer().adjusted(15, at(30))
        assertEquals(135_000L to at(135), more.durationMillis to more.endsAt)
        assertTrue(timer().adjusted(-15, at(110)).isOver(at(110)))
    }

    @Test
    fun onTheWayToAnotherExerciseItCountsUpPastItsGoal() {
        val timer = timer(RestKind.NextExercise, "Squat")
        assertEquals(listOf(0, 119, 150), listOf(0L, 119, 150).map { timer.shownSeconds(at(it)) })
        assertEquals("Next Up: Squat" to "2:00 since your last set.", timer.endMessage)
    }

    @Test
    fun theEndNamesWhatComesNext() {
        assertEquals("Time for the next set.", timer().endMessage.second)
        assertEquals("Time for the next set of Bench Press.", timer(next = "Bench Press").endMessage.second)
        assertEquals("Next up: Dip.", timer(next = "Dip").endMessage.second)
        assertEquals("Switch Sides" to "Time for the other side of Bench Press.", timer(RestKind.BetweenSides).endMessage)
    }

    @Test
    fun aStoredRestComesBackToTheMillisecond() = assertEquals(timer(), Json.decodeFromString<RestTimer>(Json.encodeToString(timer())))
}
