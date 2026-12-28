package io.github.dernanne.hippotrophy.data

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import androidx.core.graphics.createBitmap
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

/**
 * What a picture becomes before it is stored: at most [LONG_EDGE] pixels on its
 * long edge, upright, as a JPEG, and without the metadata it came with, which
 * may say where it was taken. The numbers are those of `PhotoFile.swift`.
 */
object PhotoFile {
    const val LONG_EDGE = 1600
    private const val QUALITY = 75

    /** A picture the user just took or picked, in any format Android reads. What cannot be read is an [IOException]. */
    fun prepared(source: ImageDecoder.Source): ByteArray = jpeg(decoded(source, LONG_EDGE))

    /** A picture of a backup: one an app prepared stays byte for byte, another is prepared here; null for no picture. */
    fun arriving(data: ByteArray): ByteArray? = try {
        var fits = false
        val bitmap = decoded(source(data), LONG_EDGE) { fits = it.mimeType == "image/jpeg" && maxOf(it.size.width, it.size.height) <= LONG_EDGE }
        if (fits) data else jpeg(bitmap)
    } catch (_: IOException) {
        null
    }

    /** At most [longEdge] pixels long and never enlarged; null for no picture. */
    fun scaled(data: ByteArray, longEdge: Int): Bitmap? = try {
        decoded(source(data), longEdge)
    } catch (_: IOException) {
        null
    }

    private fun source(data: ByteArray) = ImageDecoder.createSource(ByteBuffer.wrap(data))

    private fun decoded(source: ImageDecoder.Source, longEdge: Int, onInfo: (ImageDecoder.ImageInfo) -> Unit = {}): Bitmap =
        ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            onInfo(info)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            val (width, height) = info.size.width to info.size.height
            val long = maxOf(width, height)
            if (long > longEdge) decoder.setTargetSize(maxOf(1, width * longEdge / long), maxOf(1, height * longEdge / long))
        }

    /** Drawn anew: a JPEG has no transparency, so a cut-out sits on white, and nothing but the picture comes along. */
    private fun jpeg(bitmap: Bitmap): ByteArray {
        val flat = createBitmap(bitmap.width, bitmap.height)
        Canvas(flat).apply {
            drawColor(Color.WHITE)
            drawBitmap(bitmap, 0f, 0f, null)
        }
        return ByteArrayOutputStream().also { flat.compress(Bitmap.CompressFormat.JPEG, QUALITY, it) }.toByteArray()
    }
}
