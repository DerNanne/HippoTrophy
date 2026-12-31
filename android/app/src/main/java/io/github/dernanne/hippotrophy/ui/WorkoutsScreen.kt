package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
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
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.statistics.isBareStrengthTraining
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

fun Instant.dayText(): String = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).format(atZone(ZoneId.systemDefault()))

fun WorkoutWithEntries.summary(): String {
    if (isBareStrengthTraining) return "No exercises logged"
    val trained = entries.filter { it.loggedSetCount > 0 }
    return "${countText(trained.size, "exercise")} • ${countText(trained.sumOf { it.loggedSetCount }, "set")}"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkoutsScreen(
    services: Services, onOpen: (String) -> Unit, onTrain: (String) -> Unit, onEditTemplate: (String) -> Unit, onNewTemplate: () -> Unit,
    onPlan: (String, LocalDate) -> Unit, onShowDeleted: () -> Unit, onImport: () -> Unit, onExport: () -> Unit, onSettings: () -> Unit, onShowYears: (CategoryFilter) -> Unit,
) {
    val library = services.library
    val running by services.training.running.collectAsStateWithLifecycle()
    val isRestored by services.training.isRestored.collectAsStateWithLifecycle()
    val trained by services.trained.collectAsStateWithLifecycle()
    val templates by remember { library.dao.watchTemplates() }.collectAsStateWithLifecycle(null)
    val scope = rememberCoroutineScope()
    // Past midnight, tomorrow is today, and a planned workout's week may be over.
    var today by remember { mutableStateOf(LocalDate.now()) }
    LifecycleResumeEffect(Unit) {
        today = LocalDate.now()
        scope.launch { library.tidyUpTemplates() }
        onPauseOrDispose {}
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Workouts") },
                actions = {
                    // An import may change exercises under a workout being trained, and half of one is nothing to export.
                    BackupMenu(isEnabled = running == null, onImport, onExport)
                    IconButton(onSettings) { Icon(painterResource(R.drawable.ic_settings), contentDescription = "Settings") }
                },
            )
        },
        floatingActionButton = {
            if (running == null && isRestored) {
                ExtendedFloatingActionButton({ onTrain(services.training.startEmpty()) }) {
                    Icon(painterResource(R.drawable.ic_play), contentDescription = null)
                    Text("Start Workout", Modifier.padding(start = 8.dp))
                }
            }
        },
    ) { padding ->
        // Null while loading: not the time to say there is nothing.
        val (all, exercises) = trained?.let { it.workouts to it.exercises } ?: return@Scaffold
        val shelf = templates ?: return@Scaffold
        // The one being trained counts once it is finished.
        val list = remember(all, running?.workout?.workout?.id) { all.filter { it.workout.id != running?.workout?.workout?.id } }
        val months = remember(list) { list.groupBy { YearMonth.from(it.workout.date.atZone(ZoneId.systemDefault())) } }
        PullsToSync(services.sync, Modifier.padding(top = padding.calculateTopPadding())) { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
            item(key = "activity") { ActivityCards(list, exercises, services.settings.statistics, onShowYears) }
            item(key = "templates") { TemplateRow(library, shelf, today, onOpen, onEditTemplate, onNewTemplate, onPlan, onShowDeleted) }
            if (list.isEmpty()) {
                item(key = "none") {
                    Text(
                        "No workouts yet. Start your first one, or bring your backup from the iPhone with Backup above.", Modifier.padding(16.dp, 32.dp),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            months.forEach { (month, inMonth) ->
                item(key = month.toString()) {
                    Text(
                        month.format(DateTimeFormatter.ofPattern("LLLL yyyy")), Modifier.padding(16.dp, 16.dp, 16.dp, 4.dp),
                        style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
                    )
                }
                items(inMonth, key = { it.workout.id }) { workout ->
                    ListItem(
                        supportingContent = { Text(workout.summary()) },
                        trailingContent = { Text(workout.workout.date.dayText()) },
                        modifier = Modifier.clickable { onOpen(workout.workout.id) },
                    ) { Text(workout.workout.name.ifBlank { "Workout" }) }
                }
            }
        } }
    }
}

@Composable
private fun BackupMenu(isEnabled: Boolean, onImport: () -> Unit, onExport: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        TextButton({ isOpen = true }, enabled = isEnabled) { Text("Backup") }
        DropdownMenu(isOpen, { isOpen = false }) {
            DropdownMenuItem({ Text("Export Backup") }, { isOpen = false; onExport() })
            DropdownMenuItem({ Text("Import Backup") }, { isOpen = false; onImport() })
        }
    }
}
