package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncLine.Request
import io.github.dernanne.hippotrophy.sync.SyncRun.Outcome
import io.github.dernanne.hippotrophy.sync.SyncRun.Step
import io.github.dernanne.hippotrophy.sync.SyncTestDevice.Quit
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What holds of the sync whatever two people do on two devices, in whatever
 * order their runs come, and wherever one is broken off: both end up the same,
 * nothing one of them did to a record of their own is lost, and without a
 * change nothing is written. After the iOS app's `SyncRunRandomTests`.
 */
class SyncRunRandomTest : SyncRunTestCase() {
    /** Two devices, two people, one server. */
    private inner class World(private val seed: Int, shares: Boolean) {
        val server = MemorySyncServer()
        private val clock = SyncTestClock()
        val devices = List(2) { SyncTestDevice(server, clock) }
        val users = devices.mapIndexed { index, device -> SyncTestUser(device, seed * 10 + index, if (shares) SyncTestUser.Share(index) else null) }
        val random = SyncTestRandom(seed * 10 + 7)
        private val refuses = !shares
        private val diary = mutableListOf<String>()

        /** Whether something was done there that the server may not know. */
        private var isDirty = mutableListOf(true, true)
        val trace get() = "seed $seed\n${diary.joinToString("\n")}"

        fun act(index: Int) {
            users[index].doSomething()
            isDirty[index] = true
            clock.advance(random.nextLong(91))
            diary += "$index: ${users[index].diary.lastOrNull()}"
        }

        fun didSomething() {
            isDirty = mutableListOf(true, true)
        }

        /** What the second device measured meanwhile is news then. */
        fun allowHealthData() {
            if (!devices[1].withHealthData) isDirty[1] = true
            devices[1].withHealthData = true
        }

        /** A run that may be broken off, by the network, by the end of the app or by a save that fails, and in which the user may go on. */
        suspend fun run(index: Int, breaks: Boolean, actsDuring: Boolean) {
            val device = devices[index]
            val refused = mutableSetOf<SyncRecord>()
            val (revision, wasDirty) = server.revision to isDirty[index]
            val quitAfter = if (breaks && random.chance(50)) random.nextInt(1, 13) else 0
            val failAt = if (breaks && random.chance(30)) random.nextInt(1, 6) else 0
            val losesAnswer = random.chance(50)
            val isFull = breaks && quitAfter == 0 && random.chance(30)
            val actsAt = if (actsDuring && random.chance(40)) random.nextInt(1, 4) else 0
            var (steps, asked, answered) = Triple(0, 0, 0)
            device.after = { step ->
                steps += 1
                if (steps == quitAfter) throw Quit()
                if (step == Step.WroteStore && isFull) device.store.isFull = true
            }
            device.line.before = {
                asked += 1
                if (asked == actsAt) act(index)
                if (asked == failAt && !losesAnswer) throw IOException("offline")
            }
            device.line.after = {
                answered += 1
                if (answered == failAt && losesAnswer) throw IOException("lost")
            }
            try {
                var outcome = device.run.run()
                while (outcome is Outcome.NeedsConfirmation) {
                    // Where each has records of their own, what they did to
                    // them has to stand.
                    if (refuses && random.chance(50)) {
                        refused += outcome.deletions.here + outcome.deletions.onServer
                        device.run.refuse(outcome.deletions)
                        diary += "$index: no to ${outcome.deletions.here.size} here, ${outcome.deletions.onServer.size} there"
                    } else {
                        device.run.confirm(outcome.deletions)
                    }
                    outcome = device.run.run()
                }
                assertEquals(trace, Outcome.Synced, outcome)
                diary += "$index: synced, revision ${server.revision}"
                if (actsAt == 0) server.content?.let { content ->
                    // One that came back beside another of its name is one with that.
                    val folded = content.redirects.records.map { it.first }.toSet()
                    val gone = refused.filter { !content.holds(it) && it !in folded }
                    assertTrue("deleted all the same: $gone\n$trace", gone.isEmpty())
                }
                if (!wasDirty && refused.isEmpty() && actsAt == 0) assertEquals("wrote without a change\n$trace", revision, server.revision)
                isDirty[index] = actsAt in 1..asked
            } catch (e: Exception) {
                diary += "$index: $e"
                when {
                    e is Quit -> restart(index)
                    e is MemoryStore.Full -> {
                        device.store.isFull = false
                        if (random.chance(50)) restart(index)
                    }
                    e is IOException -> if (random.chance(30)) restart(index)
                    else -> throw AssertionError(trace, e)
                }
            } finally {
                device.after = {}
                device.line.before = {}
                device.line.after = {}
            }
        }

        /** Takes back what the notice names, or one thing of it. */
        suspend fun undo(index: Int) {
            val items = devices[index].run.notice?.items.orEmpty()
            if (items.isEmpty()) return
            val item = if (random.chance(50)) null else items.filter { it.action != null }.randomOrNull(random)
            val undo = devices[index].run.undo(item?.id, evenIfChanged = item != null && random.chance(50)) ?: return
            isDirty[index] = true
            clock.advance()
            diary += "$index: took back ${item?.id ?: "all"}, ${undo.undone.size} records and not ${undo.overtaken.size}"
        }

        /** A run of which nothing gets lost but the answer to its write. Returns whether it was. */
        suspend fun run(index: Int, losesAnswer: Boolean): Boolean {
            val device = devices[index]
            if (losesAnswer) device.line.after = { if (it == Request.Write) throw IOException("lost") }
            return try {
                while (true) {
                    val outcome = device.run.run()
                    if (outcome is Outcome.NeedsConfirmation) device.run.confirm(outcome.deletions) else break
                }
                false
            } catch (_: IOException) {
                true
            } finally {
                diary += "$index: synced, revision ${server.revision}"
                device.line.after = {}
            }
        }

        /** The app may be quit again while it finishes what was begun. */
        private suspend fun restart(index: Int) {
            var quits = if (random.chance(40)) random.nextInt(1, 5) else 0
            while (true) {
                try {
                    return devices[index].restart {
                        quits -= 1
                        if (quits == 0) throw Quit()
                    }
                } catch (_: Quit) {
                }
            }
        }

        /** Runs until nobody has anything to say, then looks whether that holds. */
        suspend fun settle() {
            for (index in listOf(0, 1, 0, 1)) run(index, breaks = false, actsDuring = false)
            assertSame(devices[0].read(), devices[1].read(), "the devices differ\n$trace")
            val content = server.content!!.copy(stamps = SyncDocument.Stamps(), redirects = SyncDocument.Redirects(), writes = emptyMap())
            assertSame(devices[0].read(), content, "the server differs\n$trace")
            val revision = server.revision
            for (device in devices.reversed()) {
                device.restart()
                device.sync()
                assertNull(device.files.next())
            }
            assertEquals("a revision without a change\n$trace", revision, server.revision)
        }
    }

