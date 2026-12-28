package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import io.github.dernanne.hippotrophy.photos.PhotoFraming

private val framingSaver = listSaver<PhotoFraming, Double>(save = { listOf(it.x, it.y, it.zoom) }, restore = { (x, y, zoom) -> PhotoFraming(x, y, zoom) })

/**
 * Picks the part of a photo its tile shows: drag to move, pinch to zoom, in a
 * frame of the tile's shape. The rest of the photo shows dimmed around it, so
 * it is clear what there is to move to.
 */
@Composable
fun PhotoFramingDialog(image: ImageBitmap, aspectRatio: Float, framing: PhotoFraming, onClose: () -> Unit, onDone: (PhotoFraming) -> Unit) {
    var picked by rememberSaveable(stateSaver = framingSaver) { mutableStateOf(framing) }
    OverBlack("Adjust Framing", onClose, close = "Cancel", actions = {
        TextButton({ picked = PhotoFraming.centered }, enabled = picked != PhotoFraming.centered) { Text("Reset") }
        TextButton({ onDone(picked); onClose() }) { Text("Done") }
    }) { modifier ->
        BoxWithConstraints(modifier.clipToBounds(), Alignment.Center) {
            // The tile's shape, as large as fits with a margin.
            val width = min(maxWidth - 32.dp, (maxHeight - 32.dp) * aspectRatio).coerceAtLeast(1.dp)
            val frame = DpSize(width, width / aspectRatio)
            val pixels = with(LocalDensity.current) { frame.toSize() }
            val aspect = image.aspect
            val moved by rememberUpdatedState { pan: Offset, zoom: Float ->
                picked = picked.zoomed(zoom.toDouble(), aspect, aspectRatio.toDouble())
                    .panned((pan.x / pixels.width).toDouble(), (pan.y / pixels.height).toDouble(), aspect, aspectRatio.toDouble())
            }
            // The whole photo at the frame's scale, its visible part under the frame.
            val part = picked.visiblePart(aspect, aspectRatio.toDouble())
            val whole = DpSize(frame.width / part.width.toFloat(), frame.height / part.height.toFloat())
            Image(
                image, contentDescription = null,
                Modifier.requiredSize(whole).offset(whole.width * (0.5 - part.midX).toFloat(), whole.height * (0.5 - part.midY).toFloat()).alpha(0.35f),
                contentScale = ContentScale.FillBounds,
            )
            val shape = RoundedCornerShape(6.dp)
            FramedPhoto(image, picked, Modifier.size(frame).clip(shape).border(2.dp, Color.White, shape))
            Text(
                "Drag to move, pinch to zoom.",
                Modifier.align(Alignment.BottomCenter).padding(bottom = 8.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(12.dp, 6.dp),
                color = Color.White.copy(alpha = 0.9f), style = MaterialTheme.typography.bodySmall,
            )
            Box(
                Modifier.fillMaxSize().semantics { contentDescription = "Framing" }
                    .pointerInput(Unit) { detectTransformGestures { _, pan, zoom, _ -> moved(pan, zoom) } },
            )
        }
    }
}

/** All of it, uncropped. */
@Composable
fun WholePhoto(image: ImageBitmap, onClose: () -> Unit) = OverBlack("Photo", onClose, close = "Done") { modifier ->
    Image(image, contentDescription = "Photo", modifier.fillMaxWidth(), contentScale = ContentScale.Fit)
}

/** The whole screen in black, whatever the theme: a photo shows best on it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OverBlack(title: String, onClose: () -> Unit, close: String, actions: @Composable () -> Unit = {}, content: @Composable (Modifier) -> Unit) =
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val view = LocalView.current
        SideEffect {
            val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
            WindowCompat.getInsetsController(window, view).isAppearanceLightStatusBars = false
        }
        MaterialTheme(colorScheme = darkColorScheme()) {
            Scaffold(
                topBar = {
                    TopAppBar(
                        title = { Text(title) }, navigationIcon = { TextButton(onClose) { Text(close) } }, actions = { actions() },
                        colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black),
                    )
                },
                containerColor = Color.Black,
            ) { padding -> content(Modifier.fillMaxSize().padding(padding).navigationBarsPadding()) }
        }
    }
