package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.server.ServerState
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import io.github.dernanne.hippotrophy.training.RestSettings
import kotlinx.coroutines.flow.StateFlow

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(settings: Settings, server: StateFlow<ServerState>, onServer: () -> Unit, onBack: () -> Unit) {
    val connected by server.collectAsStateWithLifecycle()
    val statistics by settings.statistics.choices.collectAsStateWithLifecycle()
    val current by settings.editor.collectAsStateWithLifecycle()
    fun rest(change: (RestSettings) -> RestSettings) = settings.change { it.copy(rest = change(it.rest)) }
    Scaffold(topBar = { TopAppBar(title = { Text("Settings") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState())) {
            Header("Rest")
            Toggle("Rest Timer", "Starts when you tick a set off.", current.rest.isOn) { isOn -> rest { it.copy(isOn = isOn) } }
            if (current.rest.isOn) {
                Choice { Pick("After a Set", RestSettings.choices, current.rest.afterSet, ::restText) { seconds -> rest { it.copy(afterSet = seconds) } } }
                Choice { Pick("Between Sides", RestSettings.choices, current.rest.betweenSides, ::restText) { seconds -> rest { it.copy(betweenSides = seconds) } } }
            }
            Header("Sets")
            Choice { Pick("Rate Effort", EffortScale.entries, current.effortScale, EffortScale::title) { scale -> settings.change { it.copy(effortScale = scale) } } }
            Text(
                "For exercises you add from now on.", Modifier.padding(horizontal = 16.dp),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Toggle("Start with One Set", "A new exercise comes with its first set.", current.startWithOneSet) { isOn -> settings.change { it.copy(startWithOneSet = isOn) } }
            Toggle("Show Last Performance", "What you logged the time before.", current.showLastTime) { isOn -> settings.change { it.copy(showLastTime = isOn) } }
            Header("Statistics")
            Choice { Pick("Heat Map Figure", BodyFigure.entries, statistics.figure, BodyFigure::title) { figure -> settings.statistics.change { it.copy(figure = figure) } } }
            Toggle("Show Activity Graph", "Your last twelve months, above your workouts.", statistics.showsActivity) { isOn -> settings.statistics.change { it.copy(showsActivity = isOn) } }
            if (statistics.showsActivity) {
                Toggle("Show Weekdays", "Beside the graph.", statistics.showsWeekdays) { isOn -> settings.statistics.change { it.copy(showsWeekdays = isOn) } }
                Toggle("Show Legend", "What the shades stand for.", statistics.showsLegend) { isOn -> settings.statistics.change { it.copy(showsLegend = isOn) } }
            }
            Header("Sync")
            ListItem(
                supportingContent = {
                    Text(
                        when {
                            connected.waitsForUser -> "Is waiting for you."
                            connected.isOn -> connected.connection?.address?.text.orEmpty()
                            else -> "Keep this phone and your other devices the same, over a server of your own."
                        },
                        color = if (connected.waitsForUser) MaterialTheme.colorScheme.error else Color.Unspecified,
                    )
                },
                modifier = Modifier.clickable(onClick = onServer),
            ) { Text("Server") }
        }
    }
}

@Composable
private fun Header(text: String) =
    Text(text, Modifier.padding(16.dp, 16.dp, 16.dp, 4.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)

@Composable
private fun Choice(content: @Composable () -> Unit) = Column(Modifier.padding(horizontal = 16.dp)) { content() }

@Composable
private fun Toggle(title: String, text: String, isOn: Boolean, onChange: (Boolean) -> Unit) = ListItem(
    supportingContent = { Text(text) },
    trailingContent = { Switch(isOn, onCheckedChange = null) },
    modifier = Modifier.toggleable(isOn, role = Role.Switch, onValueChange = onChange),
) { Text(title) }
