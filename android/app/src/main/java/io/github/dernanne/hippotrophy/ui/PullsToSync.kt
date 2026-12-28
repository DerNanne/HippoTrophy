package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshState
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.server.PullStage
import io.github.dernanne.hippotrophy.server.Syncing
import kotlinx.coroutines.launch

/** Pulled down, the list syncs. Without a server there is nothing to pull for. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PullsToSync(sync: Syncing, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val server by sync.center.state.collectAsStateWithLifecycle()
    if (!server.isOn) return Box(modifier) { content() }
    val stage by sync.pull.stage.collectAsStateWithLifecycle()
    val state = rememberPullToRefreshState()
    val scope = rememberCoroutineScope()
    var isPulled by remember { mutableStateOf(false) }
    PullToRefreshBox(
        isPulled,
        onRefresh = {
            isPulled = true
            scope.launch {
                try { sync.pull.pull() } finally { isPulled = false }
            }
        },
        modifier.fillMaxSize(), state, indicator = { Wheel(state, isPulled, stage) },
    ) { content() }
}

/** The wheel, and beside it what is going on. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BoxScope.Wheel(state: PullToRefreshState, isPulled: Boolean, stage: PullStage) = Surface(
    Modifier.align(Alignment.TopCenter).graphicsLayer {
        val shown = state.distanceFraction
        translationY = shown.coerceAtMost(1.5f) * 56.dp.toPx() - size.height
        alpha = shown.coerceIn(0f, 1f)
    }.clearAndSetSemantics {
        // Unseen it has nothing to say.
        if (isPulled) {
            contentDescription = stage.title
            liveRegion = LiveRegionMode.Polite
        }
    },
    shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh, shadowElevation = 3.dp,
) {
    Row(Modifier.padding(16.dp, 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        val size = Modifier.size(20.dp)
        when {
            stage == PullStage.Synced -> Icon(painterResource(R.drawable.ic_done), contentDescription = null, size, tint = MaterialTheme.colorScheme.primary)
            isPulled -> CircularProgressIndicator(size, strokeWidth = 2.dp)
            else -> CircularProgressIndicator({ state.distanceFraction.coerceIn(0f, 1f) }, size, strokeWidth = 2.dp)
        }
        Text(stage.title, style = MaterialTheme.typography.labelLarge)
    }
}
