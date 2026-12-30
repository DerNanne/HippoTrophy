package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.training.TemplateShelf
import io.github.dernanne.hippotrophy.training.Trash
import io.github.dernanne.hippotrophy.training.plannedDay
import java.time.LocalDate
import kotlinx.coroutines.launch

/** The deleted templates, to be restored or deleted for good. Only what cannot be taken back asks first. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecentlyDeletedScreen(library: Library, onBack: () -> Unit) {
    val templates by remember { library.dao.watchTemplates() }.collectAsStateWithLifecycle(null)
    val scope = rememberCoroutineScope()
    var asked by remember { mutableStateOf<Set<String>>(emptySet()) }
    val all = templates.orEmpty()
    val deleted = remember(templates) { TemplateShelf(all.map { it.workout }).deleted }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Recently Deleted") }, navigationIcon = { BackButton(onBack) },
                actions = { TextButton({ asked = deleted.map { it.id }.toSet() }, enabled = deleted.isNotEmpty()) { Text("Delete All") } },
            )
        },
    ) { padding ->
        if (templates == null) return@Scaffold
        if (deleted.isEmpty()) return@Scaffold EmptyNote("No Deleted Templates", "Templates you delete stay here for ${Trash.DAYS} days.", Modifier.padding(padding))
        LazyColumn(Modifier.padding(padding)) {
            items(deleted, key = { it.id }) { template ->
                val days = Trash.daysLeft(template.deletedAt!!, LocalDate.now())
                ListItem(
                    supportingContent = {
                        Column {
                            template.plannedDay()?.let { DayBadge(it) }
                            Text(all.first { it.workout.id == template.id }.exerciseLine(), maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text("${countText(days, "day")} left")
                            Row {
                                TextButton({ scope.launch { library.restoreTemplate(template.id) } }) { Text("Restore") }
                                TextButton({ asked = setOf(template.id) }) { Text("Delete Now", color = MaterialTheme.colorScheme.error) }
                            }
                        }
                    },
                ) { Text(template.name) }
            }
            item {
                Text(
                    "Deleted templates stay here for ${Trash.DAYS} days. After that they are deleted for good.", Modifier.padding(16.dp),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
    // Restored meanwhile by a sync that was under way, it is not asked about any more.
    val toDelete = deleted.filter { it.id in asked }
    LaunchedEffect(toDelete.isEmpty()) { if (toDelete.isEmpty()) asked = emptySet() }
    if (toDelete.isNotEmpty()) {
        val what = toDelete.singleOrNull()?.let { "“${it.name}”" } ?: countText(toDelete.size, "template")
        Question("Delete $what for good?", "This cannot be undone. Workouts started from it stay as they are.", "Delete", { asked = emptySet() }) {
            val ids = toDelete.map { it.id }.toSet()
            asked = emptySet()
            scope.launch { library.deleteForGood(ids) }
        }
    }
}
