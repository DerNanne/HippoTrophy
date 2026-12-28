package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.SyncID
import io.github.dernanne.hippotrophy.sync.SyncServer
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpRetryException
import java.net.HttpURLConnection
import java.net.URL
import java.security.cert.CertPathValidatorException
import java.security.cert.CertificateException
import javax.net.ssl.SSLPeerUnverifiedException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * The server of `web/server` over HTTPS: what its README says it answers, and
 * nothing about what the document says.
 */
class ServerClient(
    private val address: ServerAddress,
    /** What the server gave for the password; null before that. */
    private val token: String? = null,
    /** Asked only where the server at that host was not reached, and off the main thread. */
    private val isKeptFrom: (host: String) -> Boolean = { false },
) : SyncServer {
    /** What the server says it is. Asked before a password is sent anywhere. */
    suspend fun check() {
        val answer = send("GET", "version")
        val version = if (answer.status == 200) answer.json<Version>() else null
        if (version?.name != "HippoTrophy") throw if (answer.status >= 500) answer.refusal() else ServerException(ServerProblem.NotAServer)
        if (version.api > API) throw ServerException(ServerProblem.AppTooOld)
    }

    @Serializable private class Version(val name: String, val api: Int)

    @Serializable
    data class Login(
        /** As the server spells the name. */
        val user: String,
        val token: String,
    )

    @Serializable private class Credentials(val user: String, val password: String, val bearer: Boolean)

    /** The password is sent once, for a token that stands for this device. */
    suspend fun signIn(user: String, password: String): Login {
        val body = json.encodeToString(Credentials(user, password, bearer = true)).encodeToByteArray()
        val answer = send("POST", "session", mapOf("Content-Type" to "application/json"), body)
        when (answer.status) {
            200 -> return answer.json<Login>() ?: throw ServerException(ServerProblem.NotAServer)
            // 400: longer than any name or password there is.
            400, 401 -> throw ServerException(ServerProblem.WrongLogin)
            429 -> throw ServerException(ServerProblem.TooManyAttempts(answer.retryAfter ?: 60.0))
            else -> throw answer.refusal()
        }
    }

    /** Ends the token. One the server does not know is ended already. */
    suspend fun signOut() {
        val answer = send("DELETE", "session")
        if (answer.status != 204 && answer.status != 401) throw answer.refusal()
    }

    // The document and its photos

    override suspend fun fetch(unless: String?): SyncServer.State {
        val answer = send("GET", "data", if (unless == null) emptyMap() else mapOf("If-None-Match" to "\"$unless\""))
        if (answer.status !in setOf(200, 204, 304)) throw answer.refusal()
        val datasetId = answer.header("X-Dataset-Id")?.let(SyncID::orNull) ?: throw ServerException(ServerProblem.NotAServer)
        return SyncServer.State(
            datasetId,
            when (answer.status) {
                204 -> SyncServer.Content.Empty
                304 -> SyncServer.Content.Unchanged
                else -> {
                    val current = answer.etag ?: throw ServerException(ServerProblem.NotAServer)
                    SyncServer.Content.Document(withContext(Dispatchers.Default) { Gzip.unpack(answer.data) }, current)
                }
            },
        )
    }

    @Serializable private class Envelope(val photos: List<String>)
    @Serializable private class Format(val syncFormat: Int)
    @Serializable private class Missing(val missing: Set<String>)

    /** The first line is for the server, which reads no further: the photos the document names. */
    override suspend fun write(write: SyncServer.Write): SyncServer.Answer {
        val headers = mapOf(
            "X-Dataset-Id" to write.datasetId.text, "X-Sync-Format" to "${write.syncFormat}",
            if (write.etag != null) "If-Match" to "\"${write.etag}\"" else "If-None-Match" to "*", "Content-Type" to "application/octet-stream",
        )
        val body = withContext(Dispatchers.Default) {
            json.encodeToString(Envelope(write.photos)).encodeToByteArray() + '\n'.code.toByte() + Gzip.pack(write.document)
        }
        val answer = send("PUT", "data", headers, body)
        return when {
            answer.status == 200 || answer.status == 201 -> SyncServer.Answer.Stored(answer.etag ?: throw ServerException(ServerProblem.NotAServer))
            answer.status == 412 -> SyncServer.Answer.Outdated
            answer.status == 409 && answer.reason == "dataset_changed" -> SyncServer.Answer.DatasetChanged
            answer.status == 409 && answer.reason == "format_too_old" -> SyncServer.Answer.FormatTooOld(answer.json<Format>()?.syncFormat ?: (write.syncFormat + 1))
            answer.status == 422 && answer.reason == "photos_missing" -> SyncServer.Answer.PhotosMissing(answer.json<Missing>()?.missing ?: throw answer.refusal())
            else -> throw answer.refusal()
        }
    }

    @Serializable private class Photos(val photos: Set<String>)

    override suspend fun photos(): Set<String> {
        val answer = send("GET", "photos")
        if (answer.status != 200) throw answer.refusal()
        return answer.json<Photos>()?.photos ?: throw ServerException(ServerProblem.NotAServer)
    }

    override suspend fun photo(hash: String): ByteArray {
        val answer = send("GET", "photos/$hash")
        if (answer.status == 404) throw SyncServer.Refusal.NoSuchPhoto(hash)
        if (answer.status != 200) throw answer.refusal()
        return answer.data
    }

    override suspend fun putPhoto(data: ByteArray, hash: String) {
        val answer = send("PUT", "photos/$hash", mapOf("Content-Type" to "image/jpeg"), data)
        if (answer.status != 201 && answer.status != 204) throw answer.refusal()
    }

    // One request

    @Serializable private class Refusal(val error: String)

    private class Answer(val status: Int, private val headers: Map<String, String>, val data: ByteArray) {
        fun header(name: String): String? = headers[name.lowercase()]

        /** The tag without its quotes. A proxy that compresses marks it as weak; it names the same state. */
        val etag: String? get() = header("ETag")?.let { tag.matchEntire(it)?.groupValues?.get(1) }
        val retryAfter: Double? get() = header("Retry-After")?.toDoubleOrNull()

        inline fun <reified T> json(): T? = try {
            json.decodeFromString<T>(data.decodeToString())
        } catch (_: SerializationException) {
            null
        }

        /** The server's word for a no. */
        val reason: String? get() = json<Refusal>()?.error

        /** What a no means where the request had no answer of its own for it. */
        fun refusal(): Exception {
            val wait = retryAfter
            return when {
                status == 401 -> ServerException(ServerProblem.SignedOut)
                status == 413 -> ServerException(ServerProblem.TooLarge)
                // With a time it means it: too much at once. Without one it is
                // a proxy's, and nobody behind it.
                status == 503 && wait != null -> SyncServer.Refusal.Busy(wait)
                status in 200..<400 || status == 404 || status == 405 -> ServerException(ServerProblem.NotAServer)
                else -> ServerException(ServerProblem.Refused(status, reason))
            }
        }
    }

    /** Given up, the line is cut; the thread it blocks goes on its own time. */
    private suspend fun send(method: String, path: String, headers: Map<String, String> = emptyMap(), body: ByteArray? = null): Answer {
        val connection = URL(address.api(path)).openConnection() as HttpURLConnection
        return suspendCancellableCoroutine { waiting ->
            waiting.invokeOnCancellation { lines.execute { connection.disconnect() } }
            lines.execute {
                if (!waiting.isActive) return@execute
                try {
                    val answer = connection.exchange(method, headers, body)
                    waiting.resume(answer)
                } catch (e: IOException) {
                    waiting.resumeWithException(ServerException(problem(e), e))
                } catch (e: Exception) {
                    waiting.resumeWithException(e)
                } finally {
                    connection.disconnect()
                }
            }
        }
    }

    private fun HttpURLConnection.exchange(method: String, headers: Map<String, String>, body: ByteArray?): Answer {
        requestMethod = method
        // The server sends nobody elsewhere. Whoever does is not it, and gets
        // neither the password nor the token nor the document.
        instanceFollowRedirects = false
        useCaches = false
        connectTimeout = 10_000
        // Without anything moving, not in all.
        readTimeout = 30_000
        setRequestProperty("User-Agent", "HippoTrophy")
        setRequestProperty("Accept-Encoding", "identity")
        // A line kept open may be closed at the other end when the next body
        // goes into it, and that one is lost then.
        setRequestProperty("Connection", "close")
        token?.let { setRequestProperty("Authorization", "Bearer $it") }
        headers.forEach(::setRequestProperty)
        if (body != null) {
            doOutput = true
            setFixedLengthStreamingMode(body.size)
            try {
                outputStream.use { it.write(body) }
            } catch (e: IOException) {
                // Told no before the end, some servers hang up; the no may be there.
                val status = try { responseCode } catch (_: IOException) { throw e }
                if (status < 400) throw e
            }
        }
        val status = try {
            responseCode
        } catch (e: HttpRetryException) {
            // A 401 that Java wants to answer itself, and cannot.
            return Answer(e.responseCode(), emptyMap(), ByteArray(0))
        }
        // Also what no HTTP came back for.
        if (status < 100) throw IOException("No answer.")
        val answered = headerFields.entries.mapNotNull { (name, values) -> name?.let { it.lowercase() to values.last() } }.toMap()
        val stream = if (status == 204 || status == 304) null else if (status >= 400) errorStream else inputStream
        val data = stream?.use { it.readUpTo(LARGEST_ANSWER) } ?: return Answer(status, answered, ByteArray(0))
        // Java takes a line that was cut for the end.
        if (answered["content-length"]?.toLongOrNull()?.let { it != data.size.toLong() } == true) throw IOException("Cut short.")
        return Answer(status, answered, data)
    }

    private fun InputStream.readUpTo(largest: Int): ByteArray {
        val data = ByteArrayOutputStream()
        val page = ByteArray(1 shl 16)
        while (true) {
            val count = read(page)
            if (count < 0) return data.toByteArray()
            data.write(page, 0, count)
            if (data.size() > largest) throw ServerException(ServerProblem.Unreadable)
        }
    }

    private fun problem(error: IOException): ServerProblem = when {
        generateSequence<Throwable>(error) { it.cause }.take(10).any { it is CertificateException || it is CertPathValidatorException || it is SSLPeerUnverifiedException } ->
            ServerProblem.Certificate
        isKeptFrom(address.host) -> ServerProblem.LocalNetwork
        else -> ServerProblem.Unreachable
    }

    private companion object {
        /** The version of the server's language this app speaks. */
        const val API = 1

        /** More than the server takes of a document or a photo. */
        const val LARGEST_ANSWER = 64 shl 20
        val tag = Regex("""(?:W/)?"(.+)"""")
        val json = Json { ignoreUnknownKeys = true }
        val lines = Dispatchers.IO.asExecutor()
    }
}
