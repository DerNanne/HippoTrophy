package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncNews.Remark
import io.github.dernanne.hippotrophy.sync.SyncTestDevice.Quit
import java.io.File
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The notice of what a run brought, on devices with a store: that it is there
 * after the app was quit, and that what is taken back gets to the store, with
 * its photos, and from there to everybody else. What it says is in
 * `SyncNoticeTest`. After the iOS app's `SyncRunNoticeTests`.
 */
class SyncRunNoticeTest : SyncRunTestCase() {
    private suspend fun syncInTurn(vararg devices: SyncTestDevice) = devices.forEach { it.sync(); clock.advance() }

    /** Everything a device can do to what there is, and a little more. */
    private fun prepare(device: SyncTestDevice) {
        val (north, press) = device.addGym("North") to device.addMachine("Leg Press", photo = 1)
        device.setMachines(north, listOf(press))
        val morning = device.addWorkout("Morning", of = device.addExercise("Curl", photo = 2))
        device.change(morning) { it.copy(gymId = north) }
        device.changeEntries(morning) { entries -> entries.map { it.copy(machineId = press) } }
        device.measure(morning, 120)
        device.addWorkout("Evening")
        device.addTemplate("Push")
        device.addTemplate("Pull")
    }

    private fun changeEverything(device: SyncTestDevice) {
        device.delete(device.gyms[0].id)
        device.delete(device.machines[0].id)
        val curl = device.ownExercises[0].id
        device.setPhoto(curl, 3)
        device.rename(curl, "Biceps Curl")
        device.delete(device.workout("Morning"))
        device.note(device.workout("Evening"), "From there")
        device.delete(device.templates.first { it.workout.name == "Push" }.workout.id)
        device.addGym("South")
    }

    private fun record(kind: SyncRecord.Kind, id: String) = SyncRecord(kind, SyncID.of(id))

    // Taking it back

    @Test
    fun takingBackAllPutsTheStoreBackAndReachesTheOthers() = test {
        val (one, other) = pair(::prepare)
        val before = other.read()
        changeEverything(one)
        syncInTurn(one, other)
        assertNotEquals(before, other.read())
        assertTrue(other.run.notice!!.items.isNotEmpty())
        assertNull(one.run.notice)

        other.line.requests.clear()
        assertEquals(emptySet<SyncRecord>(), other.run.undo()!!.overtaken)
        assertTrue("the photos were kept", other.line.requests.isEmpty())
        assertSame(before, other.read())
        assertNull(other.run.notice)
        clock.advance()
        syncInTurn(other, one)
        assertSame(before, one.read())
        assertEquals(1 to 2, one.photoOf(one.machines[0].id) to one.photoOf(one.ownExercises[0].id))
    }

    @Test
    fun oneThingAloneComesBackAlone() = test {
        val (one, other) = pair(::prepare)
        changeEverything(one)
        syncInTurn(one, other)
        val evening = record(SyncRecord.Kind.Workouts, other.workout("Evening"))
        other.run.undo(evening)
        assertEquals(listOf(""), other.workouts.map { it.workout.notes })
        assertTrue(other.run.notice!!.items.none { it.id == evening })
        syncInTurn(other, one)
        assertSame(one, other)
        assertEquals(listOf("") to listOf("South"), one.workouts.map { it.workout.notes } to one.gyms.map { it.name })
    }

