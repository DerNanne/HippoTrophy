package io.github.dernanne.hippotrophy.photos

import io.github.dernanne.hippotrophy.model.Photo

/** A photo as an editor holds it: the picture as it is stored, and the part of it a tile shows. */
class PhotoDraft(val data: ByteArray, val framing: PhotoFraming = PhotoFraming.centered) {
    fun framed(framing: PhotoFraming) = PhotoDraft(data, framing)

    fun isSamePicture(other: PhotoDraft): Boolean = data === other.data || data.contentEquals(other.data)

    override fun equals(other: Any?): Boolean = other is PhotoDraft && framing == other.framing && isSamePicture(other)
    override fun hashCode(): Int = data.contentHashCode()
}

val Photo.framing: PhotoFraming get() = PhotoFraming(x, y, zoom)

fun Photo.draft(): PhotoDraft = PhotoDraft(data, framing)

/** What has to be stored of a photo that was edited. */
sealed interface PhotoEdit {
    data object Keep : PhotoEdit

    /** The same picture, of which another part is shown. */
    data class Frame(val framing: PhotoFraming) : PhotoEdit
    data class Put(val photo: PhotoDraft) : PhotoEdit
    data object Remove : PhotoEdit

    companion object {
        fun between(before: PhotoDraft?, after: PhotoDraft?): PhotoEdit = when {
            before == after -> Keep
            after == null -> Remove
            before != null && before.isSamePicture(after) -> Frame(after.framing)
            else -> Put(after)
        }
    }
}
