package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.NameOrder
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.Machine

/** Where a workout is trained: one of the user's gyms, none, or one named on the spot. */
@Composable
fun GymMenu(gym: Gym?, gyms: List<Gym>, onPick: (Gym?) -> Unit, onName: (String) -> Unit) =
    PlaceMenu("Gym", gym?.name, "No Gym", "New Gym", onNone = { onPick(null) }, onName) { item ->
        gyms.sortedWith(compareBy(NameOrder()) { it.name }).forEach { item(it.name, it.id == gym?.id) { onPick(it) } }
    }

/** The machine an exercise is done at: one standing in the workout's gym, one from elsewhere, none, or a new one. */
@Composable
fun MachineMenu(machine: Machine?, choices: GymChoices.Machines, gymName: String?, onPick: (Machine?) -> Unit, onName: (String) -> Unit) =
    PlaceMenu("Machine", machine?.name, "No Machine", "New Machine", onNone = { onPick(null) }, onName) { item ->
        @Composable fun Part(title: String, machines: List<Machine>) {
            if (machines.isEmpty()) return
            Text(title, Modifier.padding(12.dp, 8.dp).semantics { heading() }, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            machines.forEach { item(it.name, it.id == machine?.id) { onPick(it) } }
        }
        Part(gymName?.let { "At $it" } ?: "Machines", choices.here)
        Part("Other Machines", choices.elsewhere)
    }

@Composable
private fun PlaceMenu(
    title: String, picked: String?, none: String, new: String, onNone: () -> Unit, onName: (String) -> Unit,
    choices: @Composable (item: @Composable (String, Boolean, () -> Unit) -> Unit) -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    var isNaming by rememberSaveable { mutableStateOf(false) }
    val item: @Composable (String, Boolean, () -> Unit) -> Unit = { text, isPicked, onClick ->
        DropdownMenuItem({ Text(text) }, {
            isOpen = false
            onClick()
        }, trailingIcon = if (isPicked) ({ Icon(painterResource(R.drawable.ic_done), contentDescription = "Picked") }) else null)
    }
    Box {
        OutlinedButton({ isOpen = true }) { Text("$title: ${picked ?: "None"}", maxLines = 1, overflow = TextOverflow.Ellipsis) }
        DropdownMenu(isOpen, { isOpen = false }) {
            item(none, picked == null, onNone)
            choices(item)
            HorizontalDivider()
            item("$new…", false) { isNaming = true }
        }
    }
    if (isNaming) NameDialog(new, onClose = { isNaming = false }, onAdd = onName)
}
