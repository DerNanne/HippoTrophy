package io.github.dernanne.hippotrophy.sync

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.decodeFromStream
import kotlinx.serialization.json.encodeToStream

/**
 * The files the sync keeps beside the store: the anchor, the one it is to
 * become while the store is being written, what is yet to be told about that,
 * photos fetched for it and not in the store yet, and the notice of what came,
 * with the photos that went.
 */
class SyncFiles(private val folder: File) {
    /**
     * There is a file, and this app cannot make sense of it. Never taken for
     * none: without an anchor the sync would begin anew.
     */
    class Unreadable(val name: String, cause: Throwable? = null) : Exception("$name is not readable.", cause)

    /** Where photos lie beside the store. */
    enum class Shelf(val folder: String) {
        /** On their way into it. */
        Coming("photos"),

        /** What the notice may put back. */
        Replaced("replaced"),
    }

    private val anchorFile = File(folder, "anchor.json")
    private val nextFile = File(folder, "next.json")
    private val newsFile = File(folder, "news.json")
    private val noticeFile = File(folder, "notice.json")

    // The anchor and the next one

    fun anchor(): SyncAnchor? = read(anchorFile, SyncAnchor.serializer())
    fun keep(anchor: SyncAnchor) = write(anchorFile, SyncAnchor.serializer(), anchor)

    /** What the anchor is to be once the store is saved. Found at launch, a run was broken off in between. */
    fun next(): SyncAnchor? = read(nextFile, SyncAnchor.serializer())
    fun keepNext(anchor: SyncAnchor) = write(nextFile, SyncAnchor.serializer(), anchor)

    /** Makes it the anchor, in one move: there is never both, nor neither. */
    fun takeNext() = move(nextFile, anchorFile)
    fun dropNext() = remove(nextFile)

    /** Whether a run left something to finish: the next anchor, or news nobody told. */
    val hasOpenEnds: Boolean get() = nextFile.exists() || hasNews
    val hasNews: Boolean get() = newsFile.exists()

    // What is only told

    /** Null also where nobody can make sense of it, as with the notice: they say what was done, and no data hang on them. */
    fun news(): SyncNews? = readIfReadable(newsFile, SyncNews.serializer())
    fun keep(news: SyncNews) = write(newsFile, SyncNews.serializer(), news)
    fun dropNews() = remove(newsFile)

    fun notice(): SyncNotice? = readIfReadable(noticeFile, SyncNotice.serializer())
    fun keep(notice: SyncNotice) = write(noticeFile, SyncNotice.serializer(), notice)
    fun dropNotice() = remove(noticeFile)

    // Photos

    /** Null also where the file is not what its name says: then it has to come again. */
    fun photo(hash: String, shelf: Shelf): ByteArray? = try {
        File(place(shelf), hash).readBytes().takeIf { photoHash(it) == hash }
    } catch (_: IOException) {
        null
    }

    fun keepPhoto(data: ByteArray, hash: String, shelf: Shelf) = replace(File(place(shelf), hash)) { it.write(data) }

    fun dropPhotos(shelf: Shelf, but: Set<String> = emptySet()) {
        if (but.isEmpty()) return remove(place(shelf))
        place(shelf).listFiles().orEmpty().filter { it.name !in but }.forEach(::remove)
    }

    /** The server is not this device's any more: nothing of it is kept. */
    fun dropAll() = remove(folder)

    private fun place(shelf: Shelf) = File(folder, shelf.folder)

    // Reading and writing

    @Serializable
    private class Version(val version: Int)

    /** The version is read first, so that a file of another one is never half-read. */
    @OptIn(ExperimentalSerializationApi::class)
    private fun <T> read(file: File, serializer: KSerializer<T>): T? {
        if (!file.exists()) return null
        fun <C> content(of: KSerializer<C>): C = file.inputStream().buffered().use { SyncCoding.json.decodeFromStream(of, it) }
        try {
            if (content(Version.serializer()).version != SyncAnchor.CURRENT_VERSION) throw Unreadable(file.name)
            return content(serializer)
        } catch (e: IllegalArgumentException) { // a SerializationException is one
            throw Unreadable(file.name, e)
        }
    }

    /** For what is only told: null where nobody can make sense of it. */
    private fun <T> readIfReadable(file: File, serializer: KSerializer<T>): T? = try {
        read(file, serializer)
    } catch (_: Unreadable) {
        null
    }

    @OptIn(ExperimentalSerializationApi::class)
    private fun <T> write(file: File, serializer: KSerializer<T>, content: T) = replace(file) { SyncCoding.json.encodeToStream(serializer, content, it) }

    /** Whole or not at all: written beside the old one and moved over it. */
    private fun replace(file: File, write: (java.io.OutputStream) -> Unit) {
        Files.createDirectories(file.parentFile!!.toPath())
        val new = File(file.path + ".new")
        FileOutputStream(new).use { stream ->
            stream.buffered().also(write).flush()
            stream.fd.sync()
        }
        move(new, file)
    }

    /** And on the disk by then: the store may only go on after it. */
    private fun move(from: File, to: File) {
        Files.move(from.toPath(), to.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        FileChannel.open(to.parentFile!!.toPath(), StandardOpenOption.READ).use { it.force(true) }
    }

    private fun remove(file: File) {
        if (file.exists() && !file.deleteRecursively()) throw IOException("${file.name} could not be deleted.")
    }
}
