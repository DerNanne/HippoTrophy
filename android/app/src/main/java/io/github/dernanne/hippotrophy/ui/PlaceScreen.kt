package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.gyms.PlaceKind

/** One gym with the machines standing in it, or one machine with its photo and the gyms it stands in. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlaceScreen(services: Services, kind: PlaceKind, id: String, onNewMachine: () -> Unit, onClose: () -> Unit, model: PlaceModel = viewModel { PlaceModel(services, kind, id) }) {
    val content by model.content.collectAsStateWithLifecycle()
    val isClosed by model.isClosed.collectAsStateWithLifecycle()
    val asked by model.asked.collectAsStateWithLifecycle()
    LaunchedEffect(isClosed) { if (isClosed) onClose() }
    BackHandler(onBack = model::leave)
    // The app may not come back.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { model.rename() }
    val shown = content ?: return
    Scaffold(
        Modifier.imePadding(),
        topBar = { TopAppBar(title = { Text(shown.title, maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = { BackButton(model::leave) }) },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 32.dp), Arrangement.spacedBy(8.dp),
        ) {
            NameField(shown, model)
            if (kind == PlaceKind.Gym) MachinesHere(shown, model, onNewMachine) else PhotoAndGyms(shown, model)
            TextButton(model::ask, Modifier.padding(top = 12.dp)) { Text(if (kind == PlaceKind.Gym) "Delete Gym" else "Delete Machine", color = MaterialTheme.colorScheme.error) }
        }
    }
    when (val question = asked) {
        null -> {}
        is PlaceModel.Asked.Delete ->
            Question("Delete \"${question.name}\"?", question.note, if (kind == PlaceKind.Gym) "Delete Gym" else "Delete Machine", model::dismiss, losesData = true, model::delete)
        is PlaceModel.Asked.Message ->
            AlertDialog(model::dismiss, title = { Text("Gyms") }, text = { Text(question.text) }, confirmButton = { TextButton(model::dismiss) { Text("OK") } })
    }
}

@Composable
private fun NameField(content: PlaceModel.Content, model: PlaceModel) {
    val focus = LocalFocusManager.current
    val refusal = content.refusal
    OutlinedTextField(
        content.typed, model::type, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true, isError = refusal != null,
        supportingText = if (refusal == null) null else ({ Text(refusal) }),
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions {
            focus.clearFocus()
            model.rename()
        },
    )
}

@Composable
private fun MachinesHere(content: PlaceModel.Content, model: PlaceModel, onNewMachine: () -> Unit) {
    Heading("Machines")
    Detail("The machines standing here come first when you pick one for an exercise in a workout at this gym.")
    // Above the list: with many machines it would be far down.
    TextButton(onNewMachine) { Text("New Machine…") }
    content.machines.forEach { machine -> CheckRow(machine.name, machine.id in content.ticked) { model.toggle(machine.id) } }
}

@Composable
private fun PhotoAndGyms(content: PlaceModel.Content, model: PlaceModel) {
    val photo by model.photo.collectAsStateWithLifecycle()
    PhotoPart(photo, MACHINE_PHOTO_ASPECT, model.picking, model::setPhoto)
    StandsIn(content.gyms, content.ticked, "The same kind of machine can stand in several gyms.", model::toggle)
}
