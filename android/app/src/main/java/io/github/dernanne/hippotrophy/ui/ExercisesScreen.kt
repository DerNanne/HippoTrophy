package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.exerciseKey
import java.text.Collator

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExercisesScreen(library: Library) {
    val exercises by remember { library.dao.watchExercises() }.collectAsStateWithLifecycle(null)
    var search by rememberSaveable { mutableStateOf("") }
    Scaffold(topBar = { TopAppBar(title = { Text("Exercises") }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            OutlinedTextField(
                search, { search = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), placeholder = { Text("Search") }, singleLine = true,
            )
            val list = exercises ?: return@Column
            val found = remember(list, search) {
                list.filter { search.exerciseKey in it.name.exerciseKey }.sortedWith(compareBy(Collator.getInstance()) { it.name })
            }
            if (found.isEmpty() && search.isNotBlank()) EmptyNote("No Results", "No exercise is called “${search.trim()}”.")
            LazyColumn(Modifier.fillMaxSize()) {
                items(found, key = { it.id }) { exercise ->
                    ListItem(
                        supportingContent = { Text(exercise.details()) },
                        leadingContent = { ExercisePicture(library, exercise) },
                    ) { Text(exercise.name) }
                }
            }
        }
    }
}

private fun Exercise.details(): String {
    val muscles = muscles.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    return listOf(muscles.ifEmpty { category }, if (catalogKey == null) "User defined" else "").filter { it.isNotEmpty() }.joinToString(" · ")
}
