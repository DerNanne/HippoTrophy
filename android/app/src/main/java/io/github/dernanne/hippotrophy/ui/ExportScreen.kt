package io.github.dernanne.hippotrophy.ui

import android.content.ContentResolver
import android.net.Uri
import android.text.format.Formatter
import android.util.Log
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.dernanne.hippotrophy.backup.ExportContents
import io.github.dernanne.hippotrophy.backup.ExportSelection
import io.github.dernanne.hippotrophy.data.Library
import java.io.IOException
import java.io.OutputStream
import java.time.LocalDate
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json

class ExportModel(private val library: Library) : ViewModel() {
    sealed interface State {
        data object Working : State
        class Pick(val contents: ExportContents) : State
        class Done(val message: String, val failed: Boolean) : State
    }

    private val _state = MutableStateFlow<State>(State.Working)
    val state: StateFlow<State> = _state.asStateFlow()

    init { startOver() }

    fun startOver() {
        viewModelScope.launch { _state.value = State.Pick(library.exportable()) }
    }

    fun write(selection: ExportSelection, resolver: ContentResolver, uri: Uri) =
        write(selection) { resolver.openOutputStream(uri, "wt") ?: throw IOException("No place to write to.") }

    fun write(selection: ExportSelection, open: () -> OutputStream) {
        _state.value = State.Working
        viewModelScope.launch {
            _state.value = try {
                val data = library.export(selection).let { withContext(Dispatchers.Default) { it.encoded() } }
                withContext(Dispatchers.IO) { open().use { it.write(data) } }
                State.Done("Backup saved.", failed = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e("Export", "The export failed.", e)
                State.Done("The export failed. Do not rely on the file: it may be empty or incomplete.", failed = true)
            }
        }
    }
}

private val selectionSaver = Saver<ExportSelection, String>({ Json.encodeToString(it) }, { Json.decodeFromString(it) })

/** Picks what goes into the file, and then where it goes. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExportScreen(library: Library, onClose: () -> Unit, model: ExportModel = viewModel { ExportModel(library) }) {
    val state by model.state.collectAsStateWithLifecycle()
    // Saved, as the system may end the app while the file's place is picked.
    var selection by rememberSaveable(stateSaver = selectionSaver) { mutableStateOf(ExportSelection()) }
    val resolver = LocalContext.current.contentResolver
    val asJson = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri -> uri?.let { model.write(selection, resolver, it) } }
    val asZip = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri -> uri?.let { model.write(selection, resolver, it) } }

    Scaffold(topBar = { TopAppBar(title = { Text("Export Backup") }, navigationIcon = { BackButton(onClose) }) }) { padding ->
        val modifier = Modifier.fillMaxSize().padding(padding)
        when (val current = state) {
            ExportModel.State.Working -> Column(modifier, Arrangement.Center, Alignment.CenterHorizontally) { CircularProgressIndicator(Modifier.size(48.dp)) }
            is ExportModel.State.Pick -> Contents(modifier, current.contents, selection, { selection = it }) { hasPhotos ->
                val name = "hippotrophy-backup-${LocalDate.now()}"
                if (hasPhotos) asZip.launch("$name.zip") else asJson.launch("$name.json")
            }
            is ExportModel.State.Done -> if (current.failed) Message(modifier, current.message, "Try Again", model::startOver) else Message(modifier, current.message, "Done", onClose)
        }
    }
}

@Composable
private fun Contents(modifier: Modifier, contents: ExportContents, selection: ExportSelection, onChange: (ExportSelection) -> Unit, onExport: (hasPhotos: Boolean) -> Unit) {
    // The exercises' only with the exercises; machines always go along.
    val photos = (if (selection.exercises) contents.exercisePhotos else emptyList()) + contents.machinePhotos
    val anyPhotos = contents.exercisePhotos.isNotEmpty() || contents.machinePhotos.isNotEmpty()
    Column(modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
        Part("My Exercises", "${contents.exercises}", selection.exercises) { onChange(selection.copy(exercises = it)) }
        if (anyPhotos) {
            Part("Photos", "${photos.size} · ${Formatter.formatShortFileSize(LocalContext.current, photos.sum())}", selection.photos, photos.isNotEmpty()) {
                onChange(selection.copy(photos = it))
            }
        }
        Part("Workouts", "${contents.workouts}", selection.workouts) { onChange(selection.copy(workouts = it)) }
        if (contents.measured > 0) {
            Part("Health Data", "${contents.measured}", selection.healthData, selection.workouts) { onChange(selection.copy(healthData = it)) }
        }
        Part("Templates", "${contents.templates}", selection.templates) { onChange(selection.copy(templates = it)) }
        listOfNotNull(
            "Everything you leave on lands in one file, which HippoTrophy reads on Android and on the iPhone.",
            ("Health Data is the heart rate and the calories measured in a workout. An average that stands in an exercise's Heart Rate field " +
                "belongs to the workout and is always in it.").takeIf { contents.measured > 0 },
            "With photos, the file is a ZIP. Without them it is much smaller, but an import brings no photos back.".takeIf { anyPhotos },
        ).forEach { Text(it, Modifier.padding(top = 8.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        Button({ onExport(selection.photos && photos.isNotEmpty()) }, Modifier.fillMaxWidth().padding(vertical = 16.dp), enabled = !selection.isEmpty) { Text("Export") }
    }
}
