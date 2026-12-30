package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.addGym
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.NameOrder
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.server.HoldsSync
import kotlinx.coroutines.launch

/** Where the workouts happen: the gyms and the machines standing in them. One switch on top, since a machine is looked for either way. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GymsScreen(services: Services, onOpen: (PlaceKind, String) -> Unit, onNewMachine: () -> Unit) {
    val library = services.library
    val gyms by remember { library.dao.watchGyms() }.collectAsStateWithLifecycle(null)
    val machines by remember { library.dao.watchMachines() }.collectAsStateWithLifecycle(null)
    val standing by remember { library.dao.watchGymMachines() }.collectAsStateWithLifecycle(emptyList())
    var part by remember { mutableStateOf(if (services.settings.gymsTabShowsMachines) PlaceKind.Machine else PlaceKind.Gym) }
    var isNaming by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Scaffold(
        topBar = {
            TopAppBar(title = { Text(part.plural) }, actions = {
                IconButton({ if (part == PlaceKind.Gym) isNaming = true else onNewMachine() }) {
                    Icon(painterResource(R.drawable.ic_add), contentDescription = if (part == PlaceKind.Gym) "Add Gym" else "Add Machine")
                }
            })
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp, 0.dp, 16.dp, 8.dp)) {
                PlaceKind.entries.forEachIndexed { index, kind ->
                    SegmentedButton(part == kind, {
                        part = kind
                        services.settings.gymsTabShowsMachines = kind == PlaceKind.Machine
                    }, SegmentedButtonDefaults.itemShape(index, PlaceKind.entries.size)) { Text(kind.plural) }
                }
            }
            val (allGyms, allMachines) = (gyms ?: return@Column) to (machines ?: return@Column)
            PullsToSync(services.sync) {
                when (part) {
                    PlaceKind.Gym -> GymList(allGyms, standing) { onOpen(PlaceKind.Gym, it) }
                    PlaceKind.Machine -> MachineList(library, allMachines, allGyms, standing) { onOpen(PlaceKind.Machine, it) }
                }
            }
        }
    }
    if (isNaming) {
        val names = gyms.orEmpty().map { it.name }
        NameDialog("New Gym", onClose = { isNaming = false }, refusal = { GymChoices.refusal(it, names, PlaceKind.Gym) }) { name -> scope.launch { library.addGym(name) } }
    }
}

private val PlaceKind.plural get() = if (this == PlaceKind.Gym) "Gyms" else "Machines"

@Composable
private fun GymList(gyms: List<Gym>, standing: List<GymMachine>, onOpen: (String) -> Unit) {
    if (gyms.isEmpty()) return EmptyNote("No Gyms", "Add the gyms you train at, then pick one for a workout at the top of the editor.")
    val sorted = remember(gyms) { gyms.sortedWith(compareBy(NameOrder()) { it.name }) }
    LazyColumn(Modifier.fillMaxSize()) {
        items(sorted, key = { it.id }) { gym ->
            ListItem(supportingContent = { Text(GymChoices.machineCount(gym, standing)) }, modifier = Modifier.clickable { onOpen(gym.id) }) { Text(gym.name) }
        }
    }
}

@Composable
private fun MachineList(library: Library, machines: List<Machine>, gyms: List<Gym>, standing: List<GymMachine>, onOpen: (String) -> Unit) {
    val withPhoto by remember { library.dao.watchPhotoOwners() }.collectAsStateWithLifecycle(emptyList())
    if (machines.isEmpty()) {
        return EmptyNote("No Machines", "Add the machines you train on — two chest presses in one gym are two machines — then pick one for an exercise in a workout.")
    }
    val sorted = remember(machines) { machines.sortedWith(compareBy(NameOrder()) { it.name }) }
    LazyColumn(Modifier.fillMaxSize()) {
        items(sorted, key = { it.id }) { machine ->
            val places = GymChoices.gymNames(machine, gyms, standing)
            ListItem(
                supportingContent = if (places.isEmpty()) null else ({ Text(places) }),
                // At the end, so the names stay in line whether a machine has a photo or not.
                trailingContent = if (machine.id in withPhoto) ({ PhotoTile(library, machine.id, Modifier.size(48.dp)) }) else null,
                modifier = Modifier.clickable { onOpen(machine.id) },
            ) { Text(machine.name) }
        }
    }
}

/** Asks for the name of a new gym or machine. In a workout a taken name picks the one there is; elsewhere [refusal] says why it is none. */
@Composable
fun NameDialog(title: String, onClose: () -> Unit, refusal: (String) -> String? = { null }, onAdd: (String) -> Unit) {
    HoldsSync()
    var name by rememberSaveable { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    // An empty one says so by itself.
    val refused = if (name.isBlank()) null else refusal(name)
    val canAdd = name.isNotBlank() && refused == null
    fun add() {
        onClose()
        onAdd(name)
    }
    AlertDialog(
        onClose, title = { Text(title) },
        text = {
            OutlinedTextField(
                name, { name = it }, Modifier.focusRequester(focus), label = { Text("Name") }, singleLine = true, isError = refused != null,
                supportingText = if (refused == null) null else ({ Text(refused) }),
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { if (canAdd) add() },
            )
        },
        confirmButton = { TextButton(::add, enabled = canAdd) { Text("Add") } },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    )
}
