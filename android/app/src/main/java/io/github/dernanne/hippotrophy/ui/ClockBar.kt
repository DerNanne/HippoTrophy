package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.TrainingQuestion
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

/** The clock of a set at the bottom of the workout, in place of a rest. Past the planned time it goes on. */
@Composable
fun SetClockBar(clock: SetClock, exercise: String, side: SetSide, training: Training, modifier: Modifier = Modifier) {
    val now = currentTime()
    Surface(
        modifier.fillMaxWidth().semantics { contentDescription = "Clock" }, color = MaterialTheme.colorScheme.tertiaryContainer, shape = MaterialTheme.shapes.large,
    ) {
        Column(Modifier.padding(16.dp, 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(if (clock.isPaused) "Paused" else "Training", style = MaterialTheme.typography.titleSmall)
                    val caption = listOf(exercise, if (side == SetSide.Both) "" else side.name).filter { it.isNotEmpty() }.joinToString(" · ")
                    Text(caption, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Text(DurationText.of(clock.shownSeconds(now)), style = MaterialTheme.typography.headlineMedium)
                clock.plannedSeconds?.let { Text(" of ${DurationText.of(it)}", style = MaterialTheme.typography.bodyLarge) }
            }
            ClockProgress(clock, now)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val padding = PaddingValues(horizontal = 4.dp)
                FilledTonalButton(if (clock.isPaused) training::resumeClock else training::pauseClock, Modifier.weight(1f), contentPadding = padding) {
                    Icon(painterResource(if (clock.isPaused) R.drawable.ic_play else R.drawable.ic_pause), if (clock.isPaused) "Resume Clock" else "Pause Clock")
                }
                FilledTonalButton(
                    training::cancelClock, Modifier.weight(1f).semantics { onClick("Stop the clock and leave the set as it was", null) }, contentPadding = padding,
                ) { Text("Cancel") }
                Button({ training.finishClock() }, Modifier.weight(1f).semantics { onClick("Tick the set off with the time on the clock", null) }, contentPadding = padding) { Text("Done") }
            }
        }
    }
}

/** How much of the planned time is trained; nothing without one. */
@Composable
private fun ClockProgress(clock: SetClock, now: Instant) {
    val planned = clock.plannedSeconds ?: return
    LinearProgressIndicator(
        { (clock.elapsedMillis(now) / 1000f / planned).coerceAtMost(1f) }, Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.tertiary, drawStopIndicator = {},
    )
}

/** The clock under the set it runs on. */
@Composable
fun InlineClock(clock: SetClock) {
    val now = currentTime()
    Row(Modifier.fillMaxWidth().padding(start = 32.dp, bottom = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Icon(painterResource(if (clock.isPaused) R.drawable.ic_pause else R.drawable.ic_timer), if (clock.isPaused) "Clock, paused" else "Clock", Modifier.size(18.dp), tint = MaterialTheme.colorScheme.tertiary)
        Text(
            DurationText.of(clock.shownSeconds(now)) + clock.plannedSeconds?.let { " of ${DurationText.of(it)}" }.orEmpty(),
            style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.tertiary,
        )
        Column(Modifier.weight(1f)) { ClockProgress(clock, now) }
    }
}

/** Says that a forgotten workout ended by itself, and takes it up again where that was too soon. */
@Composable
fun EndedWorkoutNotice(services: Services, onResumed: (String) -> Unit) {
    val last by services.training.lastFinished.collectAsStateWithLifecycle()
    val ended = last?.takeIf { it.automatically && !it.isNoticeClosed } ?: return
    val workout by remember(ended.workoutId) { services.library.dao.watchWorkout(ended.workoutId) }.collectAsStateWithLifecycle(null)
    val name = workout?.workout?.name ?: return
    val scope = rememberCoroutineScope()
    Card(Modifier.fillMaxWidth().padding(12.dp, 0.dp, 12.dp, 8.dp)) {
        Column(Modifier.padding(start = 16.dp, top = 12.dp, end = 8.dp)) {
            Text("${name.ifBlank { "Workout" }} Finished", style = MaterialTheme.typography.titleMedium)
            val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).format(ended.endedAt.atZone(ZoneId.systemDefault()))
            Detail("Nothing changed for two hours, so it ended with your last set at $time.")
            Row(Modifier.align(Alignment.End)) {
                TextButton(services.training::closeNotice) { Text("Close") }
                if (services.training.canResume(ended.workoutId)) TextButton({ scope.launch { if (services.resume(ended.workoutId)) onResumed(ended.workoutId) } }) { Text("Resume") }
            }
        }
    }
}

/** What the app asks by itself while a workout is being trained, over whatever is on screen. */
@Composable
fun TrainingQuestions(training: Training) {
    val question by training.question.collectAsStateWithLifecycle()
    val running by training.running.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val now = currentTime(1000)
    val clock = running?.clock
    // Only an answer closes them.
    val stays = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false)
    when (question) {
        null -> {}
        TrainingQuestion.StillGoing -> if (clock != null) AlertDialog(
            {}, properties = stays,
            title = { Text("${running?.found(clock.setId)?.entry?.name ?: "Exercise"}: Still Going?") }, text = { Text(clock.question(clock.shownSeconds(now))) },
            confirmButton = {
                Column(horizontalAlignment = Alignment.End) {
                    TextButton(training::keepGoing) { Text("Keep Going") }
                    TextButton({ training.finishClock() }) { Text("Done Now") }
                    TextButton({ training.pickTime(clock.setId) }) { Text("Set Time…") }
                }
            },
        )
        TrainingQuestion.HowLong -> if (clock != null) {
            val counted = clock.countedSeconds(now)
            DurationDialog("How Long Was It?", minOf(clock.plannedSeconds ?: counted, counted), onClose = { training.pickTime(null) }, limit = counted) { training.finishClock(it ?: 0) }
        }
        TrainingQuestion.StillTraining -> AlertDialog(
            {}, properties = stays, title = { Text("Still Training?") },
            text = { Text("Nothing has changed in your workout for an hour. Finish ends it with your last set; sets not done stay as planned.") },
            confirmButton = { TextButton(training::stillTraining) { Text("Still Training") } },
            dismissButton = { TextButton({ scope.launch { training.finishForgotten() } }) { Text("Finish Workout") } },
        )
    }
}
