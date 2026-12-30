package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup

/** An exercise of the catalog, shown and not edited: anything else is a copy. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CatalogExerciseScreen(library: Library, id: String, onShowHistory: (Exercise) -> Unit, onCopy: () -> Unit, onBack: () -> Unit) {
    val found by produceState<Exercise?>(null, id) { value = library.dao.exercises().find { it.id == id } }
    val exercise = found ?: return
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(exercise.name, maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = { BackButton(onBack) },
                actions = { HistoryButton(exercise) { onShowHistory(exercise) } },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), Arrangement.spacedBy(8.dp)) {
            ExercisePicture(library, exercise, Modifier.size(216.dp, 144.dp))
            fun names(raw: List<String>) = raw.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
            listOf(
                "Muscle Groups" to names(exercise.muscles), "Secondary" to names(exercise.secondaryMuscles), "Category" to exercise.category,
                "Logs" to exercise.fieldText(), "Sides" to if (exercise.tracksSets) exercise.sides.title else "", "Assistance" to if (exercise.offersAssistance) "Can be assisted" else "",
            ).filter { it.second.isNotEmpty() }.forEach { (title, text) ->
                Heading(title)
                Text(text)
            }
            OutlinedButton(onCopy, Modifier.fillMaxWidth().padding(top = 16.dp)) { Text("Copy to My Exercises") }
            Detail("This exercise comes with the app and stays as the catalog has it. To change it, make a copy of your own and use that instead.")
        }
    }
}

@Composable
fun HistoryButton(exercise: Exercise, onClick: () -> Unit) =
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_history), contentDescription = "History of ${exercise.name}") }
