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
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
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
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.displayText
import io.github.dernanne.hippotrophy.training.canBeKeptAsTemplate
import io.github.dernanne.hippotrophy.training.kindName
import io.github.dernanne.hippotrophy.training.planSummary
import io.github.dernanne.hippotrophy.training.plannedDay
import io.github.dernanne.hippotrophy.training.templateCopy
import io.github.dernanne.hippotrophy.training.templateName
import io.github.dernanne.hippotrophy.training.trainingCopy
import java.time.Instant
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** A workout trained, or a template to start one from. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkoutScreen(
    services: Services, id: String, onBack: () -> Unit, onEdit: () -> Unit, onShowHistory: (Entry) -> Unit, onTrain: (String) -> Unit,
) {
    val library = services.library
    val running by services.training.running.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var isMenuOpen by remember { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    val snackbar = remember { SnackbarHostState() }
    val looked by remember(id) { library.dao.watchWorkout(id).map { Looked(it) } }.collectAsStateWithLifecycle(null)
    val found = looked?.found
    // Deleted: here, or on another device while it was open.
    val isGone = looked != null && found == null
    LaunchedEffect(isGone) { if (isGone) onBack() }
    val gyms by remember { library.dao.watchGyms() }.collectAsStateWithLifecycle(emptyList())
    val machines by remember { library.dao.watchMachines() }.collectAsStateWithLifecycle(emptyList())
    val kind = found?.workout?.kindName.orEmpty()
    Scaffold(
        snackbarHost = { SnackbarHost(snackbar) },
        topBar = {
            TopAppBar(
                title = { Text(found?.workout?.name?.ifBlank { "Workout" }.orEmpty()) },
                navigationIcon = { BackButton(onBack) },
                actions = {
                    TextButton(onEdit) { Text("Edit") }
                    Box {
                        IconButton({ isMenuOpen = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
                        DropdownMenu(isMenuOpen, { isMenuOpen = false }) {
                            found?.takeIf { !it.workout.isTemplate && it.canBeKeptAsTemplate }?.let { workout ->
                                DropdownMenuItem({ Text("Save as Template") }, {
                                    isMenuOpen = false
                                    scope.launch {
                                        library.addTemplate(workout.templateCopy(templateName(workout.workout.name), Instant.now()))
                                        snackbar.showSnackbar("Saved as a template.")
                                    }
                                })
                            }
                            DropdownMenuItem({ Text("Delete $kind") }, {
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
                    scope.launch {
                        val copy = found.trainingCopy(Instant.now(), library.history(excluding = null))
                        services.training.start(copy, source = found.workout)
                        onTrain(copy.workout.id)
                    }
                }) { Text(if (found.workout.isTemplate) "Start Workout" else "Train Again") }
            }
        },
    ) { padding ->
        val workout = found ?: return@Scaffold
        LazyColumn(
            Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(16.dp, 16.dp, 16.dp, 96.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Finished too early, or by itself.
            if (running == null && services.training.canResume(id)) item {
                FilledTonalButton({ scope.launch { if (services.resume(id)) onTrain(id) } }, Modifier.fillMaxWidth()) { Text("Resume Workout") }
            }
            item {
                val gym = gyms.find { it.id == workout.workout.gymId }?.name
                workout.workout.plannedDay()?.let { DayBadge(it) }
                // A template was never trained: its sets are counted as planned.
                val details = if (workout.workout.isTemplate) listOfNotNull(workout.planSummary(), gym).joinToString(" · ") else workout.workout.details(gym)
                Text(details, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (workout.workout.notes.isNotBlank()) Text(workout.workout.notes, Modifier.padding(top = 8.dp))
            }
            items(workout.sortedEntries, key = { it.id }) { entry ->
                EntryCard(entry, machines.find { it.id == entry.machineId }?.name, workout.workout.isTemplate) { onShowHistory(entry) }
            }
        }
    }
    if (isDeleting && found?.workout?.isTemplate == true) {
        DeleteTemplateQuestion(found.workout.name, { isDeleting = false }) {
            scope.launch {
                library.deleteTemplate(id)
                onBack()
            }
        }
    } else if (isDeleting) {
        Question("Delete Workout?", "This cannot be undone.", "Delete", onDismiss = { isDeleting = false }) {
            isDeleting = false
            scope.launch { library.deleteWorkout(id) }
        }
    }
}

/** Null in here is not there; no answer yet is something else. */
private class Looked(val found: WorkoutWithEntries?)

private fun Workout.details(gym: String?): String = listOfNotNull(
    date.dayText(), durationSeconds?.let(DurationText::of), gym,
    heartRate?.let { "${it.average} bpm" }, energy?.let { "${it.active} kcal" },
).joinToString(" · ")

@Composable
private fun EntryCard(entry: Entry, machine: String?, isPlan: Boolean, onOpen: () -> Unit) {
    Card(onOpen, Modifier.fillMaxWidth().semantics { onClick("Show History", null) }) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(entry.name, style = MaterialTheme.typography.titleMedium)
            val details = listOfNotNull(
                entry.mode.shortTitle.takeIf { entry.mode != UnilateralMode.Bilateral }, machine, "Superset".takeIf { entry.supersetId != null },
            )
            if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodySmall)
            listOf(entry.instructions, entry.notes).filter { it.isNotBlank() }.forEach { Text(it, style = MaterialTheme.typography.bodyMedium) }
            entry.sortedSets.forEach { LoggedSetRow(it, entry.effortScale, isPlan) }
        }
    }
}

/** In a plan nothing is done yet, and nothing has to say so. */
@Composable
fun LoggedSetRow(set: LoggedSet, scale: EffortScale, isPlan: Boolean = false, isRecord: Boolean = false) {
    // One that was planned and not done stands back.
    val color = if (set.done || isPlan) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("${set.number} ${SetSide.of(set.side).short}".trim(), Modifier.width(32.dp), color = MaterialTheme.colorScheme.outline)
        Text(set.valuesText(LocalWeightUnit.current), Modifier.weight(1f), color = color)
        if (isRecord) Text("PR", Modifier.semantics { contentDescription = "Personal Record" }, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        Text(if (set.done || isPlan) effortText(set.effort, scale) else "Not done", color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** "80 kg × 8"; a field that is not weight or reps says its title. */
fun LoggedSet.valuesText(unit: WeightUnit): String {
    val (plain, titled) = values.partition { it.type in setOf("weight", "reps", "assistance") }
    val parts = listOf(plain.joinToString(" × ") { if (it.type == "reps" && plain.size == 1) "${it.displayText(unit)} reps" else it.displayText(unit) })
    return (parts + titled.filter { !it.isEmpty }.map { "${it.label}: ${it.displayText(unit)}" }).filter { it.isNotEmpty() }.joinToString(" · ")
}