    private fun seeds(block: suspend (Int) -> Unit) = SyncTestRandom.seeds.forEach { seed ->
        try {
            test { block(seed) }
        } catch (e: Exception) {
            throw AssertionError("seed $seed", e)
        }
    }

    /** Everybody touches everything, also what the other one just changed or deleted, and makes things under the same names. */
    @Test
    fun bothEndUpTheSameWhateverHappens() = seeds { seed ->
        val world = World(seed, shares = false)
        // Now and then one of them is to have no health data, for a while.
        world.devices[1].withHealthData = seed % 3 != 0
        // Every other time there is enough for the sync to ask about what goes.
        if (seed % 2 == 0) world.users[0].makeALot()
        for (index in 0..1) {
            repeat(8) { world.act(index) }
            world.run(index, breaks = false, actsDuring = false)
            if (index == 0) world.devices[1].sync()
        }
        repeat(30) {
            val index = world.random.nextInt(2)
            when {
                world.random.chance(60) -> world.act(index)
                world.random.chance(80) -> world.run(index, breaks = true, actsDuring = true)
                else -> world.undo(index)
            }
        }
        world.allowHealthData()
        world.settle()
    }

    /** Each touches only records of their own. Then whatever they did last to each of them is what both devices hold in the end. */
    @Test
    fun whatEachDidToTheirOwnRecordsSurvives() = seeds { seed ->
        val world = World(seed, shares = true)
        world.devices.forEach { it.sync() }
        repeat(60) {
            val index = world.random.nextInt(2)
            if (world.random.chance(70)) world.act(index) else world.run(index, breaks = true, actsDuring = true)
        }
        // What each holds of their own, before they hear of the other's last.
        val readings = world.devices.map { it.read() }
        val expected = SyncDocument().changed {
            readings.forEachIndexed { index, reading ->
                val share = SyncTestUser.Share(index)
                for (record in reading.differingFrom(SyncDocument()) - SyncRecord.templateOrder) {
                    if (if (record.syncId != null) share.holds(record.id) else share.holdsKey(record.id)) take(record, reading)
                }
            }
        }
        world.settle()
        for (device in world.devices) {
            val reading = device.read()
            assertEquals(reading.templates.filter { it.value.deletedAt == null }.keys, reading.templateOrder.toSet())
            assertEquals(world.trace, emptySet<SyncRecord>(), reading.copy(templateOrder = emptyList()).differingFrom(expected))
        }
    }

