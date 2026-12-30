package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.photos.PhotoEdit
import io.github.dernanne.hippotrophy.photos.PhotoFraming
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `PhotoFramingTests.swift`: the same numbers show the same part on every device. */
class PhotoFramingTest {
    private fun PhotoFraming.shows(imageAspect: Double, frameAspect: Double, x: Double, y: Double, width: Double, height: Double) {
        val part = visiblePart(imageAspect, frameAspect)
        listOf(x to part.x, y to part.y, width to part.width, height to part.height).forEach { (expected, actual) -> assertEquals("$part", expected, actual, 0.0001) }
    }

    private val twice = PhotoFraming(0.5, 0.5, 2.0)

    @Test
    fun centeredShowsTheMiddle() {
        PhotoFraming.centered.shows(4.0 / 3, 1.0, 0.125, 0.0, 0.75, 1.0)
        PhotoFraming.centered.shows(0.5, 1.5, 0.0, 1.0 / 3, 1.0, 1.0 / 3)
    }

    @Test
    fun zoomShowsASmallerPartAroundTheCentre() = twice.shows(1.0, 1.0, 0.25, 0.25, 0.5, 0.5)

    @Test
    fun aCentreNearTheEdgeShowsTheNearestPartThatFits() = PhotoFraming(0.95, 0.05, 2.0).shows(1.0, 1.0, 0.5, 0.0, 0.5, 0.5)

    @Test
    fun theSameSpotInFramesOfDifferentShapes() {
        val framing = PhotoFraming(0.4, 0.5, 1.0)
        framing.shows(1.5, 1.0, 0.4 - 1.0 / 3, 0.0, 2.0 / 3, 1.0)
        framing.shows(1.5, 1.5, 0.0, 0.0, 1.0, 1.0)
    }

    @Test
    fun zoomStaysBetweenOneAndTheMost() {
        fun zoomed(by: Double) = PhotoFraming.centered.zoomed(by, 1.0, 1.0).zoom
        assertEquals(listOf(1.0, 4.0, 2.0), listOf(zoomed(0.5), zoomed(10.0), zoomed(2.0)))
    }

    @Test
    fun aDragMovesThePhotoAndStopsAtItsEdge() {
        val dragged = twice.panned(0.5, 0.0, 1.0, 1.0)
        assertEquals("Half a frame is a quarter of the photo.", PhotoFraming(0.25, 0.5, 2.0), dragged)
        assertEquals(PhotoFraming(0.25, 0.75, 2.0), twice.panned(5.0, -5.0, 1.0, 1.0))
        val unzoomed = PhotoFraming.centered.panned(0.2, 0.2, 2.0, 1.0)
        assertTrue("Only the long side moves.", unzoomed.y == 0.5 && unzoomed.x < 0.5)
    }

    @Test
    fun onlyWhatChangedOfAPhotoIsStored() {
        val photo = PhotoDraft(byteArrayOf(1, 2), twice)
        val same = PhotoDraft(byteArrayOf(1, 2), twice)
        assertEquals(photo, same)
        assertEquals(PhotoEdit.Keep, PhotoEdit.between(photo, same))
        assertEquals(PhotoEdit.Keep, PhotoEdit.between(null, null))
        assertEquals(PhotoEdit.Remove, PhotoEdit.between(photo, null))
        assertEquals(PhotoEdit.Frame(PhotoFraming.centered), PhotoEdit.between(photo, same.framed(PhotoFraming.centered)))
        val other = PhotoDraft(byteArrayOf(1, 3), twice)
        assertNotEquals(photo, other)
        assertEquals(PhotoEdit.Put(other), PhotoEdit.between(photo, other))
        assertEquals(PhotoEdit.Put(photo), PhotoEdit.between(null, photo))
    }
}
