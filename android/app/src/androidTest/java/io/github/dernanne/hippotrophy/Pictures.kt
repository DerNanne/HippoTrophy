package io.github.dernanne.hippotrophy

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import java.io.ByteArrayOutputStream

/** A made-up picture: red on the left, blue on the right, with a green band on top. */
fun picture(width: Int, height: Int, format: Bitmap.CompressFormat = Bitmap.CompressFormat.JPEG): ByteArray {
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    Canvas(bitmap).apply {
        drawColor(Color.RED)
        drawRect(width / 2f, 0f, width.toFloat(), height.toFloat(), Paint().apply { color = Color.BLUE })
        drawRect(0f, 0f, width.toFloat(), height / 4f, Paint().apply { color = Color.GREEN })
    }
    return bitmap.encoded(format)
}

fun Bitmap.encoded(format: Bitmap.CompressFormat): ByteArray = ByteArrayOutputStream().also { compress(format, 95, it) }.toByteArray()

fun ByteArray.decoded(): Bitmap = BitmapFactory.decodeByteArray(this, 0, size)

val ByteArray.isJpeg: Boolean get() = this[0] == 0xFF.toByte() && this[1] == 0xD8.toByte()
