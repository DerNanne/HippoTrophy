package io.github.dernanne.hippotrophy.sync

/**
 * What the sync asks of the server — see `web/server/README.md`. It keeps one
 * document for an account, gives it a new tag with every write, and takes a
 * write only from someone who knew the state before it.
 */
interface SyncServer {
    /** The document there is, unless it is still the one under [unless]. */
    suspend fun fetch(unless: String?): State

    suspend fun write(write: Write): Answer

    /** The hashes of the photos there. */
    suspend fun photos(): Set<String>

    suspend fun photo(hash: String): ByteArray

    suspend fun putPhoto(data: ByteArray, hash: String)

    data class State(val datasetId: SyncID, val content: Content)

    sealed interface Content {
        /** Still the one asked about. */
        data object Unchanged : Content

        /** Nobody has written one yet. */
        data object Empty : Content

        class Document(val data: ByteArray, val etag: String) : Content
    }

    class Write(
        val datasetId: SyncID,
        val syncFormat: Int,
        /** The state this one is built on; null for the first there is. */
        val etag: String?,
        /** The hashes of the photos the document names. */
        val photos: List<String>,
        val document: ByteArray,
    )

    sealed interface Answer {
        data class Stored(val etag: String) : Answer

        /** Somebody wrote since: fetch, merge, write again. */
        data object Outdated : Answer
        data object DatasetChanged : Answer

        /** The server keeps a newer format than the one written. */
        data class FormatTooOld(val format: Int) : Answer
        data class PhotosMissing(val hashes: Set<String>) : Answer
    }

    sealed class Refusal(message: String) : Exception(message) {
        /** Too much at once there: again in so many seconds. */
        class Busy(val seconds: Double) : Refusal("The server is busy for $seconds seconds.")

        /** The document names a photo the server does not have. */
        class NoSuchPhoto(val hash: String) : Refusal("The server has no photo $hash.")
    }
}
