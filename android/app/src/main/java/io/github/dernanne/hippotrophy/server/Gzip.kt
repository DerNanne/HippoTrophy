package io.github.dernanne.hippotrophy.server

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/** The document as it goes over the line and lies on the server. */
object Gzip {
    sealed class Problem(message: String, cause: Throwable? = null) : Exception(message, cause) {
        class Damaged(cause: Throwable? = null) : Problem("This is not gzip, or not all of it.", cause)

        /** More than the app takes: a small file can hold a lot of nothing. */
        class TooLarge : Problem("This unpacks to too much.")
    }

    /** Far more than years of training. */
    const val LARGEST = 64 shl 20

    fun pack(data: ByteArray): ByteArray = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(data) } }.toByteArray()

    fun unpack(packed: ByteArray, upTo: Int = LARGEST): ByteArray {
        val unpacked = ByteArrayOutputStream()
        try {
            GZIPInputStream(ByteArrayInputStream(packed)).use { stream ->
                val page = ByteArray(1 shl 16)
                while (true) {
                    val count = stream.read(page)
                    if (count < 0) break
                    unpacked.write(page, 0, count)
                    if (unpacked.size() > upTo) throw Problem.TooLarge()
                }
            }
        } catch (e: IOException) { // also for an end too early, and a wrong sum
            throw Problem.Damaged(e)
        }
        return unpacked.toByteArray()
    }
}