    /** A lot that came, and that the user wants gone again: the question was answered when they said so. */
    @Test
    fun whatIsTakenBackIsNotAskedAboutOnceMore() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        for (number in 1..30) one.addWorkout("W$number")
        syncInTurn(one, other)
        assertEquals(31, other.workouts.size)
        other.run.undo()
        syncInTurn(other)
        assertEquals(1, server.content!!.workouts.size)
    }

    /** The photo of the version that did not stand is only on the server. */
    @Test
    fun thePhotoOfTheOtherVersionIsFetched() = test {
        for (isReached in listOf(true, false)) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock) { it.addMachine("Leg Press", photo = 1) }
            val id = other.machines[0].id
            one.setPhoto(id, 2)
            syncInTurn(one)
            other.setPhoto(id, 3)
            syncInTurn(other)
            val press = record(SyncRecord.Kind.Machines, id)
            assertEquals(listOf(Remark.Clashed(DocumentMerge.Side.Own)), other.run.notice!!.items.map { it.remark })
            if (isReached) {
                for (number in listOf(2, 3)) {
                    other.run.undo(press)
                    assertEquals(number, other.photoOf(id))
                }
            } else {
                other.line.before = { throw IOException("offline") }
                assertFails<IOException> { other.run.undo(press) }
                assertEquals(3, other.photoOf(id))
                assertEquals(listOf(press), other.run.notice!!.items.map { it.id })
            }
        }
    }

    /** What is given up may be nowhere else: chosen here since, and never sent. */
    @Test
    fun thePhotoGivenUpIsKeptForTheWayBack() = test {
        val (one, other) = pair { it.addMachine("Leg Press", photo = 1) }
        val id = other.machines[0].id
        other.setPhoto(id, 3)
        clock.advance()
        one.setPhoto(id, 2)
        other.run.stamp()
        clock.advance()
        syncInTurn(one, other)
        assertEquals(listOf(Remark.Clashed(DocumentMerge.Side.Server)), other.run.notice!!.items.map { it.remark })
        other.setPhoto(id, 4)
        other.line.before = { throw IOException("offline") }
        for (number in listOf(3, 4, 3)) {
            other.run.undo(record(SyncRecord.Kind.Machines, id), evenIfChanged = true)
            assertEquals(number, other.photoOf(id))
        }
    }

    /** The user goes on while a photo is on its way. */
    @Test
    fun afterAPhotoItLooksAgainWhetherThisIsTheTime() = test {
        val (one, other) = pair { it.addMachine("Leg Press", photo = 1) }
        val id = other.machines[0].id
        one.setPhoto(id, 2)
        syncInTurn(one)
        other.setPhoto(id, 3)
        syncInTurn(other)
        var isFree = true
        other.line.after = { isFree = false }
        val press = record(SyncRecord.Kind.Machines, id)
        assertFails<IllegalStateException> { other.run.undo(press) { check(isFree) } }
        assertEquals(3, other.photoOf(id))
        assertEquals(listOf(press), other.run.notice!!.items.map { it.id })
    }

    /** What comes back may be one with what was made here since: then the others hear where the one went that is no more. */
    @Test
    fun whatComesBackAsOneWithAnotherTellsTheOthers() = test {
        val ids = (1..2).map { "00000000-0000-4000-8000-00000000000$it" }
        for ((old, new) in listOf(ids[0] to ids[1], ids[1] to ids[0])) {
            val server = MemorySyncServer()
            val (one, other) = SyncTestDevice.pair(server, clock) { it.addGym("North", old) }
            one.delete(old)
            syncInTurn(one, other)
            other.addGym("north", new)
            other.run.undo()
            val folded = other.files.anchor()!!.own.redirects.gyms
            assertEquals(listOf(ids[0]), other.gyms.map { it.id })
            assertEquals(mapOf(SyncID.of(ids[1]) to SyncID.of(ids[0])), folded)
            syncInTurn(other, one)
            assertEquals(folded, server.content!!.redirects.gyms)
            assertEquals(listOf(ids[0]), one.gyms.map { it.id })
        }
    }

    @Test
    fun thereIsNothingToTakeBackWithoutANotice() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        assertNull(one.run.undo())
        assertNull(one.run.undo(SyncRecord(SyncRecord.Kind.Workouts, "x")))
    }

    /** Without health data the store holds what was measured here, and the sync leaves it alone, also where it takes something back. */
    @Test
    fun whatWasMeasuredHereStaysWhereTheSyncMayNotSeeIt() = test {
        val (one, other) = pair { it.measure(it.addWorkout("Morning"), 120) }
        val id = one.workout("Morning")
        fun SyncTestDevice.average() = workouts[0].workout.heartRate?.average
        other.withHealthData = false
        one.note(id, "From there")
        one.measure(id, 140)
        syncInTurn(one, other)
        other.run.undo()
        assertEquals("" to 120, other.workouts[0].workout.notes to other.average())
        syncInTurn(other, one)
        assertEquals(140, one.average())
    }

    /** It went with its workout, and nobody else has it. */
    @Test
    fun whatWasMeasuredHereComesBackWithItsWorkout() = test {
        val (one, other) = pair { it.measure(it.addWorkout("Morning"), 120) }
        other.withHealthData = false
        other.measure(other.workout("Morning"), 150)
        one.delete(one.workout("Morning"))
        syncInTurn(one, other)
        assertTrue(other.workouts.isEmpty())
        other.restart()
        other.run.undo()
        assertEquals(150, other.workouts[0].workout.heartRate?.average)
        assertNull(other.run.notice)
        syncInTurn(other)
        assertTrue("and still goes nowhere", server.content!!.measurements.isEmpty())
    }

    // The next life

    @Test
    fun theNoticeIsThereAfterTheAppWasQuit() = test {
        val (one, other) = pair(::prepare)
        val before = other.read()
        changeEverything(one)
        syncInTurn(one, other)
        val notice = other.run.notice
        assertNotNull(notice)
        other.restart()
        assertEquals(notice, other.run.notice)
        other.run.undo()
        assertSame(before, other.read())
        other.restart()
        assertNull(other.run.notice)
    }

    @Test
    fun closedItStaysClosedAndCanBeTakenBack() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "From there")
        syncInTurn(one, other)
        other.run.closeNotice()
        other.restart()
        assertTrue(other.run.notice!!.isClosed)
        other.run.undo()
        assertEquals("", other.workouts[0].workout.notes)
    }

    /** Wherever the run that brought it was broken off. */
    @Test
    fun aRunBrokenOffIsToldAllTheSame() = test {
        for (step in SyncRun.Step.entries) {
            val (one, other) = SyncTestDevice.pair(MemorySyncServer(), clock, ::prepare)
            val before = other.read()
            changeEverything(one)
            syncInTurn(one)
            other.after = { if (it == step) throw Quit() }
            try {
                other.run.run()
            } catch (_: Quit) {
            }
            other.restart()
            syncInTurn(other)
            assertTrue("$step", other.run.notice!!.items.isNotEmpty())
            other.run.undo()
            assertSame(before, other.read(), "$step")
        }
    }

    /** Quit after the notice was written and before the news was dropped: told once more at the next start, it is the same notice. */
    @Test
    fun newsToldTwiceIsInTheNoticeOnce() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        one.note(one.workout("Morning"), "From there")
        syncInTurn(one)
        val news = File(other.folder, "news.json")
        var kept = ByteArray(0)
        other.after = { if (it == SyncRun.Step.KeptAnchor) kept = news.readBytes() }
        syncInTurn(other)
        other.after = {}
        other.run.closeNotice()
        val notice = other.run.notice
        news.writeBytes(kept)
        other.restart()
        assertEquals(notice, other.run.notice)
        assertTrue(notice!!.isClosed && !other.files.hasNews)
    }

    /** Quit right after the store was saved: a change made here like any other. */
    @Test
    fun takenBackAndQuitBeforeItWasNoted() = test {
        val (one, other) = pair(::prepare)
        val before = other.read()
        changeEverything(one)
        syncInTurn(one, other)
        other.lockFiles(true)
        assertFails<IOException> { other.run.undo() }
        other.lockFiles(false)
        other.restart()
        assertSame(before, other.read())
        syncInTurn(other, one)
        assertSame(before, one.read())
    }

    /** An older build's, or half a file: the sync goes on without it. */
    @Test
    fun aNoticeNobodyCanReadIsNone() = test {
        val (one, other) = pair { it.addWorkout("Morning") }
        for (name in listOf("news.json", "notice.json")) File(other.folder, name).writeText("""{"version":1,"turn":"x"}""")
        other.restart()
        assertNull(other.run.notice)
        assertFalse(other.files.hasNews)
        one.note(one.workout("Morning"), "From there")
        syncInTurn(one, other)
        assertEquals(1, other.run.notice!!.items.size)
    }

    /** An anchor nobody can read is no "none": the sync says so instead of beginning anew. */
    @Test
    fun anAnchorNobodyCanReadEndsTheRun() = test {
        val (one, _) = pair { it.addWorkout("Morning") }
        for (text in listOf("""{"version":1,"turn":"x"}""", """{"version":2}""", "")) {
            File(one.folder, "anchor.json").writeText(text)
            one.restart()
            assertEquals("anchor.json", assertFails<SyncFiles.Unreadable> { one.run.run() }.name)
        }
        assertEquals(1, server.revision)
    }

    /** A photo is kept only as long as it can be put back. */
    @Test
    fun photosGoWithTheNotice() = test {
        val (one, other) = pair { it.addMachine("Leg Press", photo = 1); it.addMachine("Row", photo = 2) }
        one.machines.forEach { one.delete(it.id) }
        syncInTurn(one, other)
        fun isKept(number: Int) = other.files.photo(SyncTestDevice.hash(number), SyncFiles.Shelf.Replaced) != null
        assertTrue(isKept(1) && isKept(2))
        other.run.undo(other.run.notice!!.items.first { it.label.name == "Leg Press" }.id)
        assertTrue(!isKept(1) && isKept(2))
        other.run.undo()
        assertFalse(isKept(2))
        assertEquals(setOf(1, 2), other.machines.map { other.photoOf(it.id) }.toSet())
    }
}
