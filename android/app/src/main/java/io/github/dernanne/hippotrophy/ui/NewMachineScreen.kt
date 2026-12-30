package io.github.dernanne.hippotrophy.ui

import android.util.Log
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.data.addMachine
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.NameOrder
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.server.holdSync
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** A machine to be made. Ticking no gym leaves one that stands nowhere in particular. */
class NewMachineModel(private val services: Services, private val saved: SavedStateHandle, gymId: String?) : ViewModel() {
    val name: StateFlow<String> = saved.getStateFlow(NAME, "")
    val ticked: StateFlow<List<String>> = saved.getStateFlow(TICKED, listOfNotNull(gymId))

    private val picked = MutableStateFlow<PhotoDraft?>(null)
    val photo: StateFlow<PhotoDraft?> = picked.asStateFlow()
    val picking = PhotoPicking(viewModelScope) { picked.value = it }

    /** By name. */
    val gyms: StateFlow<List<Gym>> =
        services.library.dao.watchGyms().map { gyms -> gyms.sortedWith(compareBy(NameOrder()) { it.name }) }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    val taken: StateFlow<List<String>> =
        services.library.dao.watchMachines().map { machines -> machines.map { it.name } }.stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    private val stage = MutableStateFlow(Stage.Open)
    val state: StateFlow<Stage> = stage.asStateFlow()

    init {
        viewModelScope.launch { holdSync(services.sync.edits) }
    }

    enum class Stage { Open, Saving, Failed, Done }

    fun type(name: String) {
        saved[NAME] = name
    }

    fun toggle(gymId: String) {
        saved[TICKED] = if (gymId in ticked.value) ticked.value - gymId else ticked.value + gymId
    }

    fun setPhoto(photo: PhotoDraft?) {
        picked.value = photo
    }

    fun add() {
        if (stage.value == Stage.Saving || stage.value == Stage.Done) return
        stage.value = Stage.Saving
        viewModelScope.launch {
            stage.value = try {
                if (services.library.addMachine(name.value, ticked.value.toSet(), photo.value) == null) Stage.Open else Stage.Done
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e("Gyms", "No machine made.", e)
                Stage.Failed
            }
        }
    }

    private companion object {
        const val NAME = "name"
        const val TICKED = "ticked"
    }
}

/** [gymId] is the gym it was opened from, which starts ticked. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NewMachineScreen(
    services: Services, gymId: String?, onClose: () -> Unit, model: NewMachineModel = viewModel { NewMachineModel(services, createSavedStateHandle(), gymId) },
) {
    val name by model.name.collectAsStateWithLifecycle()
    val ticked by model.ticked.collectAsStateWithLifecycle()
    val photo by model.photo.collectAsStateWithLifecycle()
    val gyms by model.gyms.collectAsStateWithLifecycle()
    val taken by model.taken.collectAsStateWithLifecycle()
    val stage by model.state.collectAsStateWithLifecycle()
    val picking by model.picking.state.collectAsStateWithLifecycle()
    LaunchedEffect(stage) { if (stage == NewMachineModel.Stage.Done) onClose() }
    val nameField = remember { FocusRequester() }
    var hasFocused by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!hasFocused) nameField.requestFocus()
        hasFocused = true
    }
    val focus = LocalFocusManager.current
    val canAdd = GymChoices.newName(name, taken) != null && !picking.isPreparing && stage != NewMachineModel.Stage.Saving
    Scaffold(
        Modifier.imePadding(),
        topBar = { TopAppBar(title = { Text("New Machine") }, navigationIcon = { BackButton(onClose) }, actions = { TextButton(model::add, enabled = canAdd) { Text("Add") } }) },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 32.dp), Arrangement.spacedBy(8.dp),
        ) {
            val isTaken = GymChoices.isTaken(name, taken) && stage != NewMachineModel.Stage.Done
            OutlinedTextField(
                name, model::type, Modifier.fillMaxWidth().focusRequester(nameField), label = { Text("Name") }, singleLine = true, isError = isTaken,
                supportingText = if (!isTaken) null else ({ Text("There is a machine of this name already. Two of a kind in one gym are two machines: give each its own name.") }),
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { focus.clearFocus() },
            )
            if (stage == NewMachineModel.Stage.Failed) Detail("The machine could not be saved.", color = MaterialTheme.colorScheme.error)
            PhotoPart(photo, MACHINE_PHOTO_ASPECT, model.picking, model::setPhoto)
            StandsIn(gyms, ticked, "Optional. The same kind of machine can stand in several gyms.", model::toggle)
        }
    }
}

/** The gyms a machine stands in, to tick. */
@Composable
fun StandsIn(gyms: List<Gym>, ticked: Collection<String>, note: String, onToggle: (String) -> Unit) {
    Heading("Stands In")
    Detail(note)
    if (gyms.isEmpty()) Text("No gyms yet.", color = MaterialTheme.colorScheme.onSurfaceVariant)
    gyms.forEach { gym -> CheckRow(gym.name, gym.id in ticked) { onToggle(gym.id) } }
}
