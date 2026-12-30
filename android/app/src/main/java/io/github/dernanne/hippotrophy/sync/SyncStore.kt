package io.github.dernanne.hippotrophy.sync

/** What [SyncRun] asks of the store. [DocumentStore] is the one there is; the tests have one in memory. */
interface SyncStore {
    /** Nothing else is written between what [block] does, and all of it is in the store afterwards, or none. */
    suspend fun <T> inOneGo(block: suspend () -> T): T

    suspend fun read(): SyncDocument

    /** The hashes of the photos an [apply] will ask for. */
    suspend fun photosNeeded(target: SyncDocument, current: SyncDocument): Set<String>

    suspend fun apply(target: SyncDocument, current: SyncDocument, photo: (String) -> ByteArray? = { null }): DocumentApplier.Report

    /** Hands over those of the photos the store has, one after the other, and returns the hashes of the others. */
    suspend fun photos(hashes: Set<String>, each: suspend (hash: String, data: ByteArray) -> Unit): Set<String>
}
