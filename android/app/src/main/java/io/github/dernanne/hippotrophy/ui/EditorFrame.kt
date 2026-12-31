package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.PlannedDay
import io.github.dernanne.hippotrophy.training.groups
import io.github.dernanne.hippotrophy.training.plannedDay
import io.github.dernanne.hippotrophy.training.plannedFor
import java.time.LocalDate
import java.time.ZoneId

@Composable
internal fun EditorTop(workout: WorkoutWithEntries, gyms: List<Gym>, model: EditorModel) {
    var isPickingDate by remember { mutableStateOf(false) }
    val isTemplate = workout.workout.isTemplate
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(
            workout.workout.name, { name -> model.update { it.copy(workout = it.workout.copy(name = name)) } }, Modifier.fillMaxWidth(),
            label = { Text(if (isTemplate) "Name" else "Name (optional)") }, singleLine = true,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (isTemplate) DayChoice(workout, model) else OutlinedButton({ isPickingDate = true }) { Text(workout.workout.date.dayText()) }
            GymMenu(gyms.find { it.id == workout.workout.gymId }, gyms, onPick = { model.pickGym(it?.id) }, onName = model::pickGymNamed)
        }
        if (isTemplate) {
            Text(
                if (workout.workout.plannedFor == null) "A template: it stays, however often you train it." else "A planned workout: once you have trained it, it is gone.",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (workout.entries.isEmpty()) {
            Text(if (isTemplate) "Add the exercises you want to train." else "Add your first exercise to start logging sets.", Modifier.padding(vertical = 12.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    if (isPickingDate) {
        val local = workout.workout.date.atZone(ZoneId.systemDefault())
        // Another day; the time of day stays.
        DayDialog(local.toLocalDate(), { isPickingDate = false }, { if (it != local.toLocalDate()) model.setDate(local.with(it).toInstant()) })
    }
}

/** Whether a template is for one day or kept for good. */
@Composable
private fun DayChoice(workout: WorkoutWithEntries, model: EditorModel) {
    var isPicking by remember { mutableStateOf(false) }
    val day = workout.workout.plannedDay()
    val today = LocalDate.now()
    Pick("Day", listOf(false, true), day != null, { isPlanned -> if (!isPlanned) "Any Day" else day?.let { PlannedDay.label(it, today) } ?: "One Day…" }) { isPlanned ->
        if (isPlanned) isPicking = true else model.update { it.plannedFor(null) }
    }
    if (isPicking) DayDialog(day ?: today, { isPicking = false }, { picked -> model.update { it.plannedFor(picked) } }, earliest = today)
}

@Composable
internal fun EditorBottom(workout: WorkoutWithEntries, model: EditorModel, onAddExercise: () -> Unit, onReorder: () -> Unit) {
    Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onAddExercise, Modifier.weight(1f)) {
                Icon(painterResource(R.drawable.ic_add), contentDescription = null)
                Text("Add Exercise", Modifier.padding(start = 8.dp))
            }
            // There from the start; with one exercise it has nothing to do.
            OutlinedButton(onReorder, enabled = workout.groups.size > 1) { Text("Reorder") }
        }
        OutlinedTextField(
            workout.workout.notes, { notes -> model.update { it.copy(workout = it.workout.copy(notes = notes)) } }, Modifier.fillMaxWidth(),
            label = { Text("Notes") }, minLines = 3, maxLines = 10,
        )
    }
}
