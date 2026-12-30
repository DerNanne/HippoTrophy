package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.training.RestTimer
import io.github.dernanne.hippotrophy.training.Running
import io.github.dernanne.hippotrophy.training.Training
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.delay

/** The time, for as long as something counts by it. */
@Composable
fun currentTime(everyMillis: Long = 200): Instant {
    val now by produceState(Instant.now(), everyMillis) {
        while (true) {
            value = Instant.now()
            delay(everyMillis)
        }
    }
    return now
}

fun clockText(startedAt: Instant, now: Instant): String = DurationText.of(Duration.between(startedAt, now).seconds.coerceAtLeast(0).toInt())

private fun RestTimer.titleText() = if (isPaused) "Paused" else kind.title

/** The rest at the bottom of the workout. */
@Composable
fun RestBar(rest: RestTimer, training: Training, modifier: Modifier = Modifier) {
    val now = currentTime()
    Surface(modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.secondaryContainer, shape = MaterialTheme.shapes.large) {
        Column(Modifier.padding(16.dp, 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(rest.titleText(), style = MaterialTheme.typography.titleSmall)
                    if (rest.shownExercise.isNotEmpty()) {
                        Text(rest.shownExercise, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Text(DurationText.of(rest.shownSeconds(now)), style = MaterialTheme.typography.headlineMedium)
                Text(" / ${DurationText.of((rest.durationMillis / 1000).toInt())}", style = MaterialTheme.typography.bodyLarge)
            }
            LinearProgressIndicator(
                progress = { rest.fractionLeft(now).let { if (rest.countsUp) 1 - it else it } }, Modifier.fillMaxWidth(), drawStopIndicator = {},
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                val padding = PaddingValues(horizontal = 4.dp)
                if (rest.countsUp) {
                    Button(training::endRest, Modifier.weight(1f)) { Text("Ready") }
                    return@Row
                }
                FilledTonalButton({ training.adjustRest(-RestTimer.STEP) }, Modifier.weight(1f), contentPadding = padding) { Text("−15 s") }
                FilledTonalButton({ training.adjustRest(RestTimer.STEP) }, Modifier.weight(1f), contentPadding = padding) { Text("+15 s") }
                FilledTonalButton(if (rest.isPaused) training::resumeRest else training::pauseRest, Modifier.weight(0.7f), contentPadding = padding) {
                    Icon(painterResource(if (rest.isPaused) R.drawable.ic_play else R.drawable.ic_pause), if (rest.isPaused) "Resume Rest" else "Pause Rest")
                }
                Button(training::endRest, Modifier.weight(1f), contentPadding = padding) { Text("Skip") }
            }
        }
    }
}

/** The workout being trained, above the tabs while it is left. A tap goes back in. */
@Composable
fun RunningBanner(running: Running, onOpen: () -> Unit) {
    val now = currentTime()
    Surface(
        Modifier.fillMaxWidth().padding(12.dp, 0.dp, 12.dp, 8.dp).semantics { contentDescription = "Back to Workout" },
        color = MaterialTheme.colorScheme.primaryContainer, shape = MaterialTheme.shapes.large,
    ) {
        Row(Modifier.clickable(onClick = onOpen).padding(16.dp, 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_play), contentDescription = null)
            Column(Modifier.weight(1f)) {
                Text(running.workout.workout.name.ifBlank { "Workout" }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val clock = running.clock?.let { clock ->
                    "${running.found(clock.setId)?.entry?.name.orEmpty()}${if (clock.isPaused) " paused" else ""} · ${DurationText.of(clock.shownSeconds(now))}"
                }
                Text(
                    clock ?: running.rest?.let { "${it.titleText()} · ${DurationText.of(it.shownSeconds(now))}" } ?: "In progress", maxLines = 1, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
            running.startedAt?.let { Text(clockText(it, now), style = MaterialTheme.typography.titleLarge) }
        }
    }
}
