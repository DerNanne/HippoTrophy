package io.github.dernanne.hippotrophy.server

import kotlin.time.Duration
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pulling a list down: what it does, and what it says where it was in vain. */
class PullToSyncTest {
    /** The list on [phone], and what it said under its wheel. */
    private class PulledList(val phone: Phone, scope: kotlinx.coroutines.CoroutineScope) {
        /** Whether the sync outlasts the list's patience. */
        var syncIsSlow = false

        /** While it was held down to be read. */
        val read = mutableListOf<PullStage>()

        /** As it went back up. */
        var last: PullStage? = null
        val pull: PullToSync = PullToSync(phone.center, scope, { phone.isTraining }, ::pause)
        val shown get() = pull.note.value?.takeIf { it.holds(phone.state, phone.isTraining) }

        private suspend fun pause(duration: Duration) {
            when (duration) {
                PullToSync.PATIENCE -> if (syncIsSlow) Unit else awaitCancellation()
                PullToSync.GOING_UP -> last = pull.stage.value
                else -> read += pull.stage.value
            }
        }

        suspend fun atTheEnd(): PullStage {
            phone.until { last != null && pull.stage.value == PullStage.Idle }
            return last!!
        }
    }

    private fun withList(test: suspend Phones.(PulledList) -> Unit) = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        server.requests.clear()
        clock.advance()
        coroutineScope { test(PulledList(phone, this)) }
    }

    private fun cutAll(server: FakeSyncHTTP) { server.instead = { throw FakeSyncHTTP.Cut() } }
    private fun heal(server: FakeSyncHTTP) { server.instead = { null } }

    @Test fun `a pull brings what is here to the server and what is there here`() = withList { list ->
        val other = phone()
        other.connect(server)
        other.data.addWorkout("Noon")
        other.center.sync()
        list.phone.data.addWorkout("Evening")
        list.pull.pull()
        val all = listOf("Evening", "Morning", "Noon")
        assertEquals(all to all, list.phone.workouts to content().workouts.values.map { it.name }.sorted())
        assertNull(list.shown)
    }

    @Test fun `a pull that got through says synced`() {
        for (slowly in listOf(true, false)) withList { list ->
            list.syncIsSlow = slowly
            list.pull.pull()
            assertEquals(listOf(PullStage.Synced), list.read)
            assertEquals(PullStage.Synced, list.atTheEnd())
        }
    }

    /** A quick one says nothing on the way: the card says why it was in vain. */
    @Test fun `only a slow pull says syncing and a failed one never synced`() {
        for (slowly in listOf(true, false)) withList { list ->
            list.syncIsSlow = slowly
            cutAll(server)
            list.pull.pull()
            assertTrue(list.read.isEmpty() && list.shown != null)
            assertEquals(if (slowly) PullStage.Syncing else PullStage.Idle, list.atTheEnd())
        }
    }

    /** Nothing failed, but nothing is synced either. */
    @Test fun `a pull that waits for an open page never says synced`() = withList { list ->
        val page = list.phone.edits.hold()
        list.pull.pull()
        assertTrue(list.read.isEmpty() && list.shown == null)
        assertEquals(PullStage.Idle, list.atTheEnd())
        page.close()
        list.phone.until { list.phone.state.lastSync == clock.now && !list.phone.state.isSyncing }
    }

    @Test fun `during a workout it asks nobody and says so`() = withList { list ->
        list.phone.isTraining = true
        list.pull.pull()
        assertTrue(server.asked.isEmpty() && list.read.isEmpty() && list.last == null)
        assertEquals(PullNote.WorkoutRuns, list.shown)
        list.phone.isTraining = false
        assertNull("over, it is no longer so", list.shown)
    }

    @Test fun `it says what kept it from getting through until a run does`() = withList { list ->
        cutAll(server)
        list.pull.pull()
        assertEquals(PullNote.Failed(ServerProblem.Unreachable), list.shown)
        // The app tries by itself: still away, then back.
        list.phone.center.sync()
        assertNotNull(list.shown)
        heal(server)
        list.phone.center.sync()
        assertNull(list.shown)
    }

    @Test fun `what the app tries by itself says nothing`() = withList { list ->
        list.pull.pull()
        cutAll(server)
        list.phone.center.sync()
        assertTrue(list.phone.state.lastError != null && list.shown == null)
    }

    @Test fun `closed it is gone and the next pull says it again`() = withList { list ->
        cutAll(server)
        list.pull.pull()
        list.pull.close()
        assertNull(list.shown)
        list.pull.pull()
        assertNotNull(list.shown)
    }

    /** The app has a reminder for what it waits for. Closed, a pull brings it back instead of a second card. */
    @Test fun `a pull brings the reminder back`() = withList { list ->
        server.change("another")
        list.phone.center.sync()
        list.phone.center.closeReminder()
        assertNull(list.phone.state.reminder)
        list.pull.pull()
        assertTrue(list.phone.state.reminder != null && list.shown == null)
    }

    @Test fun `a disconnected server is not spoken of`() = withList { list ->
        cutAll(server)
        list.pull.pull()
        list.phone.center.disconnect()
        assertNull(list.shown)
    }

    @Test fun `a list that goes away does not cut the run off`() = withList { list ->
        list.phone.data.addWorkout("Evening")
        coroutineScope {
            val drawn = launch { list.pull.pull() }
            list.phone.until { list.phone.state.isSyncing }
            drawn.cancelAndJoin()
        }
        list.phone.until { list.phone.state.lastSync == clock.now && !list.phone.state.isSyncing }
        assertEquals(2, content().workouts.size)
    }
}