    private suspend fun SyncTestDevice.onShelf() = read().let { it.copy(templates = it.templates.filter { (_, template) -> template.deletedAt == null }) }

    /**
     * Taken back right away, what came was never there, whatever it was. Each
     * touches only records of their own, so nothing of what is here is part of
     * it. What goes on in Recently Deleted is nobody's news, and stays.
     */
    @Test
    fun takenBackAllIsAsItWasBefore() = seeds { seed ->
        val world = World(seed, shares = true)
        world.devices.forEach { it.sync() }
        val device = world.devices[1]
        var takenBack = 0
        repeat(6) {
            repeat(8) { world.act(0) }
            repeat(3) { world.act(1) }
            world.run(0, breaks = false, actsDuring = false)
            device.run.closeNotice()
            val before = device.onShelf()
            world.run(1, breaks = false, actsDuring = false)
            val notice = device.run.notice?.takeIf { !it.isClosed } ?: return@repeat
            // All at once, or one by one in any order: it comes to the same.
            if (world.random.chance(50)) {
                // Each one once: of two versions the user goes back and forth
                // between, and what was taken back a round ago may clash.
                val turned = mutableSetOf<SyncRecord>()
                fun left() = device.run.notice?.items.orEmpty().filter { it.cameHere && it.action != null && it.id !in turned }
                for (turn in notice.items) {
                    val item = left().randomOrNull(world.random) ?: break
                    val undo = device.run.undo(item.id)!!
                    assertTrue(world.trace, undo.overtaken.isEmpty() && undo.undone.isNotEmpty())
                    takenBack += undo.undone.size
                    turned += item.id
                }
                assertTrue("still there: ${left()}\n${world.trace}", left().isEmpty())
            } else {
                val undo = device.run.undo()!!
                assertTrue(world.trace, undo.overtaken.isEmpty())
                takenBack += undo.undone.size
            }
            assertEquals(world.trace, emptySet<SyncRecord>(), device.onShelf().differingFrom(before) - SyncRecord.templateOrder)
        }
        assertTrue("seed $seed: $takenBack", takenBack > 10)
        world.didSomething()
        world.settle()
    }

    /**
     * A lost answer changes nothing: the same two people do the same, once with
     * every answer and once without some, and both end up with the same, down to
     * the stamps and the number of revisions — also where the other one went on
     * with what had got there unheard.
     */
    @Test
    fun aLostAnswerChangesNothing() = seeds { seed ->
        val ends = listOf(false, true).map { losesAnswers ->
            val world = World(seed, shares = false)
            val luck = SyncTestRandom(seed * 10 + 9)
            var lost = 0
            world.devices.forEach { it.sync() }
            repeat(60) {
                val index = world.random.nextInt(2)
                if (world.random.chance(65)) {
                    world.act(index)
                } else {
                    val isUnlucky = luck.chance(60)
                    if (world.run(index, losesAnswer = losesAnswers && isUnlucky)) lost += 1
                }
            }
            assertTrue(!losesAnswers || lost > 0)
            world.settle()
            Triple(world.server.content!!.copy(writes = emptyMap()), world.devices.map { it.read() }, world)
        }
        val (with, without) = ends
        assertSame(with.first, without.first, without.third.trace)
        assertEquals(with.first to with.second, without.first to without.second)
        assertEquals(without.third.trace, with.third.server.revision, without.third.server.revision)
    }

