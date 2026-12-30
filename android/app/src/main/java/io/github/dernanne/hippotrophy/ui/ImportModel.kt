package io.github.dernanne.hippotrophy.ui

import android.content.ContentResolver
import android.net.Uri
import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.BackupReadException
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.exercises.FieldMerge
import io.github.dernanne.hippotrophy.exercises.mergedFields
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.server.Syncing
import io.github.dernanne.hippotrophy.server.holdSync
import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** An import from picking the file to what it did. */
class ImportModel(private val library: Library, private val sync: Syncing) : ViewModel() {
    sealed interface State {
        data object Pick : State
        data object Working : State
        data class Ready(
            val backup: BackupPackage,
            val plan: ImportPlan,
            val selection: ImportSelection = ImportSelection(),
            val decisions: ImportDecisions = ImportDecisions(),
        ) : State {
            /** What only the user can say, with the answers so far. */
            val questions by lazy { plan.questions(selection, decisions) }

            /** How many of them nothing is imported for yet. */
            val openQuestionCount by lazy { questions.count { !it.isSettledBy(decisions.answers[it.id]) } }

            /** Why a name given to an exercise of the file cannot be taken. */
            fun refusal(item: ImportPlan.Item): String? = decisions.renames[item.id]?.let { plan.refusal(it, item, decisions) }

            /** Where the fields go of one that is merged into [target]. */
            fun mapping(item: ImportPlan.Item, target: Exercise): FieldMapping = decisions.mappings[item.id] ?: FieldMapping.suggested(item.record.fields, target.fields)

            /** Why that does not hold up; null where it does, or where nothing is merged. */
            fun mappingProblem(item: ImportPlan.Item): String? {
                val target = (item.outcome as? ImportPlan.Outcome.Merge)?.local?.takeIf { item.id !in decisions.renames } ?: return null
                return (mergedFields(item.record.fields, target.fields, mapping(item, target)) as? FieldMerge.Problem)?.text
            }

            val canImport: Boolean
                get() = !selection.isEmpty && openQuestionCount == 0 && plan.openItems(selection).all { refusal(it) == null && mappingProblem(it) == null }
        }

        /** [failed] is worth another try; otherwise the import is through. */
        data class Done(val message: String, val failed: Boolean) : State
    }

    private val _state = MutableStateFlow<State>(State.Pick)
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        // What the import will do is worked out from what is here.
        viewModelScope.launch { holdSync(sync.edits) }
    }

    fun read(resolver: ContentResolver, uri: Uri) = read { resolver.openInputStream(uri) ?: throw IOException("No content.") }

    fun read(open: () -> InputStream) = work("The file could not be read.") {
        val backup = withContext(Dispatchers.IO) { open().use(BackupPackage::read) }
        if (backup.file.bringsNothing) State.Done("This backup does not contain anything to import.", failed = true)
        else {
            sync.edits.afterTheSync()
            State.Ready(backup, library.plan(backup))
        }
    }

    fun change(change: (State.Ready) -> State.Ready) = _state.update { if (it is State.Ready) change(it) else it }

    fun decide(change: (ImportDecisions) -> ImportDecisions) = change { it.copy(decisions = change(it.decisions)) }

    fun import() {
        val ready = (_state.value as? State.Ready)?.takeIf { it.canImport } ?: return
        work("The import failed, and nothing was changed.") {
            val summary = library.import(ready.backup, ready.plan, ready.decisions, ready.selection)
            sync.center.syncAfterChanges()
            State.Done(summary.message, failed = false)
        }
    }

    fun startOver() {
        _state.value = State.Pick
    }

    private fun work(failure: String, block: suspend () -> State) {
        _state.value = State.Working
        viewModelScope.launch {
            _state.value = try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: BackupReadException) {
                State.Done(e.message.orEmpty(), failed = true)
            } catch (e: Exception) {
                Log.e("Import", failure, e)
                State.Done(failure, failed = true)
            }
        }
    }
}
