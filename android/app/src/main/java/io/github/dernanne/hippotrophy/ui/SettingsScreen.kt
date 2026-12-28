package io.github.dernanne.hippotrophy.ui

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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.training.RestSettings

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(settings: Settings, onBack: () -> Unit) {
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
