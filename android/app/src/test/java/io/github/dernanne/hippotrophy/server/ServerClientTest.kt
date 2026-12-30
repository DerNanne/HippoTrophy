package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.server.FakeSyncHTTP.Answer
import io.github.dernanne.hippotrophy.sync.SyncRun
import io.github.dernanne.hippotrophy.sync.SyncServer
import io.github.dernanne.hippotrophy.sync.SyncServer.Content
import io.github.dernanne.hippotrophy.sync.SyncTestClock
import io.github.dernanne.hippotrophy.sync.SyncTestDevice
import io.github.dernanne.hippotrophy.sync.assertFails
import io.github.dernanne.hippotrophy.sync.newSyncID
import io.github.dernanne.hippotrophy.sync.photoHash
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.random.Random
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** What goes over the line to the server, and what its answers mean. */
class ServerClientTest {
    private val http = FakeSyncHTTP()

    @After fun close() = http.close()

    private fun write(text: String = "{}", over: String? = null, format: Int = 3, photos: List<String> = emptyList()) =
        SyncServer.Write(http.server.datasetId, format, over, photos, text.encodeToByteArray())

    private suspend fun problem(block: suspend () -> Any?): ServerProblem = try {
        fail("went well: ${block()}")
        error("")
    } catch (e: Exception) {
        ServerProblem.of(e)
    }

    private suspend fun expect(problem: ServerProblem, block: suspend () -> Any?) = assertEquals(problem, problem(block))
    private suspend fun ServerClient.put(write: SyncServer.Write) = (write(write) as SyncServer.Answer.Stored).etag

    // Who is there

    @Test fun `a HippoTrophy server says so`() = runBlocking {
        http.client().check()
        assertEquals(listOf("GET /api/version"), http.asked)
    }

    @Test fun `anything else is no server`() = runBlocking {
        val answers = listOf(
            Answer(200, body = "<html>Welcome</html>".encodeToByteArray()), Answer(404), Answer(401),
            Answer.json(200, buildJsonObject { put("name", "Something"); put("api", 1) }), Answer(302, mapOf("Location" to "https://elsewhere.example.test/")),
        )
        for (answer in answers) {
            http.instead = { answer }
            expect(ServerProblem.NotAServer) { http.client().check() }
        }
    }

    @Test fun `a server ahead of the app asks for an update`() = runBlocking {
        http.instead = { Answer.json(200, buildJsonObject { put("name", "HippoTrophy"); put("api", 2) }) }
        expect(ServerProblem.AppTooOld) { http.client().check() }
    }

    // Signing in

    @Test fun `the password is sent once for a token which is sent from then on`() = runBlocking {
        val login = http.client().signIn("alex", "change-me")
        assertEquals(setOf(login.token), http.tokens.toSet())
        val client = http.client(login.token)
        client.photos()
        assertEquals("Bearer ${login.token}", http.requests.last().header("Authorization"))
        client.signOut()
        assertTrue(http.tokens.isEmpty())
        client.signOut()
        expect(ServerProblem.SignedOut) { client.fetch(null) }
        // Java would answer this one itself, if it could.
        expect(ServerProblem.SignedOut) { client.write(write()) }
        assertTrue(http.requests.drop(1).none { "change-me" in it.body.decodeToString() })
    }

    @Test fun `a wrong password is said to be`() = runBlocking {
        expect(ServerProblem.WrongLogin) { http.client().signIn("alex", "wrong") }
        http.instead = { Answer.error(429, "too_many_attempts", mapOf("Retry-After" to "840")) }
        expect(ServerProblem.TooManyAttempts(840.0)) { http.client().signIn("alex", "wrong") }
        assertTrue("14 minutes" in ServerProblem.TooManyAttempts(840.0).text)
        http.instead = { Answer.error(503, "busy", mapOf("Retry-After" to "2")) }
        expect(ServerProblem.Busy) { http.client().signIn("alex", "wrong") }
    }

    /** A server that sends elsewhere gets nothing sent after it there. */
    @Test fun `nothing is sent where a redirect leads`() = runBlocking {
        FakeSyncHTTP().use { elsewhere ->
            val client = http.signedIn()
            for (status in listOf(301, 302, 307, 308)) {
                http.instead = { Answer(status, mapOf("Location" to elsewhere.address + it.path)) }
                expect(ServerProblem.NotAServer) { client.fetch(null) }
                expect(ServerProblem.NotAServer) { client.write(write()) }
                expect(ServerProblem.NotAServer) { http.client().signIn("alex", "change-me") }
            }
            assertTrue(elsewhere.requests.isEmpty())
        }
    }

    // The document

    private suspend fun ServerClient.content(unless: String? = null): Any = when (val content = fetch(unless).content) {
        is Content.Document -> content.data.decodeToString() to content.etag
        else -> content
    }

    @Test fun `a document goes up and comes back as it was`() = runBlocking {
        val client = http.signedIn()
        assertEquals(http.server.datasetId, client.fetch(null).datasetId)
        assertEquals(Content.Empty, client.content())
        val text = """{"syncFormat":3,"note":"Größe"}"""
        val etag = client.put(write(text))
        assertTrue("without the quotes it has on the line", etag.startsWith("1-"))
        assertEquals(text to etag, client.content())
        assertEquals(Content.Unchanged, client.content(unless = etag))
        assertTrue(client.put(write(over = etag)).startsWith("2-"))
        assertEquals(SyncServer.Answer.Outdated, client.write(write(over = etag)))
        assertEquals("the first there is, and there is one", SyncServer.Answer.Outdated, client.write(write()))
    }

