package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.statistics.MuscleHistory
import io.github.dernanne.hippotrophy.training.performance

private class ShownHistory(val weeks: List<MuscleHistory.Week>, val workouts: List<MuscleHistory.Trained>)

/** The sets a muscle got week by week, then every workout that trained it, the latest first. An exercise is one line, which leads to its own history. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MuscleHistoryScreen(services: Services, muscle: MuscleGroup, onShowHistory: (Entry) -> Unit, onBack: () -> Unit) {
    val trained by services.trained.collectAsStateWithLifecycle()
    val clock = rememberStatisticsClock()
    val history by calculated(trained, clock, muscle) {
        Read(trained?.let { all -> MuscleHistory(all.workouts, all.exercises, clock).let { ShownHistory(it.weeks(muscle), it.workouts(muscle)) } })
    }
    Scaffold(topBar = { TopAppBar(title = { Text(muscle.name) }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        val shown = history?.value ?: return@Scaffold
        if (shown.workouts.isEmpty()) {
            return@Scaffold EmptyNote("No History Yet", "Workouts with an exercise filed under ${muscle.name} show up here once they are saved.", Modifier.padding(padding))
        }
        LazyColumn(Modifier.padding(padding), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item(key = "weeks") {
                Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)) {
                    Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
                        Text("Sets per Week", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                        WeeklySetsChart(shown.weeks)
                        Footnote("The last twelve weeks, this one so far.")
                    }
                }
            }
            items(shown.workouts, key = { it.workout.id }) { TrainedCard(it, muscle, onShowHistory) }
        }
    }
}

@Composable
private fun TrainedCard(trained: MuscleHistory.Trained, muscle: MuscleGroup, onShowHistory: (Entry) -> Unit) = Card(Modifier.fillMaxWidth()) {
    Row(Modifier.fillMaxWidth().padding(16.dp, 12.dp, 16.dp, 4.dp), Arrangement.spacedBy(12.dp)) {
        val title = listOf(trained.workout.date.dayText(), trained.workout.name.trim()).filter { it.isNotEmpty() }.joinToString(" · ")
        Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleSmall)
        Text(trained.sets.text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    trained.entries.forEach { logged ->
        Row(
            Modifier.fillMaxWidth().clickable(onClickLabel = "Open the history of ${logged.entry.name}") { onShowHistory(logged.entry) }.padding(16.dp, 8.dp),
            Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(logged.entry.name)
                val performance = logged.entry.performance(LocalWeightUnit.current)
                val note = logged.entry.notes.trim()
                if (performance != null) Detail(performance) else if (note.isEmpty()) Detail("Nothing logged", color = MaterialTheme.colorScheme.outline)
                if (note.isNotEmpty()) Text(note, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, fontStyle = FontStyle.Italic)
                logged.others(muscle)?.let { Footnote(it) }
            }
            Icon(painterResource(R.drawable.ic_history), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Why the exercise is here: the other muscles it is for, and whether it only helps this one. */
private fun MuscleHistory.Logged.others(muscle: MuscleGroup): String? {
    val isSecondary = muscle !in targets.main
    val others = ((if (isSecondary) targets.main else targets.all) - muscle).joinToString(" · ") { it.name }
    return when {
        isSecondary -> if (others.isEmpty()) "Secondary here" else "Secondary here · mainly $others"
        else -> others.ifEmpty { null }?.let { "Also $it" }
    }
}
