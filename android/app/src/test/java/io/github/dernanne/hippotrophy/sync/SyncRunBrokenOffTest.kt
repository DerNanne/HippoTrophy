package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.sync.SyncLine.Request
import io.github.dernanne.hippotrophy.sync.SyncRun.Outcome
import io.github.dernanne.hippotrophy.sync.SyncRun.Step
import io.github.dernanne.hippotrophy.sync.SyncTestDevice.Quit
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Runs that do not get to their end: an answer gets lost, a save fails, the app
 * is quit — and the user and the other device go on all the same. After the iOS
 * app's `SyncRunBrokenOffTests`.
 */
class SyncRunBrokenOffTest : SyncRunTestCase() {
    private val SyncTestDevice.notes get() = workouts.map { it.workout.notes }
    private val SyncTestDevice.names get() = workouts.map { it.workout.name }

    // A lost answer

    /** The next run finds its own document there, and writes none. */
    @Test
    fun aLostAnswerMakesNoSecondRevision() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "Slept badly")
        one.runLosingTheAnswer()
        assertEquals(2, server.revision)
        sync(one)
        assertEquals(2, server.revision)
        sync(other)
        assertSame(one, other)
        assertTrue(one.told.isEmpty())
    }

    /** What was sent and then undone before anybody heard whether it got there: the server has it, and it is this device's to take back. */
    @Test
    fun whatIsTakenBackAfterALostAnswerStaysTakenBack() = test {
        for (othersWrite in listOf(true, false)) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock) { it.addWorkout("Morning"); it.addGym("North") }
            val (morning, evening, north) = Triple(one.workout("Morning"), one.addWorkout("Evening"), one.gyms[0].id)
            one.note(morning, "Slept badly")
            one.delete(north)
            one.runLosingTheAnswer()
            clock.advance()

            one.delete(evening)
            one.note(morning, "")
            one.addGym("North", north)
            one.run.stamp()
            assertTrue("as the server last said it", one.files.anchor()!!.pending.isEmpty())
            if (othersWrite) {
                sync(other)
                other.addMachine("Leg Press")
                sync(other)
            }
            sync(one, other, one)
            assertSame(one, other)
            assertEquals(listOf("Morning") to listOf(""), one.names to one.notes)
            assertEquals(listOf("North"), one.gyms.map { it.name })
            assertEquals(if (othersWrite) 1 else 0, one.machines.size)
        }
    }

    /** Another device got what was sent and undid it. That was done to what this one had sent, though this one never heard that it got there. */
    @Test
    fun whatAnotherUndoesAfterALostAnswerStaysUndone() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "Slept badly")
        one.addWorkout("Evening")
        one.runLosingTheAnswer()
        clock.advance()
        sync(other)
        other.delete(other.workout("Evening"))
        other.note(other.workout("Morning"), "")
        sync(other, one, other)
        assertSame(one, other)
        assertEquals(listOf("Morning") to listOf(""), one.names to one.notes)
    }

    /** The other one's clock is behind. Its change came after all the same: it was made to what this device had sent. */
    @Test
    fun aClockBehindUndoesNothing() = test {
        for (losesAnswer in listOf(false, true)) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock) { it.addWorkout("Morning") }
            clock.advance(600)
            one.note(one.workout("Morning"), "First")
            if (losesAnswer) one.runLosingTheAnswer() else sync(one)
            clock.advance(-120)
            sync(other)
            other.note(other.workout("Morning"), "First, and second")
            sync(other)
            clock.advance(300)
            sync(one, other)
            assertSame(one, other)
            assertEquals(listOf("First, and second"), one.notes)
        }
    }

    /** Given up here, on its way still: it gets there when this device has other news already, just before that. */
    @Test
    fun aWriteThatArrivesLateIsKnownAsThisDevices() = test {
        val (one, other) = pair()
        val evening = one.addWorkout("Evening")
        one.line.before = { if (it == Request.Write) throw IOException("timed out") }
        assertFails<IOException> { one.run.run() }
        val late = one.files.anchor()!!.own
        one.delete(evening)
        one.addGym("North")
        var isThere = false
        one.line.before = {
            if (it == Request.Write && !isThere) {
                isThere = true
                server.overwrite(late)
            }
        }
        sync(one, other)
        assertTrue(isThere)
        assertSame(one, other)
        assertTrue(one.workouts.isEmpty())
        assertEquals(1, one.gyms.size)
    }

    /** Three writes nobody answered; one of them gets there late, whichever, and the other device goes on with it, or takes something back. */
    @Test
    fun anyOfSeveralUnansweredWritesMayArrive() = test {
        for (which in 0..2) for (undoes in listOf(false, true)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning") }
            one.line.before = { if (it == Request.Write) throw IOException("timed out") }
            val late = listOf("A", "B", "C").mapIndexed { number, notes ->
                one.note(one.workout("Morning"), notes)
                if (number == 0) one.addWorkout("Evening")
                if (number == 1) one.delete(one.workout("Evening"))
                if (number == 2) one.addGym("North")
                assertFails<IOException> { one.run.run() }
                clock.advance()
                one.files.anchor()!!.own
            }
            server.overwrite(late[which])
            sync(other)
            other.addMachine("Leg Press")
            if (undoes) other.note(other.workout("Morning"), "")
            sync(other)
            clock.advance()

            one.line.before = {}
            sync(one, other, one)
            assertSame(one, other)
            assertEquals(listOf("Morning") to listOf(if (undoes) "" else "C"), one.names to one.notes)
            assertTrue(one.gyms.size == 1 && one.machines.size == 1)
        }
    }

    // Photos

    /** Two machines of one name are made one, and so are two exercises. The photo goes to the one that stays, and only this device has it. */
    @Test
    fun aPhotoNobodySentYetGoesWithWhatItWasOn() = test {
        val random = SyncTestRandom(1)
        val ids = List(4) { random.id() }.sorted()
        val (one, other) = pair()
        one.addMachine("Leg Press", ids[0])
        one.addExercise("Curl", ids[1])
        sync(one)
        other.addMachine("Leg Press", ids[2], photo = 8)
        other.addExercise("Curl", ids[3], photo = 9)
        sync(other, one)
        assertSame(one, other)
        assertEquals(listOf(8), one.machines.map { one.photoOf(it.id) })
        assertEquals(listOf(9), one.ownExercises.map { one.photoOf(it.id) })
    }

    /** Half a photo, left by whatever: it comes again. */
    @Test
    fun aPhotoSpoiltOnTheDeviceIsFetchedAgain() = test {
        val (one, other) = pair()
        val press = one.addMachine("Leg Press", photo = 1)
        sync(one)
        other.files.keepPhoto("spoilt".encodeToByteArray(), SyncTestDevice.hash(1), SyncFiles.Shelf.Coming)
        sync(other)
        assertSame(one, other)
        assertEquals("and not only its name", 1, other.photoOf(press))
        assertNull("it is in the store now", other.files.photo(SyncTestDevice.hash(1), SyncFiles.Shelf.Coming))
    }

    @Test
    fun photosWaitOnceAWorkoutHasBegun() = test {
        val (one, other) = pair()
        for (number in 1..5) one.addMachine("Machine $number", photo = number)
        one.line.before = { if (it is Request.PutPhoto) one.isTraining = true }
        assertEquals(Outcome.Resting, one.run.run())
        assertEquals(1, server.storedPhotos.size)
        one.line.before = {}
        one.isTraining = false
        sync(one)

        other.line.before = { if (it is Request.Photo) other.isTraining = true }
        assertEquals(Outcome.Resting, other.run.run())
        assertEquals(1, other.line.requests.count { it is Request.Photo })
        other.line.before = {}
        other.isTraining = false
        sync(other)
        assertSame(one, other)
    }

    // The first download

    /** A new device, and a workout on it before everything has come. */
    @Test
    fun whatIsMadeDuringTheFirstDownloadStays() = test {
        for (breaksOff in listOf(true, false)) {
            val server = MemorySyncServer()
            val one = SyncTestDevice(server, clock)
            for (number in 1..30) one.addWorkout("Workout $number")
            one.addMachine("Leg Press", photo = 1)
            sync(one)
            val new = SyncTestDevice(server, clock)
            new.line.before = {
                if (it is Request.Photo) {
                    if (breaksOff) throw IOException("timed out")
                    new.addWorkout("On the new one")
                }
            }
            if (breaksOff) {
                assertFails<IOException> { new.run.run() }
                new.addWorkout("On the new one")
                new.line.before = {}
            }
            sync(new, one)
            assertSame(one, new)
            assertEquals(31, one.workouts.size)
        }
    }

    // A save that fails

    private suspend fun failToSave(device: SyncTestDevice) {
        device.after = { if (it == Step.WroteStore) device.store.isFull = true }
        assertFails<MemoryStore.Full> { device.run.run() }
        device.after = {}
        device.store.isFull = false
        clock.advance()
    }

    /** No room for what came: the store is as it was, and it comes again — whether the app goes on or is quit, and the user with it. */
    @Test
    fun aSaveThatFailsLosesNothing() = test {
        for (goesOn in listOf(true, false)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning"); it.addWorkout("Evening"); it.addGym("North") }
            one.workouts.forEach { one.note(it.workout.id, "From one") }
            one.delete(one.gyms[0].id)
            one.addMachine("Leg Press", photo = 1)
            sync(one)
            val before = other.read()
            repeat(2) { failToSave(other) }
            assertEquals(before, other.read())
            if (goesOn) other.addGym("South") else other.restart()
            sync(other, one, other)
            assertSame(one, other)
            assertEquals(listOf("From one", "From one"), one.notes)
            assertEquals(1, one.machines.size)
            assertEquals(if (goesOn) listOf("South") else emptyList<String>(), one.gyms.map { it.name })
            assertEquals(if (goesOn) 3 else 2, server.revision)
            assertNull(other.files.next())
            assertEquals("told once", 1, other.told.size)
        }
    }

    private enum class Break { None, QuitsBeforeTheStore, QuitsAfterIt, CannotSave }

    private suspend fun run(device: SyncTestDevice, breaks: Break) {
        when (breaks) {
            Break.None -> sync(device)
            Break.CannotSave -> failToSave(device)
            else -> {
                device.after = { if (it == if (breaks == Break.QuitsAfterIt) Step.SavedStore else Step.KeptNext) throw Quit() }
                assertFails<Quit> { device.run.run() }
                device.after = {}
            }
        }
    }

    private suspend fun quit(device: SyncTestDevice, breaks: Break) {
        if (breaks == Break.QuitsBeforeTheStore || breaks == Break.QuitsAfterIt) device.restart()
    }

    /** Two lefts, and a right beside the second: the other store numbers the sides each for itself, and reads them in another order. */
    private fun addWithAGap(device: SyncTestDevice) {
        val id = device.addWorkout("Morning", reps = emptyList())
        val sets = listOf(1 to "left", 2 to "left", 2 to "right").map { (number, side) -> LoggedSet(SyncTestDevice.newRecordId(), number, side) }
        device.changeEntries(id) { entries -> entries.map { it.copy(sets = sets) } }
    }

    /**
     * What the store spells its own way is no change, wherever the run that
     * brought it was broken off: not written back, and not in the way of what
     * others do next.
     */
    @Test
    fun anotherSpellingIsNoChange() = test {
        for (breaks in Break.entries) for (othersGoOn in listOf(true, false)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock)
            addWithAGap(one)
            sync(one)
            val before = server.content!!.workouts.values.map { it.exercises }
            run(other, breaks)
            clock.advance()
            if (othersGoOn) {
                one.note(one.workout("Morning"), "Slept badly")
                sync(one)
                clock.advance()
            }
            quit(other, breaks)
            sync(other)
            assertNotEquals("or this tests nothing", before, other.read().workouts.values.map { it.exercises })
            sync(one)
            assertEquals("$breaks", before, server.content!!.workouts.values.map { it.exercises })
            assertEquals(listOf(if (othersGoOn) "Slept badly" else ""), one.notes)
            assertEquals(if (othersGoOn) 3 else 2, server.revision)
        }
    }

    /** And what came that way is taken back as it came: how the store spells it is no change of the user's since. */
    @Test
    fun whatTheStoreSpellsItsOwnWayCanBeTakenBack() = test {
        val (one, other) = pair()
        addWithAGap(one)
        sync(one, other)
        val item = other.run.notice!!.items.first()
        assertTrue(item.change == SyncNotice.Change.Added && !item.isOvertaken)
        assertTrue(other.run.undo(item.id)!!.overtaken.isEmpty())
        assertTrue(other.workouts.isEmpty())
    }

    /** An own exercise of the other's that is the catalog's here is not in what the store reads as. That does not delete it. */
    @Test
    fun anExerciseTheCatalogHasHereStaysTheOthers() = test {
        for (breaks in Break.entries) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock)
            val id = SyncTestDevice.newRecordId()
            other.edit { it.copy(exercises = it.exercises + hoverPress(id)) }
            sync(other)
            one.addExercise("Hover Press", id)
            one.addWorkout("Morning")
            sync(one)
            run(other, breaks)
            quit(other, breaks)
            sync(other, one)
            assertEquals("$breaks", 1, server.content!!.exercises.size)
            assertEquals(1, one.ownExercises.size)
        }
    }

    private suspend fun restartInVain(device: SyncTestDevice) {
        device.lockFiles(true)
        assertFails<Exception> { device.restart() }
        device.lockFiles(false)
        device.after = {}
        clock.advance()
    }

    /** The run was to make two gyms one, and did not get to it; until the next one a workout is added at the one that goes. */
    @Test
    fun aWorkoutAtAGymThatIsFoldedLaterKeepsIt() = test {
        val random = SyncTestRandom(2)
        val ids = List(2) { random.id() }.sorted()
        val (one, other) = pair()
        one.addGym("Home", ids[0])
        sync(one)
        other.addGym("Home", ids[1])
        fun atHome(name: String) = other.addWorkout(name).let { id -> other.change(id) { it.copy(gymId = other.gyms[0].id) } }
        atHome("Morning")
        run(other, Break.QuitsBeforeTheStore)
        restartInVain(other)
        atHome("Evening")
        sync(other, one)
        assertSame(one, other)
        assertEquals(1, one.gyms.size)
        assertEquals(listOf(one.gyms[0].id, one.gyms[0].id), one.workouts.map { it.workout.gymId })
    }

    /**
     * The run did not get to the store, and before anybody looked the user
     * deleted the very gym the other one had. So part of what was to come is
     * there; the rest still has to, also after another restart.
     */
    @Test
    fun whatHasNotComeYetIsRememberedAcrossARestart() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addGym("North") }
        one.note(one.workout("Morning"), "From one")
        one.delete(one.gyms[0].id)
        sync(one)
        run(other, Break.QuitsBeforeTheStore)
        restartInVain(other)
        other.delete(other.gyms[0].id)
        other.run.stamp()
        assertEquals(listOf(SyncRecord.Kind.Workouts), other.files.anchor()!!.withheld.map { it.kind })
        other.restart()
        sync(other, one)
        assertSame(one, other)
        assertEquals(listOf("From one"), one.notes)
        assertTrue(one.gyms.isEmpty())
        assertEquals(2, server.revision)
    }

    /** The server has it, and the anchor that says so could not be written. The next run writes it, though nothing else has changed. */
    @Test
    fun anAnchorThatCouldNotBeWrittenIsWrittenLater() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "Slept badly")
        one.after = { if (it == Step.SentDocument) one.lockFiles(true) }
        assertFails<IOException> { one.run.run() }
        one.after = {}
        one.lockFiles(false)
        assertTrue(one.files.anchor()!!.etag!!.startsWith("1-"))
        sync(one)
        assertTrue(one.files.anchor()!!.etag!!.startsWith("2-"))
        assertEquals(2, server.revision)
    }

    /** The store has what came, the anchor could not be written. What the user then does to the same records is the user's. */
    @Test
    fun whatIsDoneBeforeTheAnchorIsWrittenStands() = test {
        for (isQuit in listOf(true, false)) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock) { it.addWorkout("Morning"); it.addGym("North") }
            one.note(one.workout("Morning"), "From one")
            one.addGym("South")
            sync(one)
            other.after = { if (it == Step.SavedStore) other.lockFiles(true) }
            assertFails<IOException> { other.run.run() }
            other.after = {}
            other.lockFiles(false)
            clock.advance()

            other.note(other.workout("Morning"), "From one, and the other")
            // After a restart nobody can tell that from one that had not come.
            if (!isQuit) other.delete(other.gyms.first { it.name == "South" }.id)
            other.addMachine("Leg Press")
            if (isQuit) other.restart()
            other.run.stamp()
            assertNull(other.files.next())
            assertEquals("written now", other.read(), other.files.anchor()!!.reading)

            sync(other, one)
            assertSame(one, other)
            assertEquals(listOf("From one, and the other"), one.notes)
            assertEquals(if (isQuit) listOf("North", "South") else listOf("North"), one.gyms.map { it.name }.sorted())
            assertEquals(1, one.machines.size)
        }
    }

    /** What was begun cannot be looked into at launch, and the app goes on: the next run does it, around what the user did meanwhile. */
    @Test
    fun aRecoveryThatFailsIsMadeUpFor() = test {
        for (step in listOf(Step.KeptNext, Step.SavedStore)) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock) { it.addWorkout("Morning"); it.addWorkout("Evening"); it.addGym("North") }
            one.workouts.forEach { one.note(it.workout.id, "From one") }
            one.delete(one.gyms[0].id)
            sync(one)
            other.after = { if (it == step) throw Quit() }
            assertFails<Quit> { other.run.run() }
            restartInVain(other)
            other.note(other.workout("Morning"), "From the other")
            other.addMachine("Leg Press")
            sync(other, one)
            assertSame(one, other)
            assertEquals(listOf("From one", "From the other"), one.notes.sorted())
            assertTrue(one.gyms.isEmpty() && one.machines.size == 1)
        }
    }

    /** An update in between reads the catalog under another build. That says nothing about whether the run got to the store. */
    @Test
    fun anUpdateAfterABrokenRunDoesNotConfuseIt() = test {
        for (step in listOf(Step.KeptNext, Step.SavedStore)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning") }
            other.note(other.workout("Morning"), "Slept badly")
            sync(other)
            one.after = { if (it == step) throw Quit() }
            assertFails<Quit> { one.run.run() }
            one.store.build += 1
            one.restart()
            assertNull(one.files.next())
            sync(one)
            assertEquals(listOf("Slept badly"), one.notes)
            assertEquals("told once, whenever that was", listOf(1), one.told.map { it.serverChanged.size })
            assertEquals(listOf("Slept badly"), server.content!!.workouts.values.map { it.notes })
        }
    }
}
