package io.github.dernanne.hippotrophy.data

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

object PhotoFile {
    private const val LONG_EDGE = 1600
    private const val QUALITY = 75

    /** A database row has to fit a cursor window of 2 MB. */
    private const val LARGEST = 1_500_000

    /** A picture of a backup as the app stores it: as it is if it fits, or else made smaller; null for no picture. */
    fun arriving(data: ByteArray): ByteArray? = try {
        var fits = false
        val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(data))) { decoder, info, _ ->
            val longEdge = maxOf(info.size.width, info.size.height)
            fits = info.mimeType == "image/jpeg" && longEdge <= LONG_EDGE && data.size <= LARGEST
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            if (longEdge > LONG_EDGE) {
                decoder.setTargetSize(
                    maxOf(1, info.size.width * LONG_EDGE / longEdge), maxOf(1, info.size.height * LONG_EDGE / longEdge),
                )
            }
        }
        if (fits) data else ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, QUALITY, it) }.toByteArray()
    } catch (_: IOException) {
        null
    }
}
