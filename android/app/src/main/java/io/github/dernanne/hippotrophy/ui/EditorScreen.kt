package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.kindName
import io.github.dernanne.hippotrophy.training.loggedSets
import io.github.dernanne.hippotrophy.training.openSets
import io.github.dernanne.hippotrophy.training.orderingGroups
import io.github.dernanne.hippotrophy.training.orderingSets
import java.time.Instant

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorScreen(
    services: Services, source: EditorSource, onClose: () -> Unit, onShowHistory: (Entry, excluding: String) -> Unit,
    model: EditorModel = viewModel(key = source.toString()) { EditorModel(services, source) },
) {
    val content by model.content.collectAsStateWithLifecycle()
    val isClosed by model.isClosed.collectAsStateWithLifecycle()
    val exercises by model.exercises.collectAsStateWithLifecycle()
    val rules by model.rules.collectAsStateWithLifecycle()
    val active by services.training.running.collectAsStateWithLifecycle()
    var isPicking by rememberSaveable { mutableStateOf(false) }
    var reordered by rememberSaveable { mutableStateOf<String?>(null) }
    var asked by remember { mutableStateOf<Asked?>(null) }
    LaunchedEffect(isClosed) { if (isClosed) onClose() }

    val shown = content ?: return
    val list = rememberLazyListState()
    val running = active?.takeIf { shown.isTraining }
    // The list stays where it was behind the pages that take its place.
    reordered?.let { what ->
        Reorder(shown.workout, what, model) { reordered = null }
        return
    }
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
    val rest = running?.rest
    val clock = running?.clock
    if (rest != null || clock != null) AskForNotifications()
    val openSets = running?.openSets(rules.defaults).orEmpty()
    fun finish() {
        val now = Instant.now()
        if (openSets.isEmpty()) model.finish(OpenSets.Keep, now) else asked = Asked.OpenSets(now)
    }

    Scaffold(
        Modifier.imePadding(),
        topBar = {
            TopAppBar(
                title = {
                    val startedAt = running?.startedAt
                    Text(startedAt?.let { clockText(it, currentTime()) } ?: if (shown.isTraining) kind else if (shown.isNew) "New $kind" else "Edit $kind", maxLines = 1, overflow = TextOverflow.Ellipsis)
                },
                navigationIcon = { BackButton(::leave) },
                actions = {
                    if (shown.isTraining) {
                        if (rules.settings.rest.isOn && clock == null) StartRestMenu(services.training::startRest)
                        Button(::finish) { Text("Finish") }
                    } else {
                        TextButton(model::save, enabled = shown.isNew || shown.hasChanges) { Text("Save") }
                    }
                    MoreMenu(onSettings = { asked = Asked.Settings }, onDiscard = if (shown.isTraining) ({ asked = Asked.Discard }) else null)
                },
            )
        },
        bottomBar = {
            val place = Modifier.navigationBarsPadding().padding(12.dp, 4.dp)
            // One at a time: a rest taken while a clock runs is seen once that is over.
            if (clock != null) running.found(clock.setId)?.let { (entry, set) -> SetClockBar(clock, entry.name, SetSide.of(set.side), services.training, place) }
            else if (rest != null) RestBar(rest, services.training, place)
        },
    ) { padding ->
        EditorList(
            services, model, shown, rules, running, exercises, list, padding,
            EditorPages(addExercise = { isPicking = true }, reorder = { reordered = it?.id ?: EXERCISES }, showHistory = { onShowHistory(it, shown.workout.workout.id) }),
        )
    }

    when (val now = asked) {
        null -> {}
        is Asked.OpenSets -> OpenSetsDialog(openSets.size, onClose = { asked = null }) {
            asked = null
            model.finish(it, now.at)
        }
        Asked.Settings -> EditorSettingsSheet(rules, shown.isTraining, shown.workout.workout.isTemplate, model::setOverrides) { asked = null }
        Asked.Discard -> {
            val logged = shown.workout.loggedSets(rules.ticksSets)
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

/** What [Reorder] is of when it is not the sets of an exercise. */
private const val EXERCISES = "exercises"

@Composable
private fun Reorder(workout: WorkoutWithEntries, what: String, model: EditorModel, onClose: () -> Unit) {
    if (what == EXERCISES) ReorderScreen("Reorder Exercises", workout.exerciseRows(), { order -> model.update { it.orderingGroups(order) } }, onClose)
    else ReorderScreen("Reorder Sets", workout.setRows(what, LocalWeightUnit.current), { order -> model.update { it.orderingSets(what, order) } }, onClose)
}

private sealed interface Asked {
    class OpenSets(val at: Instant) : Asked
    data object Settings : Asked
    data object Discard : Asked
    data object LoseChanges : Asked
}
