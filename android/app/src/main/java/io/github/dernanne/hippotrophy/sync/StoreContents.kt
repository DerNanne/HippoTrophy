package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.HealthImport
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Timing
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.security.MessageDigest

/** All the store holds, the photos by what they show, under the ids of their owners. */
data class StoreContents(
    val exercises: List<Exercise> = emptyList(),
    val gyms: List<Gym> = emptyList(),
    val machines: List<Machine> = emptyList(),
    val gymMachines: Set<GymMachine> = emptySet(),
    val photos: Map<String, SyncDocument.Photo> = emptyMap(),
    /** Templates too. */
    val sessions: List<WorkoutWithEntries> = emptyList(),
)

/** The store and a document cannot be brought together, and nothing was changed. */
sealed class StoreProblem(message: String) : Exception(message) {
    /** Two of one kind under one id: one of them would be lost without a word. */
    class Twice(val kind: String, val id: String) : StoreProblem("There are two $kind under $id.")

    /** An entry that says no name, of an exercise nobody here knows. The store would have to make one up. */
    class UnnamedEntry(val id: SyncID) : StoreProblem("Entry $id has no name.")

    /** A photo that was at hand a moment ago. */
    class PhotoGone(val hash: String) : StoreProblem("Photo $hash is not at hand any more.")
}

internal fun <K, T> List<T>.byUnique(kind: String, key: (T) -> K): MutableMap<K, T> {
    val table = LinkedHashMap<K, T>()
    for (item in this) {
        if (table.put(key(item), item) != null) throw StoreProblem.Twice(kind, key(item).toString())
    }
    return table
}

/** What names a photo: the SHA-256 of its bytes, in lower-case hex. */
fun photoHash(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data).toHexString()

// The order things stand in, where the store does not leave it to a list. A
// tie, which there should not be, goes by the id: a reading that came out one
// way now and another way next time would be a change with every run.

internal val shelfOrder: Comparator<Workout> = compareBy<Workout> { it.templateOrder }.thenByDescending { it.date }.thenBy { it.id.uppercase() }

internal val WorkoutWithEntries.entriesInOrder: List<Entry> get() = entries.sortedWith(compareBy({ it.orderIndex }, { it.id.uppercase() }))

internal val Entry.setsInOrder: List<LoggedSet> get() = sets.sortedWith(compareBy({ it.number }, { it.side }, { it.id.uppercase() }))

// Records with ids in them, which the store spells its own way.

internal fun HealthImport.inDocument() = SyncDocument.HealthImport(
    createdWorkout,
    entries.map { SyncDocument.HealthEntry(SyncID.of(it.id), it.activity, it.isIndoor, it.source, it.startedAt, it.seconds, it.gaveHeartRate, it.gaveEnergy) },
)

internal fun SyncDocument.HealthImport.inStore() = HealthImport(
    createdWorkout,
    entries.map { HealthImport.Entry(it.id.stored, it.activity, it.isIndoor, it.source, it.startedAt, it.seconds, it.gaveHeartRate, it.gaveEnergy) },
)

internal fun Timing.inDocument() = SyncDocument.Timing(startedAt, pauses.map { SyncDocument.Pause(it.from, it.to) }, seconds, heartRate)

internal fun SyncDocument.Timing.inStore() = Timing(startedAt, pauses.filter { it.from <= it.to }.map { Timing.Pause(it.from, it.to) }, seconds, heartRate)