    // Broken off after every step

    private class Apart(val server: MemorySyncServer, val one: SyncTestDevice, val other: SyncTestDevice)

    /**
     * Two devices that held the same and went on apart: changes to the same and
     * to different records, new ones, deleted ones, photos. The first one has
     * told the server; the second one's run is what the test is about.
     */
    private suspend fun twoApart(): Apart {
        val (server, clock) = MemorySyncServer() to SyncTestClock()
        val (one, other) = SyncTestDevice(server, clock) to SyncTestDevice(server, clock)
        val random = SyncTestRandom(42)
        val ids = List(20) { random.id() }
        val curl = one.addExercise("Cable Curl", ids[0])
        for (number in 1..4) one.measure(one.addWorkout("Workout $number", ids[number], of = if (number == 1) curl else one.catalogExercises.first()), 120 + number)
        one.addMachine("Leg Press", ids[5], photo = 1)
        one.setMachines(one.addGym("North", ids[6]), listOf(ids[5]))
        one.addTemplate("Push", ids[7])
        sync(one, other)
        clock.advance()

        one.note(ids[1], "From one")
        one.note(ids[2], "From one")
        one.delete(ids[3])
        one.addMachine("Row", ids[8], photo = 2)
        one.addGym("South", ids[9])
        one.rename(ids[0], "Curl")
        one.changeExercise(one.catalogExercises[0].id) { it.copy(restSeconds = 75) }
        sync(one)
        clock.advance()

        other.note(ids[2], "From the other")
        other.delete(ids[4])
        other.addMachine("Pulldown", ids[10], photo = 3)
        other.addGym("south", ids[11])
        other.addWorkout("Workout 5", ids[12], of = other.ownExercises.first())
        other.addTemplate("Pull", ids[13])
        other.setPhoto(other.catalogExercises[1].id, 4)
        return Apart(server, one, other)
    }

    private data class End(val document: SyncDocument, val revision: Int, val one: SyncDocument, val other: SyncDocument, val anchor: SyncAnchor)

    /** The second one's run, once more where it was broken off, and then the first one's. */
    private suspend fun finish(apart: Apart): End {
        sync(apart.other, apart.one)
        for (device in listOf(apart.one, apart.other)) assertNull(device.files.next())
        val anchor = apart.other.files.anchor()!!
        assertTrue(anchor.sent.isEmpty())
        // Without what is somebody else's name every time.
        val same = SyncID.of("00000000-0000-4000-8000-000000000001")
        return End(
            apart.server.content!!.copy(writes = emptyMap()), apart.server.revision, apart.one.read(), apart.other.read(),
            anchor.copy(
                datasetId = same, device = same, turn = same, base = anchor.base.copy(writes = emptyMap()), own = anchor.own.copy(writes = emptyMap()),
                etag = anchor.etag?.substringBefore("-"),
            ),
        )
    }

    private fun assertEnd(reference: End, end: End, what: String) {
        assertEquals(what, reference.revision, end.revision)
        assertSame(reference.other, end.other, what)
        assertEquals(what, reference, end)
    }