    @Test fun `a tag marked on the way is the same tag`() = runBlocking {
        http.marksTagsAsWeak = true
        val client = http.signedIn()
        val etag = client.put(write())
        assertTrue(etag.startsWith("1-"))
        assertEquals(Content.Unchanged, client.content(unless = etag))
    }

    @Test fun `every no of a write is told apart`() = runBlocking {
        val client = http.signedIn()
        assertEquals(SyncServer.Answer.DatasetChanged, client.write(SyncServer.Write(newSyncID(), 3, null, emptyList(), ByteArray(2))))
        val hash = "ab".repeat(32)
        assertEquals(SyncServer.Answer.PhotosMissing(setOf(hash)), client.write(write(photos = listOf(hash))))
        val etag = client.put(write("""{"syncFormat":5}""", format = 5))
        assertEquals(SyncServer.Answer.FormatTooOld(5), client.write(write(over = etag, format = 4)))
        mapOf(
            Answer.error(413, "data_too_large") to ServerProblem.TooLarge,
            Answer.error(500, "internal") to ServerProblem.Refused(500, "internal"),
            Answer(502) to ServerProblem.Refused(502, null),
            Answer(503) to ServerProblem.Refused(503, null),
            Answer.error(503, "busy", mapOf("Retry-After" to "2")) to ServerProblem.Busy,
            Answer(200) to ServerProblem.NotAServer,
        ).forEach { (answer, problem) ->
            http.instead = { answer }
            expect(problem) { client.write(write()) }
        }
    }

    @Test fun `what is no document is not taken for one`() = runBlocking {
        val client = http.signedIn()
        val id = http.server.datasetId.text
        http.instead = { Answer(200, mapOf("X-Dataset-Id" to id, "ETag" to "\"1-00000000\""), "<html>".encodeToByteArray()) }
        expect(ServerProblem.Unreadable) { client.fetch(null) }
        // A proxy's own page, with nothing of the server's on it.
        http.instead = { Answer(200, body = "<html>".encodeToByteArray()) }
        expect(ServerProblem.NotAServer) { client.fetch(null) }
        // 204 says there is nothing: only the server may.
        http.instead = { Answer(204) }
        expect(ServerProblem.NotAServer) { client.fetch(null) }
    }

    // Photos

    @Test fun `photos go up and come back`() = runBlocking {
        val client = http.signedIn()
        val photo = Random(1).nextBytes(300_000)
        val hash = photoHash(photo)
        assertEquals(emptySet<String>(), client.photos())
        client.putPhoto(photo, hash)
        client.putPhoto(photo, hash)
        assertEquals(setOf(hash), client.photos())
        assertArrayEquals(photo, client.photo(hash))
        val none = "0".repeat(64)
        expect(ServerProblem.PhotoGone) { client.photo(none) }
        expect(ServerProblem.Refused(422, "hash_mismatch")) { client.putPhoto(photo, none) }
    }

    // The line

    @Test fun `a line that breaks is a server not reached, whenever it does`() = runBlocking {
        val client = http.signedIn()
        client.put(write())
        http.instead = { throw FakeSyncHTTP.Cut() }
        expect(ServerProblem.Unreachable) { client.fetch(null) }
        expect(ServerProblem.Unreachable) { client.write(write()) }
        http.instead = { null }
        http.after = { _, answer -> Answer(answer.status, answer.headers, answer.body, cutAfter = answer.body.size / 2) }
        expect(ServerProblem.Unreachable) { client.fetch(null) }
        http.close()
        expect(ServerProblem.Unreachable) { client.fetch(null) }
    }

    @Test fun `where Android keeps the app from the server it is said to`() = runBlocking {
        http.close()
        val address = (ServerAddress.parse(http.address) as ServerAddress.Parsed.Address).address
        var asked: String? = null
        expect(ServerProblem.LocalNetwork) { ServerClient(address, isKeptFrom = { asked = it; true }).check() }
        assertEquals("127.0.0.1", asked)
    }

    @Test fun `given up nobody waits for the answer`() = runBlocking {
        val client = http.signedIn()
        http.instead = { Thread.sleep(20_000); null }
        val request = launch { client.fetch(null) }
        while ("GET /api/data" !in http.asked) delay(5)
        withTimeout(5.seconds) { request.cancelAndJoin() }
    }

    /** Whatever ends the thread of the line would end the app, and leave whoever asked waiting. */
    @Test fun `what does not fit into the memory reaches whoever asked`() = runBlocking {
        val address = (ServerAddress.parse(http.address) as ServerAddress.Parsed.Address).address
        class Full(url: URL) : HttpURLConnection(url) {
            override fun connect() {}
            override fun disconnect() {}
            override fun usingProxy() = false
            override fun getResponseCode() = 200
            override fun getInputStream(): InputStream = throw OutOfMemoryError("too large")
        }
        withTimeout(5.seconds) { assertFails<OutOfMemoryError> { ServerClient(address, open = ::Full).fetch(null) } }
        http.close()
        withTimeout(5.seconds) { assertFails<IllegalStateException> { ServerClient(address, isKeptFrom = { error("no answer") }).fetch(null) } }
        Unit
    }

    // A whole run over it

    @Test fun `two devices meet over HTTP`() = runBlocking {
        val clock = SyncTestClock()
        val client = http.signedIn()
        val (one, other) = SyncTestDevice(client, clock) to SyncTestDevice(client, clock)
        val id = one.addWorkout("Morning")
        one.addExercise("Sled", photo = 1)
        one.sync()
        other.sync()
        clock.advance()
        other.note(id, "From the other")
        assertEquals(SyncRun.Outcome.Synced, other.run.run())
        one.sync()
        assertEquals("From the other", one.workouts.single().workout.notes)
        assertEquals(one.read(), other.read())
        assertEquals(2, http.server.revision)
    }
}
