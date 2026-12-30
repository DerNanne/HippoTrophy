package io.github.dernanne.hippotrophy.photos

/**
 * Which part of a photo a tile shows: the point it is centred on, as fractions
 * of the photo from its top left, and how far it is zoomed in. The photo itself
 * stays whole. A centre and a zoom rather than a rectangle, because one photo
 * fills frames of different shapes. The rules are those of `PhotoFraming.swift`.
 */
data class PhotoFraming(
    val x: Double, val y: Double,
    /** 1 fills the frame with as much of the photo as fits; 2 shows half as wide a part. */
    val zoom: Double,
) {
    /** A part of the photo, as fractions of its width and height. */
    data class Part(val x: Double, val y: Double, val width: Double, val height: Double) {
        val midX: Double get() = x + width / 2
        val midY: Double get() = y + height / 2
    }

    /** The part a frame shows, never past the photo's edges. An aspect is width over height. */
    fun visiblePart(imageAspect: Double, frameAspect: Double): Part {
        val zoom = zoom.coerceIn(1.0, MAX_ZOOM)
        // At zoom 1 it is the photo's full height when it is wider than the frame, its full width otherwise.
        val width = (if (imageAspect > frameAspect) frameAspect / imageAspect else 1.0) / zoom
        val height = (if (imageAspect > frameAspect) 1.0 else imageAspect / frameAspect) / zoom
        return Part((x - width / 2).coerceIn(0.0, 1 - width), (y - height / 2).coerceIn(0.0, 1 - height), width, height)
    }

    /** Moved the way a finger drags the photo, by fractions of the frame: dragging right brings more of the left into view. */
    fun panned(dx: Double, dy: Double, imageAspect: Double, frameAspect: Double): PhotoFraming {
        val part = visiblePart(imageAspect, frameAspect)
        return PhotoFraming(part.midX - dx * part.width, part.midY - dy * part.height, zoom).clamped(imageAspect, frameAspect)
    }

    fun zoomed(by: Double, imageAspect: Double, frameAspect: Double): PhotoFraming =
        copy(zoom = (zoom * by).coerceIn(1.0, MAX_ZOOM)).clamped(imageAspect, frameAspect)

    /** With the centre the frame shows, so that a drag starts from what is on screen. */
    private fun clamped(imageAspect: Double, frameAspect: Double): PhotoFraming {
        val part = visiblePart(imageAspect, frameAspect)
        return PhotoFraming(part.midX, part.midY, zoom.coerceIn(1.0, MAX_ZOOM))
    }

    companion object {
        const val MAX_ZOOM = 4.0
        val centered = PhotoFraming(0.5, 0.5, 1.0)
    }
}
