package io.github.dernanne.hippotrophy.ui

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListItemInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import io.github.dernanne.hippotrophy.server.HoldsSync
import io.github.dernanne.hippotrophy.training.moving

/**
 * The items of a list being put in another order by dragging one. The new order
 * is only shown while the finger is down, and handed on once it lets go.
 */
class DragOrder(private val list: LazyListState, given: List<String>) {
    /** As on screen. */
    var keys by mutableStateOf(given)
        internal set
    var dragged by mutableStateOf<String?>(null)
        private set

    /** Where the item was when it was picked up, and how far the finger has come since. */
    private var from = 0
    private var way by mutableFloatStateOf(0f)

    private fun item(key: String?): LazyListItemInfo? = list.layoutInfo.visibleItemsInfo.find { it.key == key }

    /** How far the dragged item is from its place in the list. */
    val offset: Float get() = item(dragged)?.let { from + way - it.offset } ?: 0f

    internal fun pickUp(key: String) {
        from = item(key)?.offset ?: return
        way = 0f
        dragged = key
    }

    internal fun drag(by: Float) {
        way += by
        takePlace()
    }

    /** It takes another's place once its edge is past the other's middle. */
    private fun takePlace() {
        val item = item(dragged) ?: return
        val index = keys.indexOf(dragged)
        val places = list.layoutInfo.visibleItemsInfo.map { keys.indexOf(it.key) }.filter { it >= 0 }
        // Not yet laid out since the last change: by the old places it would go back at once.
        if (places != places.sorted()) return
        val start = from + way
        val passed = list.layoutInfo.visibleItemsInfo.filter { other ->
            val at = keys.indexOf(other.key)
            val middle = other.offset + other.size / 2f
            at >= 0 && (at > index && start + item.size > middle || at < index && start < middle)
        }
        val to = passed.map { keys.indexOf(it.key) }.maxByOrNull { kotlin.math.abs(it - index) } ?: return
        // Or the list would follow its first item to the new place.
        if (list.firstVisibleItemIndex in listOf(item.index) + passed.map { it.index }) list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        keys = keys.moving(index, to)
    }

    internal fun letGo() {
        dragged = null
    }

    /** Held at an edge, the list comes along. */
    internal suspend fun scrollAtEdges(step: Float) {
        while (dragged != null) {
            withFrameNanos {}
            // For a finger that came to rest before the list was laid out.
            takePlace()
            val item = item(dragged) ?: continue
            val top = from + way
            val by = when {
                top < list.layoutInfo.viewportStartOffset -> -step
                top + item.size > list.layoutInfo.viewportEndOffset -> step
                else -> continue
            }
            if (list.scrollBy(by) != 0f) takePlace()
        }
    }
}

/** [given] is the order in the store, and [onOrder] takes the one it is to have. */
@Composable
fun rememberDragOrder(list: LazyListState, given: List<String>, onOrder: (List<String>) -> Unit): Dragging {
    val order = remember(list) { DragOrder(list, given) }
    val current by rememberUpdatedState(given)
    val hand by rememberUpdatedState(onOrder)
    // One gone or added in the meantime counts as it is in the store.
    LaunchedEffect(given, order.dragged) { if (order.dragged == null) order.keys = given }
    LaunchedEffect(order.dragged) { order.scrollAtEdges(12f) }
    if (order.dragged != null) HoldsSync()
    return remember(order) { Dragging(order, { current }) { hand(it) } }
}

class Dragging(val order: DragOrder, private val given: () -> List<String>, private val onOrder: (List<String>) -> Unit) {
    fun isDragged(key: String): Boolean = order.dragged == key

    /** One place on, for who does not drag. False at the end of the list. */
    fun step(key: String, by: Int): Boolean {
        val from = given().indexOf(key)
        if (from < 0 || from + by !in given().indices) return false
        onOrder(given().moving(from, from + by))
        return true
    }

    internal fun drop() {
        val new = order.keys
        if (order.dragged != null && new != given() && new.toSet() == given().toSet()) onOrder(new)
        order.letGo()
    }
}

/**
 * What moves with the finger, or out of its way. The same modifiers either
 * way: one more or less, and a handle behind them would lose its finger.
 */
@Composable
fun LazyItemScope.dragged(dragging: Dragging, key: String, orientation: Orientation): Modifier {
    val isDragged = dragging.isDragged(key)
    return Modifier.zIndex(if (isDragged) 1f else 0f).graphicsLayer {
        if (!dragging.isDragged(key)) return@graphicsLayer
        if (orientation == Orientation.Vertical) translationY = dragging.order.offset else translationX = dragging.order.offset
        shadowElevation = 8.dp.toPx()
    }.animateItem(placementSpec = if (isDragged) null else spring(stiffness = Spring.StiffnessMediumLow, visibilityThreshold = IntOffset.VisibilityThreshold))
}

/** Where it is taken hold of: at once on a handle, or [afterHolding] it for a moment where a drag scrolls. */
@Composable
fun Modifier.dragHandle(dragging: Dragging, key: String, orientation: Orientation, afterHolding: Boolean): Modifier {
    val haptics = LocalHapticFeedback.current
    return pointerInput(dragging, key, orientation, afterHolding) {
        val start = { _: Offset ->
            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
            dragging.order.pickUp(key)
        }
        fun drag(by: Offset) = dragging.order.drag(if (orientation == Orientation.Vertical) by.y else by.x)
        try {
            if (afterHolding) detectDragGesturesAfterLongPress(start, dragging::drop, dragging::drop) { change, by -> change.consume(); drag(by) }
            else detectDragGestures(start, dragging::drop, dragging::drop) { change, by -> change.consume(); drag(by) }
        } finally {
            // Gone from the screen with the finger on it, it is where it was.
            if (dragging.isDragged(key)) dragging.order.letGo()
        }
    }
}
