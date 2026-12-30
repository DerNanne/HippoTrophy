package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncServer.Answer
import io.github.dernanne.hippotrophy.sync.SyncServer.Content
import io.github.dernanne.hippotrophy.sync.SyncServer.State
import kotlinx.serialization.Serializable

/** The server of `web/server`, in memory and for one account: the same checks in the same order, a new tag with every write. */
class MemorySyncServer : SyncServer {
    var datasetId = newSyncID()
        private set
    var document: ByteArray? = null
        private set
    var revision = 0
        private set
    val storedPhotos = mutableMapOf<String, ByteArray>()

    private val etag: String? get() = document?.let { "$revision-${photoHash(it).take(8)}" }
    val content: SyncDocument? get() = document?.let(SyncDocument::read)

    override suspend fun fetch(unless: String?): State {
        val (document, current) = (document ?: return State(datasetId, Content.Empty)) to etag!!
        return State(datasetId, if (unless == current) Content.Unchanged else Content.Document(document, current))
    }

    @Serializable private class Version(val syncFormat: Int)

    override suspend fun write(write: SyncServer.Write): Answer {
        if (write.datasetId != datasetId) return Answer.DatasetChanged
        val format = document?.let { runCatching { SyncCoding.json.decodeFromString<Version>(it.decodeToString()).syncFormat }.getOrNull() }
        if (format != null && write.syncFormat < format) return Answer.FormatTooOld(format)
        if (write.etag != etag) return Answer.Outdated
        val missing = write.photos.toSet() - storedPhotos.keys
        if (missing.isNotEmpty()) return Answer.PhotosMissing(missing)
        overwrite(write.document)
        return Answer.Stored(etag!!)
    }

    override suspend fun photos(): Set<String> = storedPhotos.keys.toSet()
    override suspend fun photo(hash: String): ByteArray = storedPhotos[hash] ?: throw SyncServer.Refusal.NoSuchPhoto(hash)
    override suspend fun putPhoto(data: ByteArray, hash: String) {
        check(photoHash(data) == hash) { "the server refuses a photo under another hash" }
        storedPhotos[hash] = data
    }

    // What is done to a server

    /** Another client's write, over whatever is there. */
    fun overwrite(document: SyncDocument) = overwrite(document.encoded())
    fun overwrite(document: ByteArray) {
        this.document = document
        revision += 1
    }

    /** A copy put back with `restore`: the document of then, under its number, as another set of data. */
    fun restore(document: ByteArray, revision: Int, asNewSet: Boolean = true) {
        this.document = document
        this.revision = revision
        if (asNewSet) datasetId = newSyncID()
    }
}

/** The way from one device to the server: what is asked passes here, may get lost on the way there or back, and takes time, in which the user goes on. */
class SyncLine(val server: SyncServer) : SyncServer {
    sealed interface Request {
        data object Fetch : Request
        data object Write : Request
        data object Photos : Request
        data class Photo(val hash: String) : Request
        data class PutPhoto(val hash: String) : Request
    }

    val requests = mutableListOf<Request>()

    /** Throwing here loses the request … */
    var before: suspend (Request) -> Unit = {}

    /** … and here the answer. */
    var after: suspend (Request) -> Unit = {}

    /** What comes for every photo asked for. */
    var photoInstead: ByteArray? = null

    private suspend fun <T> ask(request: Request, answer: suspend () -> T): T {
        requests += request
        before(request)
        return answer().also { after(request) }
    }

    override suspend fun fetch(unless: String?) = ask(Request.Fetch) { server.fetch(unless) }
    override suspend fun write(write: SyncServer.Write) = ask(Request.Write) { server.write(write) }
    override suspend fun photos() = ask(Request.Photos) { server.photos() }
    override suspend fun photo(hash: String) = ask(Request.Photo(hash)) { server.photo(hash).let { photoInstead ?: it } }
    override suspend fun putPhoto(data: ByteArray, hash: String) = ask(Request.PutPhoto(hash)) { server.putPhoto(data, hash) }
}
