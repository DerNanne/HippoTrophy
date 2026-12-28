package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncLine.Request
import io.github.dernanne.hippotrophy.sync.SyncRun.Outcome
import java.io.IOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A device and a server that have never met: who gives what to whom, and when the user is asked. After the iOS app's `SyncRunFirstTimeTests`. */
class SyncRunFirstTimeTest : SyncRunTestCase() {
    private val SyncTestDevice.names get() = workouts.map { it.workout.name }

    @Test
    fun theFirstDeviceGivesTheServerWhatItHas() = test {
        val device = device()
        device.addWorkout("Morning")
        device.addMachine("Leg Press", photo = 1)
        sync(device)
        assertEquals(1, server.revision)
        assertTrue(server.content!!.differingFrom(device.read()).isEmpty())
        assertEquals(listOf(clock.now), server.content!!.stamps.workouts.values.toList())
        assertEquals(setOf(SyncTestDevice.hash(1)), server.storedPhotos.keys)
    }

    @Test
    fun anEmptyDeviceTakesWhatTheServerHas() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addMachine("Leg Press", photo = 1) }
        assertSame(one, other)
        assertEquals(1, other.photoOf(other.machines[0].id))
        assertEquals("taking it gives the server nothing new", 1, server.revision)
        assertNull("nobody wants to read all of it", other.run.notice)
    }

    @Test
    fun aServerWithNothingOfTheUsersGetsWhatTheDeviceHas() = test {
        val (one, _) = pair()
        assertEquals(1, server.revision)
        val third = device()
        third.addWorkout("Morning")
        sync(third, one)
        assertSame(one, third)
        assertEquals(1, one.workouts.size)
    }

    private suspend fun twoWithData(): Pair<SyncTestDevice, SyncTestDevice> {
        val (one, other) = device() to device()
        one.addWorkout("Morning")
        one.addGym("North")
        sync(one)
        clock.advance()
        for (number in 1..7) other.addWorkout("Evening $number")
        return one to other
    }

    @Test
    fun whereBothHaveDataNothingHappensUntilTheUserChooses() = test {
        val (_, other) = twoWithData()
        val (before, kept) = other.read() to server.document
        repeat(2) { assertEquals(Outcome.NeedsChoice, other.run.run()) }
        val question = other.run.question as SyncRun.Question.WhoseData
        assertEquals(7 to 1, question.here.workouts to question.onServer.workouts)
        assertEquals(before, other.read())
        assertArrayEquals(kept, server.document)
        assertNull(other.files.anchor())
    }

    /** The choice is the confirmation: the brake does not ask again. */
    @Test
    fun theServersDataTakeThePlaceOfTheDevices() = test {
        val (one, other) = twoWithData()
        assertEquals(Outcome.Synced, other.run.run(SyncAnchor.Choice.Server))
        assertSame(one, other)
        assertEquals(listOf("Morning"), other.names)
        assertEquals(1, server.revision)
    }

    @Test
    fun theDevicesDataTakeThePlaceOfTheServers() = test {
        val (one, other) = twoWithData()
        val before = other.read()
        assertEquals(Outcome.Synced, other.run.run(SyncAnchor.Choice.Device))
        assertEquals(before, other.read())
        assertEquals(2, server.revision)
        sync(one)
        assertSame(one, other)
        assertTrue(server.content!!.differingFrom(before).isEmpty())
    }

    /** What was set there on an exercise this app is too old to know is not this device's to take away. */
    @Test
    fun theDevicesDataLeaveTheSettingsOfUnknownExercises() = test {
        val (_, other) = twoWithData()
        val (known, setting) = other.catalogExercises.first().catalogKey!! to SyncDocument.CatalogSetting(restSeconds = 75)
        server.overwrite(server.content!!.copy(catalogSettings = mapOf("hover-press" to setting, known to setting)))
        assertEquals(Outcome.Synced, other.run.run(SyncAnchor.Choice.Device))
        assertEquals("the others are as they are here", mapOf("hover-press" to setting), server.content!!.catalogSettings)
        other.edit { it.copy(exercises = it.exercises + hoverPress(SyncTestDevice.newRecordId())) }
        sync(other)
        assertEquals("and waits for the catalog here", 75, other.catalogExercises.first { it.catalogKey == "hover-press" }.restSeconds)
        assertEquals(setting, server.content!!.catalogSettings["hover-press"])
    }

    /** The choice is a yes to what it deletes, on either side, and to nothing after that. */
    @Test
    fun theYesOfAChoiceIsForThatChoiceAlone() = test {
        for (choice in SyncAnchor.Choice.entries) for (losesAnswer in listOf(true, false)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice(server, clock) to SyncTestDevice(server, clock)
            for (number in 1..30) one.addWorkout("Morning $number")
            for (number in 1..30) other.addWorkout("Evening $number")
            sync(one)
            assertEquals(Outcome.NeedsChoice, other.run.run())
            if (losesAnswer && choice == SyncAnchor.Choice.Device) {
                other.line.after = { if (it == Request.Write) throw IOException("lost") }
                assertFails<IOException> { other.run.run(choice) }
                other.line.after = {}
                sync(other)
            } else {
                assertEquals(Outcome.Synced, other.run.run(choice))
            }
            assertEquals(setOf(if (choice == SyncAnchor.Choice.Server) "Morning" else "Evening"), other.names.map { it.take(7) }.toSet())
            assertEquals(30, server.content!!.workouts.size)
            assertEquals(DeletionBrake.Deletions(), other.files.anchor()!!.confirmed)

            // Days later something goes wrong.
            other.workouts.forEach { other.delete(it.workout.id) }
            assertTrue(other.run.run() is Outcome.NeedsConfirmation)
            assertEquals(30, server.content!!.workouts.size)
        }
    }

    /** The same data on both sides, so that nothing is written: the yes is used up all the same. */
    @Test
    fun aChoiceThatChangesNothingLeavesNoYes() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        server.restore(server.document!!, revision = 9)
        assertEquals(Outcome.NeedsChoice, one.run.run())
        assertEquals(Outcome.Synced, one.run.run(SyncAnchor.Choice.Device))
        assertEquals(9, server.revision)
        assertEquals(DeletionBrake.Deletions(), one.files.anchor()!!.confirmed)
    }

    /**
     * A device set up from an old copy of itself still has a gym, a machine and
     * an exercise that went into others since, which may be gone by now. Its
     * data stand, as it has them, under the ids they went to.
     */
    @Test
    fun whatWentElsewhereSinceGoesThereForTheDevicesData() = test {
        for (isGone in listOf(false, true)) {
            val server = MemorySyncServer()
            val one = SyncTestDevice(server, clock)
            val workout = one.addWorkout("Morning")
            val (gym, press) = one.addGym("Home") to one.addMachine("Leg Press", photo = 1)
            val curl = one.addExercise("Curl", photo = 2)
            one.setMachines(gym, listOf(press))
            one.changeExercise(curl.id) { it.copy(restSeconds = 120) }
            one.change(workout) { it.copy(gymId = gym) }
            one.addEntry(curl, workout, listOf(5.0))
            one.changeEntries(workout) { entries -> entries.dropLast(1) + entries.last().copy(machineId = press) }
            val before = one.read()

            val (newGym, newPress, newCurl) = Triple(newSyncID(), newSyncID(), newSyncID())
            val there = SyncDocument(
                gyms = if (isGone) emptyMap() else mapOf(newGym to SyncDocument.Gym("Elsewhere", emptyList())),
                machines = if (isGone) emptyMap() else mapOf(newPress to SyncDocument.Machine("Press")),
                exercises = if (isGone) emptyMap() else mapOf(newCurl to before.exercises.getValue(SyncID.of(curl.id)).copy(restSeconds = null, photo = null)),
                redirects = SyncDocument.Redirects(
                    gyms = mapOf(SyncID.of(gym) to newGym), machines = mapOf(SyncID.of(press) to newPress),
                    exercises = mapOf(SyncID.of(curl.id) to SyncDocument.ExerciseRedirect(ExerciseRef.Own(newCurl), emptyList())),
                ),
                workouts = mapOf(newSyncID() to before.workouts.values.first().copy(gym = null, exercises = emptyList())),
            )
            server.overwrite(there)

            assertEquals(Outcome.Synced, one.run.run(SyncAnchor.Choice.Device))
            assertEquals(listOf("Morning"), one.names)
            assertEquals(listOf(newGym to "Home"), one.gyms.map { SyncID.of(it.id) to it.name })
            assertEquals(listOf(newPress), one.read().gyms.values.flatMap { it.machines })
            assertEquals(listOf("Leg Press" to 1), one.machines.map { it.name to one.photoOf(it.id) })
            assertEquals(listOf(Triple(newCurl, 120, 2)), one.ownExercises.map { Triple(SyncID.of(it.id), it.restSeconds, one.photoOf(it.id)) })
            val stored = one.read().workouts.values.first()
            assertEquals(newGym, stored.gym)
            assertEquals(ExerciseRef.Own(newCurl) to newPress, stored.exercises.last().let { it.exercise to it.machine })
            assertTrue(server.content!!.differingFrom(one.read()).isEmpty())
        }
    }

    /** The server's document has an entry nobody knows the name of, so it cannot be merged. That is no choice made: the next run asks again. */
    @Test
    fun aChoiceThatCannotBeCarriedOutIsNone() = test {
        val (one, other) = twoWithData()
        val whole = server.content!!
        val broken = whole.copy(workouts = whole.workouts.mapValues { (_, it) -> it.copy(exercises = it.exercises.map { entry -> entry.copy(exercise = ExerciseRef.Own(newSyncID()), name = null) }) })
        server.overwrite(broken)
        val before = other.read()
        assertFails<DocumentMerge.Problem> { other.run.run(SyncAnchor.Choice.Server) }
        assertNull(other.files.anchor())
        assertEquals(before, other.read())

        server.overwrite(whole)
        assertEquals(Outcome.NeedsChoice, other.run.run())
        assertEquals(Outcome.Synced, other.run.run(SyncAnchor.Choice.Server))
        sync(one)
        assertSame(one, other)
    }

    /** The choice stands, whatever happens to the run it was made for. */
    @Test
    fun aChoiceIsNotAskedForAgainWhenTheRunIsBrokenOff() = test {
        val (one, other) = twoWithData()
        one.addMachine("Leg Press", photo = 1)
        sync(one)
        other.line.before = { if (it is Request.Photo) throw IOException("timed out") }
        assertFails<IOException> { other.run.run(SyncAnchor.Choice.Server) }
        assertEquals("not touched before all photos are there", 7, other.workouts.size)
        other.line.before = {}
        other.restart()
        sync(other)
        assertSame(one, other)
    }

    /** The first document got lost on the way, and another device was quicker. */
    @Test
    fun whoComesSecondToAnEmptyServerIsAsked() = test {
        val (one, other) = device() to device()
        one.addWorkout("Morning")
        other.addWorkout("Evening")
        one.line.before = { if (it == Request.Write) throw IOException("timed out") }
        assertFails<IOException> { one.run.run() }
        one.line.before = {}
        sync(other)
        assertEquals(Outcome.NeedsChoice, one.run.run())
        assertEquals(listOf("Morning"), one.names)
    }

    /** The same, but it was the answer that got lost. */
    @Test
    fun aFirstDocumentWithoutAnAnswerIsStillOnesOwn() = test {
        val (one, other) = device() to device()
        one.addWorkout("Morning")
        one.runLosingTheAnswer()
        sync(other)
        other.addGym("North")
        sync(other, one)
        assertSame(one, other)
        assertEquals(2, server.revision)
    }
}
