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
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.exercises.ExerciseFilter
import io.github.dernanne.hippotrophy.exercises.MuscleFilter
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup

private val filterSaver = listSaver<ExerciseFilter, String>(
    save = { listOf(it.query, it.category?.title.orEmpty(), it.muscle?.stored.orEmpty(), "${it.onlyOwn}") },
    restore = { (query, category, muscle, onlyOwn) ->
        ExerciseFilter(query, CategoryFilter.all.find { it.title == category }, MuscleFilter.of(muscle), onlyOwn.toBoolean())
    },
)

/**
 * The exercises to look through, narrowed by name, muscle, category and to the
 * user's own. [onNew] is offered what was searched for as a new exercise's name;
 * [around] is what the list alone lies in.
 */
@Composable
fun ExerciseBrowser(
    library: Library, exercises: List<Exercise>?, modifier: Modifier = Modifier, muscle: MuscleFilter? = null, onMuscle: (MuscleFilter?) -> Unit = {},
    onNew: ((String) -> Unit)? = null, around: @Composable (list: @Composable () -> Unit) -> Unit = { it() }, trailing: (@Composable (Exercise) -> Unit)? = null, onPick: (Exercise) -> Unit,
) {
    var filter by rememberSaveable(stateSaver = filterSaver) { mutableStateOf(ExerciseFilter(muscle = muscle)) }
    fun narrow(muscle: MuscleFilter?) {
        filter = filter.copy(muscle = muscle)
        onMuscle(muscle)
    }
    Column(modifier.fillMaxSize()) {
        OutlinedTextField(
            filter.query, { filter = filter.copy(query = it) }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), placeholder = { Text("Search") }, singleLine = true,
        )
        val list = exercises ?: return@Column
        LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (filter.offersOnlyOwn(list)) item { FilterChip(filter.onlyOwn, { filter = filter.copy(onlyOwn = !filter.onlyOwn) }, { Text("My Exercises") }) }
            item {
                PickFrom(listOf<MuscleFilter?>(null) + MuscleFilter.all, { it?.title ?: "All Muscles" }, ::narrow) { open ->
                    FilterChip(filter.muscle != null, open, { Text("Muscle: ${filter.muscle?.title ?: "All"}") })
                }
            }
            items(filter.categories(list)) { category ->
                val isPicked = category == filter.category
                FilterChip(isPicked, { filter = filter.copy(category = if (isPicked) null else category) }, { Text(category.title) })
            }
        }
        val found = remember(list, filter) { filter.apply(list) }
        around { LazyColumn(Modifier.fillMaxSize()) {
            if (onNew != null) filter.newName(list)?.let { name ->
                item { TextButton({ onNew(name) }, Modifier.padding(horizontal = 8.dp)) { Text("Add “$name” as Your Own Exercise") } }
            }
            if (found.isEmpty()) item {
                Column(Modifier.padding(16.dp)) {
                    Text("No exercises found")
                    if (filter.isNarrowed) TextButton({ filter = ExerciseFilter(); onMuscle(null) }) { Text("Clear Filters") }
                }
            }
            items(found, key = { it.id }) { exercise -> ExerciseRow(library, exercise, trailing = trailing?.let { { it(exercise) } }) { onPick(exercise) } }
        } }
    }
}

@Composable
fun ExerciseRow(library: Library, exercise: Exercise, detail: String = exercise.details(), trailing: (@Composable () -> Unit)? = null, onClick: () -> Unit) = ListItem(
    supportingContent = { Text(detail) }, leadingContent = { ExercisePicture(library, exercise) }, trailingContent = trailing, modifier = Modifier.clickable(onClick = onClick),
) { Text(exercise.name) }

/** The exercises over another screen, to pick one of them. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExerciseChooser(title: String, library: Library, exercises: List<Exercise>, onClose: () -> Unit, onPick: (Exercise) -> Unit) {
    Scaffold(topBar = { TopAppBar(title = { Text(title) }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        ExerciseBrowser(library, exercises, Modifier.padding(padding), onPick = onPick)
    }
}

fun Exercise.details(): String {
    val muscles = muscles.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    // Weight and reps go without saying.
    val fields = if (isPlainSetsAndReps) "" else fieldText()
    return listOf(muscles.ifEmpty { category }, fields, if (catalogKey == null) "User defined" else "").filter { it.isNotEmpty() }.joinToString(" · ")
}

fun Exercise.fieldText(): String = fields.joinToString { it.label } + if (tracksSets) "" else ", no sets"
