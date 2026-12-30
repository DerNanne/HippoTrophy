package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.MemorySyncServer
import io.github.dernanne.hippotrophy.sync.SyncID
import io.github.dernanne.hippotrophy.sync.SyncServer
import io.github.dernanne.hippotrophy.sync.newSyncID
import io.github.dernanne.hippotrophy.sync.photoHash
import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/**
 * [MemorySyncServer] behind the HTTP of `web/server`, for one user and over a
 * real line: the paths, the headers and the words for a no, as its README has
 * them.
 */
class FakeSyncHTTP : AutoCloseable {
    class Request(val method: String, val path: String, private val headers: Map<String, String>, val body: ByteArray) {
        fun header(name: String): String? = headers[name.lowercase()]
        override fun toString() = "$method $path"
    }

    class Answer(
        val status: Int, val headers: Map<String, String> = emptyMap(), val body: ByteArray = ByteArray(0),
        /** So many bytes of the body, and the line is cut. */
        val cutAfter: Int? = null,
    ) {
        companion object {
            fun json(status: Int, content: JsonObject, headers: Map<String, String> = emptyMap()) = Answer(status, headers, content.toString().encodeToByteArray())
            fun error(status: Int, word: String, headers: Map<String, String> = emptyMap()) = json(status, buildJsonObject { put("error", word) }, headers)
        }
    }

    /** Thrown by [instead], the line is cut without an answer. */
    class Cut : IOException("cut")

    val server = MemorySyncServer()
    val user = "alex"
    @Volatile var password = "change-me"
        private set

    /** Those signed in. A new password ends them all. */
    val tokens: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
    val requests = CopyOnWriteArrayList<Request>()

    /** What comes instead of the server's answer. */
    @Volatile var instead: (Request) -> Answer? = { null }

    /** Called with the server's answer, which it may exchange; throwing [Cut], the answer is lost. */
    @Volatile var after: (Request, Answer) -> Answer = { _, answer -> answer }

    /** A proxy that compresses on the way marks every tag as weak. */
    @Volatile var marksTagsAsWeak = false

    private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val address = "http://127.0.0.1:${socket.localPort}"

    init {
        thread(isDaemon = true) {
            while (true) {
                val line = try { socket.accept() } catch (_: IOException) { break }
                thread(isDaemon = true) { line.use(::serve) }
            }
        }
    }

    override fun close() = socket.close()

    fun client(token: String? = null) = ServerClient((ServerAddress.parse(address) as ServerAddress.Parsed.Address).address, token)
    suspend fun signedIn(): ServerClient = client(client().signIn(user, password).token)

    /** As `hippotrophy user password` does it. */
    fun change(password: String) {
        this.password = password
        tokens.clear()
    }

    val asked: List<String> get() = requests.map { "$it" }

    // The line

    private fun serve(line: Socket) {
        val input = line.getInputStream().buffered()
        val (method, path) = (input.line() ?: return).split(" ")
        val headers = generateSequence { input.line()?.ifEmpty { null } }.associate { it.substringBefore(":").lowercase() to it.substringAfter(":").trim() }
        val body = ByteArray(headers["content-length"]?.toInt() ?: 0).also { DataInputStream(input).readFully(it) }
        val request = Request(method, path, headers, body)
        requests += request
        val answer = try {
            instead(request) ?: after(request, synchronized(server) { runBlocking { answer(request) } })
        } catch (_: Cut) {
            // Not an end, but a reset, as of a line that broke.
            line.setSoLinger(true, 0)
            return
        }
        val out = line.getOutputStream()
        val head = "HTTP/1.1 ${answer.status} -\r\n" + answer.headers.map { (name, value) -> "$name: $value\r\n" }.joinToString("") +
            (if (answer.status == 204 || answer.status == 304) "" else "Content-Length: ${answer.body.size}\r\n") + "Connection: close\r\n\r\n"
        out.write(head.encodeToByteArray())
        out.write(answer.body, 0, answer.cutAfter ?: answer.body.size)
        out.flush()
    }

    private fun InputStream.line(): String? {
        val text = StringBuilder()
        while (true) when (val byte = read()) {
            -1 -> return null
            '\n'.code -> return text.toString().removeSuffix("\r")
            else -> text.append(byte.toChar())
        }
    }

    // The answers

