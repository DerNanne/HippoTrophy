package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.ExerciseLogKind
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.exercises.MuscleSelection
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.newId
import io.github.dernanne.hippotrophy.ui.ExerciseEditorModel.Asked
import io.github.dernanne.hippotrophy.ui.ExerciseEditorModel.Content
import io.github.dernanne.hippotrophy.ui.ExerciseEditorModel.End

/** An exercise of the user's own: a new one, or one to change. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExerciseEditorScreen(
    services: Services, source: ExerciseSource, onClose: () -> Unit, onSaved: (Exercise) -> Unit = { onClose() },
    // One each time it is opened, also over another screen.
    model: ExerciseEditorModel = viewModel(key = rememberSaveable { newId() }) { ExerciseEditorModel(services, source, createSavedStateHandle()) },
) {
    val content by model.content.collectAsStateWithLifecycle()
    val end by model.end.collectAsStateWithLifecycle()
    val picking by model.picking.state.collectAsStateWithLifecycle()
    var isPickingMuscles by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(end) {
        when (val end = end) {
            null -> {}
            is End.Saved -> onSaved(end.exercise)
            End.Gone -> onClose()
        }
    }
    fun leave() = if (content?.hasChanges == true) model.ask(Asked.LoseChanges) else onClose()
    BackHandler(onBack = ::leave)
    val shown = content ?: return
    val scroll = rememberScrollState()
    if (isPickingMuscles) return MusclesPage(shown.draft.muscles, onClose = { isPickingMuscles = false }) { muscles -> model.update { it.copy(muscles = muscles) } }

    Scaffold(
        Modifier.imePadding(),
        topBar = {
            TopAppBar(
                title = { Text(if (shown.exercise == null) "New Exercise" else "Edit Exercise") },
                navigationIcon = { BackButton(::leave) },
                actions = { TextButton(model::save, enabled = shown.draft.canSave && !shown.isSaving && !picking.isPreparing) { Text("Save") } },
            )
        },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(scroll).padding(horizontal = 16.dp).padding(bottom = 32.dp), Arrangement.spacedBy(8.dp),
        ) { Form(shown, model) { isPickingMuscles = true } }
    }
    shown.asked?.let { Dialog(it, shown, model, onClose) { isPickingMuscles = true } }
}

@Composable
private fun Form(content: Content, model: ExerciseEditorModel, onPickMuscles: () -> Unit) {
    val draft = content.draft
    OutlinedTextField(
        draft.name, { name -> model.update { it.copy(name = name) } }, Modifier.fillMaxWidth(), label = { Text("Name") }, placeholder = { Text("Name, e.g. Rowing") }, singleLine = true,
    )
    content.renameNote?.let { Detail(it) }
    if (content.isCatalogName) Detail(ExerciseNaming.CATALOG_NAME_HINT)

    PhotoPart(content.photo, EXERCISE_PHOTO_ASPECT, model.picking, model::setPhoto)

    Heading("What do you log?")
    ExerciseLogKind.entries.forEach { kind -> Choice(kind.title, kind == draft.kind, detail = kind.detail) { model.pick(kind) } }

    FieldsPart(draft, content.impact) { fields -> model.update { it.copy(fields = fields) } }

    if (draft.kind == ExerciseLogKind.Custom) {
        Heading("Does it have sets?")
        Choice("Has sets", draft.tracksSets, detail = "Add as many sets as you do.") { model.update { it.copy(tracksSets = true) } }
        Choice("No sets", !draft.tracksSets, detail = "One entry, like a run or a stretch.") { model.update { it.copy(tracksSets = false) } }
        content.impact?.get(null)?.let { ImpactNote(it) }
    }

    PreviewPart(draft)

    Heading("Filed under")
    OutlinedButton(onPickMuscles) { Text("Muscle Groups: ${draft.muscles.text()}") }
    Pick("Category", listOf("") + ExerciseCategory.entries.map { it.title }, draft.category, { it.ifEmpty { "None" } }) { category -> model.update { it.pickingCategory(category) } }

    // Sides divide the sets, so without sets there is nothing to divide.
    if (draft.tracksSets) {
        Heading("Sides")
        listOf(ExerciseSides.Both to "Both sides at once", ExerciseSides.One to "One side at a time").forEach { (sides, text) ->
            Choice(text, sides == draft.sides) { model.update { it.copy(sides = sides) } }
        }
        if (draft.sides == ExerciseSides.Either) Detail("Not decided yet. A workout asks how you train it.")
    }
    if (draft.canOfferAssistance) AssistanceSwitch(draft) { isOn -> model.update { it.copy(offersAssistance = isOn) } }

    if (content.exercise != null) TextButton({ model.ask(Asked.Delete) }, Modifier.padding(top = 12.dp)) { Text("Delete Exercise", color = MaterialTheme.colorScheme.error) }
}

@Composable
private fun AssistanceSwitch(draft: ExerciseDraft, onChange: (Boolean) -> Unit) = ListItem(
    supportingContent = { Text("Lets you swap Weight for Assistance in a workout: how much a machine takes off, e.g. for dips or pull-ups. Less help counts as progress.") },
    trailingContent = { Switch(draft.offersAssistance, onCheckedChange = null) },
    modifier = Modifier.toggleable(draft.offersAssistance, role = Role.Switch, onValueChange = onChange),
) { Text("Can Be Assisted") }

@Composable
private fun Dialog(asked: Asked, content: Content, model: ExerciseEditorModel, onClose: () -> Unit, onPickMuscles: () -> Unit) {
    val dismiss = { model.ask(null) }
    when (asked) {
        is Asked.Message -> AlertDialog(dismiss, title = { Text("Exercise") }, text = { Text(asked.text) }, confirmButton = { TextButton(dismiss) { Text("OK") } })
        Asked.NoMuscles -> AlertDialog(
            dismiss, title = { Text("Save Without Muscle Groups?") }, text = { Text("You won't find it when you filter your exercises by muscle.") },
            confirmButton = { TextButton({ dismiss(); model.confirm() }) { Text("Save Anyway") } },
            dismissButton = { TextButton({ dismiss(); onPickMuscles() }) { Text("Choose Muscle Groups") } },
        )
        Asked.Apply -> Question("Apply Changes?", content.impact?.message.orEmpty(), "Apply", dismiss, content.impact?.losesData == true, model::store)
        Asked.Delete -> Question("Delete \"${content.exercise?.name}\"?", ExerciseNaming.deletionNote(content.trained), "Delete", dismiss, losesData = true, model::delete)
        Asked.LoseChanges -> Question("Discard Changes?", "What you changed in this exercise is lost.", "Discard", onDismiss = dismiss, onConfirm = onClose)
    }
}

/** "Chest, Triceps · secondary: Shoulders" */
private fun MuscleSelection.text(): String {
    fun names(raw: List<String>) = raw.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    return listOfNotNull(names(main).ifEmpty { null }, names(secondary).ifEmpty { null }?.let { "secondary: $it" }).joinToString(" · ").ifEmpty { "None" }
}
