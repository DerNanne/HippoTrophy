package io.github.dernanne.hippotrophy.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.data.gymNamed
import io.github.dernanne.hippotrophy.data.machineNamed
import io.github.dernanne.hippotrophy.data.setStanding
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.server.holdSync
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.marked
import io.github.dernanne.hippotrophy.training.plannedFor
import io.github.dernanne.hippotrophy.training.templateCopy
import io.github.dernanne.hippotrophy.training.templateName
import io.github.dernanne.hippotrophy.training.withEntry
import io.github.dernanne.hippotrophy.training.withSet
import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** What the editor opens. */
sealed interface EditorSource {
    /** The workout or template with this id. */
    data class Stored(val id: String) : EditorSource

    /** A template to be made: empty, or a copy of [from] for one day. */
    data class NewTemplate(val from: String?, val day: LocalDate?) : EditorSource
}

/**
 * The workout or template in the editor. The one being trained is stored as it
 * changes; anything else is a draft until Save.
 */
class EditorModel(private val services: Services, private val source: EditorSource) : ViewModel() {
    private val training get() = services.training

    data class Content(
        val workout: WorkoutWithEntries,
        val isTraining: Boolean,
        /** Whether Back would lose something. */
        val hasChanges: Boolean = false,
        /** A template not stored yet. */
        val isNew: Boolean = false,
    )

    private val shown = MutableStateFlow<Content?>(null)
    val content: StateFlow<Content?> = shown.asStateFlow()

    private val closed = MutableStateFlow(false)
    val isClosed: StateFlow<Boolean> = closed.asStateFlow()

    val exercises: StateFlow<List<Exercise>> =
        services.library.dao.watchExercises().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    val gyms = services.library.dao.watchGyms().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())
    val machines = services.library.dao.watchMachines().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    val standing = services.library.dao.watchGymMachines().stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    private val before = MutableStateFlow(History(emptyList()))
    val history: StateFlow<History> = before.asStateFlow()

    private var original: WorkoutWithEntries? = null

    init {
        viewModelScope.launch {
            holdSync(services.sync.edits)
            training.isRestored.first { it }
            val id = (source as? EditorSource.Stored)?.id
            before.value = services.library.history(excluding = id)
            if (id != null && training.running.value?.workout?.workout?.id == id) {
                training.running.map { it?.workout?.takeIf { workout -> workout.workout.id == id } }.collect { workout ->
                    if (workout == null) closed.value = true else shown.value = Content(workout, isTraining = true)
                }
            } else {
                original = when (source) {
                    is EditorSource.Stored -> services.library.dao.workout(source.id)
                    is EditorSource.NewTemplate -> newTemplate(source)
                }
                shown.value = original?.let { Content(it, isTraining = false, isNew = source is EditorSource.NewTemplate) }
                closed.value = original == null
            }
        }
    }

    private suspend fun newTemplate(source: EditorSource.NewTemplate): WorkoutWithEntries? {
        val now = Instant.now().truncatedTo(ChronoUnit.MILLIS)
        if (source.from == null) return WorkoutWithEntries(Workout(name = "", date = now, notes = "", isTemplate = true), emptyList())
        val template = services.library.dao.workout(source.from) ?: return null
        return template.templateCopy(template.workout.name, now).plannedFor(source.day)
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

    fun pickGym(id: String?) = update { it.copy(workout = it.workout.copy(gymId = id)) }

    /** The gym of this name, a new one if there is none. It stays, whatever becomes of the workout. */
    fun pickGymNamed(name: String) {
        viewModelScope.launch { services.library.gymNamed(name)?.let { pickGym(it.id) } }
    }

    /** One picked at a gym it was not in stands there from then on: it was just used there. */
    fun pickMachine(entryId: String, id: String?) {
        update { workout -> workout.withEntry(entryId) { it.copy(machineId = id) } }
        val gymId = shown.value?.workout?.workout?.gymId ?: return
        if (id != null) viewModelScope.launch { services.library.setStanding(id, gymId, true) }
    }

    fun pickMachineNamed(entryId: String, name: String) {
        viewModelScope.launch {
            val machine = services.library.machineNamed(name, shown.value?.workout?.workout?.gymId) ?: return@launch
            update { workout -> workout.withEntry(entryId) { it.copy(machineId = machine.id) } }
        }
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
        val (draft, _, _, isNew) = shown.value ?: return
        val name = draft.workout.name.let { if (draft.workout.isTemplate) templateName(it) else it.trim() }
        val workout = draft.copy(workout = draft.workout.copy(name = name, notes = draft.workout.notes.trim()))
        viewModelScope.launch {
            if (isNew) services.library.addTemplate(workout) else services.library.save(workout)
            closed.value = true
        }
    }
}
