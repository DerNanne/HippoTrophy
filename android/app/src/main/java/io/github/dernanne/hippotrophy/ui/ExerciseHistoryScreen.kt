package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.statistics.ExerciseProgress
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.PersonalRecord
import io.github.dernanne.hippotrophy.training.personalRecords

/** Every time an exercise was trained, the latest first, with the personal records on top. [excluding] is the workout it was opened from. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExerciseHistoryScreen(services: Services, name: String, catalogKey: String?, excluding: String?, onBack: () -> Unit) {
    val library = services.library
    val trained by services.trained.collectAsStateWithLifecycle()
    val history by calculated(trained, name, catalogKey, excluding) {
        Read(trained?.let { all -> History(all.workouts, excluding).of(ExerciseIdentity.of(name, catalogKey)).let { it to ExerciseProgress(it) } })
    }
    val gyms by remember { library.dao.watchGyms() }.collectAsStateWithLifecycle(emptyList())
    val machines by remember { library.dao.watchMachines() }.collectAsStateWithLifecycle(emptyList())
    Scaffold(topBar = { TopAppBar(title = { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        val (list, progress) = history?.value ?: return@Scaffold
        if (list.isEmpty()) {
            return@Scaffold EmptyNote("No History Yet", "What you log for this exercise, or a note on it, shows up here once the workout is finished.", Modifier.padding(padding))
        }
        val records = remember(list) { list.personalRecords() }
        val recordSets = remember(records) { records.map { it.setId }.toSet() }
        LazyColumn(Modifier.padding(padding), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (records.isNotEmpty()) item { Records(records) }
            if (progress.metrics.isNotEmpty()) item { ProgressCard(progress, services.settings.statistics) }
            items(list, key = { it.entry.id }) { logged ->
                LoggedEntry(logged, gyms.find { it.id == logged.workout.gymId }?.name, machines.find { it.id == logged.entry.machineId }?.name, recordSets)
            }
        }
    }
}

@Composable
private fun Records(records: List<PersonalRecord>) {
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(if (records.size == 1) "Personal Record" else "Personal Records", style = MaterialTheme.typography.titleSmall)
            records.forEach { record ->
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
                    // With one for a shared weight and one per side, the mode tells them apart.
                    val which = if (record.side != SetSide.Both) record.side.name else if (records.size > 1) record.mode.shortTitle else null
                    Text(listOfNotNull(which, record.text(LocalWeightUnit.current)).joinToString("  "), Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                    Text(record.date.dayText())
                }
            }
        }
    }
}

@Composable
private fun LoggedEntry(logged: History.Logged, gym: String?, machine: String?, recordSets: Set<String>) {
    val entry = logged.entry
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(listOf(logged.date.dayText(), logged.workout.name.trim()).filter { it.isNotEmpty() }.joinToString(" · "), style = MaterialTheme.typography.titleSmall)
            val details = listOfNotNull(
                entry.mode.shortTitle.takeIf { entry.mode != UnilateralMode.Bilateral }, "Assisted".takeIf { entry.assistance != Assistance.Unassisted }, gym, machine,
            )
            if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            listOf(entry.instructions, entry.notes).filter { it.isNotBlank() }.forEach { Text(it, style = MaterialTheme.typography.bodyMedium) }
            // Only what was trained: a set planned and not done belongs to its workout's page.
            val done = entry.sortedSets.filter { it.done }
            if (entry.loggedSetCount == 0) Text("Nothing logged", color = MaterialTheme.colorScheme.outline)
            else done.forEach { LoggedSetRow(it, entry.effortScale, isRecord = it.id in recordSets) }
        }
    }
}
