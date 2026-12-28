package io.github.dernanne.hippotrophy.ui

import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.server.PullNote
import io.github.dernanne.hippotrophy.server.Syncing
import io.github.dernanne.hippotrophy.sync.SyncNotice
import io.github.dernanne.hippotrophy.sync.summary
import io.github.dernanne.hippotrophy.sync.undoQuestion
import kotlinx.coroutines.launch

/** A line with the sign for what is wrong or waits for the user. */
@Composable
fun Warning(text: String, modifier: Modifier = Modifier) = Row(modifier, Arrangement.spacedBy(10.dp)) {
    Icon(painterResource(R.drawable.ic_warning), contentDescription = "Warning", Modifier.size(20.dp), tint = MaterialTheme.colorScheme.error)
    Text(text, style = MaterialTheme.typography.bodyMedium)
}

/**
 * What the sync has to say, above the tabs until it is closed: what it waits
 * for, what came from other devices, and why pulling a list down was in vain.
 * During a workout only the last: nothing comes in then, and nobody has a hand
 * free.
 */
@Composable
fun NoticeCards(sync: Syncing, isTraining: Boolean, onServer: () -> Unit, onDetails: () -> Unit) {
    val server by sync.center.state.collectAsStateWithLifecycle()
    val pulled by sync.pull.note.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    when (val note = pulled?.takeIf { it.holds(server, isTraining) }) {
        null -> {}
        PullNote.WorkoutRuns -> NoticeCard("Sync Waits", R.drawable.ic_sync, sync.pull::close) {
            Text("Nothing is synced while you train. It goes on once you finish your workout.", style = MaterialTheme.typography.bodyMedium)
        }
        is PullNote.Failed -> NoticeCard("Could Not Sync", R.drawable.ic_sync, sync.pull::close, { TextButton(onServer) { Text("Open") } }) { Warning(note.problem.text) }
    }
    if (isTraining) return
    server.reminder?.let { reminder ->
        NoticeCard("Sync Is Waiting for You", R.drawable.ic_sync, sync.center::closeReminder, { TextButton(onServer) { Text("Open") } }) { Warning(reminder) }
    }
    var isAsking by remember { mutableStateOf(false) }
    server.notice?.takeIf { !it.isClosed }?.let { notice ->
        val question = notice.undoQuestion
        NoticeCard(
            "From Other Devices", R.drawable.ic_sync, close = { scope.launch { sync.center.closeNotice() } },
            { if (question != null) TextButton({ isAsking = true }, enabled = !server.isSyncing) { Text("Undo") } },
        ) {
            // In large letters four lines would cover half the page.
            val summary = notice.summary(most = if (LocalDensity.current.fontScale > 1.4f) 1 else 4)
            summary.warnings.forEach { Warning(it) }
            summary.lines.forEach { Text(it, style = MaterialTheme.typography.bodyMedium) }
            if (notice.items.any { it.isOvertaken }) Detail("What you changed here since stays as it is.")
            server.undoProblem?.let { Warning(it.whileUndoing) }
            TextButton(onDetails, Modifier.align(Alignment.End)) { Text("Show Details") }
        }
        if (isAsking) UndoQuestion(notice, onClose = { isAsking = false }) { scope.launch { sync.center.undo() } }
    }
}

/** Asked before all that came is taken back: it goes to every device. */
@Composable
fun UndoQuestion(notice: SyncNotice, onClose: () -> Unit, onUndo: () -> Unit) {
    // Overtaken meanwhile, there may be nothing left to ask.
    val text = notice.undoQuestion ?: return
    Question("Take back what came from other devices?", text, "Undo", onClose, losesData = true) {
        onClose()
        onUndo()
    }
}

@Composable
private fun NoticeCard(
    title: String, @DrawableRes icon: Int, close: () -> Unit, actions: @Composable () -> Unit = {}, content: @Composable ColumnScope.() -> Unit,
) = Surface(
    Modifier.fillMaxWidth().padding(12.dp, 0.dp, 12.dp, 8.dp), color = MaterialTheme.colorScheme.secondaryContainer, shape = MaterialTheme.shapes.large,
) {
    Column(Modifier.padding(start = 16.dp, end = 4.dp, bottom = 12.dp)) {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(painterResource(icon), contentDescription = null, Modifier.size(20.dp))
            Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleSmall)
            actions()
            IconButton(close) { Icon(painterResource(R.drawable.ic_close), contentDescription = "Close", Modifier.size(20.dp)) }
        }
        // The list behind it is to stay in sight.
        Column(Modifier.fillMaxWidth().heightIn(max = 260.dp).verticalScroll(rememberScrollState()).padding(end = 12.dp), Arrangement.spacedBy(6.dp), content = content)
    }
}
