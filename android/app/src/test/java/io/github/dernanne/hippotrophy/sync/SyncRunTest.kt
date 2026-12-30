package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.sync.SyncLine.Request
import io.github.dernanne.hippotrophy.sync.SyncRun.Outcome
import io.github.dernanne.hippotrophy.sync.SyncRun.Step
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * One run after another, against the server in memory: what each of them brings
 * here and there, and what it does when something is in the way. After the iOS
 * app's `SyncRunTests`.
 */
class SyncRunTest : SyncRunTestCase() {
    private val serverNotes get() = server.content!!.workouts.values.map { it.notes }

    // One run after another

    @Test
    fun aChangeReachesTheOtherDevice() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "Slept badly")
        sync(one, other)
        assertEquals("Slept badly", other.workouts[0].workout.notes)
        assertEquals(listOf(listOf("workouts/${SyncID.of(one.workout("Morning"))}")), other.told.map { it.serverChanged })
        assertTrue("nothing came here", one.told.isEmpty())
        assertEquals(1, other.brought - 1)
        assertEquals(2, server.revision)
    }

    @Test
    fun changesToDifferentRecordsMeet() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addGym("North") }
        one.note(one.workout("Morning"), "Slept badly")
        other.renameGym(other.gyms[0].id, "South")
        sync(one, other, one)
        assertSame(one, other)
        assertEquals("South", one.gyms[0].name)
        assertEquals("Slept badly", one.workouts[0].workout.notes)
    }

    /** Of two changes to one record the later one stands, whoever comes to the server first. */
    @Test
    fun theLaterOfTwoChangesStands() = test {
        for (laterOneFirst in listOf(true, false)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning") }
            one.note(one.workout("Morning"), "Earlier")
            one.run.stamp()
            clock.advance()
            other.note(other.workout("Morning"), "Later")
            other.run.stamp()
            clock.advance()
            if (laterOneFirst) sync(other, one, other) else sync(one, other, one)
            assertSame(one, other)
            assertEquals("Later", one.workouts[0].workout.notes)
            val conflict = DocumentMerge.Report.Conflict(
                "workouts/${SyncID.of(one.workout("Morning"))}", if (laterOneFirst) DocumentMerge.Side.Server else DocumentMerge.Side.Own,
            )
            assertEquals(listOf(conflict), (if (laterOneFirst) one else other).told.flatMap { it.conflicts })
        }
    }

    @Test
    fun withoutAChangeThereIsOneQuestionAndNoRevision() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addMachine("Leg Press", photo = 1) }
        for (device in listOf(one, other, one, other)) {
            clock.advance()
            sync(device)
        }
        assertEquals(1, server.revision)
        assertEquals(listOf<Request>(Request.Fetch, Request.Fetch), one.line.requests)
        assertTrue(one.told.isEmpty() && other.told.isEmpty())
    }

    @Test
    fun aChangeTakenBackIsNone() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val id = one.workout("Morning")
        one.change(id) { it.copy(name = "Evening") }
        one.run.stamp()
        assertEquals(1, one.files.anchor()!!.pending.size)
        one.change(id) { it.copy(name = "Morning") }
        sync(one)
        assertEquals(1, server.revision)
    }

    /** A new build brings a new catalog: that goes up once. */
    @Test
    fun aNewerBuildWritesItsCatalogOnce() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.store.build += 1
        one.restart()
        sync(one, other, one, other)
        assertEquals(2, server.revision)
        assertEquals(one.store.build, server.content!!.catalog.writtenByBuild)
    }

    @Test
    fun aPhotoTheServerHasIsNotSentAgain() = test {
        val (one, _) = pair { it.addMachine("Leg Press", photo = 1) }
        one.addMachine("Chest Press", photo = 1)
        one.addMachine("Row", photo = 2)
        sync(one)
        assertEquals(listOf(Request.Fetch, Request.Photos, Request.PutPhoto(SyncTestDevice.hash(2)), Request.Write), one.line.requests)
    }

    /** The server names the photos it lacks, also one it once had. */
    @Test
    fun aPhotoTheServerLostIsSentAgain() = test {
        val (one, _) = pair { it.addMachine("Leg Press", photo = 1); it.addWorkout("Morning") }
        server.storedPhotos.clear()
        one.note(one.workout("Morning"), "Slept badly")
        sync(one)
        assertEquals(listOf(Request.Fetch, Request.Write, Request.PutPhoto(SyncTestDevice.hash(1)), Request.Write), one.line.requests)
        assertEquals(1, server.storedPhotos.size)
    }

    /** Another picture was chosen while the first was on its way: that one is wanted now. */
    @Test
    fun aPhotoReplacedWhileItGoesUpIsNoProblem() = test {
        val (one, other) = pair()
        val press = one.addMachine("Leg Press", photo = 1)
        one.line.before = { if (it == Request.Photos && one.photoOf(press) == 1) one.setPhoto(press, 2) }
        sync(one, other)
        assertEquals(2, other.photoOf(press))
    }

    // Somebody else writes meanwhile

    @Test
    fun whoComesSecondMergesAndWritesAgain() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addGym("North") }
        one.note(one.workout("Morning"), "Slept badly")
        // The other's change arrives between this one's question and its write.
        val earlier = server.document!!
        other.renameGym(other.gyms[0].id, "South")
        sync(other)
        val content = server.document!!
        server.restore(earlier, revision = 1, asNewSet = false)
        var written = false
        one.line.before = {
            if (it == Request.Write && !written) {
                written = true
                server.overwrite(content)
            }
        }
        sync(one)
        assertEquals(2, one.line.requests.count { it == Request.Write })
        assertEquals(listOf("South"), server.content!!.gyms.values.map { it.name })
        assertEquals(listOf("Slept badly"), serverNotes)
    }

    /** Someone who keeps writing: three rounds at once, then with a pause before each, and an end. */
    @Test
    fun whoNeverGetsToWriteTriesAgainLater() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "Slept badly")
        var number = 0
        one.line.before = {
            if (it == Request.Write) {
                number += 1
                val content = server.content!!
                server.overwrite(content.copy(gyms = content.gyms + (newSyncID() to SyncDocument.Gym("Gym $number", emptyList()))))
            }
        }
        assertEquals(Outcome.Later, one.run.run())
        assertEquals(6, number)
        assertEquals(3, one.pauses)
        one.line.before = {}
        sync(one)
        assertEquals(listOf("Slept badly"), serverNotes)
        assertEquals(6, one.gyms.size)
    }

    /**
     * The user goes on while a run waits for the server. What was changed during
     * the fetch goes up with it, what was changed during the write with the next
     * one; none of it is lost or undone.
     */
    @Test
    fun whatIsChangedDuringARunIsNotLost() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addGym("North") }
        val id = one.workout("Morning")
        other.renameGym(other.gyms[0].id, "South")
        sync(other)
        one.note(id, "First")
        one.line.before = {
            if (it == Request.Fetch) one.note(id, "During the fetch")
            if (it == Request.Write) {
                one.note(id, "During the write")
                one.run.stamp()
            }
        }
        sync(one)
        assertEquals(listOf("During the fetch"), serverNotes)
        assertEquals("During the write", one.workouts[0].workout.notes)
        one.line.before = {}
        sync(one, other)
        assertSame(one, other)
        assertEquals("During the write", other.workouts[0].workout.notes)
        assertEquals("South", other.gyms[0].name)
    }

    @Test
    fun twoRunsAtOnceAreOne() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val (asked, goOn) = CompletableDeferred<Unit>() to CompletableDeferred<Unit>()
        one.line.before = { asked.complete(Unit); goOn.await() }
        coroutineScope {
            val first = async { one.run.run() }
            asked.await()
            assertEquals(Outcome.AlreadyRunning, one.run.run())
            assertNull(one.run.undo())
            goOn.complete(Unit)
            assertEquals(Outcome.Synced, first.await())
        }
        sync(one)
    }

    // A workout is being trained

    @Test
    fun whileTrainingNothingIsLookedAtOrAsked() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val before = one.files.anchor()
        one.isTraining = true
        one.note(one.workout("Morning"), "Half a workout")
        one.run.stamp()
        assertEquals(Outcome.Resting, one.run.run())
        assertEquals(before, one.files.anchor())
        assertTrue(one.line.requests.isEmpty())
        one.isTraining = false
        sync(one)
        assertEquals(2, server.revision)
    }

    /** Started during the fetch: what came is left for the next run. */
    @Test
    fun aWorkoutStartedDuringTheFetchIsLeftAlone() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        other.note(other.workout("Morning"), "Slept badly")
        sync(other)
        one.line.after = { one.isTraining = true }
        assertEquals(Outcome.Resting, one.run.run())
        assertEquals("", one.workouts[0].workout.notes)
        one.line.after = {}
        one.isTraining = false
        sync(one)
        assertEquals("Slept badly", one.workouts[0].workout.notes)
    }

    /** Started while a photo goes up: the document stays here. */
    @Test
    fun aWorkoutStartedBeforeTheWriteHoldsItBack() = test {
        val (one, _) = pair()
        one.addMachine("Leg Press", photo = 1)
        one.line.after = { if (it is Request.PutPhoto) one.isTraining = true }
        assertEquals(Outcome.Resting, one.run.run())
        assertFalse(Request.Write in one.line.requests)
        one.isTraining = false
        sync(one)
        assertEquals(1, server.content!!.machines.size)
    }

    // A lot would go

    private fun many(device: SyncTestDevice) {
        for (number in 1..6) device.addWorkout("Workout $number")
        for (number in 1..30) device.addGym("Gym $number")
    }

    private suspend fun question(device: SyncTestDevice) = (device.run.run() as Outcome.NeedsConfirmation).deletions

    @Test
    fun deletingALotHereWaitsForAYesBeforeItReachesTheServer() = test {
        val (one, other) = pair(::many)
        val gone = one.workouts.take(4).map { it.workout.id }
        gone.forEach(one::delete)
        val records = gone.map { SyncRecord(SyncRecord.Kind.Workouts, SyncID.of(it)) }.toSet()
        val deletions = DeletionBrake.Deletions(onServer = records)
        repeat(2) { assertEquals(deletions, question(one)) }
        assertEquals(1, server.revision)
        one.run.confirm(deletions)
        one.restart()
        sync(one)
        assertEquals(2, server.revision)
        assertEquals(DeletionBrake.Deletions(), one.files.anchor()!!.confirmed)

        // The other device asks for itself.
        assertEquals(DeletionBrake.Deletions(here = records), question(other))
        assertEquals(6, other.workouts.size)
        other.run.confirm(DeletionBrake.Deletions(here = records))
        sync(other)
        assertSame(one, other)
    }

    /** The yes was to those that were shown. */
    @Test
    fun aYesDoesNotCoverWhatIsDeletedAfterIt() = test {
        val (one, _) = pair(::many)
        one.gyms.take(21).forEach { one.delete(it.id) }
        val shown = question(one)
        assertEquals(21, shown.onServer.size)
        one.run.confirm(shown)
        one.workouts.forEach { one.delete(it.workout.id) }
        assertEquals(27, question(one).onServer.size)
        assertEquals(1, server.revision)
    }

    // The server is not what it was

    @Test
    fun anotherSetOfDataIsTheUsersToChoose() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val earlier = server.document!!
        one.note(one.workout("Morning"), "Slept badly")
        sync(one)
        server.restore(earlier, revision = 7)
        assertEquals(Outcome.NeedsChoice, one.run.run())
        assertEquals("Slept badly", one.workouts[0].workout.notes)
        assertEquals(Outcome.Synced, one.run.run(SyncAnchor.Choice.Device))
        assertEquals(listOf("Slept badly"), serverNotes)
        assertEquals(server.datasetId, one.files.anchor()!!.datasetId)
    }

    /** The same without a new id: the file itself was put back by hand. */
    @Test
    fun anEarlierCopyPutBackIsNotTakenForTheServersChange() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val earlier = server.document!!
        one.note(one.workout("Morning"), "Slept badly")
        sync(one)
        server.restore(earlier, revision = 1, asNewSet = false)
        assertEquals(Outcome.NeedsChoice, one.run.run())
        assertEquals("Slept badly", one.workouts[0].workout.notes)
    }

    /** A copy put back that is what this device knows: nothing to choose. */
    @Test
    fun theSameDocumentInAnotherSetGoesOn() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        server.restore(server.document!!, server.revision)
        one.note(one.workout("Morning"), "Slept badly")
        sync(one)
        assertEquals(2, server.revision)
        assertEquals(server.datasetId, one.files.anchor()!!.datasetId)
    }

    @Test
    fun aNewerFormatAsksForAnUpdateAndLeavesAllAsItIs() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val before = one.read()
        server.overwrite("""{"syncFormat":4,"something":"new"}""".encodeToByteArray())
        assertEquals(Outcome.NeedsUpdate, one.run.run())
        assertEquals(before, one.read())
        assertEquals(2, server.revision)
    }

    /** Nobody writes a document that cannot be read: an error, not a reason to write over it. */
    @Test
    fun aDocumentThatCannotBeReadIsLeftThere() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        val broken = "<html>".encodeToByteArray()
        server.overwrite(broken)
        one.note(one.workout("Morning"), "Slept badly")
        assertFails<SyncReadException.Unreadable> { one.run.run() }
        assertArrayEquals(broken, server.document)
    }

    @Test
    fun aBusyServerIsForLater() = test {
        val (one, _) = pair()
        one.line.before = { throw SyncServer.Refusal.Busy(5.0) }
        assertEquals(Outcome.Later, one.run.run())
    }

    @Test
    fun aPhotoThatIsNotTheOneNamedIsNotTaken() = test {
        val (one, other) = pair()
        one.addMachine("Leg Press", photo = 1)
        sync(one)
        val before = other.read()
        other.line.photoInstead = SyncTestDevice.photo(2)
        assertFails<SyncRun.Problem.WrongPhoto> { other.run.run() }
        assertEquals(before, other.read())
        other.line.photoInstead = null
        sync(other)
        assertSame(one, other)
    }

    /**
     * An entry that is in two workouts, as a server's document may have it and
     * this app's store cannot: said by name, and nothing is changed. Once it
     * is put right elsewhere, it goes on.
     */
    @Test
    fun anEntryInTwoWorkoutsIsSaidByNameAndChangesNothing() = test {
        val (one, other) = pair { it.addWorkout("Morning"); it.addWorkout("Evening") }
        val content = server.content!!
        val entry = content.workouts.values.first().exercises[0]
        val broken = content.copy(workouts = content.workouts.mapValues { (_, it) -> it.copy(exercises = listOf(entry), notes = "From elsewhere") })
        server.overwrite(broken)
        val (before, anchor) = one.read() to one.files.anchor()
        repeat(2) {
            val problem = assertFails<SyncRun.Problem.EntryTwice> { one.run.run() }
            assertEquals(setOf("Morning", "Evening"), problem.holders.map { it.name }.toSet())
        }
        one.restart()
        assertEquals(before, one.read())
        assertEquals(anchor, one.files.anchor())
        assertNull(one.files.next())
        assertNull(one.run.notice)

        server.overwrite(content.copy(workouts = content.workouts.mapValues { (_, it) -> it.copy(notes = "Put right") }))
        sync(one, other)
        assertSame(one, other)
        assertEquals(setOf("Put right"), one.workouts.map { it.workout.notes }.toSet())
    }

    // What stays out of the store

    @Test
    fun withoutHealthDataMeasurementsAreLeftAloneOnBothSides() = test {
        val (one, other) = pair { it.measure(it.addWorkout("Morning"), 120) }
        fun SyncTestDevice.average(name: String) = workouts.first { it.workout.name == name }.workout.heartRate?.average
        // The other has its own measurement, and is not to say so.
        other.withHealthData = false
        other.measure(other.addWorkout("Evening"), 140)
        other.note(other.workout("Morning"), "Slept badly")
        sync(other)
        assertEquals(listOf(120), server.content!!.measurements.values.map { it.heartRate?.average })

        // What changes there does not come here …
        sync(one)
        one.measure(one.workout("Morning"), 125)
        sync(one, other)
        assertEquals(120, other.average("Morning"))
        val revision = server.revision
        sync(other)
        assertEquals(revision, server.revision)

        // … until it may, and then the other way, too.
        other.withHealthData = true
        sync(other, one)
        assertSame(one, other)
        assertEquals(setOf(125, 140), one.workouts.map { it.workout.heartRate?.average }.toSet())
    }

    /**
     * The switch is the user's at any moment, and a run goes by what it said
     * when it began on the store: half with and half without, the anchor would
     * say of a measurement that it is known here, or went out, when it did not.
     */
    @Test
    fun healthDataAllowedDuringARunGoOutWithTheNext() = test {
        for (isDuring in listOf(false, true)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning") }
            one.withHealthData = false
            one.measure(one.workout("Morning"), 120)
            other.addWorkout("Evening")
            sync(other)
            if (isDuring) one.after = { if (it == Step.Stamped) one.withHealthData = true }
            sync(one)
            one.after = {}
            one.withHealthData = true
            clock.advance()
            sync(one, other)
            assertEquals("during: $isDuring", listOf(120), server.content!!.measurements.values.map { it.heartRate?.average })
            assertSame(one, other)
        }
    }

    @Test
    fun healthDataForbiddenDuringARunLeaveTheNewerOnesAlone() = test {
        for (isDuring in listOf(false, true)) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addWorkout("Morning") }
            other.measure(other.workout("Morning"), 100)
            sync(other)
            if (isDuring) one.after = { if (it == Step.Stamped) one.withHealthData = false }
            sync(one)
            one.after = {}
            one.withHealthData = false
            clock.advance()
            other.measure(other.workout("Morning"), 140)
            sync(other, one)
            clock.advance()
            one.withHealthData = true
            sync(one, other)
            assertEquals("during: $isDuring", listOf(140), server.content!!.measurements.values.map { it.heartRate?.average })
            assertSame(one, other)
        }
    }

    /** A workout deleted on a device without health data takes what was measured with it. */
    @Test
    fun aWorkoutDeletedWithoutHealthDataIsGoneAltogether() = test {
        val (one, other) = pair { it.measure(it.addWorkout("Morning"), 120); it.addWorkout("Evening") }
        other.withHealthData = false
        other.delete(other.workout("Morning"))
        sync(other)
        assertTrue(server.content!!.measurements.isEmpty())
        sync(one)
        assertSame(one, other)
    }

    /** An exercise of a newer catalog: its setting waits, is not lost, and goes into the store with the update. */
    @Test
    fun aSettingOfAnUnknownExerciseWaitsForTheCatalog() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        val content = server.content!!
        server.overwrite(content.copy(catalogSettings = content.catalogSettings + ("hover-press" to SyncDocument.CatalogSetting(restSeconds = 75))))
        sync(one, other, one)
        assertEquals(2, server.revision)
        one.note(one.workout("Morning"), "Slept badly")
        sync(one)
        assertEquals(75, server.content!!.catalogSettings["hover-press"]?.restSeconds)

        one.edit { it.copy(exercises = it.exercises + hoverPress(SyncTestDevice.newRecordId())) }
        sync(one)
        assertEquals(75, one.catalogExercises.first { it.catalogKey == "hover-press" }.restSeconds)
        assertEquals(3, server.revision)
    }
}

fun hoverPress(id: String): Exercise = newStore.exercises.first().copy(id = id, name = "Hover Press", orderIndex = 9999, catalogKey = "hover-press")
