package io.github.dernanne.hippotrophy.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.marked
import io.github.dernanne.hippotrophy.training.withSet
import java.time.Instant
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/**
 * The workout in the editor. The one being trained is stored as it changes;
 * one from the history is a draft until Save.
 */
class EditorModel(private val services: Services, private val id: String) : ViewModel() {
    private val training get() = services.training

    data class Content(
        val workout: WorkoutWithEntries,
        val isTraining: Boolean,
        /** Whether Back would lose something. */
        val hasChanges: Boolean = false,
    )

    private val shown = MutableStateFlow<Content?>(null)
    val content: StateFlow<Content?> = shown.asStateFlow()

    private val closed = MutableStateFlow(false)
    val isClosed: StateFlow<Boolean> = closed.asStateFlow()

    val exercises: StateFlow<List<Exercise>> =
        services.library.dao.watchExercises().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    val gyms = services.library.dao.watchGyms().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    val machines = services.library.dao.watchMachines().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    private val before = MutableStateFlow(History(emptyList()))
    val history: StateFlow<History> = before.asStateFlow()

    private var original: WorkoutWithEntries? = null

    init {
        viewModelScope.launch {
            training.isRestored.first { it }
            before.value = services.library.history(excluding = id)
            if (training.running.value?.workout?.workout?.id == id) {
                training.running.map { it?.workout?.takeIf { workout -> workout.workout.id == id } }.collect { workout ->
                    if (workout == null) closed.value = true else shown.value = Content(workout, isTraining = true)
                }
            } else {
                original = services.library.dao.workout(id)
                shown.value = original?.let { Content(it, isTraining = false) }
                closed.value = original == null
            }
        }
    }

    private val isTraining get() = shown.value?.isTraining == true

    fun update(change: (WorkoutWithEntries) -> WorkoutWithEntries) {
        if (isTraining) return training.update(change)
        val current = shown.value ?: return
        val changed = change(current.workout)
        shown.value = current.copy(workout = changed, hasChanges = changed != original)
    }

    fun setDate(date: Instant) = if (isTraining) training.setDate(date) else update { it.copy(workout = it.workout.copy(date = date)) }

    fun tick(setId: String) = if (isTraining) training.tick(setId) else update { workout -> workout.withSet(setId) { it.marked(!it.done, null) } }

    fun add(exercise: Exercise) {
        val settings = services.settings.editor.value
        update { it.adding(exercise, settings.effortScale, history.value, withSet = settings.startWithOneSet) }
    }

    fun addNew(name: String) {
        viewModelScope.launch { add(services.library.addExercise(name)) }
    }

    fun setRest(exerciseId: String, seconds: Int?) {
        viewModelScope.launch { services.library.dao.setRest(exerciseId, seconds) }
    }

    fun finish(open: OpenSets) {
        viewModelScope.launch { training.finish(open) }
    }

    fun discard() {
        viewModelScope.launch { training.discard() }
    }

    fun save() {
        val workout = shown.value?.workout ?: return
        viewModelScope.launch {
            services.library.save(workout.copy(workout = workout.workout.copy(name = workout.workout.name.trim(), notes = workout.workout.notes.trim())))
            closed.value = true
        }
    }
}
