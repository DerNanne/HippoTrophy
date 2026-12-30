package io.github.dernanne.hippotrophy.ui

import android.os.Bundle
import android.util.Log
import androidx.core.os.bundleOf
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.ExerciseLogKind
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.exercises.FieldChangeImpact
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.photos.PhotoEdit
import io.github.dernanne.hippotrophy.photos.draft
import io.github.dernanne.hippotrophy.server.holdSync
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

/** What the exercise editor opens. */
sealed interface ExerciseSource {
    data object New : ExerciseSource

    /** One of the user's own. */
    data class Stored(val id: String) : ExerciseSource

    /** A new one that starts out as this one. */
    data class Copy(val id: String) : ExerciseSource
}

/** An exercise of the user's own in the editor. Nothing is stored before Save. */
class ExerciseEditorModel(private val services: Services, private val source: ExerciseSource, private val saved: SavedStateHandle) : ViewModel() {
    data class Content(
        val draft: ExerciseDraft,
        private val opened: ExerciseDraft,
        val photo: PhotoDraft?,
        private val openedPhoto: PhotoDraft?,
        /** Null for a new one. */
        val exercise: Exercise?,
        /** The workouts and templates it is in. */
        val logged: List<WorkoutWithEntries>,
        val exercises: List<Exercise>,
        /** How many workouts were logged with it, or under its name. */
        val trained: Int,
        val asked: Asked? = null,
        val isSaving: Boolean = false,
    ) {
        val hasChanges: Boolean get() = draft != opened || photo != openedPhoto

        /** What Save does to the stored photo. */
        val photoEdit: PhotoEdit get() = PhotoEdit.between(openedPhoto, photo)
        val impact: FieldChangeImpact? by lazy { exercise?.let { FieldChangeImpact(it, draft, logged) } }
        val renameNote: String? get() = exercise?.let { ExerciseNaming.renameNote(it, draft.name, logged) }
        val isCatalogName: Boolean get() = ExerciseNaming.isCatalogs(draft.name, exercises)
    }

    sealed interface Asked {
        data class Message(val text: String) : Asked
        data object NoMuscles : Asked
        data object Apply : Asked
        data object Delete : Asked
        data object LoseChanges : Asked
    }

    sealed interface End {
        data class Saved(val exercise: Exercise) : End
        data object Gone : End
    }

    private val shown = MutableStateFlow<Content?>(null)
    val content: StateFlow<Content?> = shown.asStateFlow()

    private val ended = MutableStateFlow<End?>(null)
    val end: StateFlow<End?> = ended.asStateFlow()

    val picking = PhotoPicking(viewModelScope, ::setPhoto)

    init {
        // The camera may need the memory: what was typed outlives the app being closed behind it.
        saved.setSavedStateProvider(DRAFT) { bundleOf(DRAFT to shown.value?.draft?.let { Json.encodeToString(it) }) }
        viewModelScope.launch {
            holdSync(services.sync.edits)
            val library = services.library
            val exercises = library.dao.exercises()
            fun find(id: String) = exercises.find { it.id == id }
            when (source) {
                ExerciseSource.New -> open(ExerciseDraft.new(), exercises)
                is ExerciseSource.Copy -> find(source.id)?.let { open(ExerciseDraft.copying(it), exercises) } ?: run { ended.value = End.Gone }
                is ExerciseSource.Stored -> {
                    val exercise = find(source.id) ?: return@launch run { ended.value = End.Gone }
                    // With what the workout being trained has by now.
                    val logged = services.training.reaching { library.logged(exercise.id) }
                    val trained = library.history(excluding = null).of(exercise.identity).distinctBy { it.workout.id }.size
                    val draft = ExerciseDraft.of(exercise)
                    val photo = library.dao.photo(exercise.id)?.draft()
                    shown.value = Content(leftBehind() ?: draft, draft, photo, photo, exercise, logged, exercises, trained)
                }
            }
        }
    }

    private fun open(draft: ExerciseDraft, exercises: List<Exercise>) {
        shown.value = Content(leftBehind() ?: draft, draft, null, null, null, emptyList(), exercises, 0)
    }

    /** The draft of the editor that was open when Android closed the app. */
    private fun leftBehind(): ExerciseDraft? = saved.get<Bundle>(DRAFT)?.getString(DRAFT)?.let { Json.decodeFromString(it) }

    private fun set(change: (Content) -> Content) {
        shown.value = shown.value?.let(change)
    }

    fun update(change: (ExerciseDraft) -> ExerciseDraft) = set { if (it.isSaving) it else it.copy(draft = change(it.draft)) }

    fun setPhoto(photo: PhotoDraft?) = set { if (it.isSaving) it else it.copy(photo = photo) }

    fun ask(asked: Asked?) = set { it.copy(asked = asked) }

    fun pick(kind: ExerciseLogKind) {
        val picked = shown.value?.draft?.picking(kind)
        if (picked != null) update { picked }
        else ask(Asked.Message("Weight & Reps needs two fields of its own, and an exercise has room for ${Exercise.MAX_FIELDS}. Remove one first."))
    }

    fun save() {
        val content = shown.value?.takeIf { it.draft.canSave } ?: return
        val draft = content.draft
        when {
            !ExerciseNaming.isFree(draft.name, content.exercises, except = content.exercise?.id) -> ask(Asked.Message(taken(draft)))
            draft.muscles.isMissing(draft.category) -> ask(Asked.NoMuscles)
            else -> confirm()
        }
    }

    private fun taken(draft: ExerciseDraft) = "An exercise named \"${draft.name.trim()}\" already exists."

    /** Only what reaches into the workouts is asked about once more. */
    fun confirm() {
        if (shown.value?.impact?.lines.isNullOrEmpty()) store() else ask(Asked.Apply)
    }

    fun store() = work("The exercise could not be saved, and nothing was changed.") { content ->
        val saved = if (content.exercise == null) services.library.saveExercise(content.draft, null, content.photoEdit)
        else services.training.reaching { services.library.saveExercise(content.draft, content.exercise.id, content.photoEdit) }
        if (saved == null) ask(Asked.Message(taken(content.draft))) else ended.value = End.Saved(saved)
    }

    fun delete() = work("The exercise could not be deleted.") { content ->
        content.exercise?.let { services.library.deleteExercise(it.id) }
        ended.value = End.Gone
    }

    private fun work(failure: String, block: suspend (Content) -> Unit) {
        val content = shown.value?.takeIf { !it.isSaving } ?: return
        shown.value = content.copy(asked = null, isSaving = true)
        viewModelScope.launch {
            try {
                block(content)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e("Exercise", failure, e)
                ask(Asked.Message(failure))
            }
            set { it.copy(isSaving = false) }
        }
    }

    private companion object {
        const val DRAFT = "draft"
    }
}
