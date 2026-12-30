package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.converted

/** The stored exercises while something is brought into them. The rules are those of `ExerciseShelf` in `OwnExercises.swift`. */
class ExerciseShelf(stored: List<Exercise>, private val catalogKeys: Set<String>) {
    private val byId = stored.associateByTo(LinkedHashMap()) { it.id }

    val exercises: List<Exercise> get() = byId.values.toList()

    operator fun get(id: String): Exercise? = byId[id]

    fun put(exercise: Exercise) {
        byId[exercise.id] = exercise
    }

    /** Whether its fields are the catalog's. One of a catalog this app does not have is the user's own here. */
    fun isCatalogs(exercise: Exercise): Boolean = exercise.catalogKey in catalogKeys

    fun insert(record: ExerciseRecord, name: String): Exercise {
        val exercise = Exercise(
            name = name,
            orderIndex = (byId.values.maxOfOrNull { it.orderIndex } ?: -1) + 1,
            category = ExerciseCategory.resolve(record.category)?.title ?: "",
            muscles = record.muscleGroupNames, secondaryMuscles = record.secondaryMuscleGroupNames,
            tracksSets = record.tracksSets, sides = ExerciseSides.of(record.sides), offersAssistance = record.offersAssistance, fields = record.fields,
            // Only if nothing here has the key; the catalog sync settles the rest.
            catalogKey = record.catalogKey?.takeIf { key -> byId.values.none { it.catalogKey == key } },
            restSeconds = record.restSeconds,
        )
        put(exercise)
        return exercise
    }

    /** The user's own exercise something is from now on, and where each of its fields went. */
    class Settled(val exercise: Exercise, val keyRewrite: Map<String, String>, val isNew: Boolean)

    /** Makes it one of the user's own: a new one, or the one of its name with the fields it lacks — see [OwnExercises]. */
    fun settle(record: ExerciseRecord): Settled {
        val own = byId.values.filter { !isCatalogs(it) }
        return when (val place = OwnExercises.place(record, own.map { it.record() })) {
            is OwnExercises.Place.New ->
                Settled(insert(record.copy(catalogKey = null), place.name), record.fields.associate { it.key to it.key }, isNew = true)
            is OwnExercises.Place.Into -> merge(record, own[place.index], FieldMapping.suggested(record.fields, own[place.index].fields))!!
        }
    }

    /** Gives an exercise the fields that come along from another, and nothing else. Null where the mapping does not hold up. */
    fun merge(record: ExerciseRecord, into: Exercise, mapping: FieldMapping): Settled? {
        val merged = mergedFields(record.fields, into.fields, mapping) as? FieldMerge.Merged ?: return null
        val exercise = into.copy(fields = merged.fields)
        put(exercise)
        return Settled(exercise, merged.keyRewrite, isNew = false)
    }

    /** An entry on its exercise, and the own exercise it went to instead, if it did. */
    class Hung(val entry: Entry, val instead: Settled?)

    /**
     * Hangs an entry on [exercise] with every value it holds under a field of
     * its own. Where the exercise has none for one of them, the whole entry
     * goes to an own exercise of its name that has.
     *
     * [source] are the fields it was logged under, [keyRewrite] says where they
     * went, and [isOwn] whether they are those of an own exercise. [fitsSets] is
     * false where the exercise is logged once per workout and the entry, which
     * nothing else is known of, has several sets. [answered] is the user's word
     * on values the catalog's exercise may have a field for.
     */
    fun hang(
        entry: Entry, exercise: Exercise, source: List<Field> = emptyList(), keyRewrite: Map<String, String> = emptyMap(), isOwn: Boolean = false,
        fitsSets: Boolean = true, answered: (EntryFit) -> Map<LoggedId, String>? = { null },
    ): Hung {
        val fit = EntryFit(entry.sets.map { it.values }, source, keyRewrite, isOwn, exercise.fields)
        if (fitsSets) (fit.moves ?: answered(fit))?.let { return Hung(entry.on(exercise, it), null) }

        val fields = if (isCatalogs(exercise)) fit.logged.fields else fit.asCalledIn(exercise.fields)
        val settled = settle(exercise.record().copy(fields = fields, tracksSets = exercise.tracksSets || !fitsSets))
        val moves = fit.logged.ids.zip(fields) { id, field -> id to settled.keyRewrite.getValue(field.key) }.toMap()
        return Hung(entry.on(settled.exercise, moves), settled)
    }
}

/** What has a field there goes along as that, whatever it was called; the others under keys of their own. */
private fun EntryFit.asCalledIn(there: List<Field>): List<Field> {
    val called = logged.fields.zip(places) { field, place -> there.find { it.key == (place as? FieldFit.Place.Sure)?.key } ?: field }.toMutableList()
    val taken = there.map { it.key }.toSet()
    places.forEachIndexed { index, place ->
        if (place is FieldFit.Place.Sure || called[index].key !in taken) return@forEachIndexed
        called[index] = called[index].copy(key = freeKey(taken.size + 1, taken + called.map { it.key }))
    }
    return called
}

/** The entry as one of [exercise], with its values where [moves] says. */
fun Entry.on(exercise: Exercise, moves: Map<LoggedId, String>) = copy(
    exerciseId = exercise.id, name = exercise.name, catalogKey = exercise.catalogKey,
    sets = sets.map { it.copy(values = aligned(it.values, exercise.fields, moves, assistance)) },
)

/**
 * One set's values lined up with an exercise's fields, with an empty one for
 * every field that has none.
 *
 * A value goes where [moves] says. One it says nothing of stays as it was
 * logged, behind the fields and never under the key of one: nothing here drops
 * data, or takes it for something else. An empty one is no data.
 */
fun aligned(values: List<LoggedValue>, fields: List<Field>, moves: Map<LoggedId, String>, assistance: Assistance): List<LoggedValue> {
    val keys = fields.map { it.key }.toSet()
    val placed = mutableMapOf<String, LoggedValue>()
    val left = mutableListOf<LoggedValue>()
    for (value in values) {
        if (value.isEmpty) continue
        val key = moves[LoggedId.of(value)]
        if (key == null || key !in keys || placed.putIfAbsent(key, value) != null) left += value
    }
    val lined = fields.map { field ->
        val type = assistance.loggedType(field.type)
        val label = assistance.loggedLabel(field.type, field.label)
        placed[field.key]?.converted(type)?.copy(key = field.key, label = label) ?: LoggedValue(field.key, label, type)
    }
    val taken = keys.toMutableSet()
    left.forEachIndexed { index, value ->
        if (value.key in taken) left[index] = value.copy(key = freeKey(taken.size + 1, taken + left.map { it.key }))
        taken += left[index].key
    }
    return lined + left
}
