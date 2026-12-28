package io.github.dernanne.hippotrophy.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.rest.RestNotifications
import io.github.dernanne.hippotrophy.training.Guide
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.PlannedDay
import io.github.dernanne.hippotrophy.training.RestSettings
import io.github.dernanne.hippotrophy.training.addingSet
import io.github.dernanne.hippotrophy.training.canJoinSuperset
import io.github.dernanne.hippotrophy.training.copyingSet
import io.github.dernanne.hippotrophy.training.deletingEntry
import io.github.dernanne.hippotrophy.training.deletingSet
import io.github.dernanne.hippotrophy.training.firstSide
import io.github.dernanne.hippotrophy.training.groups
import io.github.dernanne.hippotrophy.training.identity
import io.github.dernanne.hippotrophy.training.kindName
import io.github.dernanne.hippotrophy.training.lastTimeText
import io.github.dernanne.hippotrophy.training.movingGroup
import io.github.dernanne.hippotrophy.training.openSets
import io.github.dernanne.hippotrophy.training.pairing
import io.github.dernanne.hippotrophy.training.plannedDay
import io.github.dernanne.hippotrophy.training.plannedFor
import io.github.dernanne.hippotrophy.training.setsInOrder
import io.github.dernanne.hippotrophy.training.setsOfGroup
import io.github.dernanne.hippotrophy.training.withEntry
import io.github.dernanne.hippotrophy.training.withSet
import java.time.LocalDate
import java.time.ZoneId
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorScreen(
    services: Services, source: EditorSource, onClose: () -> Unit, onShowHistory: (Entry, excluding: String) -> Unit,
    model: EditorModel = viewModel(key = source.toString()) { EditorModel(services, source) },
) {
    val content by model.content.collectAsStateWithLifecycle()
    val isClosed by model.isClosed.collectAsStateWithLifecycle()
    val exercises by model.exercises.collectAsStateWithLifecycle()
    val running by services.training.running.collectAsStateWithLifecycle()
    var isPicking by rememberSaveable { mutableStateOf(false) }
    var asked by remember { mutableStateOf<Asked?>(null) }
    LaunchedEffect(isClosed) { if (isClosed) onClose() }

    val shown = content ?: return
    val list = rememberLazyListState()
    // The list stays where it was behind the picker.
    if (isPicking) {
        ExercisePicker(services, exercises, onClose = { isPicking = false }, onNew = { isPicking = false; model.addNew(it) }) {
            isPicking = false
            model.add(it)
        }
        return
    }
    val kind = shown.workout.workout.kindName
    fun leave() = if (shown.hasChanges) asked = Asked.LoseChanges else onClose()
    BackHandler(shown.hasChanges) { leave() }
    val rest = running?.rest?.takeIf { shown.isTraining }
    if (rest != null) AskForNotifications()

    Scaffold(
        Modifier.imePadding(),
        topBar = {
            TopAppBar(
                title = {
                    val startedAt = running?.startedAt?.takeIf { shown.isTraining }
                    Text(startedAt?.let { clockText(it, currentTime()) } ?: if (shown.isTraining) kind else if (shown.isNew) "New $kind" else "Edit $kind", maxLines = 1, overflow = TextOverflow.Ellipsis)
                },
                navigationIcon = { BackButton(::leave) },
                actions = {
                    if (shown.isTraining) {
                        StartRestMenu(services.training::startRest)
                        Button({ if (shown.workout.openSets.isEmpty()) model.finish(OpenSets.Keep) else asked = Asked.OpenSets }) { Text("Finish") }
                        DiscardMenu { asked = Asked.Discard }
                    } else {
                        TextButton(model::save, enabled = shown.isNew || shown.hasChanges) { Text("Save") }
                    }
                },
            )
        },
        bottomBar = { if (rest != null) RestBar(rest, services.training, Modifier.navigationBarsPadding().padding(12.dp, 4.dp)) },
    ) { padding ->
        EditorList(services, model, shown, exercises, list, running?.halfDone.orEmpty(), padding, onAddExercise = { isPicking = true }, onShowHistory = { onShowHistory(it, shown.workout.workout.id) })
    }

    when (asked) {
        null -> {}
        Asked.OpenSets -> OpenSetsDialog(shown.workout.openSets.size, onClose = { asked = null }) {
            asked = null
            model.finish(it)
        }
        Asked.Discard -> {
            val logged = shown.workout.entries.sumOf { it.loggedSetCount }
            Question(
                "Discard Workout?", if (logged > 0) "This deletes the workout with ${countText(logged, "logged set")}." else "This deletes the workout.",
                "Discard", onDismiss = { asked = null },
            ) {
                asked = null
                model.discard()
            }
        }
        Asked.LoseChanges -> Question("Discard Changes?", "What you changed in this ${kind.lowercase()} is lost.", "Discard", onDismiss = { asked = null }, onConfirm = onClose)
    }
}

private enum class Asked { OpenSets, Discard, LoseChanges }

