package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.DocumentMerge
import io.github.dernanne.hippotrophy.sync.SyncFiles
import io.github.dernanne.hippotrophy.sync.SyncLabel
import io.github.dernanne.hippotrophy.sync.SyncReadException
import io.github.dernanne.hippotrophy.sync.SyncRun
import io.github.dernanne.hippotrophy.sync.SyncServer
import java.io.IOException
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What went wrong, and what the user is told to expect of it. */
class ServerProblemTest {
    @Test fun `what goes wrong has a word of its own`() {
        mapOf(
            SyncServer.Refusal.Busy(5.0) to ServerProblem.Busy,
            SyncServer.Refusal.NoSuchPhoto("a1") to ServerProblem.PhotoGone,
            SyncRun.Problem.PhotosMissing(setOf("a1")) to ServerProblem.PhotoGone,
            SyncRun.Problem.WrongPhoto("a1") to ServerProblem.Unreadable,
            SyncReadException.TooNew(4) to ServerProblem.AppTooOld,
            DocumentMerge.Problem.RedirectCycle("a1") to ServerProblem.Unreadable,
            SyncFiles.Unreadable("anchor.json") to ServerProblem.Forgotten,
            Secret.Unavailable(IOException()) to ServerProblem.KeyStore,
            IOException("No space left on device") to ServerProblem.Storage,
            ServerException(ServerProblem.TooLarge) to ServerProblem.TooLarge,
        ).forEach { (error, problem) -> assertEquals(problem, ServerProblem.of(error)) }
        assertTrue("no such table" in ServerProblem.of(IllegalStateException("no such table")).text)
    }

    @Test fun `an entry that is there twice is said with the workouts it is in`() {
        val noon = Instant.parse("2026-12-14T12:00:00Z")
        val problem = ServerProblem.of(SyncRun.Problem.EntryTwice(listOf(SyncLabel("Push", noon), SyncLabel("Pull", noon), SyncLabel("Legs"))))
        assertTrue(problem.text, "Push of 14 Dec, Pull of 14 Dec and the template Legs" in problem.text && "Nothing here was changed" in problem.text)
    }

    /** Nothing is tried again by itself before there is a connection. */
    @Test fun `while signing in nothing is promised`() {
        val problems = listOf(
            ServerProblem.Unreachable, ServerProblem.LocalNetwork, ServerProblem.Certificate, ServerProblem.Busy, ServerProblem.KeyStore, ServerProblem.Storage,
            ServerProblem.Refused(500, null), ServerProblem.Refused(503, "storage_full"), ServerProblem.WrongLogin, ServerProblem.NotAServer, ServerProblem.TooManyAttempts(90.0),
        )
        for (problem in problems) assertFalse("$problem", "tries again" in problem.whileSigningIn)
        assertEquals("The server answered with error 503 (storage_full).", ServerProblem.Refused(503, "storage_full").whileSigningIn)
        assertTrue("tries again" in ServerProblem.Unreachable.text)
    }

    /** The server is asked only for a photo then, and nothing is tried again. */
    @Test fun `while undoing it says what is missing`() {
        for (problem in listOf(ServerProblem.Unreachable, ServerProblem.LocalNetwork, ServerProblem.PhotoGone)) {
            assertTrue("photo" in problem.whileUndoing && problem.whileUndoing.endsWith("Nothing was changed."))
            assertFalse("tries again" in problem.whileUndoing)
        }
        assertEquals("It could not be taken back. Finish your workout first.", ServerProblem.WorkoutRuns.whileUndoing)
    }

    /** Whoever disconnects is asked whose data stand, and one side gives way. */
    @Test fun `disconnecting is not called harmless`() = assertFalse("Nothing is lost" in ServerProblem.Forgotten.text)
}
