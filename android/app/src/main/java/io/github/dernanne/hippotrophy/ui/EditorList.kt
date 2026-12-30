package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.EditorRules
import io.github.dernanne.hippotrophy.training.Guide
import io.github.dernanne.hippotrophy.training.Running
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.addingSet
import io.github.dernanne.hippotrophy.training.canJoinSuperset
import io.github.dernanne.hippotrophy.training.copyingSet
import io.github.dernanne.hippotrophy.training.deletingEntry
import io.github.dernanne.hippotrophy.training.deletingSet
import io.github.dernanne.hippotrophy.training.firstSide
import io.github.dernanne.hippotrophy.training.groups
import io.github.dernanne.hippotrophy.training.identity
import io.github.dernanne.hippotrophy.training.lastTimeText
import io.github.dernanne.hippotrophy.training.pairing
import io.github.dernanne.hippotrophy.training.setsInOrder
import io.github.dernanne.hippotrophy.training.setsOfGroup
import io.github.dernanne.hippotrophy.training.withEntry
import java.time.LocalDate
import kotlinx.coroutines.launch

/** A line of the editor's list. Its key is how the list finds it again. */
private sealed class Line(val key: String) {
    data object Top : Line("top")
    data object Bottom : Line("bottom")

    sealed class InCard(key: String, val isFirst: Boolean) : Line(key)
    class Title(val entry: Entry, val letter: String?, isFirst: Boolean) : InCard("title-${entry.id}", isFirst)
    class Set(val entry: Entry, val set: LoggedSet, val label: String) : InCard(set.id, false)
    class AddSet(val group: List<Entry>) : InCard("add-${group.first().id}", false)
}

private fun WorkoutWithEntries.lines(): List<Line> = buildList {
    add(Line.Top)
    groups.forEach { group ->
        val isSuperset = group.size > 1
        fun letter(entry: Entry) = if (isSuperset) "AB".getOrElse(group.indexOf(entry)) { '?' }.toString() else null
        group.forEachIndexed { index, entry -> add(Line.Title(entry, letter(entry), index == 0)) }
        group.setsOfGroup.forEach { (entry, set) -> add(Line.Set(entry, set, "${letter(entry).orEmpty()}${set.number}${SetSide.of(set.side).short}")) }
        add(Line.AddSet(group))
    }
    add(Line.Bottom)
}

/** What takes the list's place for a while. */
internal class EditorPages(
    val addExercise: () -> Unit,
    /** The sets of an exercise and its partner, or with null the exercises. */
    val reorder: (Entry?) -> Unit,
    val showHistory: (Entry) -> Unit,
)

