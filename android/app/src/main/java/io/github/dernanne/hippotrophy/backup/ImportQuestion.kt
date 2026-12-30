package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.exercises.EntryFit
import io.github.dernanne.hippotrophy.exercises.FieldFit
import io.github.dernanne.hippotrophy.exercises.FieldShape
import io.github.dernanne.hippotrophy.exercises.LoggedId
import io.github.dernanne.hippotrophy.exercises.shape
import io.github.dernanne.hippotrophy.exercises.sureKeys
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.displayText

/**
 * What only the user can say of an exercise in the file: it has values of a
 * kind the catalog's exercise of its name logs too, under a title that one
 * does not have. They are the same thing, or they are not; until that is said,
 * nothing is imported. The rules and the words are those of
 * `ImportQuestion.swift`.
 */
class ImportQuestion private constructor(
    val id: Id,
    /** What the catalog calls the exercise. */
    val name: String,
    val fields: List<Asked>,
    /** The fields logged together, which cannot go to one. */
    private val together: List<Set<FieldId>>,
) {
    /** One question an exercise. */
    sealed interface Id {
        /** About how the file describes it. */
        data class Described(val identity: ExerciseIdentity) : Id

        /** About what the file logged under the catalog's. */
        data class Logged(val catalogKey: String) : Id
    }

    /** Which of the fields asked about: by title and kind, and where an exercise has several of one, by their order. */
    data class FieldId(val shape: FieldShape, val number: Int)

    /** [example] is the first value the file has for it, and [candidates] are the fields of the catalog's exercise it may be. */
    class Asked(val id: FieldId, val label: String, val example: LoggedValue?, val candidates: List<Field>)

    sealed interface Answer {
        /** It stays the user's own. */
        data object Own : Answer

        /** It is the catalog's: the key of the field each of them is there. Not answered while one is missing. */
        data class Catalog(val picked: Map<FieldId, String>) : Answer
    }

    /** The answer "the catalog's", as far as there is nothing to choose. */
    val catalogsAnswer: Answer.Catalog
        get() {
            val picked = mutableMapOf<FieldId, String>()
            while (true) {
                val next = fields.filter { it.id !in picked }.firstNotNullOfOrNull { field ->
                    candidates(field, picked).singleOrNull()?.let { field.id to it.key }
                } ?: return Answer.Catalog(picked)
                picked += next
            }
        }

    /** What a field may still be, with the others picked as they are. */
    fun candidates(field: Asked, picked: Map<FieldId, String>): List<Field> {
        val taken = together.filter { field.id in it }.flatten().filter { it != field.id }.mapNotNull { picked[it] }.toSet()
        return field.candidates.filter { it.key !in taken }
    }

    fun isSettledBy(answer: Answer?): Boolean = when (answer) {
        null -> false
        Answer.Own -> true
        is Answer.Catalog -> fields.all { field -> candidates(field, answer.picked).any { it.key == answer.picked[field.id] } }
    }

    /** Where the values of an entry go by an answer that is one; null for an entry the question was not about. */
    fun moves(fit: EntryFit, answer: Answer?): Map<LoggedId, String>? =
        keyRewrite(fit.logged.fields, fit.places, answer)?.let(fit.logged::moves)?.takeIf { it.size == fit.logged.ids.size }

    /** Where the fields go by an answer that is one. */
    fun keyRewrite(fields: List<Field>, places: List<FieldFit.Place>, answer: Answer?): Map<String, String>? {
        if (answer !is Answer.Catalog || !isSettledBy(answer) || FieldFit.Place.Nowhere in places) return null
        val rewrite = sureKeys(fields, places).toMutableMap()
        for ((id, field, candidates) in open(fields, places)) {
            val key = answer.picked[id]?.takeIf { it in candidates && it !in rewrite.values } ?: return null
            rewrite[field.key] = key
        }
        return rewrite
    }

    // In words

    /** "Running has Avg. Pulse (e.g. 151). The catalog's Running has no field of that name." */
    fun text(unit: WeightUnit): String {
        // Beats without their unit, as the iPhone asks it.
        fun shown(value: LoggedValue) = (if (value.type == FieldType.HeartRate.raw) value.copy(type = FieldType.Reps.raw) else value).displayText(unit)
        val named = fields.map { field -> field.label + field.example?.let { " (e.g. ${shown(it)})" }.orEmpty() }
        return "$name has ${listText(named)}. The catalog's $name has no ${if (fields.size == 1) "field of that name" else "fields of those names"}."
    }

    /** "Avg. Pulse becomes Heart Rate", as far as there is one answer. */
    val catalogText: String
        get() {
            val picked = catalogsAnswer.picked
            val (sure, open) = fields.partition { it.id in picked }
            val parts = sure.map { field -> "${field.label} becomes ${field.candidates.first { it.key == picked[field.id] }.label}" }
            if (open.isEmpty()) return listText(parts)
            val pick = "${if (parts.isEmpty()) "You" else "you"} pick the ${if (open.size == 1) "field" else "fields"} for ${listText(open.map { it.label })}"
            return listText(parts + pick)
        }

    /** "Avg. Pulse stays as it is" */
    val ownText: String get() = "${listText(fields.map { it.label })} ${if (fields.size == 1) "stays as it is" else "stay as they are"}"

    companion object {
        /** The fields that may be one of the catalog's, each called so that it is found again. */
        private fun open(fields: List<Field>, places: List<FieldFit.Place>): List<Triple<FieldId, Field, List<String>>> {
            val counted = mutableMapOf<FieldShape, Int>()
            return fields.zip(places).mapNotNull { (field, place) ->
                (place as? FieldFit.Place.Maybe)?.let { Triple(FieldId(field.shape, counted.merge(field.shape, 1, Int::plus)!!), field, it.keys) }
            }
        }

        /** Of an exercise the file describes. */
        fun described(record: ExerciseRecord, places: List<FieldFit.Place>, catalogs: ExerciseRecord, loggedIn: List<EntryRecord>): ImportQuestion {
            val open = open(record.fields, places)
            return ImportQuestion(
                Id.Described(record.identity), catalogs.name,
                open.map { (id, field, candidates) -> Asked(id, field.label, example(field, loggedIn), catalogs.fields.filter { it.key in candidates }) },
                listOf(open.map { it.first }.toSet()),
            )
        }

        /**
         * Of what the file logged under a catalog exercise, one question for
         * all of it. A field is asked about with what it may be in every entry
         * that has it. An entry that this leaves without an answer is not in
         * it: it becomes the user's own.
         */
        fun logged(catalogKey: String, catalogs: ExerciseRecord, entries: List<Pair<EntryRecord, EntryFit>>): ImportQuestion? {
            var found = LinkedHashMap<FieldId, Asked>()
            var together = emptyList<Set<FieldId>>()
            for ((entry, fit) in entries) {
                val open = open(fit.logged.fields, fit.places)
                val next = LinkedHashMap(found)
                for ((id, field, candidates) in open) {
                    val known = found[id]
                    next[id] = Asked(
                        id, known?.label ?: field.label, known?.example ?: example(field, listOf(entry)),
                        (known?.candidates ?: catalogs.fields).filter { it.key in candidates },
                    )
                }
                val groups = together + listOf(open.map { it.first }.toSet())
                if (groups.any { group -> !canAll(group.map { next.getValue(it) }) }) continue
                found = next
                together = groups
            }
            return if (found.isEmpty()) null else ImportQuestion(Id.Logged(catalogKey), catalogs.name, found.values.toList(), together)
        }

        /** Whether each can have one of its candidates for itself. */
        private fun canAll(fields: List<Asked>, taken: Set<String> = emptySet()): Boolean {
            val first = fields.firstOrNull() ?: return true
            return first.candidates.any { it.key !in taken && canAll(fields.drop(1), taken + it.key) }
        }

        private fun example(field: Field, entries: List<EntryRecord>): LoggedValue? {
            val filled = entries.flatMap { it.sets }.flatMap { it.values }.filter { !it.isEmpty }
            return filled.find { LoggedId.of(it) == LoggedId.of(field) } ?: filled.find { LoggedId.of(it).shape == field.shape }
        }
    }
}

/** "a, b and c" */
fun listText(items: List<String>): String = if (items.size < 2) items.joinToString() else items.dropLast(1).joinToString() + " and " + items.last()
