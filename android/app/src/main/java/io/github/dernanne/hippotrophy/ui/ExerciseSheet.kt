package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.server.HoldsSync
import io.github.dernanne.hippotrophy.training.RestSettings
import io.github.dernanne.hippotrophy.training.choices
import io.github.dernanne.hippotrophy.training.hasChosenOrder
import io.github.dernanne.hippotrophy.training.holdsBothSides
import io.github.dernanne.hippotrophy.training.startingWith
import io.github.dernanne.hippotrophy.training.startsWith
import io.github.dernanne.hippotrophy.training.withAssistance
import io.github.dernanne.hippotrophy.training.withEffortScale
import io.github.dernanne.hippotrophy.training.withMode

class EntryActions(
    val change: ((Entry) -> Entry) -> Unit,
    val pickMachine: (Machine?) -> Unit,
    /** At the machine of this name, a new one if there is none. */
    val nameMachine: (String) -> Unit,
    /** The rest after its sets, for the exercise everywhere; null follows the setting. */
    val setRest: (Int?) -> Unit,
    /** Null where there is no other order. */
    val reorderSets: (() -> Unit)?,
    val pairWith: (Entry) -> Unit,
    val showHistory: () -> Unit,
    val delete: () -> Unit,
)

/** The machine it is done at, and those to pick from, at the workout's gym first. */
class MachinePick(val picked: Machine?, val choices: GymChoices.Machines, val gymName: String?)

fun restText(seconds: Int): String = if (seconds > 0) DurationText.of(seconds) else "Off"

fun EffortScale.title(): String = when (this) {
    EffortScale.Off -> "Off"
    EffortScale.Levels -> "Easy, Normal, Hard"
    EffortScale.Rir -> "Reps in Reserve"
}

/** A question before something is lost. */
private class Warning(val title: String, val text: String, val confirm: String, val action: () -> Unit)

