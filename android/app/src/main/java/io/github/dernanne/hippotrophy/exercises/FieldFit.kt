package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.exerciseKey
import java.util.Locale
import kotlin.random.Random

// The rules are those of `FieldFit.swift`; `export/field-fits.json` holds what
// has to come out in every app.

/**
 * What a field is known by. The key says nothing about it: two devices, or an
 * own exercise and the catalog's, may have one key for two different fields.
 */
data class FieldShape(val labelKey: String, val type: String)

val Field.shape: FieldShape get() = FieldShape(label.exerciseKey, type)

private val drawnKey = Regex("f_[0-9a-f]{8}")

/** Whether a key was drawn at random: only then two that are the same mean the same field. */
private fun isDrawn(key: String) = drawnKey.matches(key)

/** A key for a field of the user's own, drawn so that two devices never give one key to two fields. */
fun drawKey(): String = "f_%08x".format(Locale.ROOT, Random.nextInt())

/** The first of `f1`, `f2`, … from [number] on that is not taken: the same on every device that does the same thing. */
fun freeKey(number: Int, taken: Set<String>): String = generateSequence(number) { it + 1 }.map { "f$it" }.first { it !in taken }

/**
 * Where the fields of one exercise, or of what was logged with one, have their
 * place among the fields of another: each at most one, and none shared.
 *
 * The same title and kind is the same field. Of the same kind alone it may
 * be, and only the user can say: 500 metres up would be 500 kilometres.
 *
 * With [isOneExercise] both are of one exercise of the user's own. Then a key
 * that was drawn says more than a title, which may have changed since.
 */
class FieldFit(fields: List<Field>, into: List<Field>, isOneExercise: Boolean = false) {
    sealed interface Place {
        /** This field, by its key. */
        data class Sure(val key: String) : Place

        /** One of these, by their keys: the same kind, another title. */
        data class Maybe(val keys: List<String>) : Place

        /** None: nothing of its kind is left. */
        data object Nowhere : Place
    }

    enum class Verdict { Fits, Maybe, DoesNotFit }

    /** One a field, in their order. */
    val places: List<Place>

    init {
        val places = arrayOfNulls<Place>(fields.size)
        val free = into.toMutableList()
        fun pair(isSame: (Field, Field) -> Boolean) = fields.forEachIndexed { index, field ->
            if (places[index] != null) return@forEachIndexed
            val match = free.indexOfFirst { isSame(field, it) }
            if (match >= 0) places[index] = Place.Sure(free.removeAt(match).key)
        }
        // Two fields of one title are told apart by their keys where those
        // are the same, and by their order where not.
        if (isOneExercise) pair { a, b -> a.key == b.key && a.type == b.type && isDrawn(a.key) }
        pair { a, b -> a.key == b.key && a.shape == b.shape }
        pair { a, b -> a.shape == b.shape }

        val asked = mutableMapOf<String, Int>()
        fields.forEachIndexed { index, field ->
            if (places[index] != null) return@forEachIndexed
            val candidates = free.filter { it.type == field.type }.map { it.key }
            places[index] = if (asked.merge(field.type, 1, Int::plus)!! <= candidates.size) Place.Maybe(candidates) else Place.Nowhere
        }
        this.places = places.map { it!! }
    }

    val verdict: Verdict
        get() = when {
            Place.Nowhere in places -> Verdict.DoesNotFit
            places.any { it is Place.Maybe } -> Verdict.Maybe
            else -> Verdict.Fits
        }
}

/** The fields that have their place for sure → the keys they have there. */
fun sureKeys(fields: List<Field>, places: List<FieldFit.Place>): Map<String, String> =
    fields.zip(places).mapNotNull { (field, place) -> (place as? FieldFit.Place.Sure)?.let { field.key to it.key } }.toMap()

/** What a value says of the field it was logged under. Help in place of a weight is the weight field's. */
data class LoggedId(val key: String, val shape: FieldShape) {
    companion object {
        fun of(value: LoggedValue) = LoggedId(value.key, value.field.shape)
        fun of(field: Field) = LoggedId(field.key, field.shape)
    }
}

private val LoggedValue.field: Field
    get() = if (type == FieldType.Assistance.raw) Field(key, FieldType.Weight.displayName, FieldType.Weight.raw) else Field(key, label, type)

/** The fields one set was logged under. */
val List<LoggedValue>.asFields: List<Field> get() = map { it.field }

/**
 * What the sets of an entry have logged, as the fields it would take to log
 * it: every value that is filled, in the order they first come.
 */
class LoggedFields(sets: List<List<LoggedValue>>) {
    val ids: List<LoggedId>

    /** One an id, with a key of its own each, also where one key was used for two. */
    val fields: List<Field>

    init {
        val found = LinkedHashMap<LoggedId, Field>()
        val used = sets.flatten().map { it.key }.toSet()
        for (value in sets.flatten()) {
            val id = LoggedId.of(value)
            if (value.isEmpty || id in found) continue
            val keys = found.values.map { it.key }.toSet()
            val key = if (value.key in keys) freeKey(found.size + 1, used + keys) else value.key
            found[id] = value.field.copy(key = key)
        }
        ids = found.keys.toList()
        fields = found.values.toList()
    }

    /** Where each value goes, given where each of [fields] does. */
    fun moves(keyRewrite: Map<String, String>): Map<LoggedId, String> =
        ids.zip(fields).mapNotNull { (id, field) -> keyRewrite[field.key]?.let { id to it } }.toMap()
}

/**
 * Where the values of an entry go in an exercise.
 *
 * [source] are the fields of the exercise the entry was logged with, as they
 * were, and [keyRewrite] says where each went — one that is not in it is gone;
 * [isOwn] whether that is one of the user's own. [into] are the fields of the exercise the entry is one of now.
 */
class EntryFit(
    sets: List<List<LoggedValue>>, source: List<Field> = emptyList(), keyRewrite: Map<String, String> = emptyMap(), isOwn: Boolean = false,
    into: List<Field>,
) {
    val logged = LoggedFields(sets)

    /** One a field of [logged]. */
    val places: List<FieldFit.Place>

    /** What was logged under a field that is gone → the key that had. */
    val dropped: Map<LoggedId, String>

    init {
        val sources = FieldFit(logged.fields, source, isOneExercise = isOwn).places
        val known = sources.map { place ->
            (place as? FieldFit.Place.Sure)?.let { sure -> keyRewrite[sure.key]?.let { FieldFit.Place.Sure(it) } ?: FieldFit.Place.Nowhere }
        }
        dropped = logged.ids.zip(sources).mapNotNull { (id, place) -> (place as? FieldFit.Place.Sure)?.let { id to it.key } }
            .filter { it.second !in keyRewrite }.toMap()
        // The rest was logged under no field of its exercise.
        val used = known.mapNotNull { (it as? FieldFit.Place.Sure)?.key }.toSet()
        val rest = known.indices.filter { known[it] == null }
        val found = rest.zip(FieldFit(rest.map { logged.fields[it] }, into.filter { it.key !in used }).places).toMap()
        places = known.mapIndexed { index, place -> place ?: found.getValue(index) }
    }

    val hasNowhere: Boolean get() = FieldFit.Place.Nowhere in places

    /** Where the values go that have their place for sure. */
    val sureMoves: Map<LoggedId, String> get() = logged.moves(sureKeys(logged.fields, places))

    /** The same where that is all of them. */
    val moves: Map<LoggedId, String>? get() = sureMoves.takeIf { it.size == logged.ids.size }
}
