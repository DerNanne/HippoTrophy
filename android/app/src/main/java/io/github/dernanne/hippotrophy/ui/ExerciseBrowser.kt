package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.ListItem
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.exerciseKey
import java.text.Collator

/** The exercises to look through, by name and by muscle. */
@Composable
fun ExerciseBrowser(library: Library, exercises: List<Exercise>?, modifier: Modifier = Modifier, onNew: ((String) -> Unit)? = null, onPick: ((Exercise) -> Unit)? = null) {
    var search by rememberSaveable { mutableStateOf("") }
    var muscle by rememberSaveable { mutableStateOf<MuscleGroup?>(null) }
    Column(modifier.fillMaxSize()) {
        OutlinedTextField(
            search, { search = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), placeholder = { Text("Search") }, singleLine = true,
        )
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(MuscleGroup.entries) { group -> FilterChip(muscle == group, { muscle = if (muscle == group) null else group }, { Text(group.name) }) }
        }
        val list = exercises ?: return@Column
        val found = remember(list, search, muscle) {
            list.filter { exercise -> search.exerciseKey in exercise.name.exerciseKey && (muscle == null || exercise.muscles.any { MuscleGroup.of(it) == muscle }) }
                .sortedWith(compareBy(Collator.getInstance()) { it.name })
        }
        val name = search.trim()
        LazyColumn(Modifier.fillMaxSize()) {
            if (onNew != null && name.isNotEmpty() && list.none { it.name.exerciseKey == name.exerciseKey }) {
                item { TextButton({ onNew(name) }, Modifier.padding(horizontal = 8.dp)) { Text("Add “$name” as Your Own Exercise") } }
            }
            if (found.isEmpty()) item { Text("No exercise found.", Modifier.padding(16.dp)) }
            items(found, key = { it.id }) { exercise ->
                ListItem(
                    supportingContent = { Text(exercise.details()) },
                    leadingContent = { ExercisePicture(library, exercise) },
                    modifier = if (onPick == null) Modifier else Modifier.clickable { onPick(exercise) },
                ) { Text(exercise.name) }
            }
        }
    }
}

/** The exercises over the workout, to add one. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExercisePicker(library: Library, exercises: List<Exercise>, onClose: () -> Unit, onNew: (String) -> Unit, onPick: (Exercise) -> Unit) {
    Scaffold(topBar = { TopAppBar(title = { Text("Add Exercise") }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        ExerciseBrowser(library, exercises, Modifier.padding(padding), onNew, onPick)
    }
}

private fun Exercise.details(): String {
    val muscles = muscles.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    return listOf(muscles.ifEmpty { category }, if (catalogKey == null) "User defined" else "").filter { it.isNotEmpty() }.joinToString(" · ")
}
