package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncRun.Outcome
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The user's no to a lot of deletions, and a device set up from another one's backup. After the iOS app's `SyncRunRefusalTests`. */
class SyncRunRefusalTest : SyncRunTestCase() {
    /** Six workouts, one of them measured, on both. */
    private suspend fun six(server: MemorySyncServer = this.server) = SyncTestDevice.pair(server, clock) { device ->
        for (number in 1..6) device.addWorkout("Workout $number")
        device.measure(device.workouts[0].workout.id, 120)
        for (number in 1..30) device.addGym("Gym $number")
    }

    private suspend fun question(device: SyncTestDevice) = (device.run.run() as Outcome.NeedsConfirmation).deletions
    private fun SyncTestDevice.deleteWorkouts(count: Int = Int.MAX_VALUE) = workouts.take(count).forEach { delete(it.workout.id) }
    private fun SyncTestDevice.noteAt(index: Int, notes: String) = note(workouts[index].workout.id, notes)
    private fun SyncTestDevice.notes() = workouts.map { it.workout.notes }.filter { it.isNotEmpty() }

    @Test
    fun aNoBringsBackWhatWasDeletedHere() = test {
        for (isQuit in listOf(false, true)) {
            val server = MemorySyncServer()
            val (one, other) = six(server)
            val before = one.read()
            one.noteAt(5, "Slept badly")
            one.deleteWorkouts(4)
            val question = question(one)
            assertTrue(question.onServer.size == 4 && question.here.isEmpty())
            one.run.refuse(question)
            if (isQuit) one.restart()
            sync(one)
            assertEquals(6, one.workouts.size)
            assertEquals(before.measurements, one.read().measurements)
            assertEquals("what else was changed goes up", 2, server.revision)
            sync(other)
            assertSame(one, other)
            assertEquals(listOf("Slept badly"), other.notes())
        }
    }

    @Test
    fun aNoToThemAndNothingElseIsNoRevision() = test {
        val (one, _) = six()
        val before = one.read()
        one.deleteWorkouts()
        one.run.refuse(question(one))
        sync(one)
        assertEquals(before, one.read())
        assertEquals(1, server.revision)
    }

    @Test
    fun aNoKeepsWhatWasDeletedElsewhere() = test {
        for (changes in listOf(false, true)) {
            val (one, other) = six(MemorySyncServer())
            val before = one.read()
            other.deleteWorkouts(4)
            other.run.confirm(question(other))
            sync(other)
            clock.advance()

            val question = question(one)
            assertTrue(question.here.size == 4 && question.onServer.isEmpty())
            one.run.refuse(question)
            if (changes) one.noteAt(0, "Slept badly")
            one.restart()
            if (changes) one.noteAt(1, "Slept well")
            sync(one)
            assertEquals(6, one.workouts.size)
            assertEquals(before.measurements, one.read().measurements)
            sync(other)
            assertEquals(6, other.workouts.size)
            assertSame(one, other)
            if (changes) assertEquals("Slept well", other.workouts[1].workout.notes)
        }
    }

    /** The other one deleted a gym, and meant it. */
    @Test
    fun theFewThatGoOnTheOtherSideAreNobodysQuestion() = test {
        val (one, other) = six()
        val gym = other.gyms[0].id
        other.delete(gym)
        sync(other)
        clock.advance()
        one.deleteWorkouts()
        val question = question(one)
        assertTrue(question.onServer.size == 6 && question.here.isEmpty())
        one.run.refuse(question)
        sync(one)
        assertEquals(6, one.workouts.size)
        assertFalse(one.read().holds(SyncRecord(SyncRecord.Kind.Gyms, SyncID.of(gym))))
    }

    /** The server's own change to one of them is the one that stands. */
    @Test
    fun whatComesBackIsAsTheServerHasItByNow() = test {
        val (one, other) = six()
        one.deleteWorkouts()
        val question = question(one)
        other.noteAt(0, "From the other")
        sync(other)
        one.run.refuse(question)
        sync(one)
        assertEquals(listOf("From the other"), one.notes())
        assertSame(one, other)
    }

    /** What was sent and never answered is on the server all the same, and deleted there like the rest. */
    @Test
    fun aNoAlsoHoldsForWhatThisDeviceNeverHeardArrived() = test {
        for (isFirst in listOf(false, true)) {
            val server = MemorySyncServer()
            val one = if (isFirst) SyncTestDevice(server, clock).also { for (number in 1..6) it.addWorkout("Workout $number") } else six(server).first.also { it.addWorkout("Evening") }
            one.noteAt(0, "Slept badly")
            one.runLosingTheAnswer()
            clock.advance()
            val before = one.read()
            one.deleteWorkouts()
            val question = question(one)
            assertEquals(before.workouts.size, question.onServer.size)
            assertEquals("each of them by name", before.workouts.size, (one.run.question as SyncRun.Question.Deletions).onServer.count)
            one.run.refuse(question)
            assertNull(one.run.question)
            sync(one)
            assertEquals(before.workouts to before.measurements, one.read().let { it.workouts to it.measurements })
            assertEquals(before.workouts, server.content!!.workouts)
        }
    }

    /** The gym is a record, and which gym a workout was at is in the workout: that was changed, and not deleted. */
    @Test
    fun aGymThatComesBackIsNoLongerTheOneOfItsWorkouts() = test {
        val (one, _) = pair { device ->
            for (number in 1..6) device.addGym("Gym $number")
            device.change(device.addWorkout("Morning")) { it.copy(gymId = device.gyms[0].id) }
        }
        one.gyms.forEach { one.delete(it.id) }
        one.run.refuse(question(one))
        sync(one)
        assertEquals(6, one.gyms.size)
        assertNull(one.workouts[0].workout.gymId)
    }

    // Set up from a backup

    /** The old phone stays in use, and the new one has all of its files. */
    @Test
    fun aDeviceFromTheBackupOfAnotherIsAnother() = test {
        val one = device()
        one.addWorkout("Morning")
        sync(one)
        val new = one.setUpAnother()
        sync(new)
        assertEquals("another name alone is no news", 1, server.revision)
        clock.advance()

        // The old one's answer gets lost, and the new one writes after it.
        val evening = one.addWorkout("Evening")
        one.runLosingTheAnswer()
        new.addWorkout("Noon")
        sync(new)
        assertEquals(3, new.workouts.size)
        assertEquals(2, server.content!!.writes.size)
        one.delete(evening)
        sync(one, new)
        assertEquals("what was deleted does not come back", listOf("Morning", "Noon"), one.workouts.map { it.workout.name }.sorted())
        assertSame(one, new)
    }

    @Test
    fun theNewOneDoesNotTakeTheOldOnesWriteForItsOwn() = test {
        val one = device()
        one.addWorkout("Morning")
        sync(one)
        one.addWorkout("Evening")
        one.runLosingTheAnswer()
        assertEquals(1, one.files.anchor()!!.sent.size)
        val new = one.setUpAnother()
        new.run.stamp()
        val anchor = new.files.anchor()!!
        assertTrue(anchor.sent.isEmpty())
        assertNotEquals(one.files.anchor()!!.device, anchor.device)
        sync(new, one)
        assertEquals(2, new.workouts.size)
        assertSame(one, new)
        assertEquals(2, server.revision)
    }
}
