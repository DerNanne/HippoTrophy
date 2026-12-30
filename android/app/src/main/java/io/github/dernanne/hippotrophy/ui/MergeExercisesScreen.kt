package io.github.dernanne.hippotrophy.ui

import android.util.Log
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.exercises.ExerciseMerge
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.server.holdSync
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Two exercises to be made one. */
class MergeModel(private val services: Services) : ViewModel() {
    data class Content(
        val exercises: List<Exercise> = emptyList(), val sourceId: String? = null, val targetId: String? = null, val picked: FieldMapping? = null,
        /** What is about to happen, to be confirmed. */
        val question: String? = null, val isMerging: Boolean = false, val hasFailed: Boolean = false, val isDone: Boolean = false,
    ) {
        val source: Exercise? = exercises.find { it.id == sourceId }
        val target: Exercise? = exercises.find { it.id == targetId }
        val mapping: FieldMapping? = picked ?: if (source == null || target == null) null else FieldMapping.suggested(source.fields, target.fields)
        val merge: ExerciseMerge? = if (source == null || target == null || mapping == null) null else ExerciseMerge(source.record(), target.record(), mapping)
        val canMerge: Boolean get() = merge != null && merge.problem == null && !isMerging
    }

    private val shown = MutableStateFlow(Content())
    val content: StateFlow<Content> = shown.asStateFlow()

    init {
        viewModelScope.launch {
            holdSync(services.sync.edits)
            services.library.dao.watchExercises().collect { exercises -> shown.update { if (it.isMerging) it else it.copy(exercises = exercises) } }
        }
    }

    fun pickSource(id: String) = shown.update { it.copy(sourceId = id, targetId = it.targetId.takeIf { target -> target != id }, picked = null) }

    fun pickTarget(id: String) = shown.update { it.copy(targetId = id, picked = null) }

    fun map(mapping: FieldMapping) = shown.update { it.copy(picked = mapping) }

    fun ask() {
        val source = shown.value.source ?: return
        viewModelScope.launch {
            val logged = services.training.reaching { services.library.logged(source.id) }.count { !it.workout.isTemplate }
            val photo = services.library.dao.photo(source.id)
            val target = shown.value.target ?: return@launch
            val losesPhoto = photo != null && (target.catalogKey != null || services.library.dao.photo(target.id) != null)
            val text = "\"${source.name}\" is removed from your list. ${ExerciseNaming.movedNote(logged)}" + if (losesPhoto) " ⚠️ Its photo is removed with it." else ""
            shown.update { it.copy(question = text) }
        }
    }

    fun dismiss() = shown.update { it.copy(question = null) }

    fun merge() {
        val (source, target, mapping) = shown.value.takeIf { it.canMerge }?.let { Triple(it.source!!, it.target!!, it.mapping!!) } ?: return
        shown.update { it.copy(question = null, isMerging = true, hasFailed = false) }
        viewModelScope.launch {
            val isDone = services.merging(source, target, mapping)
            shown.update { it.copy(isMerging = false, hasFailed = !isDone, isDone = isDone) }
        }
    }
}

/** False when it did not work, and nothing was changed. */
suspend fun Services.merging(source: Exercise, target: Exercise, mapping: FieldMapping): Boolean = try {
    training.reaching { library.mergeExercises(source.id, target.id, mapping) }
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    Log.e("Exercise", "Not merged.", e)
    false
}

private enum class Picking { Source, Target }

/** For two names that turned out to be one exercise. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MergeExercisesScreen(services: Services, onClose: () -> Unit, model: MergeModel = viewModel { MergeModel(services) }) {
    val content by model.content.collectAsStateWithLifecycle()
    var picking by rememberSaveable { mutableStateOf<Picking?>(null) }
    LaunchedEffect(content.isDone) { if (content.isDone) onClose() }
    val (source, target) = content.source to content.target
    picking?.let { which ->
        BackHandler { picking = null }
        val offered = if (which == Picking.Source) content.exercises.filter { it.catalogKey == null } else content.exercises.filter { it.id != content.sourceId }
        return ExerciseChooser(if (which == Picking.Source) "Merge" else "Into", services.library, offered, onClose = { picking = null }) {
            picking = null
            if (which == Picking.Source) model.pickSource(it.id) else model.pickTarget(it.id)
        }
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Merge Exercises") }, navigationIcon = { BackButton(onClose) },
                actions = { TextButton(model::ask, enabled = content.canMerge) { Text("Merge") } },
            )
        },
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), Arrangement.spacedBy(8.dp),
        ) {
            Heading("Merge")
            if (source == null) OutlinedButton({ picking = Picking.Source }) { Text("Choose an Exercise of Your Own") } else ExerciseRow(services.library, source) { picking = Picking.Source }
            Heading("Into")
            if (target == null) OutlinedButton({ picking = Picking.Target }) { Text("Choose an Exercise") } else ExerciseRow(services.library, target) { picking = Picking.Target }
            Detail(
                content.merge?.misfit ?: "The first exercise goes; everything ever logged with it moves to the second, which keeps its name, category and muscles.",
                color = if (content.merge?.misfit == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error,
            )
            val mapping = content.mapping
            if (source != null && target != null && mapping != null && content.merge?.misfit == null) {
                Heading("Fields of \"${source.name}\"")
                FieldMappingPart(source.fields, target, mapping, content.merge?.problem, model::map)
            }
            if (content.hasFailed) Detail("The exercises could not be merged, and nothing was changed.", color = MaterialTheme.colorScheme.error)
        }
    }
    content.question?.let { text -> Question("Merge \"${source?.name}\" into \"${target?.name}\"?", text, "Merge", onDismiss = model::dismiss, onConfirm = model::merge) }
}

/** Where each field goes of an exercise that is merged into [target], here or in an import. */
@Composable
fun FieldMappingPart(fields: List<Field>, target: Exercise, mapping: FieldMapping, problem: String?, onChange: (FieldMapping) -> Unit) {
    val isCatalogs = target.catalogKey != null
    fields.forEach { field ->
        // The catalog's fields are the catalog's: nothing comes along as a new one.
        fun name(there: Field?) = if (there != null) "Same as \"${there.label}\"" else if (isCatalogs) "Choose…" else "New field on \"${target.name}\""
        val same = target.fields.filter { it.type == field.type }
        Text("${field.label} · ${FieldType.of(field.type)?.displayName ?: field.type}")
        PickFrom(if (isCatalogs) same else listOf(null) + same, ::name, { onChange(mapping.with(field.key, it?.key)) }) { open ->
            OutlinedButton(open) { Text(name(same.find { it.key == mapping.destinations[field.key] })) }
        }
    }
    if (problem != null) Detail(problem, color = MaterialTheme.colorScheme.error)
    if (!isCatalogs) {
        Detail("Each field either means the same as a field of \"${target.name}\" — then its values go there — or comes along as a new field. Nothing is dropped.")
    }
}
