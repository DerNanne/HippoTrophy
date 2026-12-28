package io.github.dernanne.hippotrophy.server

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.lifecycle.ViewModel
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Whether the user is in the middle of something that rests on what the store
 * says: an editor that writes back what it was opened with, a question about
 * one workout, a list of what an import will do. The sync to the server waits
 * until it is closed: what another device changed would be written over, or
 * half of what is being typed here sent around.
 *
 * Such a page says so in one line: [holdSync] in its model, before it reads
 * anything, or [HoldsSync] where it has none. A page that changes the store
 * with every tap, or only shows it, does not; the dialogs over it do.
 */
class OpenEdits(
    /** Held by the sync while it works on the store. */
    private val sync: Mutex,
) {
    private val count = MutableStateFlow(0)

    val areThere: Boolean get() = count.value > 0

    /** From now on, until what comes back is closed. */
    fun hold(): AutoCloseable {
        count.update { it + 1 }
        val isOpen = AtomicBoolean(true)
        return AutoCloseable { if (isOpen.compareAndSet(true, false)) count.update { it - 1 } }
    }

    /** What a run that was under way brings is in the store after this. */
    suspend fun afterTheSync() = sync.withLock {}

    suspend fun areGone() {
        count.first { it == 0 }
    }
}

/** The sync rests from here until the page of this model is gone. What is read after it stays as it is. */
suspend fun ViewModel.holdSync(edits: OpenEdits) {
    addCloseable(edits.hold())
    edits.afterTheSync()
}

/** The same for a page without a model, for as long as it is on screen. */
@Composable
fun HoldsSync(edits: OpenEdits) = DisposableEffect(edits) {
    val holder = edits.hold()
    onDispose { holder.close() }
}

/** What the dialogs hold, which are the same all over the app. Null under [LooksAfterSync]. */
val LocalOpenEdits = staticCompositionLocalOf<OpenEdits?> { null }

/** The same for a dialog, wherever it is shown. */
@Composable
fun HoldsSync() {
    LocalOpenEdits.current?.let { HoldsSync(it) }
}

/** For where the sync is looked after from: what is asked there is its own question, and the answer asks for a run. */
@Composable
fun LooksAfterSync(content: @Composable () -> Unit) = CompositionLocalProvider(LocalOpenEdits provides null, content)
