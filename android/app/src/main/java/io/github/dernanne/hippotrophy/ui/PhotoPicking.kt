package io.github.dernanne.hippotrophy.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.Log
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.model.newId
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Makes a photo to store of a picture taken or picked. In a view model's [scope], so that turning the phone does not end it. */
class PhotoPicking(private val scope: CoroutineScope, private val onPicked: (PhotoDraft) -> Unit) {
    data class State(val isPreparing: Boolean = false, val failure: String? = null)

    private val shown = MutableStateFlow(State())
    val state: StateFlow<State> = shown.asStateFlow()

    /** [onRead] is called once the picture is no longer needed. */
    fun pick(source: ImageDecoder.Source, onRead: () -> Unit = {}) {
        if (shown.value.isPreparing) return onRead()
        shown.value = State(isPreparing = true)
        scope.launch {
            val failure = try {
                // A new picture starts in the middle: the old framing was about another one.
                onPicked(PhotoDraft(withContext(Dispatchers.Default) { PhotoFile.prepared(source) }))
                null
            } catch (e: ImageDecoder.DecodeException) {
                Log.w("Photo", e)
                "This file is not a picture the app can read."
            } catch (e: IOException) {
                Log.w("Photo", e)
                "This picture could not be loaded."
            } catch (e: SecurityException) {
                Log.w("Photo", e)
                "This picture could not be loaded."
            } finally {
                onRead()
            }
            shown.value = State(failure = failure)
        }
    }

    fun fail(text: String) {
        shown.value = State(failure = text)
    }

    fun dismiss() {
        shown.value = shown.value.copy(failure = null)
    }
}

/** The file the camera app writes to, in the app's cache, and gone once it is read. */
object CameraFile {
    private fun folder(context: Context) = File(context.cacheDir, "camera")

    /** The name of a new one. Any left behind by a camera that never came back goes. */
    fun create(context: Context): String {
        folder(context).deleteRecursively()
        folder(context).mkdirs()
        return "${newId()}.jpg"
    }

    fun of(context: Context, name: String) = File(folder(context), name)

    fun uri(context: Context, name: String): Uri = FileProvider.getUriForFile(context, "${context.packageName}.photos", of(context, name))
}

/** Lets the camera app write the file, whatever Android does on its own. */
class TakePhoto : ActivityResultContracts.TakePicture() {
    override fun createIntent(context: Context, input: Uri): Intent = super.createIntent(context, input).apply {
        clipData = ClipData.newRawUri(null, input)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
    }
}
