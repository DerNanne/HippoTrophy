package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.ExportSelection
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.server.ServerCenter
import io.github.dernanne.hippotrophy.sync.DeletionList
import io.github.dernanne.hippotrophy.sync.SyncAnchor
import io.github.dernanne.hippotrophy.sync.SyncRun
import io.github.dernanne.hippotrophy.sync.SyncStand
import io.github.dernanne.hippotrophy.sync.title
import java.time.LocalDate
import kotlinx.coroutines.launch

// What the sync with the server stops for, each a section of the server's
// page. Leaving the page is the answer "not now": nothing is synced until
// there is another.

/** Both have data, and neither began with the other's. */
@Composable
fun ColumnScope.ChoiceSection(services: Services, question: SyncRun.Question.WhoseData, isEnabled: Boolean) {
    val center = services.sync.center
    val scope = rememberCoroutineScope()
    var asked by remember { mutableStateOf<SyncAnchor.Choice?>(null) }
    Heading("Whose Data?")
    Warning("This phone and the server both have data, and the app cannot tell which of it is newer. One of the two has to give way.")
    Line("This Phone", question.here.text())
    Line("Server", question.onServer.text())
    ExportEverythingButton(services.library, isEnabled)
    LosingButton("Use the Server's Data", isEnabled) { asked = SyncAnchor.Choice.Server }
    LosingButton("Use This Phone's Data", isEnabled) { asked = SyncAnchor.Choice.Device }
    Detail("Until you choose, nothing is synced.")
    val choice = asked ?: return
    fun choose() {
        asked = null
        scope.launch { center.sync(choice) }
    }
    if (choice == SyncAnchor.Choice.Server) Question(
        "Replace what is on this phone?",
        "Everything here becomes as it is on the server. Workouts, templates, exercises, gyms and machines only this phone has are deleted, and what you changed " +
            "only here is lost. Export a backup first if you may want it back.",
        "Use the Server's Data", { asked = null }, losesData = true, ::choose,
    ) else Question(
        "Replace what is on the server?",
        "Everything there becomes as it is on this phone, and then on every other device connected to it. What only the server has is deleted, and what was " +
            "changed only there is lost. The server keeps copies of the last 14 days with changes.",
        "Use This Phone's Data", { asked = null }, losesData = true, ::choose,
    )
}

@Composable
private fun LosingButton(title: String, isEnabled: Boolean, onClick: () -> Unit) =
    OutlinedButton(onClick, enabled = isEnabled) { Text(title, color = if (isEnabled) MaterialTheme.colorScheme.error else androidx.compose.ui.graphics.Color.Unspecified) }

private fun SyncStand.text(): String = listOfNotNull(
    countText(workouts, "workout"), lastWorkout?.let { "Last ${it.dayText()}" }, countText(templates, "template").takeIf { templates > 0 },
    "${countText(exercises, "exercise")} of your own".takeIf { exercises > 0 },
).joinToString("\n")

/** A lot would go, here or there. */
@Composable
fun ColumnScope.DeletionsSection(center: ServerCenter, question: SyncRun.Question.Deletions, isEnabled: Boolean) {
    val scope = rememberCoroutineScope()
    var isAsking by remember { mutableStateOf(false) }
    var shown by remember { mutableStateOf<DeletionList?>(null) }
    fun answer(deletes: Boolean) {
        isAsking = false
        scope.launch { center.answer(question.deletions, deletes) }
    }
    Heading("A Lot Would Be Deleted")
    if (question.here.count > 0) {
        Warning("${question.here.summary} would be deleted from this phone, because another device deleted them.")
        OutlinedButton({ shown = question.here }) { Text("Show What Would Go Here") }
    }
    if (question.onServer.count > 0) {
        Warning("${question.onServer.summary} would be deleted from the server and your other devices, because they are gone from this phone.")
        OutlinedButton({ shown = question.onServer }) { Text("Show What Would Go There") }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedButton({ answer(deletes = false) }, enabled = isEnabled) { Text("Keep Them") }
        LosingButton("Delete Them", isEnabled) { isAsking = true }
    }
    Detail("Keep Them brings them back wherever they were deleted. Until you choose, nothing is synced.")
    val isOnlyHere = question.onServer.count == 0
    if (isAsking) Question(
        if (isOnlyHere) "Delete them from this phone too?" else "Delete them everywhere?",
        if (isOnlyHere) "On the server they are deleted already." else "They are deleted on the server and on every device connected to it.",
        "Delete", { isAsking = false }, losesData = true,
    ) { answer(deletes = true) }
    shown?.let { DeletionListDialog(it) { shown = null } }
}

@Composable
private fun DeletionListDialog(list: DeletionList, onClose: () -> Unit) = AlertDialog(
    onClose, title = { Text("Would Be Deleted") }, confirmButton = { TextButton(onClose) { Text("Done") } },
    text = {
        LazyColumn(Modifier.heightIn(max = 480.dp)) {
            list.groups.forEach { group ->
                item { Heading(group.kind.title) }
                items(group.labels) { label ->
                    val date = label.date
                    if (date == null) Text(label.name) else Line(label.name, date.dayText())
                }
            }
        }
    },
)

/** Everything into one file, without asking what: for the moment before it may be replaced. */
@Composable
private fun ExportEverythingButton(library: Library, isEnabled: Boolean, model: ExportModel = viewModel { ExportModel(library) }) {
    val state by model.state.collectAsStateWithLifecycle()
    val resolver = LocalContext.current.contentResolver
    val asJson = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri -> uri?.let { model.write(ExportSelection(), resolver, it) } }
    val asZip = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri -> uri?.let { model.write(ExportSelection(), resolver, it) } }
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val current = state
        OutlinedButton({
            scope.launch {
                val contents = library.exportable()
                val name = "hippotrophy-backup-${LocalDate.now()}"
                if (contents.exercisePhotos.isEmpty() && contents.machinePhotos.isEmpty()) asJson.launch("$name.json") else asZip.launch("$name.zip")
            }
        }, enabled = isEnabled && current != ExportModel.State.Working) { Text("Export a Backup of This Phone") }
        if (current is ExportModel.State.Done) if (current.failed) Warning(current.message) else Detail(current.message)
    }
}