    private suspend fun answer(request: Request): Answer {
        val (method, path) = request.method to request.path
        if (path == "/api/version") return Answer.json(200, buildJsonObject { put("name", "HippoTrophy"); put("api", 1); put("version", "0.0.0") })
        if (path == "/api/session" && method == "POST") return signIn(request)
        val token = request.header("Authorization")?.removePrefix("Bearer ")
        if (token == null || token !in tokens) return Answer.error(401, "not_signed_in", mapOf("WWW-Authenticate" to "Bearer"))
        val hash = path.removePrefix("/api/photos/")
        return when {
            method == "DELETE" && path == "/api/session" -> Answer(204).also { tokens -= token }
            method == "GET" && path == "/api/data" -> when (val content = server.fetch(request.header("If-None-Match")?.let(::tag)).content) {
                SyncServer.Content.Empty -> Answer(204, current())
                SyncServer.Content.Unchanged -> Answer(304, current())
                is SyncServer.Content.Document -> Answer(200, current() + ("Content-Type" to "application/gzip"), Gzip.pack(content.data))
            }
            method == "PUT" && path == "/api/data" -> write(request)
            method == "GET" && path == "/api/photos" -> Answer.json(200, buildJsonObject { putJsonArray("photos") { server.storedPhotos.keys.forEach { add(it) } } })
            path == hash -> Answer.error(404, "not_found")
            method == "GET" -> server.storedPhotos[hash]?.let { Answer(200, body = it) } ?: Answer.error(404, "not_found")
            photoHash(request.body) != hash -> Answer.error(422, "hash_mismatch")
            else -> Answer(if (hash in server.storedPhotos) 204 else 201).also { server.putPhoto(request.body, hash) }
        }
    }

    private suspend fun current(): Map<String, String> {
        val etag = (server.fetch(null).content as? SyncServer.Content.Document)?.etag
        return listOfNotNull("X-Dataset-Id" to server.datasetId.text, etag?.let { "ETag" to (if (marksTagsAsWeak) "W/" else "") + "\"$it\"" }).toMap()
    }

    private fun signIn(request: Request): Answer {
        if (request.header("Content-Type") != "application/json") return Answer.error(415, "json_only")
        val content = Json.parseToJsonElement(request.body.decodeToString()).jsonObject
        fun word(name: String) = content[name]?.jsonPrimitive?.contentOrNull
        if (content["bearer"]?.jsonPrimitive?.booleanOrNull != true) return Answer.error(400, "bad_request")
        if (word("user")?.lowercase() != user || word("password") != password) return Answer.error(401, "wrong_login")
        val token = "${newSyncID()}.key"
        tokens += token
        return Answer.json(200, buildJsonObject { put("user", user); put("kind", "bearer"); put("expires", "2027-12-16T00:00:00.000Z"); put("token", token) })
    }

    private suspend fun write(request: Request): Answer {
        val format = request.header("X-Sync-Format")?.toIntOrNull() ?: return Answer.error(400, "bad_request")
        val datasetId = request.header("X-Dataset-Id")?.let(SyncID::orNull) ?: return Answer.error(400, "bad_request")
        val etag = request.header("If-Match")?.let(::tag)
        if (etag == null && request.header("If-None-Match") != "*") return Answer.error(428, "precondition_required")
        val end = request.body.indexOf('\n'.code.toByte())
        val photos = Json.parseToJsonElement(request.body.decodeToString(0, end)).jsonObject.getValue("photos").jsonArray.map { it.jsonPrimitive.content }
        val isFirst = server.document == null
        val document = Gzip.unpack(request.body.copyOfRange(end + 1, request.body.size))
        return when (val answer = server.write(SyncServer.Write(datasetId, format, etag, photos, document))) {
            is SyncServer.Answer.Stored -> Answer.json(if (isFirst) 201 else 200, buildJsonObject { put("rev", server.revision) }, current())
            SyncServer.Answer.Outdated -> Answer.error(412, "precondition_failed", current())
            SyncServer.Answer.DatasetChanged -> Answer.error(409, "dataset_changed", current())
            is SyncServer.Answer.FormatTooOld -> Answer.json(409, buildJsonObject { put("error", "format_too_old"); put("syncFormat", answer.format) }, current())
            is SyncServer.Answer.PhotosMissing ->
                Answer.json(422, buildJsonObject { put("error", "photos_missing"); putJsonArray("missing") { answer.hashes.forEach { add(it) } } }, current())
        }
    }

    private fun tag(header: String): String? = Regex("""(?:W/)?"(.+)"""").matchEntire(header)?.groupValues?.get(1)
}
