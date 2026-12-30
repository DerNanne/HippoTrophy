package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.server.HoldsSync
import io.github.dernanne.hippotrophy.training.PlannedDay
import io.github.dernanne.hippotrophy.training.TemplateShelf
import io.github.dernanne.hippotrophy.training.Trash
import io.github.dernanne.hippotrophy.training.plannedDay
import io.github.dernanne.hippotrophy.training.templateCopy
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.launch

fun WorkoutWithEntries.exerciseLine(): String = sortedEntries.joinToString { it.name }.ifEmpty { "No exercises yet" }

/** What is asked before a template is changed from its card. */
private sealed interface AskedOf {
    val template: WorkoutWithEntries

    class Day(override val template: WorkoutWithEntries) : AskedOf
    class Name(override val template: WorkoutWithEntries) : AskedOf
    class Deletion(override val template: WorkoutWithEntries) : AskedOf
}

/** The templates side by side, planned workouts first and tinted, and a card to make a new one. */
@Composable
fun TemplateRow(
    library: Library, templates: List<WorkoutWithEntries>, today: LocalDate, onOpen: (String) -> Unit, onEdit: (String) -> Unit, onNew: () -> Unit,
    onPlan: (String, LocalDate) -> Unit, onShowDeleted: () -> Unit,
) {
    val shelf = remember(templates) { TemplateShelf(templates.map { it.workout }) }
    val byId = remember(templates) { templates.associateBy { it.workout.id } }
    val scope = rememberCoroutineScope()
    var asked by remember { mutableStateOf<AskedOf?>(null) }
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Text("Templates", Modifier.padding(vertical = 12.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
        if (shelf.deleted.isNotEmpty()) IconButton(onShowDeleted) { Icon(painterResource(R.drawable.ic_delete), "Recently Deleted", Modifier.size(20.dp)) }
    }
    // Room for the same lines at any text size.
    val height = with(LocalDensity.current) { 128.sp.toDp() }.coerceAtLeast(128.dp)
    val list = rememberLazyListState()
    val dragging = rememberDragOrder(list, shelf.kept.map { it.id }) { scope.launch { library.orderTemplates(it) } }
    // While one is dragged, the others make room.
    val shown = shelf.planned + dragging.order.keys.mapNotNull { id -> shelf.kept.find { it.id == id } }
    LazyRow(state = list, contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        items(shown, key = { it.id }) { template ->
            val content = byId.getValue(template.id)
            val place = shelf.kept.indexOf(template)
            // A planned workout stands by its day.
            val moves = if (place < 0) Modifier.animateItem() else {
                val actions = listOf("Move Left" to -1, "Move Right" to 1).filter { (_, by) -> place + by in shelf.kept.indices }
                    .map { (name, by) -> CustomAccessibilityAction(name) { dragging.step(template.id, by) } }
                dragged(dragging, template.id, Orientation.Horizontal).dragHandle(dragging, template.id, Orientation.Horizontal, afterHolding = true).semantics { customActions = actions }
            }
            TemplateCard(content, today, moves.size(172.dp, height), onOpen = { onOpen(template.id) }) { close ->
                @Composable
                fun Action(title: String, action: () -> Unit) = DropdownMenuItem({ Text(title) }, { close(); action() })
                Action("Edit") { onEdit(template.id) }
                Action("Plan Workout…") { asked = AskedOf.Day(content) }
                Action("Rename") { asked = AskedOf.Name(content) }
                Action("Duplicate") { scope.launch { library.addTemplate(content.templateCopy("${template.name} Copy", Instant.now()), after = template.id) } }
                Action("Delete") { asked = AskedOf.Deletion(content) }
            }
        }
        item(key = "new") {
            OutlinedCard(onNew, Modifier.size(120.dp, height)) {
                Column(Modifier.fillMaxSize().padding(8.dp), Arrangement.spacedBy(6.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                    Icon(painterResource(R.drawable.ic_add), contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                    Text("New Template", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
    val close = { asked = null }
    when (val now = asked) {
        null -> {}
        is AskedOf.Day -> PlanDialog(now.template.workout.name, today, close) { onPlan(now.template.workout.id, it) }
        is AskedOf.Name -> NameDialog(now.template.workout.name, close) { scope.launch { library.renameTemplate(now.template.workout.id, it) } }
        is AskedOf.Deletion -> DeleteTemplateQuestion(now.template.workout.name, close) { scope.launch { library.deleteTemplate(now.template.workout.id) } }
    }
}

@Composable
private fun TemplateCard(
    template: WorkoutWithEntries, today: LocalDate, modifier: Modifier, onOpen: () -> Unit, menu: @Composable (close: () -> Unit) -> Unit,
) {
    var isMenuOpen by remember { mutableStateOf(false) }
    val day = template.workout.plannedDay()
    val colors = MaterialTheme.colorScheme
    Box(modifier) {
        // A planned workout is temporary, and does not pass for a template kept for good.
        Card(
            onOpen, Modifier.fillMaxSize(),
            colors = CardDefaults.cardColors(containerColor = if (day == null) colors.surfaceContainerHigh else colors.primaryContainer),
            border = if (day == null) null else BorderStroke(1.dp, colors.primary),
        ) {
            Column(Modifier.fillMaxSize().padding(14.dp, 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    template.workout.name, Modifier.padding(end = 26.dp), style = MaterialTheme.typography.titleMedium,
                    maxLines = 2, overflow = TextOverflow.Ellipsis,
                )
                Text(template.exerciseLine(), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, overflow = TextOverflow.Ellipsis)
                if (day != null) DayBadge(day, today)
            }
        }
        Box(Modifier.align(Alignment.TopEnd)) {
            IconButton({ isMenuOpen = true }) { Icon(painterResource(R.drawable.ic_more), "Actions for ${template.workout.name}") }
            DropdownMenu(isMenuOpen, { isMenuOpen = false }) { menu { isMenuOpen = false } }
        }
    }
}

@Composable
fun DayBadge(day: LocalDate, today: LocalDate = LocalDate.now()) {
    val text = PlannedDay.label(day, today)
    Surface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.primary) {
        Text(text, Modifier.padding(8.dp, 2.dp).semantics { contentDescription = "Planned for $text" }, style = MaterialTheme.typography.labelMedium)
    }
}

@Composable
private fun PlanDialog(name: String, today: LocalDate, onClose: () -> Unit, onPick: (LocalDate) -> Unit) = DayDialog(
    today, onClose, onPick, earliest = today, confirm = "Next",
    text = "Makes a copy of “$name” for one day. The original stays as it is.",
)

@Composable
private fun NameDialog(name: String, onClose: () -> Unit, onPick: (String) -> Unit) {
    HoldsSync()
    var text by remember { mutableStateOf(name) }
    AlertDialog(
        onClose, title = { Text("Rename") }, text = { OutlinedTextField(text, { text = it }, label = { Text("Name") }, singleLine = true) },
        confirmButton = { TextButton({ onClose(); onPick(text.trim()) }, enabled = text.isNotBlank()) { Text("Rename") } },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    )
}

@Composable
fun DeleteTemplateQuestion(name: String, onClose: () -> Unit, onDelete: () -> Unit) =
    Question("Delete “$name”?", "You can restore it for ${Trash.DAYS} days. After that it is deleted for good.", "Delete", onClose) { onClose(); onDelete() }
