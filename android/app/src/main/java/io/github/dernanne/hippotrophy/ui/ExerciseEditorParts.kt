package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.ExerciseLogKind
import io.github.dernanne.hippotrophy.exercises.ExercisePreview
import io.github.dernanne.hippotrophy.exercises.FieldChangeImpact
import io.github.dernanne.hippotrophy.exercises.FieldDraft
import io.github.dernanne.hippotrophy.exercises.FieldDrafts
import io.github.dernanne.hippotrophy.exercises.MuscleSelection
import io.github.dernanne.hippotrophy.exercises.customTypes
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.MuscleGroup

/** The fields it logs, each with what changing it does to the workouts. */
@Composable
fun FieldsPart(draft: ExerciseDraft, impact: FieldChangeImpact?, onChange: (FieldDrafts) -> Unit) {
    val fields = draft.fields
    Heading(if (draft.kind == ExerciseLogKind.WeightAndReps) "Fields" else "Your fields")
    fields.inSetOrder.forEach { field ->
        FieldRow(field, isLocked = field.isStandard && draft.kind == ExerciseLogKind.WeightAndReps, onChange = { onChange(fields.updating(it)) }) { onChange(fields.removing(field.key)) }
        impact?.get(field.key)?.let { ImpactNote(it) }
    }
    PickFrom(fields.addable(draft.kind), { it.displayName }, { onChange(fields.adding(it)) }) { open -> TextButton(open, enabled = !fields.isFull) { Text("Add Field") } }
    when {
        fields.hasUntitled -> Detail("Every field needs a title. Give it one, or remove it.", color = MaterialTheme.colorScheme.error)
        fields.active.isEmpty() -> Detail("An exercise needs at least one field.")
        fields.isFull -> Detail("An exercise can have up to ${Exercise.MAX_FIELDS} fields.")
    }
}

@Composable
fun ImpactNote(line: FieldChangeImpact.Line) =
    Detail(line.text, color = if (line.lost > 0) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.tertiary)

@Composable
private fun FieldRow(field: FieldDraft, isLocked: Boolean, onChange: (FieldDraft) -> Unit, onRemove: () -> Unit) {
    val decoration = if (field.isRemoved) TextDecoration.LineThrough else null
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        if (field.isStandard || field.isRemoved) {
            Text(field.label.ifBlank { "Untitled field" }, Modifier.weight(1f).padding(vertical = 12.dp), textDecoration = decoration)
        } else {
            OutlinedTextField(
                field.label, { onChange(field.copy(label = it)) }, Modifier.weight(1f), label = { Text("Field Title") }, singleLine = true, isError = field.label.isBlank(),
            )
            PickFrom(customTypes, { it.displayName }, { onChange(field.copy(type = it.raw)) }) { open ->
                TextButton(open) { Text("${FieldType.of(field.type)?.displayName ?: field.type} ▾") }
            }
        }
        if (isLocked) return@Row Detail("Fixed")
        val name = field.label.ifBlank { "field" }
        IconButton(onRemove) {
            Icon(painterResource(if (field.isRemoved) R.drawable.ic_undo else R.drawable.ic_remove), contentDescription = if (field.isRemoved) "Keep $name" else "Remove $name")
        }
    }
}

/** How a set will look, which says more than an explanation. */
@Composable
fun PreviewPart(draft: ExerciseDraft) {
    val rows = ExercisePreview(draft.fields.inSetOrder.filter { !it.isRemoved }, draft.tracksSets, LocalWeightUnit.current).rows
    Heading("In a workout")
    if (rows.isEmpty()) return Detail("Add a field to see it here.")
    Column(Modifier.clearAndSetSemantics { contentDescription = "Example of how it looks in a workout" }, Arrangement.spacedBy(6.dp)) {
        rows.forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                row.number?.let { Text("$it", Modifier.width(20.dp), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                // Three beside each other at most.
                Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                    row.cells.chunked(3).forEach { cells ->
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) { cells.forEach { PreviewCell(it, Modifier.weight(1f)) } }
                    }
                }
            }
        }
    }
}

@Composable
private fun PreviewCell(cell: ExercisePreview.Cell, modifier: Modifier) = Column(
    modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(8.dp)).padding(4.dp), horizontalAlignment = Alignment.CenterHorizontally,
) {
    cell.title?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    Text(cell.value, textAlign = TextAlign.Center, maxLines = 1)
}

/** Main or secondary, for each muscle. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MusclesPage(muscles: MuscleSelection, onClose: () -> Unit, onChange: (MuscleSelection) -> Unit) {
    BackHandler(onBack = onClose)
    Scaffold(topBar = { TopAppBar(title = { Text("Muscle Groups") }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
            Detail("Main for what the exercise is for, Secondary for what it works along the way. Tap again to clear it.")
            MuscleGroup.entries.forEach { muscle ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(muscle.name, Modifier.weight(1f))
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        MuscleSelection.Level.entries.forEach { level ->
                            FilterChip(
                                muscles.level(muscle) == level, { onChange(muscles.toggling(muscle, level)) }, { Text(level.name) },
                                Modifier.semantics { contentDescription = "${level.name}: ${muscle.name}" },
                            )
                        }
                    }
                }
            }
        }
    }
}
