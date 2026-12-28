package io.github.dernanne.hippotrophy

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageDecoder
import android.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.data.PhotoFile
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The cases of `PhotoFileTests.swift`: a picture becomes the same on both kinds of phone. */
@RunWith(AndroidJUnit4::class)
class PhotoFileTest {
    private fun prepared(data: ByteArray) = PhotoFile.prepared(ImageDecoder.createSource(ByteBuffer.wrap(data)))
    private fun ByteArray.size() = decoded().let { it.width to it.height }

    @Test
    fun aBigPictureComesDownToTheLongEdgeAndASmallOneStays() {
        assertEquals(1600 to 1200, prepared(picture(4000, 3000)).size())
        assertEquals(1200 to 1600, prepared(picture(3000, 4000)).size())
        assertEquals(300 to 200, prepared(picture(300, 200)).size())
    }

    private fun file(data: ByteArray) = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "test.jpg").also { it.writeBytes(data) }

    private fun exif(data: ByteArray) = ExifInterface(file(data).path)

    /** A phone stores a portrait photo lying down and says so beside it, and where it was taken. */
    @Test
    fun aPhotoStandsUpAndLeavesOutWhereItWasTaken() {
        val file = file(picture(400, 300))
        ExifInterface(file.path).apply {
            setAttribute(ExifInterface.TAG_ORIENTATION, "${ExifInterface.ORIENTATION_ROTATE_90}")
            setAttribute(ExifInterface.TAG_GPS_LATITUDE, "51/1,28/1,0/1")
            setAttribute(ExifInterface.TAG_GPS_LATITUDE_REF, "N")
            setAttribute(ExifInterface.TAG_GPS_LONGITUDE, "1/1,0/1,0/1")
            setAttribute(ExifInterface.TAG_GPS_LONGITUDE_REF, "E")
            setAttribute(ExifInterface.TAG_MODEL, "Some Camera")
            saveAttributes()
        }
        val original = file.readBytes()
        assertNotNull(exif(original).getAttribute(ExifInterface.TAG_GPS_LATITUDE))

        val prepared = prepared(original)
        assertEquals(300 to 400, prepared.size())
        // What was on top is at the right now.
        assertClose(Color.GREEN, prepared.decoded().getPixel(290, 200))
        listOf(ExifInterface.TAG_GPS_LATITUDE, ExifInterface.TAG_GPS_LONGITUDE, ExifInterface.TAG_MODEL).forEach { assertNull(it, exif(prepared).getAttribute(it)) }
    }

    private fun assertClose(expected: Int, actual: Int) = listOf(Color::red, Color::green, Color::blue).forEach {
        assertTrue("${Integer.toHexString(expected)} is ${Integer.toHexString(actual)}", Math.abs(it(expected) - it(actual)) < 40)
    }

    @Test
    fun anyPictureBecomesAJpegAndACutOutSitsOnWhite() {
        assertTrue(prepared(picture(100, 100, Bitmap.CompressFormat.PNG)).isJpeg)
        val cutOut = prepared(Bitmap.createBitmap(16, 16, Bitmap.Config.ARGB_8888).encoded(Bitmap.CompressFormat.PNG))
        assertClose(Color.WHITE, cutOut.decoded().getPixel(8, 8))
    }

    @Test
    fun whatIsNoPictureIsSaid() = listOf(byteArrayOf(), "no picture".toByteArray()).forEach { data ->
        assertNull(PhotoFile.arriving(data))
        assertThrows(IOException::class.java) { prepared(data) }
    }

    /** Whatever its size in bytes: a photo goes by them when devices compare. */
    @Test
    fun aPreparedPictureArrivesByteForByteAndAnyOtherIsPrepared() {
        val prepared = prepared(picture(800, 600))
        assertArrayEquals(prepared, PhotoFile.arriving(prepared))
        val noise = Bitmap.createBitmap(1600, 1200, Bitmap.Config.ARGB_8888)
        val random = java.util.Random(1)
        noise.setPixels(IntArray(1600 * 1200) { random.nextInt() or (0xFF shl 24) }, 0, 1600, 0, 0, 1600, 1200)
        val heavy = noise.encoded(Bitmap.CompressFormat.JPEG)
        assertTrue(heavy.size > 1_500_000)
        assertArrayEquals(heavy, PhotoFile.arriving(heavy))

        assertEquals(1600 to 800, PhotoFile.arriving(picture(3200, 1600))!!.size())
        assertTrue(PhotoFile.arriving(picture(100, 100, Bitmap.CompressFormat.PNG))!!.isJpeg)
    }
}
