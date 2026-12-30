package io.github.dernanne.hippotrophy.ui

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.data.delete
import io.github.dernanne.hippotrophy.data.rename
import io.github.dernanne.hippotrophy.data.setMachinePhoto
import io.github.dernanne.hippotrophy.data.setStanding
import io.github.dernanne.hippotrophy.data.uses
import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.NameOrder
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.photos.draft
import io.github.dernanne.hippotrophy.server.holdSync
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/**
 * A gym or a machine on its page. There is no Save: a tick and a photo are
 * stored right away, and the name when the page is left.
 */
class PlaceModel(private val services: Services, val kind: PlaceKind, private val id: String) : ViewModel() {
    data class Content(
        /** As it is stored. */
        val name: String,
        val typed: String,
        private val others: List<String>,
        /** Both by name. */
        val gyms: List<Gym>, val machines: List<Machine>,
        /** The machines standing in this gym, or the gyms this machine stands in. */
        val ticked: Set<String>,
        private val kind: PlaceKind,
    ) {
        /** The name it will have: a refused one is not it. */
        val title: String get() = GymChoices.newName(typed, others) ?: name
        val refusal: String? get() = GymChoices.refusal(typed, others, kind)?.let { "$it Left like this, it stays \"$name\"." }
    }

    sealed interface Asked {
        data class Delete(val name: String, val note: String) : Asked
        data class Message(val text: String) : Asked
    }

    init {
        viewModelScope.launch { holdSync(services.sync.edits) }
    }

    private val library get() = services.library

    /** Null until something is typed. */
    private val typed = MutableStateFlow<String?>(null)
    private val closed = MutableStateFlow(false)
    val isClosed: StateFlow<Boolean> = closed.asStateFlow()
    private val question = MutableStateFlow<Asked?>(null)
    val asked: StateFlow<Asked?> = question.asStateFlow()

    val content: StateFlow<Content?> = combine(library.dao.watchGyms(), library.dao.watchMachines(), library.dao.watchGymMachines(), typed, ::contentOf)
        // Deleted here, or by whatever else changes the store.
        .onEach { if (it == null) closed.value = true }
        .stateIn(viewModelScope, SharingStarted.Eagerly, null)

    private fun contentOf(gyms: List<Gym>, machines: List<Machine>, standing: List<GymMachine>, typed: String?): Content? {
        val names = if (kind == PlaceKind.Gym) gyms.associate { it.id to it.name } else machines.associate { it.id to it.name }
        val name = names[id] ?: return null
        val ticked = if (kind == PlaceKind.Gym) standing.filter { it.gymId == id }.map { it.machineId } else standing.filter { it.machineId == id }.map { it.gymId }
        return Content(
            name, typed ?: name, (names - id).values.toList(), gyms.sortedWith(compareBy(NameOrder()) { it.name }), machines.sortedWith(compareBy(NameOrder()) { it.name }),
            ticked.toSet(), kind,
        )
    }

    val photo: StateFlow<PhotoDraft?> = library.dao.watchPhoto(id).map { library.dao.photo(id)?.draft() }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    val picking = PhotoPicking(viewModelScope, ::setPhoto)

    fun type(name: String) {
        typed.value = name
    }

    /** Takes the typed name if it is one. */
    fun rename() = work { storeName() }

    fun leave() = work {
        storeName()
        closed.value = true
    }

    private suspend fun storeName() {
        typed.value?.let { library.rename(kind, id, it) }
    }

    fun toggle(other: String) {
        val isThere = other !in (content.value ?: return).ticked
        work { if (kind == PlaceKind.Gym) library.setStanding(other, id, isThere) else library.setStanding(id, other, isThere) }
    }

    fun setPhoto(photo: PhotoDraft?) = work { library.setMachinePhoto(id, photo) }

    fun ask() = work {
        // With what the workout being trained has by now.
        val uses = services.training.reaching { library.uses(kind, id) }
        content.value?.let { question.value = Asked.Delete(it.title, GymChoices.deletionNote(kind, uses)) }
    }

    fun dismiss() {
        question.value = null
    }

    fun delete() {
        dismiss()
        work { services.training.reaching { library.delete(kind, id) } }
    }

    private fun work(block: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e("Gyms", "Not stored.", e)
                question.value = Asked.Message("The change could not be saved.")
            }
        }
    }
}