@Composable
private fun EditorList(
    services: Services, model: EditorModel, shown: EditorModel.Content, exercises: List<Exercise>,
    list: LazyListState, halfDone: Set<String>, padding: PaddingValues, onAddExercise: () -> Unit,
    onShowHistory: (Entry) -> Unit,
) {
    val workout = shown.workout
    val settings by services.settings.editor.collectAsStateWithLifecycle()
    val history by model.history.collectAsStateWithLifecycle()
    val gyms by model.gyms.collectAsStateWithLifecycle()
    val machines by model.machines.collectAsStateWithLifecycle()
    val standing by model.standing.collectAsStateWithLifecycle()
    val byId = remember(exercises) { exercises.associateBy { it.id } }
    val lines = remember(workout) { workout.lines() }
    val currentLines by rememberUpdatedState(lines)
    val current = remember(workout) { if (shown.isTraining) Guide.current(workout.setsInOrder)?.set?.id else null }
    val focus = LocalFocusManager.current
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
        if (shown.isTraining && !set.done) services.training.finishSet(setId)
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
                Line.Top -> Top(workout, gyms, model)
                Line.Bottom -> Bottom(workout, model, onAddExercise)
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
                                line.entry, line.letter, machines.find { it.id == line.entry.machineId }?.name,
                                isCurrent = line.entry.sets.any { it.id == current },
                                lastTime = if (settings.showLastTime) history.last(line.entry.identity)?.lastTimeText(LocalDate.now()) else null,
                            ) { openEntry = line.entry.id }
                            is Line.Set -> SetRow(
                                line.entry, line.set, line.label, byId[line.entry.exerciseId]?.tracksSets ?: true,
                                hasTick = !workout.workout.isTemplate, line.set.id in halfDone,
                                target, onTargeted = { target = null },
                                SetActions(
                                    change = { change -> model.update { it.withSet(line.set.id, change) } },
                                    tick = { model.tick(line.set.id) },
                                    copy = { model.update { it.copyingSet(line.entry.id, line.set.id) } },
                                    delete = { model.update { it.deletingSet(line.set.id) } },
                                    next = { next(line.set.id, it) },
                                ),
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
                move = { by -> model.update { it.movingGroup(entry.id, by) } },
                pairWith = { partner -> model.update { it.pairing(entry.id, partner.id, byId) } },
                showHistory = { onShowHistory(entry) },
                delete = { model.update { it.deletingEntry(entry.id) } },
            ),
            onClose = { openEntry = null },
        )
    }
}

@Composable
private fun EntryTitle(entry: Entry, letter: String?, machine: String?, isCurrent: Boolean, lastTime: String?, onOpen: () -> Unit) {
    Row(Modifier.clickable(onClickLabel = "Exercise Options", onClick = onOpen), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(vertical = 10.dp)) {
            Text(
                listOfNotNull(letter, entry.name).joinToString(" · "), style = MaterialTheme.typography.titleMedium,
                color = if (isCurrent) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
            )
            val quiet = MaterialTheme.colorScheme.onSurfaceVariant
            val details = listOfNotNull(entry.mode.shortTitle.takeIf { entry.mode != UnilateralMode.Bilateral }, machine).joinToString(" · ")
            listOfNotNull(details, entry.instructions, entry.notes, lastTime).filter { it.isNotBlank() }.forEach {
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

@Composable
private fun Top(workout: WorkoutWithEntries, gyms: List<Gym>, model: EditorModel) {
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
private fun Bottom(workout: WorkoutWithEntries, model: EditorModel, onAddExercise: () -> Unit) {
    Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        FilledTonalButton(onAddExercise, Modifier.fillMaxWidth()) {
            Icon(painterResource(R.drawable.ic_add), contentDescription = null)
            Text("Add Exercise", Modifier.padding(start = 8.dp))
        }
        OutlinedTextField(
            workout.workout.notes, { notes -> model.update { it.copy(workout = it.workout.copy(notes = notes)) } }, Modifier.fillMaxWidth(),
            label = { Text("Notes") }, minLines = 3, maxLines = 10,
        )
    }
}

@Composable
private fun StartRestMenu(onStart: (Int) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_timer), "Start Rest") }
        DropdownMenu(isOpen, { isOpen = false }) {
            RestSettings.choices.filter { it > 0 }.forEach { seconds ->
                DropdownMenuItem({ Text(restText(seconds)) }, {
                    isOpen = false
                    onStart(seconds)
                })
            }
        }
    }
}

@Composable
private fun DiscardMenu(onDiscard: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
        DropdownMenu(isOpen, { isOpen = false }) {
            DropdownMenuItem({ Text("Discard Workout") }, {
                isOpen = false
                onDiscard()
            })
        }
    }
}

@Composable
private fun OpenSetsDialog(count: Int, onClose: () -> Unit, onChoose: (OpenSets) -> Unit) {
    AlertDialog(
        onClose,
        title = { Text("${countText(count, "Set")} Not Done") },
        text = { Text("Kept, they stay in the workout greyed out and count nowhere: a record of what was planned.") },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                TextButton({ onChoose(OpenSets.Keep) }) { Text("Keep as Not Done") }
                TextButton({ onChoose(OpenSets.MarkDone) }) { Text("Count as Done") }
                TextButton({ onChoose(OpenSets.Remove) }) { Text("Remove", color = MaterialTheme.colorScheme.error) }
                TextButton(onClose) { Text("Back to Workout") }
            }
        },
    )
}

/** With the first rest, as its end is what there is to notify of. Android asks no more than twice. */
@Composable
private fun AskForNotifications() {
    val context = LocalContext.current
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    var hasAsked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (hasAsked || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || RestNotifications.mayPost(context)) return@LaunchedEffect
        hasAsked = true
        request.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}
