package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.photos.PhotoFraming
import io.github.dernanne.hippotrophy.photos.framing
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class ShownPhoto(val image: ImageBitmap, val framing: PhotoFraming)

val ImageBitmap.aspect: Double get() = width.toDouble() / height

/** Enough for a tile on any screen, unzoomed. */
private const val TILE_EDGE = 480

suspend fun decodePhoto(data: ByteArray, longEdge: Int): ImageBitmap? = withContext(Dispatchers.Default) { PhotoFile.scaled(data, longEdge)?.asImageBitmap() }

/** The photo of an exercise or a machine at the size of a tile, and again when it changes; null until it is there. */
@Composable
fun shownPhoto(library: Library, ownerId: String?): State<ShownPhoto?> = produceState(null, ownerId) {
    if (ownerId == null) value = null
    else library.dao.watchPhoto(ownerId).collect {
        value = library.dao.photo(ownerId)?.let { photo ->
            val edge = (TILE_EDGE * photo.zoom.coerceIn(1.0, PhotoFraming.MAX_ZOOM)).toInt().coerceAtMost(PhotoFile.LONG_EDGE)
            decodePhoto(photo.data, edge)?.let { ShownPhoto(it, photo.framing) }
        }
    }
}

/** The part of [image] that [framing] picks, filling whatever frame it is given. */
@Composable
fun FramedPhoto(image: ImageBitmap, framing: PhotoFraming, modifier: Modifier = Modifier) = Canvas(modifier) {
    val part = framing.visiblePart(image.aspect, size.width.toDouble() / size.height)
    // Laid out larger than the frame and moved, so that the part lands in it.
    val (width, height) = size.width / part.width to size.height / part.height
    clipRect {
        drawImage(
            image, dstOffset = IntOffset((-part.x * width).roundToInt(), (-part.y * height).roundToInt()),
            dstSize = IntSize(width.roundToInt(), height.roundToInt()), filterQuality = FilterQuality.High,
        )
    }
}

/** A photo in a rounded frame, grey while it loads. */
@Composable
fun PhotoFrame(image: ImageBitmap?, framing: PhotoFraming, modifier: Modifier) =
    Box(modifier.clip(RoundedCornerShape(6.dp)).background(MaterialTheme.colorScheme.surfaceContainerHighest)) {
        if (image != null) FramedPhoto(image, framing, Modifier.fillMaxSize())
    }

/** The photo of the exercise or the machine [ownerId], in a list. */
@Composable
fun PhotoTile(library: Library, ownerId: String, modifier: Modifier) {
    val photo by shownPhoto(library, ownerId)
    PhotoFrame(photo?.image, photo?.framing ?: PhotoFraming.centered, modifier)
}
