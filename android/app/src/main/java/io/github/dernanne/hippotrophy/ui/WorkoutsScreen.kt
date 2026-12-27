package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

fun Instant.dayText(): String = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).format(atZone(ZoneId.systemDefault()))

fun WorkoutWithEntries.summary(): String {
    val trained = entries.filter { it.loggedSetCount > 0 }
    return "${countText(trained.size, "exercise")} • ${countText(trained.sumOf { it.loggedSetCount }, "set")}"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkoutsScreen(library: Library, onOpen: (String) -> Unit, onImport: () -> Unit) {
    val workouts by remember { library.dao.watchWorkouts() }.collectAsStateWithLifecycle(null)
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Workouts") },
                actions = {
                    IconButton(onImport) { Icon(painterResource(R.drawable.ic_import), contentDescription = "Import Backup") }
                },
            )
        },
    ) { padding ->
        // Null while loading: not the time to say there is nothing.
        val list = workouts ?: return@Scaffold
        if (list.isEmpty()) {
            EmptyNote("No Workouts", "Export a backup on your iPhone and bring it here with the import button above.", Modifier.padding(padding))
            return@Scaffold
        }
        val months = remember(list) { list.groupBy { YearMonth.from(it.workout.date.atZone(ZoneId.systemDefault())) } }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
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
        }
    }
}