    @Test
    fun aRunBrokenOffAfterAnyStepEndsAsOneThatWasNot() = test {
        val steps = mutableListOf<Step>()
        val whole = twoApart()
        whole.other.after = { steps += it }
        val reference = finish(whole)
        assertEquals(reference.one, reference.other)
        assertEquals("two of one name are one", listOf("north", "south"), reference.other.gyms.values.map { it.name.lowercase() }.sorted())
        assertEquals(3, reference.other.workouts.size)
        assertEquals("the run goes through all there are", Step.entries.toSet(), steps.toSet())

        for ((stop, step) in steps.withIndex()) {
            val apart = twoApart()
            var passed = 0
            apart.other.after = { if (passed++ == stop) throw Quit() }
            assertFails<Quit> { apart.other.run.run() }
            apart.other.restart()
            assertEnd(reference, finish(apart), "quit after $step, step ${stop + 1}")
        }
    }

    /** The same for what is asked of the server: the question or the answer gets lost, and the app goes on. */
    @Test
    fun aRunWhoseRequestsGetLostEndsAsOneWhoseDidNot() = test {
        val whole = twoApart()
        whole.other.line.requests.clear()
        val reference = finish(whole)
        val requests = whole.other.line.requests.toList()
        assertTrue(requests.toSet().size >= 5 && Request.Write in requests)
        for ((stop, request) in requests.withIndex()) for (losesAnswer in listOf(false, true)) {
            val apart = twoApart()
            val line = apart.other.line
            var passed = 0
            val lose: suspend (Request) -> Unit = { if (passed++ == stop) throw IOException("lost") }
            if (losesAnswer) line.after = lose else line.before = lose
            assertFails<IOException> { apart.other.run.run() }
            line.before = {}
            line.after = {}
            assertEnd(reference, finish(apart), "${if (losesAnswer) "answer to" else "question"} ${stop + 1}, $request, lost")
        }
    }

    // The first connection

    private enum class First { Empty, TakesTheServers, TakesTheDevices }

    /** A device that meets a server with data for the first time. */
    private suspend fun first(kind: First): Apart {
        val (server, clock) = MemorySyncServer() to SyncTestClock()
        val one = SyncTestDevice(server, clock)
        val random = SyncTestRandom(43)
        one.measure(one.addWorkout("Morning", random.id()), 120)
        one.addMachine("Leg Press", random.id(), photo = 1)
        one.addExercise("Cable Curl", random.id())
        sync(one)
        clock.advance()
        val new = SyncTestDevice(server, clock)
        if (kind != First.Empty) {
            for (number in 1..7) new.addWorkout("Evening $number", random.id())
            new.addMachine("Row", random.id(), photo = 2)
        }
        return Apart(server, one, new)
    }

    /** Asked again wherever the question still stands. */
    private suspend fun connect(new: SyncTestDevice, kind: First): Outcome =
        new.run.run().takeIf { it != Outcome.NeedsChoice } ?: new.run.run(if (kind == First.TakesTheDevices) SyncAnchor.Choice.Device else SyncAnchor.Choice.Server)

    @Test
    fun aFirstConnectionBrokenOffAnywhereEndsAsOneThatWasNot() = test {
        for (kind in First.entries) for (losesAnswers in listOf(false, true)) {
            val whole = first(kind)
            val steps = mutableListOf<Step>()
            whole.other.after = { steps += it }
            assertEquals(Outcome.Synced, connect(whole.other, kind))
            sync(whole.one)
            val reference = whole.other.read()
            assertEquals(reference, whole.one.read())

            for (stop in 0..<if (losesAnswers) whole.other.line.requests.size else steps.size) {
                val apart = first(kind)
                val new = apart.other
                var passed = 0
                if (losesAnswers) new.line.after = { if (passed++ == stop) throw IOException("lost") } else new.after = { if (passed++ == stop) throw Quit() }
                assertFails<Exception> { connect(new, kind) }
                new.line.after = {}
                new.restart()
                assertEquals(Outcome.Synced, connect(new, kind))
                sync(apart.one)
                val what = "$kind, " + if (losesAnswers) "answer ${stop + 1} lost" else "quit after ${steps[stop]}, step ${stop + 1}"
                for (device in listOf(new, apart.one)) assertSame(reference, device.read(), what)
                assertEquals(what, whole.server.revision, apart.server.revision)
                assertNull(what, new.files.next())
            }
        }
    }
}
