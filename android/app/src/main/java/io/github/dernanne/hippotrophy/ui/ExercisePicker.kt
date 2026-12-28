package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.Exercise

/** The exercises over the workout, to add one: there already, made of a name alone, or set up in the editor first. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExercisePicker(services: Services, exercises: List<Exercise>, onClose: () -> Unit, onNew: (String) -> Unit, onPick: (Exercise) -> Unit) {
    var isMaking by rememberSaveable { mutableStateOf(false) }
    if (isMaking) return ExerciseEditorScreen(services, ExerciseSource.New, onClose = { isMaking = false }, onSaved = onPick)
    BackHandler(onBack = onClose)
    val muscle = remember { services.settings.pickerMuscle }
    Scaffold(
        topBar = {
            TopAppBar(title = { Text("Add Exercise") }, navigationIcon = { BackButton(onClose) }, actions = { TextButton({ isMaking = true }) { Text("New Exercise") } })
        },
    ) { padding ->
        ExerciseBrowser(services.library, exercises, Modifier.padding(padding), muscle, { services.settings.pickerMuscle = it }, onNew, onPick = onPick)
    }
}
