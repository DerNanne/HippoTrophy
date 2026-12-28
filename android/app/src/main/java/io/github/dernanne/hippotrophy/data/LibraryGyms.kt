package io.github.dernanne.hippotrophy.data

import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.photos.PhotoEdit
import io.github.dernanne.hippotrophy.photos.PhotoFraming
import io.github.dernanne.hippotrophy.photos.draft

// The gyms, the machines and the photos: what changes them. A deletion reaches
// into the workouts, so it goes through `Training.reaching`.

/** Null when the name is empty or taken. */
suspend fun Library.addGym(name: String): Gym? = change { newGym(name) }

/** The gym of a name typed in a workout: a new one, or the one that has it already. Null for no name. */
suspend fun Library.gymNamed(name: String): Gym? = change { newGym(name) ?: dao.gyms().find { it.name.exerciseKey == name.exerciseKey } }

private suspend fun Library.newGym(name: String): Gym? =
    GymChoices.newName(name, dao.gyms().map { it.name })?.let { Gym(name = it) }?.also { dao.putGyms(listOf(it)) }

/** Null when the name is empty or taken. */
suspend fun Library.addMachine(name: String, gymIds: Set<String>, photo: PhotoDraft? = null): Machine? = change {
    newMachine(name)?.also { machine ->
        gymIds.forEach { stand(machine.id, it, true) }
        if (photo != null) applyPhoto(machine.id, PhotoEdit.Put(photo))
    }
}

/** As [gymNamed]. It stands in the workout's gym from then on: it is used there. */
suspend fun Library.machineNamed(name: String, gymId: String?): Machine? = change {
    (newMachine(name) ?: dao.machines().find { it.name.exerciseKey == name.exerciseKey })?.also { if (gymId != null) stand(it.id, gymId, true) }
}

private suspend fun Library.newMachine(name: String): Machine? =
    GymChoices.newName(name, dao.machines().map { it.name })?.let { Machine(name = it) }?.also { dao.putMachines(listOf(it)) }

/** Whether a machine stands in a gym. */
suspend fun Library.setStanding(machineId: String, gymId: String, isThere: Boolean) = change { stand(machineId, gymId, isThere) }

private suspend fun Library.stand(machineId: String, gymId: String, isThere: Boolean) {
    // Either may be gone by now.
    if (dao.machines().none { it.id == machineId } || dao.gyms().none { it.id == gymId }) return
    val row = listOf(GymMachine(gymId, machineId))
    if (isThere) dao.putGymMachines(row) else documents.deleteGymMachines(row)
}

/** Takes the name if it is one: not empty, and no other's of its kind. */
suspend fun Library.rename(kind: PlaceKind, id: String, name: String): Unit = change {
    when (kind) {
        PlaceKind.Gym -> {
            val (own, others) = dao.gyms().partition { it.id == id }
            val valid = GymChoices.newName(name, others.map { it.name })
            if (valid != null) dao.putGyms(own.map { it.copy(name = valid) })
        }
        PlaceKind.Machine -> {
            val (own, others) = dao.machines().partition { it.id == id }
            val valid = GymChoices.newName(name, others.map { it.name })
            if (valid != null) dao.putMachines(own.map { it.copy(name = valid) })
        }
    }
}

/** The workouts at a gym, or the exercises in workouts done at a machine; templates are not trained. */
suspend fun Library.uses(kind: PlaceKind, id: String): Int = when (kind) {
    PlaceKind.Gym -> dao.workoutsAt(id)
    PlaceKind.Machine -> dao.entriesAt(id)
}

/** The workouts and templates keep everything else. */
suspend fun Library.delete(kind: PlaceKind, id: String): Unit = change {
    when (kind) {
        PlaceKind.Gym -> documents.deleteGym(id)
        PlaceKind.Machine -> {
            documents.deleteMachine(id)
            dao.deletePhoto(id)
        }
    }
}

/** The photo of a machine, or none. */
suspend fun Library.setMachinePhoto(id: String, photo: PhotoDraft?): Unit = change {
    if (dao.machines().any { it.id == id }) applyPhoto(id, PhotoEdit.between(dao.photo(id)?.draft(), photo))
}

internal suspend fun Library.applyPhoto(ownerId: String, edit: PhotoEdit) {
    fun PhotoFraming.row(data: ByteArray) = Photo(ownerId, data, x, y, zoom)
    when (edit) {
        PhotoEdit.Keep -> {}
        is PhotoEdit.Frame -> edit.framing.let { documents.frame(ownerId, it.x, it.y, it.zoom) }
        is PhotoEdit.Put -> dao.putPhotos(listOf(edit.photo.framing.row(edit.photo.data)))
        PhotoEdit.Remove -> dao.deletePhoto(ownerId)
    }
}
