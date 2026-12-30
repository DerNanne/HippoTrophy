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
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.kindName
import io.github.dernanne.hippotrophy.training.openSets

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
