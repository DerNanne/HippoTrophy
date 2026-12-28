package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.Exercise

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExercisesScreen(library: Library, onOpen: (Exercise) -> Unit) {
    val exercises by remember { library.dao.watchExercises() }.collectAsStateWithLifecycle(null)
    Scaffold(topBar = { TopAppBar(title = { Text("Exercises") }) }) { padding -> ExerciseBrowser(library, exercises, Modifier.padding(padding), onPick = onOpen) }
}
