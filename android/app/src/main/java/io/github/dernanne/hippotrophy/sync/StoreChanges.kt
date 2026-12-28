package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Workout

/** What differs between two contents of a store, row by row. */
class StoreChanges(
    val exercises: Rows<Exercise>,
    val gyms: Rows<Gym>,
    val machines: Rows<Machine>,
    val newInGyms: Set<GymMachine>,
    val goneFromGyms: Set<GymMachine>,
    val photos: List<NewPhoto>,
    val deletedPhotos: Set<String>,
    val workouts: Rows<Workout>,
    val entries: Rows<Entry>,
) {
    /** Rows that are new or different, and the ids of those that are gone. */
    data class Rows<T>(val put: List<T>, val deleted: Set<String>) {
        val isEmpty: Boolean get() = put.isEmpty() && deleted.isEmpty()
    }

    /** A picture to be stored, or only the [photo]'s framing where the owner has the picture. */
    data class NewPhoto(val ownerId: String, val photo: SyncDocument.Photo, val isNewPicture: Boolean)

    val isEmpty: Boolean
        get() = listOf(exercises, gyms, machines, workouts, entries).all { it.isEmpty } &&
            newInGyms.isEmpty() && goneFromGyms.isEmpty() && photos.isEmpty() && deletedPhotos.isEmpty()

    companion object {
        fun between(before: StoreContents, after: StoreContents) = StoreChanges(
            exercises = rows("exercises", before.exercises, after.exercises) { it.id },
            gyms = rows("gyms", before.gyms, after.gyms) { it.id },
            machines = rows("machines", before.machines, after.machines) { it.id },
            newInGyms = after.gymMachines - before.gymMachines,
            goneFromGyms = before.gymMachines - after.gymMachines,
            photos = after.photos.filter { (owner, photo) -> before.photos[owner] != photo }
                .map { (owner, photo) -> NewPhoto(owner, photo, isNewPicture = before.photos[owner]?.hash != photo.hash) },
            deletedPhotos = before.photos.keys - after.photos.keys,
            workouts = rows("workouts", before.sessions.map { it.workout }, after.sessions.map { it.workout }) { it.id },
            // Of all workouts together: the store keeps an entry's id once,
            // and the second one would take the first out of its workout.
            entries = rows("entries", before.sessions.flatMap { it.entries }, after.sessions.flatMap { it.entries }) { it.id },
        )

        private fun <T> rows(kind: String, before: List<T>, after: List<T>, id: (T) -> String): Rows<T> {
            val stored = before.associateBy(id)
            val wanted = after.byUnique(kind) { id(it).uppercase() }
            return Rows(wanted.values.filter { it != stored[id(it)] }, stored.keys - after.map(id).toSet())
        }
    }
}
