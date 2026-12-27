package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Card
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.displayText
import io.github.dernanne.hippotrophy.training.trainingCopy
import java.time.Instant
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkoutScreen(services: Services, id: String, onBack: () -> Unit, onEdit: () -> Unit, onTrain: (String) -> Unit) {
    val library = services.library
    val running by services.training.running.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var isMenuOpen by remember { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    val found by remember(id) { library.dao.watchWorkout(id) }.collectAsStateWithLifecycle(null)
    val gyms by remember { library.dao.watchGyms() }.collectAsStateWithLifecycle(emptyList())
    val machines by remember { library.dao.watchMachines() }.collectAsStateWithLifecycle(emptyList())
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(found?.workout?.name?.ifBlank { "Workout" }.orEmpty()) },
                navigationIcon = { BackButton(onBack) },
                actions = {
                    TextButton(onEdit) { Text("Edit") }
                    Box {
                        IconButton({ isMenuOpen = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
                        DropdownMenu(isMenuOpen, { isMenuOpen = false }) {
                            DropdownMenuItem({ Text("Delete Workout") }, {
                                isMenuOpen = false
                                isDeleting = true
                            })
                        }
                    }
                },
            )
        },
        floatingActionButton = {
            // One workout is trained at a time.
            if (running == null && found?.entries?.isNotEmpty() == true) {
                ExtendedFloatingActionButton({
                    val workout = found ?: return@ExtendedFloatingActionButton
                    scope.launch {
                        val copy = workout.trainingCopy(Instant.now(), library.history(excluding = null))
                        services.training.start(copy)
                        onTrain(copy.workout.id)
                    }
                }) { Text("Train Again") }
            }
        },
    ) { padding ->
        val workout = found ?: return@Scaffold
        LazyColumn(
            Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(16.dp, 16.dp, 16.dp, 96.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Text(workout.workout.details(gyms.find { it.id == workout.workout.gymId }?.name), color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (workout.workout.notes.isNotBlank()) Text(workout.workout.notes, Modifier.padding(top = 8.dp))
            }
            items(workout.sortedEntries, key = { it.id }) { entry ->
                EntryCard(entry, machine = machines.find { it.id == entry.machineId }?.name)
            }
        }
    }
    if (isDeleting) {
        Question("Delete Workout?", "This cannot be undone.", "Delete", onDismiss = { isDeleting = false }) {
            isDeleting = false
            scope.launch {
                library.deleteWorkout(id)
                onBack()
            }
        }
    }
}

private fun Workout.details(gym: String?): String = listOfNotNull(
    date.dayText(), durationSeconds?.let(DurationText::of), gym,
    heartRate?.let { "${it.average} bpm" }, energy?.let { "${it.active} kcal" },
).joinToString(" · ")

@Composable
private fun EntryCard(entry: Entry, machine: String?) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(entry.name, style = MaterialTheme.typography.titleMedium)
            val details = listOfNotNull(
                entry.mode.shortTitle.takeIf { entry.mode != UnilateralMode.Bilateral }, machine, "Superset".takeIf { entry.supersetId != null },
            )
            if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodySmall)
            listOf(entry.instructions, entry.notes).filter { it.isNotBlank() }.forEach { Text(it, style = MaterialTheme.typography.bodyMedium) }
            entry.sortedSets.forEach { LoggedSetRow(it, entry.effortScale) }
        }
    }
}

@Composable
private fun LoggedSetRow(set: LoggedSet, scale: EffortScale) {
    // One that was only planned stands back.
    val color = if (set.done) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("${set.number} ${SetSide.of(set.side).short}".trim(), Modifier.width(32.dp), color = MaterialTheme.colorScheme.outline)
        Text(set.valuesText(), Modifier.weight(1f), color = color)
        Text(if (set.done) effortText(set.effort, scale) else "Not done", color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** "80 kg × 8"; a field that is not weight or reps says its title. */
fun LoggedSet.valuesText(): String {
    val (plain, titled) = values.partition { it.type in setOf("weight", "reps", "assistance") }
    val parts = listOf(plain.joinToString(" × ") { if (it.type == "reps" && plain.size == 1) "${it.displayText()} reps" else it.displayText() })
    return (parts + titled.filter { !it.isEmpty }.map { "${it.label}: ${it.displayText()}" }).filter { it.isNotEmpty() }.joinToString(" · ")
}
