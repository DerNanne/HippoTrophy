package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.server.ServerCenter
import io.github.dernanne.hippotrophy.server.ServerState
import io.github.dernanne.hippotrophy.sync.SyncNotice
import io.github.dernanne.hippotrophy.sync.inWords
import io.github.dernanne.hippotrophy.sync.text
import io.github.dernanne.hippotrophy.sync.title
import io.github.dernanne.hippotrophy.sync.undoQuestion
import kotlinx.coroutines.launch

/**
 * All that came from other devices, each with what can be done about it: from
 * the notice over the tabs, and from the server's page after it was closed.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerNoticeScreen(center: ServerCenter, onBack: () -> Unit) {
    val server by center.state.collectAsStateWithLifecycle()
    Scaffold(topBar = { TopAppBar(title = { Text("From Other Devices") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        val notice = server.notice
        if (notice == null) EmptyNote("Nothing Left to Show", "What your other devices change appears here.", Modifier.padding(padding))
        else Items(center, server, notice, Modifier.padding(padding))
    }
}

@Composable
private fun Items(center: ServerCenter, server: ServerState, notice: SyncNotice, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    var isAsking by remember { mutableStateOf(false) }
    val parts = remember(notice) {
        listOf("Changed on Both Sides" to notice.items.filter { it.isWarning }) + SyncNotice.Change.entries.map { change ->
            change.name to notice.items.filter { !it.isWarning && it.change == change }
        }
    }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 0.dp, 16.dp, 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        server.undoProblem?.let { item(key = "problem") { Warning(it.whileUndoing) } }
        parts.filter { it.second.isNotEmpty() }.forEach { (title, items) ->
            item(key = title) { Heading(title) }
            items(items, key = { "${it.id}" }) { item ->
                NoticeRow(item, isEnabled = !server.isSyncing) { scope.launch { center.undo(item.id, evenIfChanged = item.isOvertaken) } }
            }
        }
        if (notice.undoQuestion != null) item(key = "all") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton({ isAsking = true }, enabled = !server.isSyncing) { Text("Undo All", color = MaterialTheme.colorScheme.error) }
                Detail("What you take back goes to your other devices too. What you changed here since stays.")
            }
        }
    }
    if (isAsking) UndoQuestion(notice, onClose = { isAsking = false }) { scope.launch { center.undo() } }
}

@Composable
private fun NoticeRow(item: SyncNotice.Item, isEnabled: Boolean, onUndo: () -> Unit) {
    var isAsking by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        // The section says what became of it, unless there is more.
        if (item.isWarning) Warning(item.text) else Text(if (item.remark == null) item.title else item.text)
        if (item.differences.isNotEmpty()) Detail("Different: ${item.differences.inWords()}")
        if (item.isOvertaken) Detail("You changed it here since.")
        item.action?.let { action ->
            // Its words stand under the title's.
            TextButton({ if (item.asksFirst) isAsking = true else onUndo() }, Modifier.offset(x = (-12).dp), isEnabled) { Text(action.title) }
            if (isAsking) Question(
                if (item.isOvertaken) "Replace what you changed since?" else "Delete it on all your devices?", item.title, action.title, { isAsking = false }, losesData = true,
            ) {
                isAsking = false
                onUndo()
            }
        }
    }
}
