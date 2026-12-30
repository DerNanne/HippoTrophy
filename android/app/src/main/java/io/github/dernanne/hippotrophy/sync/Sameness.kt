package io.github.dernanne.hippotrophy.sync

import java.text.Normalizer
import kotlinx.serialization.KSerializer

// Swift takes "ü" and "u" with a combining "¨" for the same text wherever it
// compares two; Kotlin does not. The merge has to see what the iPhone sees, so
// it asks here. What is stored and sent keeps its spelling.

internal fun String.isSameText(other: String?): Boolean = this == other || (other != null && composed() == other.composed())

/** Whether two versions of a record say the same; so do two that are both not there. */
internal fun <T : Any> isSame(one: T?, other: T?, serializer: KSerializer<T>): Boolean {
    if (one == other) return true
    if (one == null || other == null) return false
    fun spelled(value: T) = SyncCoding.json.encodeToString(serializer, value).composed()
    return spelled(one) == spelled(other)
}

private fun String.composed(): String = Normalizer.normalize(this, Normalizer.Form.NFC)
