package io.github.dernanne.hippotrophy.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.exercises.CatalogMove
import io.github.dernanne.hippotrophy.exercises.CatalogReview
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.server.HoldsSync
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Null until it is worked out. */
@Composable
fun catalogReview(exercises: List<Exercise>?, kept: Set<String>): State<CatalogReview?> = produceState(null, exercises, kept) {
    if (exercises != null) value = withContext(Dispatchers.Default) { CatalogReview(exercises, kept) }
}

/** The user's own exercises: which may be the catalog's, and which are to stay. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReviewScreen(services: Services, onOpen: (Exercise) -> Unit, onBack: () -> Unit) {
    val exercises by remember { services.library.dao.watchExercises() }.collectAsStateWithLifecycle(null)
    val kept by services.settings.keptOwnExercises.collectAsStateWithLifecycle()
    val review by catalogReview(exercises, kept)
    Scaffold(topBar = { TopAppBar(title = { Text("Review My Exercises") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        val shown = review ?: return@Scaffold
        if (shown.open.isEmpty() && shown.others.isEmpty() && shown.kept.isEmpty()) {
            return@Scaffold EmptyNote("Nothing to Review", "All your exercises are catalog exercises.", Modifier.padding(padding))
        }
        fun LazyListScope.part(title: String, exercises: List<Exercise>, note: String? = null) {
            if (exercises.isEmpty()) return
            item(title) {
                Column(Modifier.padding(horizontal = 16.dp)) {
                    Heading(title)
                    if (note != null) Detail(note)
                }
            }
            items(exercises, key = { it.id }) { ExerciseRow(services.library, it) { onOpen(it) } }
        }
        LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(bottom = 24.dp)) {
            part("Might Be in the Catalog", shown.open.map { it.exercise }, "A catalog exercise logs the same kinds of values.")
            part("Others", shown.others)
            part("Kept as Mine", shown.kept)
        }
    }
}

/** One of them: moved to the catalog, kept, or deleted if nothing was ever logged with it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReviewExerciseScreen(services: Services, id: String, onClose: () -> Unit) {
    HoldsSync(services.sync.edits)
    val exercises by remember { services.library.dao.watchExercises() }.collectAsStateWithLifecycle(null)
    val all = exercises ?: return
    val exercise = all.find { it.id == id }
    LaunchedEffect(exercise == null) { if (exercise == null) onClose() }
    if (exercise == null) return
    val kept by services.settings.keptOwnExercises.collectAsStateWithLifecycle()
    val targets by produceState<List<Exercise>?>(null, all) { value = withContext(Dispatchers.Default) { CatalogMove.targets(exercise, all) } }
    val logged by produceState<Int?>(null, all) { value = services.library.logged(id).count { !it.workout.isTemplate } }
    var isChoosing by rememberSaveable { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    var moving by remember { mutableStateOf<Exercise?>(null) }
    var hasFailed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val offered = targets ?: return
    val count = logged ?: return

    if (isChoosing) {
        BackHandler { isChoosing = false }
        ExerciseChooser("Move To", services.library, offered, onClose = { isChoosing = false }) { moving = it }
    } else {
        Scaffold(topBar = { TopAppBar(title = { Text(exercise.name, maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = { BackButton(onClose) }) }) { padding ->
            Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), Arrangement.spacedBy(8.dp)) {
                Detail("${exercise.fieldText()}\nLogged in ${countText(count, "workout")}")
                val suggested = remember(offered) { CatalogMove.suggestions(exercise, offered).take(3) }
                if (suggested.isNotEmpty()) {
                    Heading("Move to the Catalog")
                    suggested.forEach { target -> ExerciseRow(services.library, target) { moving = target } }
                    Detail("Its workouts move to the catalog exercise and keep every value; \"${exercise.name}\" is removed from My Exercises.")
                }
                if (offered.isEmpty()) Detail("No catalog exercise logs the same kinds of values.")
                else OutlinedButton({ isChoosing = true }) { Text("Another Catalog Exercise…") }
                val isKept = id in kept
                OutlinedButton({
                    if (isKept) services.settings.askAgain(id) else {
                        services.settings.keepOwn(setOf(id))
                        onClose()
                    }
                }) { Text(if (isKept) "Ask Again" else "Keep as Mine") }
                Detail("Kept, it stays one of My Exercises and is not brought up again." + if (count == 0) " Never logged, it can also go." else "")
                if (count == 0) TextButton({ isDeleting = true }) { Text("Delete Exercise", color = MaterialTheme.colorScheme.error) }
                if (hasFailed) Detail("It could not be moved, and nothing was changed.", color = MaterialTheme.colorScheme.error)
            }
        }
    }
    moving?.let { target ->
        val mapping = remember(exercise, target) { CatalogMove.mapping(exercise, target) } ?: return@let
        val text = listOfNotNull(ExerciseNaming.movedNote(count), CatalogMove.retitled(exercise, target, mapping)).joinToString("\n\n")
        Question("Move \"${exercise.name}\" to \"${target.name}\"?", text, "Move", onDismiss = { moving = null }) {
            moving = null
            isChoosing = false
            // Moved, it is no longer here, which closes the page.
            scope.launch { hasFailed = !services.merging(exercise, target, mapping) }
        }
    }
    if (isDeleting) Question("Delete \"${exercise.name}\"?", ExerciseNaming.deletionNote(count), "Delete", losesData = true, onDismiss = { isDeleting = false }) {
        isDeleting = false
        scope.launch { services.library.deleteExercise(id) }
    }
}
