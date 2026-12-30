package io.github.dernanne.hippotrophy.ui

import android.content.ActivityNotFoundException
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.photos.PhotoDraft

/** As wide as a catalog pictogram, so that the tiles stay in line. */
const val EXERCISE_PHOTO_ASPECT = 1.5f
const val MACHINE_PHOTO_ASPECT = 1f

private enum class PhotoView { Whole, Framing }

/** A photo in a form: what it looks like, and the way to change it or the part its tile shows, which [aspectRatio] is the shape of. */
@Composable
fun PhotoPart(photo: PhotoDraft?, aspectRatio: Float, picking: PhotoPicking, onChange: (PhotoDraft?) -> Unit) {
    val state by picking.state.collectAsStateWithLifecycle()
    val image by produceState<ImageBitmap?>(null, photo?.data) { value = photo?.let { decodePhoto(it.data, PhotoFile.LONG_EDGE) } }
    var view by rememberSaveable { mutableStateOf<PhotoView?>(null) }

    Heading("Photo")
    if (photo != null) Box(Modifier.fillMaxWidth(), Alignment.Center) {
        PhotoFrame(
            image, photo.framing,
            // A square at full width would fill the screen.
            Modifier.heightIn(max = 260.dp).aspectRatio(aspectRatio, matchHeightConstraintsFirst = true).clickable { view = PhotoView.Whole }.semantics { contentDescription = "Show Photo" },
        )
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        PhotoMenu(photo != null, isEnabled = !state.isPreparing, canFrame = image != null, picking, onFrame = { view = PhotoView.Framing }, onRemove = { onChange(null) })
        if (state.isPreparing) CircularProgressIndicator(Modifier.size(24.dp))
    }
    Detail("Made smaller to save space. It stays on this device and goes along in a backup with photos.")

    val shown = image
    if (shown != null && photo != null) when (view) {
        null -> {}
        PhotoView.Whole -> WholePhoto(shown) { view = null }
        PhotoView.Framing -> PhotoFramingDialog(shown, aspectRatio, photo.framing, onClose = { view = null }) { onChange(photo.framed(it)) }
    }
    state.failure?.let { text ->
        AlertDialog(picking::dismiss, title = { Text("Photo") }, text = { Text(text) }, confirmButton = { TextButton(picking::dismiss) { Text("OK") } })
    }
}

@Composable
private fun PhotoMenu(hasPhoto: Boolean, isEnabled: Boolean, canFrame: Boolean, picking: PhotoPicking, onFrame: () -> Unit, onRemove: () -> Unit) {
    val context = LocalContext.current
    var isOpen by remember { mutableStateOf(false) }
    // The app may be closed for good while the camera has the screen.
    var taking by rememberSaveable { mutableStateOf<String?>(null) }
    fun pick(uri: Uri?) { if (uri != null) picking.pick(ImageDecoder.createSource(context.contentResolver, uri)) }
    val camera = rememberLauncherForActivityResult(TakePhoto()) { isTaken ->
        val file = taking?.let { CameraFile.of(context, it) }
        taking = null
        if (file == null) return@rememberLauncherForActivityResult
        if (isTaken) picking.pick(ImageDecoder.createSource(file)) { file.delete() } else file.delete()
    }
    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia(), ::pick)
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), ::pick)

    fun launch(missing: String, launch: () -> Unit) = try {
        launch()
    } catch (_: ActivityNotFoundException) {
        picking.fail(missing)
    }
    Box {
        OutlinedButton({ isOpen = true }, enabled = isEnabled) { Text(if (hasPhoto) "Change Photo" else "Add Photo") }
        DropdownMenu(isOpen, { isOpen = false }) {
            @Composable fun Item(title: String, isEnabled: Boolean = true, color: Color = Color.Unspecified, onClick: () -> Unit) = DropdownMenuItem({ Text(title, color = color) }, {
                isOpen = false
                onClick()
            }, enabled = isEnabled)
            Item("Take Photo") {
                val name = CameraFile.create(context)
                taking = name
                launch("There is no camera app on this device.") { camera.launch(CameraFile.uri(context, name)) }
            }
            // Android's own picker: it hands over what is picked, and the app sees nothing else.
            Item("Photo Library") { launch("The photos could not be opened.") { library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) } }
            Item("Files") { launch("The files could not be opened.") { files.launch(arrayOf("image/*")) } }
            if (hasPhoto) {
                Item("Adjust Framing", canFrame, onClick = onFrame)
                Item("Remove Photo", color = MaterialTheme.colorScheme.error, onClick = onRemove)
            }
        }
    }
}
