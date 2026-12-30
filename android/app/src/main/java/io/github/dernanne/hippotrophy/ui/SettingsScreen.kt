package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.server.ServerState
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import kotlinx.coroutines.flow.StateFlow

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(settings: Settings, server: StateFlow<ServerState>, onServer: () -> Unit, onBack: () -> Unit) {
    val connected by server.collectAsStateWithLifecycle()
    val statistics by settings.statistics.choices.collectAsStateWithLifecycle()
    val current by settings.editor.collectAsStateWithLifecycle()
    val unit by settings.weightUnit.collectAsStateWithLifecycle()
    Scaffold(topBar = { TopAppBar(title = { Text("Settings") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState())) {
            SettingsHeader("Display")
            SettingChoice { Pick("Weight Unit", WeightUnit.entries, unit, WeightUnit::title, settings::setWeightUnit) }
            EditorSettingsParts(current, showsTraining = true, showsTickOff = true, explains = true) { new -> settings.change { new } }
            SettingNote("Every workout starts with these. Editor Settings inside a workout changes them for that one alone.")
            SettingsHeader("Statistics")
            SettingChoice { Pick("Heat Map Figure", BodyFigure.entries, statistics.figure, BodyFigure::title) { figure -> settings.statistics.change { it.copy(figure = figure) } } }
            Toggle("Show Activity Graph", "Your last twelve months, above your workouts.", statistics.showsActivity) { isOn -> settings.statistics.change { it.copy(showsActivity = isOn) } }
            if (statistics.showsActivity) {
                Toggle("Show Weekdays", "Beside the graph.", statistics.showsWeekdays) { isOn -> settings.statistics.change { it.copy(showsWeekdays = isOn) } }
                Toggle("Show Legend", "What the shades stand for.", statistics.showsLegend) { isOn -> settings.statistics.change { it.copy(showsLegend = isOn) } }
            }
            SettingsHeader("Sync")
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
