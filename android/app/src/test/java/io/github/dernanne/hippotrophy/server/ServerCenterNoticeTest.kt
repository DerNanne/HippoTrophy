package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.DocumentMerge
import io.github.dernanne.hippotrophy.sync.SyncNews
import io.github.dernanne.hippotrophy.sync.SyncNotice
import io.github.dernanne.hippotrophy.sync.SyncRun
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the app shows of what came from other devices, and of what it waits for. */
class ServerCenterNoticeTest {
    private fun cutAll(server: FakeSyncHTTP) { server.instead = { throw FakeSyncHTTP.Cut() } }
    private fun heal(server: FakeSyncHTTP) { server.instead = { null } }

    // What came

    @Test fun `what came is shown until it is closed and can be looked up after`() = withPhones {
        val (one, other) = pair("Morning")
        one.data.note(one.data.workout("Morning"), "From there")
        sync(one, other)
        assertNull(one.state.notice)
        assertEquals(1 to false, other.state.notice!!.let { it.items.size to it.isClosed })
        other.launch()
        assertEquals(false, other.state.notice?.isClosed)
        other.center.closeNotice()
        assertEquals(true, other.state.notice?.isClosed)
        other.launch()
        assertEquals(true, other.state.notice?.isClosed)
    }

    @Test fun `taken back it goes to the others at once`() = withPhones {
        val (one, other) = pair("Morning", "Evening")
        one.delete("Morning")
        sync(one, other)
        assertEquals(listOf("Evening"), other.workouts)
        other.center.undo()
        assertNull(other.state.notice)
        assertNull(other.state.undoProblem)
        assertEquals(listOf("Evening", "Morning"), other.workouts)
        sync(one)
        assertEquals(listOf("Evening", "Morning"), one.workouts)
        assertEquals(listOf(SyncNotice.Change.Added), one.state.notice?.items?.map { it.change })
    }

    /** The store is changed all the same, and the others hear of it later. */
    @Test fun `without a network it is taken back here`() = withPhones {
        val (one, other) = pair("Morning")
        one.delete("Morning")
        sync(one, other)
        cutAll(server)
        other.center.undo()
        assertEquals(listOf("Morning"), other.workouts)
        assertNull(other.state.undoProblem)
        heal(server)
        sync(other, one)
        assertEquals(listOf("Morning"), one.workouts)
    }

    /** The photo of the version that did not stand is only there. */
    @Test fun `where it cannot be taken back it says why`() = withPhones {
        val (one, other) = phone() to phone()
        val id = one.data.addExercise("Sled", photo = 1).id
        for (phone in listOf(one, other)) phone.connect(server)
        one.data.setPhoto(id, 2)
        one.center.sync()
        clock.advance()
        other.data.setPhoto(id, 3)
        other.center.sync()
        val item = other.state.notice!!.items.single()
        assertEquals(SyncNews.Remark.Clashed(DocumentMerge.Side.Own), item.remark)
        cutAll(server)
        other.center.undo(item.id)
        assertEquals(ServerProblem.Unreachable, other.state.undoProblem)
        assertEquals(listOf(item), other.state.notice?.items)
        heal(server)
        other.center.undo(item.id)
        assertNull(other.state.undoProblem)
        assertArrayEquals(one.data.store.picture(id), other.data.store.picture(id))
    }

    /** Left, the page writes the name it was opened with over what came back. */
    @Test fun `under a page that writes back nothing is taken back`() = withPhones {
        val (one, other) = pair("Morning")
        one.delete("Morning")
        sync(one, other)
        other.edits.hold().use {
            other.center.undo()
            assertEquals(emptyList<String>(), other.workouts)
            assertEquals(ServerProblem.PageIsOpen, other.state.undoProblem)
        }
        other.center.undo()
        assertEquals(listOf("Morning"), other.workouts)
        assertNull(other.state.undoProblem)
    }

    @Test fun `during a workout nothing is taken back`() = withPhones {
        val (one, other) = pair("Morning")
        one.delete("Morning")
        sync(one, other)
        other.isTraining = true
        other.center.undo()
        assertTrue(other.workouts.isEmpty() && other.state.notice != null)
        assertEquals(ServerProblem.WorkoutRuns, other.state.undoProblem)
        other.center.closeNotice()
        assertNull(other.state.undoProblem)
    }

    /** Both write into the store, each from what it read there. */
    @Test fun `it waits for the run that is going on`() = withPhones {
        val (one, other) = pair("Morning", "Evening")
        one.delete("Morning")
        sync(one, other)
        one.delete("Evening")
        sync(one)
        coroutineScope {
            launch { other.center.sync() }
            other.until { other.state.isSyncing }
            other.center.undo()
        }
        assertEquals("what that run brought is part of it", listOf("Evening", "Morning"), other.workouts)
        assertFalse(other.state.isSyncing)
    }

    @Test fun `disconnected nothing is left of it`() = withPhones {
        val (one, other) = pair("Morning")
        one.delete("Morning")
        sync(one, other)
        other.center.disconnect()
        assertNull(other.state.notice)
        other.center.undo()
        assertTrue(other.workouts.isEmpty())
        other.launch()
        assertNull(other.state.notice)
    }

    /** The run after it may have to wait, and has not read anything yet. */
    @Test fun `signed in again it is still there`() = withPhones {
        val (one, other) = pair("Morning")
        one.delete("Morning")
        sync(one, other)
        server.change("another")
        sync(other)
        assertNull(other.center.signInAgain("another"))
        assertEquals(1, other.state.notice?.items?.size)
        other.isTraining = true
        sync(other)
        assertEquals(1, other.state.notice?.items?.size)
    }

    // What it waits for

    @Test fun `a question is said until it is closed or answered`() = withPhones {
        val (one, other) = pair(*(1..6).map { "W$it" }.toTypedArray())
        assertNull(other.state.reminder)
        one.delete("W1", "W2", "W3", "W4")
        sync(one)
        assertTrue(one.state.reminder!!.startsWith("A lot would be deleted"))
        one.center.closeReminder()
        assertTrue(one.state.reminder == null && one.state.waitsForUser)
        sync(one)
        assertNull("the same question", one.state.reminder)
        // More has gone since: another question.
        one.delete("W5")
        sync(one)
        assertNotNull(one.state.reminder)
        one.center.answer((one.state.question as SyncRun.Question.Deletions).deletions, deletes = true)
        assertNull(one.state.reminder)
    }

    @Test fun `that it is signed out is said`() = withPhones {
        val (_, other) = pair("Morning")
        server.change("another")
        sync(other)
        assertTrue("Sign in again" in other.state.reminder!!)
        other.center.closeReminder()
        assertNull(other.state.reminder)
        other.launch()
        assertNotNull("said again with the next launch", other.state.reminder)
        other.center.closeReminder()
        assertNull(other.center.signInAgain("another"))
        assertNull(other.state.reminder)

        // Closed the last time, not for good.
        server.change("a third")
        sync(other)
        assertNotNull(other.state.reminder)
    }

    @Test fun `both having data is said`() = withPhones {
        val (one, other) = twoWithData()
        assertNull(one.state.reminder)
        assertTrue("both have data" in other.state.reminder!!)
    }
}
