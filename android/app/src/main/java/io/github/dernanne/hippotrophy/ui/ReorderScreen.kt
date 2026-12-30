package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.displayText
import io.github.dernanne.hippotrophy.training.groups
import io.github.dernanne.hippotrophy.training.setsOfGroup

/** Something to put in another place, and what tells it from the others. */
class ReorderRow(val id: String, val title: String, val detail: String? = null)

/** A row for each card: a superset moves as one. */
fun WorkoutWithEntries.exerciseRows(): List<ReorderRow> = groups.map { group -> ReorderRow(group.first().id, group.joinToString(" + ") { it.name }) }

/** The sets of the card an exercise is in. */
fun WorkoutWithEntries.setRows(entryId: String, unit: WeightUnit): List<ReorderRow> {
    val group = groups.find { group -> group.any { it.id == entryId } }.orEmpty()
    return group.setsOfGroup.map { (entry, set) ->
        val which = if (group.size > 1) entry.name else SetSide.of(set.side).takeIf { it != SetSide.Both }?.name
        val values = set.values.filter { !it.isEmpty }.joinToString(" · ") { it.displayText(unit) }
        ReorderRow(set.id, listOfNotNull(which, "Set ${set.number}").joinToString(" · "), values.ifEmpty { "Nothing logged" })
    }
}

/**
 * A list of its own to drag things into another order: a handle on every set
 * while logging would be easy to catch and take room. TalkBack moves a row
 * with its actions.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReorderScreen(title: String, rows: List<ReorderRow>, onOrder: (List<String>) -> Unit, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    val list = rememberLazyListState()
    val dragging = rememberDragOrder(list, rows.map { it.id }, onOrder)
    val byId = rows.associateBy { it.id }
    Scaffold(topBar = { TopAppBar(title = { Text(title) }, navigationIcon = { BackButton(onClose) }, actions = { TextButton(onClose) { Text("Done") } }) }) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding), list, contentPadding = PaddingValues(12.dp, 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            items(dragging.order.keys.mapNotNull(byId::get), key = { it.id }) { row ->
                val place = rows.indexOf(row)
                val actions = listOf("Move Up" to -1, "Move Down" to 1).filter { (_, by) -> place + by in rows.indices }
                    .map { (name, by) -> CustomAccessibilityAction(name) { dragging.step(row.id, by) } }
                Surface(
                    dragged(dragging, row.id, Orientation.Vertical).fillMaxWidth().semantics(mergeDescendants = true) { customActions = actions },
                    color = MaterialTheme.colorScheme.surfaceContainer, shape = MaterialTheme.shapes.medium,
                ) {
                    Row(Modifier.heightIn(min = 56.dp).padding(start = 16.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                            Text(row.title)
                            row.detail?.let { Detail(it) }
                        }
                        Icon(
                            painterResource(R.drawable.ic_drag), "Drag ${row.title}",
                            Modifier.dragHandle(dragging, row.id, Orientation.Vertical, afterHolding = false).padding(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}
