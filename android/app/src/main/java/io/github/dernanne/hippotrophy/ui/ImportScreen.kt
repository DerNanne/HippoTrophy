package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.backup.record

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImportScreen(services: Services, onClose: () -> Unit, model: ImportModel = viewModel { ImportModel(services.library, services.sync) }) {
    val state by model.state.collectAsStateWithLifecycle()
    val resolver = LocalContext.current.contentResolver
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { model.read(resolver, it) } }
    // Any kind: what a file app calls a JSON or a ZIP differs.
    fun pick() = picker.launch(arrayOf("*/*"))

    Scaffold(topBar = { TopAppBar(title = { Text("Import Backup") }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        val modifier = Modifier.fillMaxSize().padding(padding)
        when (val current = state) {
            ImportModel.State.Pick -> Message(
                modifier, "Pick a backup exported from HippoTrophy, on an iPhone or on Android, with or without photos. What is here already stays as it is; an exercise of yours may gain fields.",
                "Choose File", ::pick,
            )
            ImportModel.State.Working -> Column(modifier, Arrangement.Center, Alignment.CenterHorizontally) {
                CircularProgressIndicator(Modifier.size(48.dp))
            }
            is ImportModel.State.Ready -> Options(modifier, current, model)
            is ImportModel.State.Done -> if (current.failed) {
                Message(modifier, current.message, "Choose Another File") { model.startOver(); pick() }
            } else {
                Message(modifier, current.message, "Done", onClose)
            }
        }
    }
}

@Composable
fun Message(modifier: Modifier, text: String, action: String, onAction: () -> Unit) {
    Column(modifier.padding(24.dp), Arrangement.spacedBy(24.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(text)
        Button(onAction) { Text(action) }
    }
}

@Composable
private fun Options(modifier: Modifier, state: ImportModel.State.Ready, model: ImportModel) {
    Column(modifier) {
        LazyColumn(Modifier.weight(1f).padding(horizontal = 16.dp), contentPadding = PaddingValues(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item { Parts(state, model) }
            if (!state.selection.isEmpty) review(state, model)
        }
        HorizontalDivider()
        Row(Modifier.padding(16.dp), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
            Text(
                if (state.openQuestionCount == 0 || state.selection.isEmpty) "" else "${countText(state.openQuestionCount, "exercise")} to decide",
                Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(model::import, enabled = state.canImport) { Text("Import") }
        }
    }
}

@Composable
private fun Parts(state: ImportModel.State.Ready, model: ImportModel) {
    val (backup, plan, selection) = state
    Column {
        Text("Exported ${backup.file.exportedAt.dayText()}", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Part("Exercises", "${backup.file.ownExerciseCount} of your own", selection.exercises) { on ->
            model.change { it.copy(selection = it.selection.copy(exercises = on)) }
        }
        val along = if (selection.exercises || selection.isEmpty) 0 else plan.items(selection).count { it.record.catalogKey == null }
        if (along > 0) {
            Text(
                "${countText(along, "exercise")} of your own ${if (along == 1) "comes" else "come"} along all the same: the workouts need ${if (along == 1) "it" else "them"}.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Part("Workouts", newAndKnown(plan.workouts.size, plan.knownWorkoutCount), selection.workouts) { on ->
            model.change { it.copy(selection = it.selection.copy(workouts = on)) }
        }
        Part("Templates", newAndKnown(plan.templates.size, plan.knownTemplateCount), selection.templates) { on ->
            model.change { it.copy(selection = it.selection.copy(templates = on)) }
        }
        if (backup.missingPhotoCount > 0) Text("⚠️ ${countText(backup.missingPhotoCount, "photo")} named in the file are not in it.")
    }
}

private fun newAndKnown(new: Int, known: Int): String = if (known == 0) "$new" else "$new new, $known already here"

@Composable
fun Part(title: String, detail: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(checked, enabled, role = Role.Checkbox, onValueChange = onChange).padding(vertical = 8.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Checkbox(checked, onCheckedChange = null, enabled = enabled)
        Text(title, Modifier.weight(1f), color = if (enabled) Color.Unspecified else MaterialTheme.colorScheme.outline)
        Text(detail, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
