package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.exerciseKey

/**
 * The templates and workouts of one of the three documents, said the way the
 * result says things.
 *
 * A merge of two exercises, a catalog that took an exercise over or renamed
 * one: each of these touches every workout with that exercise. Done to all
 * three documents alike, none of it is a difference between them — so it never
 * looks like somebody's change, and never beats one.
 */
internal class SessionNormalizer(
    /** The own exercises and the catalog there are after the merge. */
    private val exercises: Map<SyncID, SyncDocument.Exercise>,
    private val catalog: Map<String, SyncDocument.CatalogExercise>,
    private val redirects: SyncDocument.Redirects,
    base: SyncDocument,
    own: SyncDocument,
    server: SyncDocument,
) {
    /** Where an entry goes whose catalog exercise the catalog let go. */
    private val ownByName: Map<String, SyncID> = exercises.keys.sortedDescending().associateBy { exercises.getValue(it).name.exerciseKey }

    /** What an own exercise that is gone was called: in the base, or else on the server, or else here. */
    private val lastNames: Map<SyncID, String> = (own.exercises + server.exercises + base.exercises).mapValues { it.value.name }

    fun templates(document: SyncDocument): Map<SyncID, SyncDocument.Template> =
        document.templates.mapValues { (_, it) -> it.copy(gym = gym(it.gym), exercises = it.exercises.map { entry -> entry(entry, document) }) }

    fun workouts(document: SyncDocument): Map<SyncID, SyncDocument.Workout> =
        document.workouts.mapValues { (_, it) -> it.copy(gym = gym(it.gym), exercises = it.exercises.map { entry -> entry(entry, document) }) }

    private fun gym(id: SyncID?): SyncID? = redirects.gyms[id] ?: id

    private fun entry(original: SyncDocument.Entry, document: SyncDocument): SyncDocument.Entry {
        val here = original.copy(machine = redirects.machines[original.machine] ?: original.machine)
        val from = (here.exercise as? ExerciseRef.Own)?.id
        val redirect = redirects.exercises[from] ?: return named(here, null, document)
        // An exercise that went into another: the entry is that one's now, its
        // values under the fields they were moved to. What it was called is
        // said again only if nobody knows the other one.
        val keys = redirect.fields.keys
        val moved = here.copy(
            exercise = redirect.into, name = null,
            sets = here.sets.map { set -> set.copy(values = set.values.map { it.copy(key = keys[it.key] ?: it.key) }) },
        )
        return named(moved, here.name ?: document.exercises[from]?.name ?: lastNames[from], document)
    }

    private fun named(entry: SyncDocument.Entry, formerName: String?, document: SyncDocument): SyncDocument.Entry = when (val ref = entry.exercise) {
        is ExerciseRef.Own -> {
            val exercise = exercises[ref.id]
            when {
                // The exercise says its name; the entry says one only where it goes by another.
                exercise != null -> if (exercise.name.isSameText(entry.name)) entry.copy(name = null) else entry
                entry.name != null -> entry
                // The exercise is gone: the entry keeps what it was called.
                else -> entry.copy(name = document.exercises[ref.id]?.name ?: lastNames[ref.id] ?: formerName ?: throw DocumentMerge.Problem.UnnamedEntry(entry.id))
            }
        }
        is ExerciseRef.Catalog -> {
            val known = catalog[ref.key]
            // What the catalog calls it today: a rename there is not a change to a hundred workouts.
            if (known != null) entry.copy(name = known.name) else {
                // The catalog let it go. It is the user's own again if there
                // is one of that name; else it keeps its name.
                val name = entry.name ?: formerName ?: throw DocumentMerge.Problem.UnnamedEntry(entry.id)
                val own = ownByName[name.exerciseKey]
                if (own == null) entry.copy(name = name)
                else entry.copy(exercise = ExerciseRef.Own(own), name = name.takeUnless { exercises.getValue(own).name.isSameText(it) })
            }
        }
    }
}