@Composable
internal fun EditorList(
    services: Services, model: EditorModel, shown: EditorModel.Content, rules: EditorRules, running: Running?, exercises: List<Exercise>,
    list: LazyListState, padding: PaddingValues, pages: EditorPages,
) {
    val workout = shown.workout
    val settings = rules.settings
    val clock = running?.clock
    // There is one clock at a time, and none in a workout logged afterwards.
    val offersClocks = settings.timesSets && running?.startedAt != null && clock == null
    val history by model.history.collectAsStateWithLifecycle()
    val gyms by model.gyms.collectAsStateWithLifecycle()
    val machines by model.machines.collectAsStateWithLifecycle()
    val standing by model.standing.collectAsStateWithLifecycle()
    val byId = remember(exercises) { exercises.associateBy { it.id } }
    val lines = remember(workout) { workout.lines() }
    val currentLines by rememberUpdatedState(lines)
    val current = remember(workout, rules.ticksSets, clock) { if (shown.isTraining && rules.ticksSets) clock?.setId ?: Guide.current(workout.setsInOrder)?.set?.id else null }
    val focus = LocalFocusManager.current
    val unit = LocalWeightUnit.current
    val scope = rememberCoroutineScope()
    var target by remember { mutableStateOf<FieldTarget?>(null) }
    var openEntry by rememberSaveable { mutableStateOf<String?>(null) }

    suspend fun scrollTo(setId: String) {
        val index = currentLines.indexOfFirst { it.key == setId }
        val isInView = list.layoutInfo.visibleItemsInfo.any { it.index == index && it.offset >= 0 && it.offset + it.size <= list.layoutInfo.viewportEndOffset }
        if (index >= 0 && !isInView) list.animateScrollToItem(index, -list.layoutInfo.viewportSize.height / 3)
    }
    LaunchedEffect(Unit) { services.training.nextSet.collect { if (shown.isTraining) scrollTo(it) } }

    /** Next on the keyboard: the set's next field, or from its last one the set is done and the next one's turn. */
    fun next(setId: String, key: String) {
        val order = workout.setsInOrder
        val set = order.find { it.set.id == setId }?.set ?: return
        val fields = set.typedFields
        fields.getOrNull(fields.indexOfFirst { it.key == key } + 1)?.let {
            target = FieldTarget(setId, it.key)
            return
        }
        // Done says when it is over, not the keyboard.
        if (setId == clock?.setId) return focus.clearFocus()
        if (shown.isTraining && rules.ticksSets && !set.done) services.training.finishSet(setId)
        val following = order.getOrNull(order.indexOfFirst { it.set.id == setId } + 1)?.set
        val field = following?.typedFields?.firstOrNull()
        // A rest takes the keyboard away; its end shows the next set.
        if (following == null || field == null || shown.isTraining && services.training.running.value?.rest?.setId == setId) return focus.clearFocus()
        scope.launch {
            scrollTo(following.id)
            target = FieldTarget(following.id, field.key)
        }
    }

    LazyColumn(
        Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding), list, contentPadding = PaddingValues(12.dp, 0.dp, 12.dp, 24.dp),
    ) {
        items(lines, key = { it.key }, contentType = { it::class }) { line ->
            when (line) {
                Line.Top -> EditorTop(workout, gyms, model)
                Line.Bottom -> EditorBottom(workout, model, pages.addExercise) { pages.reorder(null) }
                is Line.InCard -> {
                    val shape = MaterialTheme.shapes.large
                    val square = CornerSize(0.dp)
                    val top = if (line.isFirst) shape.topStart else square
                    val bottom = if (line is Line.AddSet) shape.bottomStart else square
                    if (line.isFirst) Spacer(Modifier.height(12.dp))
                    Column(
                        Modifier.fillMaxWidth().clip(shape.copy(top, top, bottom, bottom)).background(MaterialTheme.colorScheme.surfaceContainer)
                            .then(if (line is Line.Set && line.set.id == current) Modifier.background(MaterialTheme.colorScheme.primary.copy(alpha = 0.16f)) else Modifier)
                            .padding(horizontal = 12.dp),
                    ) {
                        when (line) {
                            is Line.Title -> EntryTitle(
                                line.entry, line.letter, showsTexts = settings.showTexts, machines.find { it.id == line.entry.machineId }?.name,
                                isCurrent = line.entry.sets.any { it.id == current },
                                lastTime = if (settings.showLastTime) history.last(line.entry.identity)?.lastTimeText(LocalDate.now(), unit) else null,
                            ) { openEntry = line.entry.id }
                            is Line.Set -> SetRow(
                                line.entry, line.set, line.label, byId[line.entry.exerciseId]?.tracksSets ?: true,
                                hasTick = rules.ticksSets && !workout.workout.isTemplate, line.set.id in running?.halfDone.orEmpty(),
                                target, onTargeted = { target = null },
                                SetActions(
                                    change = { change -> model.changeSet(line.set.id, change) },
                                    tick = { model.tick(line.set.id) },
                                    copy = { model.update { it.copyingSet(line.entry.id, line.set.id) } },
                                    delete = { model.update { it.deletingSet(line.set.id) } },
                                    next = { next(line.set.id, it) },
                                    start = { services.training.startClock(line.set.id) }.takeIf { offersClocks && !line.set.done && byId[line.entry.exerciseId]?.let(SetClock::times) == true },
                                ),
                                clock?.takeIf { it.setId == line.set.id },
                            )
                            is Line.AddSet -> AddSet(line.group, canAdd = { entry -> byId[entry.exerciseId]?.tracksSets ?: true || entry.sets.isEmpty() }) { entry, side ->
                                model.update { it.addingSet(entry.id, side, byId[entry.exerciseId]) }
                            }
                        }
                    }
                }
            }
        }
    }

    workout.entries.find { it.id == openEntry }?.let { entry ->
        ExerciseSheet(
            entry, byId[entry.exerciseId],
            MachinePick(machines.find { it.id == entry.machineId }, GymChoices.machines(workout.workout.gymId, machines, standing), gyms.find { it.id == workout.workout.gymId }?.name),
            partners = if (entry.canJoinSuperset()) workout.sortedEntries.filter { it.id != entry.id && it.canJoinSuperset() } else emptyList(),
            settings.rest, workout.workout.isTemplate,
            EntryActions(
                change = { change -> model.update { it.withEntry(entry.id, change) } },
                pickMachine = { model.pickMachine(entry.id, it?.id) },
                nameMachine = { model.pickMachineNamed(entry.id, it) },
                setRest = { model.setRest(entry.exerciseId, it) },
                reorderSets = { pages.reorder(entry) }.takeIf { workout.groups.find { group -> entry in group }.orEmpty().setsOfGroup.size > 1 },
                pairWith = { partner -> model.update { it.pairing(entry.id, partner.id, byId) } },
                showHistory = { pages.showHistory(entry) },
                delete = { model.update { it.deletingEntry(entry.id) } },
            ),
            onClose = { openEntry = null },
        )
    }
}

@Composable
private fun EntryTitle(entry: Entry, letter: String?, showsTexts: Boolean, machine: String?, isCurrent: Boolean, lastTime: String?, onOpen: () -> Unit) {
    Row(Modifier.clickable(onClickLabel = "Exercise Options", onClick = onOpen), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(vertical = 10.dp)) {
            Text(
                listOfNotNull(letter, entry.name).joinToString(" · "), style = MaterialTheme.typography.titleMedium,
                color = if (isCurrent) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
            )
            val quiet = MaterialTheme.colorScheme.onSurfaceVariant
            val details = listOfNotNull(entry.mode.shortTitle.takeIf { entry.mode != UnilateralMode.Bilateral }, machine).joinToString(" · ")
            listOfNotNull(details, entry.instructions.takeIf { showsTexts }, entry.notes.takeIf { showsTexts }, lastTime).filter { it.isNotBlank() }.forEach {
                Text(it, style = MaterialTheme.typography.bodySmall, color = quiet, maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
        }
        Icon(painterResource(R.drawable.ic_more), "Options for ${entry.name}", tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun AddSet(group: List<Entry>, canAdd: (Entry) -> Boolean, onAdd: (Entry, SetSide) -> Unit) {
    Row(Modifier.padding(bottom = 4.dp)) {
        group.filter(canAdd).forEachIndexed { index, entry ->
            val sides = if (entry.mode == UnilateralMode.PerSide) listOf(SetSide.Left, SetSide.Right) else listOf(entry.firstSide)
            sides.forEach { side ->
                TextButton({ onAdd(entry, side) }) {
                    Text("Add Set" + (if (side == SetSide.Both) "" else " ${side.name}") + if (group.size > 1) " ${"AB".getOrElse(index) { '?' }}" else "")
                }
            }
        }
    }
}
