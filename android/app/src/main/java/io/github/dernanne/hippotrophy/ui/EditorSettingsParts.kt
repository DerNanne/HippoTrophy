package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.training.EditorOverrides
import io.github.dernanne.hippotrophy.training.EditorRules
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.training.RestSettings
import io.github.dernanne.hippotrophy.training.TickOff

/** What one workout does otherwise than the others. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorSettingsSheet(rules: EditorRules, isTraining: Boolean, isTemplate: Boolean, onChange: (EditorOverrides) -> Unit, onClose: () -> Unit) {
    ModalBottomSheet(onClose, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Text("Editor Settings", Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleLarge)
            EditorSettingsParts(rules.chosen, showsTraining = isTraining, showsTickOff = !isTemplate, explains = false) { onChange(EditorOverrides.between(rules.defaults, it)) }
            SettingNote("For this workout only. The settings have what every workout starts with. Rate Effort is for exercises added from now on.")
            if (!rules.overrides.isEmpty) TextButton({ onChange(EditorOverrides()) }, Modifier.padding(horizontal = 4.dp)) { Text("Reset to Defaults") }
        }
    }
}

/**
 * The editor's settings in their groups, the same in the settings and in the
 * editor's own sheet. [showsTraining] is whether what only happens while
 * training is there too, [explains] whether each says in a line what it does.
 */
@Composable
fun EditorSettingsParts(settings: EditorSettings, showsTraining: Boolean, showsTickOff: Boolean, explains: Boolean, onChange: (EditorSettings) -> Unit) {
    @Composable
    fun Switched(title: String, text: String, isOn: Boolean, change: (Boolean) -> EditorSettings) = Toggle(title, text.takeIf { explains }, isOn) { onChange(change(it)) }
    fun rest(change: (RestSettings) -> RestSettings) = onChange(settings.copy(rest = change(settings.rest)))
    SettingsHeader("Exercises")
    Switched("Show Last Performance", "What you logged the time before.", settings.showLastTime) { settings.copy(showLastTime = it) }
    Switched("Show Instructions and Notes", "Off, the exercise's options still have them.", settings.showTexts) { settings.copy(showTexts = it) }
    SettingsHeader("Sets")
    Switched("Start with One Set", "A new exercise comes with its first set.", settings.startWithOneSet) { settings.copy(startWithOneSet = it) }
    if (showsTickOff) {
        SettingChoice { Pick("Tick Off Sets", TickOff.entries, settings.tickOff, { it.name }) { onChange(settings.copy(tickOff = it)) } }
        if (explains) SettingNote(settings.tickOff.explanation)
    }
    if (showsTraining) Switched("Time Cardio and Isometrics", "Adds a Start button to their sets.", settings.timesSets) { settings.copy(timesSets = it) }
    SettingChoice { Pick("Rate Effort", EffortScale.entries, settings.effortScale, EffortScale::title) { onChange(settings.copy(effortScale = it)) } }
    if (explains) SettingNote("Rate Effort is for exercises you add from now on.")
    // The rest goes by the ticks.
    if (!showsTraining || settings.tickOff == TickOff.Never) return
    SettingsHeader("Rest")
    Switched("Rest Timer", "Off, no exercise times a rest.", settings.rest.isOn) { settings.copy(rest = settings.rest.copy(isOn = it)) }
    if (settings.rest.isOn) {
        SettingChoice { Pick("Rest After a Set", RestSettings.choices, settings.rest.afterSet, ::restText) { seconds -> rest { it.copy(afterSet = seconds) } } }
        SettingChoice { Pick("Rest Between Sides", RestSettings.choices, settings.rest.betweenSides, ::restText) { seconds -> rest { it.copy(betweenSides = seconds) } } }
    }
}

@Composable
fun SettingsHeader(text: String) =
    Text(text, Modifier.padding(16.dp, 16.dp, 16.dp, 4.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)

@Composable
fun SettingChoice(content: @Composable () -> Unit) = Column(Modifier.padding(horizontal = 16.dp)) { content() }

@Composable
fun SettingNote(text: String) =
    Text(text, Modifier.fillMaxWidth().padding(16.dp, 4.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun Toggle(title: String, text: String?, isOn: Boolean, onChange: (Boolean) -> Unit) = ListItem(
    supportingContent = text?.let { { Text(it) } },
    trailingContent = { Switch(isOn, onCheckedChange = null) },
    modifier = Modifier.toggleable(isOn, role = Role.Switch, onValueChange = onChange),
) { Text(title) }