/** What can be changed about an exercise in a workout, apart from its sets. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExerciseSheet(
    entry: Entry, exercise: Exercise?, machines: MachinePick, partners: List<Entry>, rest: RestSettings, isTemplate: Boolean, actions: EntryActions,
    onClose: () -> Unit,
) {
    var warning by remember { mutableStateOf<Warning?>(null) }
    val tracksSets = exercise?.tracksSets ?: (entry.sets.size > 1)
    ModalBottomSheet(onClose, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(entry.name, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                TextButton({ onClose(); actions.showHistory() }) { Text("History") }
            }
            // A template is never trained, so nothing happens in it to note.
            if (!isTemplate) {
                OutlinedTextField(
                    entry.notes, { text -> actions.change { it.copy(notes = text) } }, Modifier.fillMaxWidth(), label = { Text("Note for This Workout") },
                )
            }
            OutlinedTextField(
                entry.instructions, { text -> actions.change { it.copy(instructions = text) } }, Modifier.fillMaxWidth(),
                label = { Text("Instructions") }, supportingText = { Text("Come along when you train this again.") },
            )
            // Left and right do not alternate with another exercise's sets.
            val modes = (exercise?.sides ?: ExerciseSides.Both).choices(entry.mode).filter { entry.supersetId == null || it != UnilateralMode.PerSide }
            if (tracksSets && modes.size > 1) {
                Choices("Trained", modes, entry.mode, { it.longTitle }) { mode ->
                    val change = { actions.change { it.withMode(mode) } }
                    if (entry.mode == UnilateralMode.PerSide && mode != entry.mode && entry.holdsBothSides) {
                        warning = Warning("Merge Left and Right?", "Which side a set belongs to is lost.", "Merge", change)
                    } else {
                        change()
                    }
                }
            }
            if (entry.mode != UnilateralMode.Bilateral) {
                // A template may leave the side to what it was the last time.
                val sides = listOf(SetSide.Left, SetSide.Right).let { if (isTemplate && !entry.hasChosenOrder) listOf(null) + it else it }
                val side = if (isTemplate && entry.startSide == null) null else entry.startsWith
                Choices("Starts With", sides, side, { it?.name ?: "Last Time" }) { new ->
                    actions.change { if (new == null) it.copy(startSide = null) else it.startingWith(new) }
                }
            }
            if (tracksSets && (exercise?.offersAssistance == true || entry.assistance != Assistance.Unassisted)) {
                Choices("Help", Assistance.entries, entry.assistance, { if (it == Assistance.Machine) "Machine" else "None" }) { help ->
                    actions.change { it.withAssistance(help) }
                }
            }
            Choices("Rate Effort", EffortScale.entries, entry.effortScale, EffortScale::title) { scale ->
                val rated = entry.sets.count { it.effort != null }
                val change = { actions.change { it.withEffortScale(scale) } }
                if (scale != entry.effortScale && rated > 0) {
                    warning = Warning("Change the Scale?", "This removes ${countText(rated, "rating")} from this exercise.", "Change", change)
                } else {
                    change()
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (tracksSets && rest.isOn && exercise != null) {
                    Pick(
                        "Rest", listOf<Int?>(null) + RestSettings.choices, exercise.restSeconds,
                        { it?.let(::restText) ?: "Default (${restText(rest.afterSet)})" }, actions.setRest,
                    )
                }
                MachineMenu(machines.picked, machines.choices, machines.gymName, actions.pickMachine, actions.nameMachine)
            }
            if (partners.isNotEmpty()) {
                Pick("Superset", listOf<Entry?>(null) + partners, null, { it?.name ?: "None" }) { partner ->
                    if (partner != null) {
                        actions.pairWith(partner)
                        onClose()
                    }
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (actions.reorderSets != null) OutlinedButton({ onClose(); actions.reorderSets() }) { Text("Reorder Sets…") }
                TextButton({
                    val logged = entry.loggedSetCount
                    val delete = { onClose(); actions.delete() }
                    if (logged > 0) warning = Warning("Delete ${entry.name}?", "It has ${countText(logged, "logged set")}.", "Delete", delete) else delete()
                }) { Text("Delete Exercise", color = MaterialTheme.colorScheme.error) }
            }
        }
    }
    warning?.let { asked ->
        Question(asked.title, asked.text, asked.confirm, onDismiss = { warning = null }) {
            warning = null
            asked.action()
        }
    }
}

private val UnilateralMode.longTitle: String
    get() = when (this) {
        UnilateralMode.Bilateral -> "Both Sides"
        UnilateralMode.OneSided -> "One Side, Same Weight"
        UnilateralMode.PerSide -> "Left and Right"
    }

/** The sync waits for the answer: it is about what is there now. */
@Composable
fun Question(title: String, text: String, confirm: String, onDismiss: () -> Unit, losesData: Boolean = false, onConfirm: () -> Unit) {
    HoldsSync()
    AlertDialog(
        // It may have a lot to say.
        onDismiss, title = { Text(title) }, text = { Text(text, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton(onConfirm) { Text(confirm, color = if (losesData) MaterialTheme.colorScheme.error else Color.Unspecified) } },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun <T> Choices(title: String, choices: List<T>, selected: T, name: (T) -> String, onPick: (T) -> Unit) {
    Column {
        Text(title, style = MaterialTheme.typography.labelLarge)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            choices.forEach { choice -> FilterChip(choice == selected, { onPick(choice) }, { Text(name(choice)) }) }
        }
    }
}

/** A button with its value, which opens the others. */
@Composable
fun <T> Pick(title: String, choices: List<T>, selected: T, name: (T) -> String, onPick: (T) -> Unit) =
    PickFrom(choices, name, onPick) { open -> OutlinedButton(open) { Text("$title: ${name(selected)}") } }

/** Whatever [button] is, with a menu of choices. */
@Composable
fun <T> PickFrom(choices: List<T>, name: (T) -> String, onPick: (T) -> Unit, button: @Composable (open: () -> Unit) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        button { isOpen = true }
        DropdownMenu(isOpen, { isOpen = false }) {
            choices.forEach { choice ->
                DropdownMenuItem({ Text(name(choice)) }, {
                    isOpen = false
                    onPick(choice)
                })
            }
        }
    }
}
