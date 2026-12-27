package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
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
import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.MuscleFiling
import io.github.dernanne.hippotrophy.backup.Resolution
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.backup.mergedFields
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.MuscleGroup

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImportScreen(library: Library, onClose: () -> Unit, model: ImportModel = viewModel { ImportModel(library) }) {
    val state by model.state.collectAsStateWithLifecycle()
    val resolver = LocalContext.current.contentResolver
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let { model.read(resolver, it) } }
    // Any kind: what a file app calls a JSON or a ZIP differs.
    fun pick() = picker.launch(arrayOf("*/*"))

    Scaffold(topBar = { TopAppBar(title = { Text("Import Backup") }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        val modifier = Modifier.fillMaxSize().padding(padding)
        when (val current = state) {
            ImportModel.State.Pick -> Message(
                modifier, "Pick a backup exported from HippoTrophy, on an iPhone or on Android, with or without photos. What is here already stays as it is.",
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
    val (backup, plan, selection) = state
    LazyColumn(modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Text("Exported ${backup.file.exportedAt.dayText()}", color = MaterialTheme.colorScheme.onSurfaceVariant)
            Part("Exercises", "${backup.file.ownExerciseCount} of your own", selection.exercises) { on ->
                model.change { it.copy(selection = it.selection.copy(exercises = on)) }
            }
            Part("Workouts", newAndKnown(plan.workouts.size, plan.knownWorkoutCount), selection.workouts) { on ->
                model.change { it.copy(selection = it.selection.copy(workouts = on)) }
            }
            Part("Templates", newAndKnown(plan.templates.size, plan.knownTemplateCount), selection.templates) { on ->
                model.change { it.copy(selection = it.selection.copy(templates = on)) }
            }
            if (backup.missingPhotoCount > 0) Text("⚠️ ${countText(backup.missingPhotoCount, "photo")} named in the file are not in it.")
        }
        if (selection.exercises && plan.openItems.isNotEmpty()) {
            item { Text("Exercises that differ", style = MaterialTheme.typography.titleMedium) }
            items(plan.openItems) { item ->
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(item.record.name, style = MaterialTheme.typography.titleMedium)
                        when (val outcome = item.outcome) {
                            is ImportPlan.Outcome.Review -> ReviewChoices(item, outcome, state, model)
                            is ImportPlan.Outcome.Conflict -> ConflictChoices(item, outcome, state, model)
                            else -> {}
                        }
                    }
                }
            }
        }
        item { Button(model::import, Modifier.fillMaxWidth().padding(vertical = 16.dp), enabled = state.canImport) { Text("Import") } }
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

@Composable
private fun Choice(text: String, selected: Boolean, enabled: Boolean = true, onSelect: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().selectable(selected, enabled, Role.RadioButton, onClick = onSelect).padding(vertical = 4.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        RadioButton(selected, onClick = null, enabled = enabled)
        Text(text)
    }
}

@Composable
private fun ReviewChoices(item: ImportPlan.Item, outcome: ImportPlan.Outcome.Review, state: ImportModel.State.Ready, model: ImportModel) {
    val taken = state.decisions.fromFile[item.id].orEmpty()
    fun take(differences: Set<ImportPlan.Difference>) = model.change {
        it.copy(decisions = it.decisions.copy(fromFile = it.decisions.fromFile + (item.id to differences)))
    }
    outcome.differences.forEach { difference ->
        val (title, mine, theirs) = difference.texts()
        Text(title, style = MaterialTheme.typography.labelLarge)
        Choice("Mine: $mine", difference !in taken) { take(taken - difference) }
        Choice("File: $theirs", difference in taken) { take(taken + difference) }
    }
}

@Composable
private fun ConflictChoices(item: ImportPlan.Item, outcome: ImportPlan.Outcome.Conflict, state: ImportModel.State.Ready, model: ImportModel) {
    val isCatalog = outcome.local.catalogKey != null
    val here = outcome.local.record()
    Text("${if (isCatalog) "Catalog" else "Mine"}: ${here.describe()}")
    Text("File: ${item.record.describe()}")
    if (here.shape == item.record.shape) {
        ImportPlan.differences(here, item.record).forEach { difference ->
            val (title, mine, theirs) = difference.texts()
            Text("$title: $mine → $theirs", style = MaterialTheme.typography.bodySmall)
        }
    }

    val resolution = state.decisions.conflicts[item.id] ?: Resolution.Skip
    fun settle(answer: Resolution) = model.change {
        it.copy(decisions = it.decisions.copy(conflicts = it.decisions.conflicts + (item.id to answer)))
    }
    Choice(if (isCatalog) "Use the catalog exercise (recommended)" else "Skip the file's", resolution == Resolution.Skip) { settle(Resolution.Skip) }
    Choice(if (isCatalog) "Import as my own exercise" else "Import under another name", resolution is Resolution.Rename) {
        settle(Resolution.Rename(state.plan.suggestedName(item, state.decisions)))
    }
    if (!isCatalog) {
        val fits = mergedFields(item.record.fields, outcome.local.fields) != null
        Choice(if (fits) "Merge into mine" else "Merge into mine — too many fields", resolution == Resolution.Merge, fits) { settle(Resolution.Merge) }
    }
    if (resolution is Resolution.Rename) {
        val refusal = state.refusal(item)
        OutlinedTextField(
            resolution.name, { settle(Resolution.Rename(it)) }, Modifier.fillMaxWidth(), label = { Text("New name") }, singleLine = true,
            isError = refusal != null, supportingText = refusal?.let { { Text(it) } },
        )
    }
}

private fun ExerciseRecord.describe(): String = (listOf(if (tracksSets) "sets" else "no sets") + fields.map { it.label }).joinToString()

/** Title, mine, the file's. */
private fun ImportPlan.Difference.texts(): Triple<String, String, String> {
    fun assistance(offered: Boolean) = if (offered) "Can be assisted" else "Never assisted"
    return when (this) {
        is ImportPlan.Difference.Category -> Triple("Category", local.ifEmpty { "None" }, file.ifEmpty { "None" })
        is ImportPlan.Difference.Muscles -> Triple("Muscle groups", local.text(), file.text())
        is ImportPlan.Difference.Sides -> Triple("Sides", local.title, file.title)
        is ImportPlan.Difference.Assistance -> Triple("Assistance", assistance(local), assistance(file))
        is ImportPlan.Difference.FieldOrder -> Triple("Order of fields", local.joinToString(), file.joinToString())
    }
}

private fun MuscleFiling.text(): String {
    fun names(raw: Set<String>) = raw.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    return listOf(names(primary), names(secondary).let { if (it.isEmpty()) "" else "secondary: $it" })
        .filter { it.isNotEmpty() }.joinToString("; ").ifEmpty { "None" }
}
