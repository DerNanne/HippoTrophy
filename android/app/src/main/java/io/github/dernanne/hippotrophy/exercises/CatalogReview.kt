package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.listText
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.exerciseKey

/** The words of a name: "Push-Up" is "push" and "up". */
private fun words(name: String): Set<String> = Regex("""[^\p{L}\p{N}]+""").split(name.exerciseKey).filter { it.isNotEmpty() }.toSet()

/**
 * Which catalog exercise one of the user's own could move to. Moving is a merge
 * into the catalog's, which keeps its fields: it takes a field of the same kind
 * there for every one of its own. Which one it is stays the user's to say; the
 * names only rank what is suggested. The rules are those of
 * `CatalogMigration.swift`.
 */
object CatalogMove {
    /** Where the fields would go: to those of the same title and kind, and then to any free one of the kind. Null where one has none. */
    fun mapping(own: Exercise, target: Exercise): FieldMapping? {
        val places = when (val fit = CatalogFit.of(own.record(), target.record())) {
            CatalogFit.Fits -> return FieldMapping.suggested(own.fields, target.fields)
            is CatalogFit.Not -> return null
            is CatalogFit.Maybe -> fit.places
        }
        return own.fields.zip(places).fold(FieldMapping.suggested(own.fields, target.fields)) { mapping, (field, place) ->
            val free = (place as? FieldFit.Place.Maybe)?.keys?.firstOrNull { it !in mapping.destinations.values }
            if (free == null) mapping else mapping.with(field.key, free)
        }
    }

    /** Which values stand under another title afterwards, as nobody has said yet that they are the same; null for none. */
    fun retitled(own: Exercise, target: Exercise, mapping: FieldMapping): String? = own.fields.mapNotNull { field ->
        val there = target.fields.find { it.key == mapping.destinations[field.key] }?.takeIf { it.shape != field.shape } ?: return@mapNotNull null
        "\"${field.label}\" becomes \"${there.label}\""
    }.ifEmpty { null }?.let { listText(it) + "." }

    /** All it can move to: those that share more words of the name first. */
    fun targets(own: Exercise, exercises: List<Exercise>): List<Exercise> {
        val words = words(own.name)
        return exercises.filter { it.catalogKey != null && mapping(own, it) != null }
            .sortedWith(compareByDescending<Exercise> { words(it.name).intersect(words).size }.thenBy { it.name.exerciseKey })
    }

    /** The targets worth naming unasked. */
    fun suggestions(own: Exercise, targets: List<Exercise>): List<Exercise> {
        val words = words(own.name)
        return targets.filter { target -> words(target.name).any { it in words } }
    }
}

/** The user's own exercises, sorted by what there is to say of them. */
class CatalogReview(exercises: List<Exercise>, kept: Set<String>) {
    class Open(val exercise: Exercise, val suggestions: List<Exercise>)

    /** Those that could move and that nothing was decided about. */
    val open: List<Open>

    /** Those that can move nowhere: cardio, say, or one with a field no catalog exercise has. */
    val others: List<Exercise>

    /** Those that the user keeps, and is not asked about again. */
    val kept: List<Exercise>

    init {
        val own = exercises.filter { it.catalogKey == null }.sortedBy { it.name.exerciseKey }
        val (keeps, rest) = own.partition { it.id in kept }
        this.kept = keeps
        val targets = rest.associateWith { CatalogMove.targets(it, exercises) }
        open = rest.filter { targets.getValue(it).isNotEmpty() }.map { Open(it, CatalogMove.suggestions(it, targets.getValue(it)).take(3)) }
        others = rest.filter { targets.getValue(it).isEmpty() }
    }
}

/**
 * The own exercises the user keeps, stored as one text of their ids: it says
 * something about the review and not about training, and is in no backup.
 */
object KeptOwnExercises {
    fun read(stored: String?): Set<String> = stored.orEmpty().split(",").filter { it.isNotBlank() }.toSet()

    fun text(ids: Set<String>): String = ids.sorted().joinToString(",")
}
