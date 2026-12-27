package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.exerciseKey

/**
 * What an import would do, worked out before anything is written. What the
 * plan cannot decide on its own comes back as a question. The rules are those
 * of `ImportPlan.swift`; both apps have to answer alike.
 */
class ImportPlan(
    val exercises: List<Item>,
    val workouts: List<WorkoutRecord>,
    val knownWorkoutCount: Int,
    val templates: List<TemplateRecord>,
    val knownTemplateCount: Int,
    val gyms: List<GymRecord>,
    val machines: List<MachineRecord>,
    private val ownNames: List<String>,
) {
    class Item(val record: ExerciseRecord, val outcome: Outcome) {
        val id: ExerciseIdentity get() = record.identity
    }

    sealed interface Outcome {
        data object Add : Outcome
        data class Same(val local: Exercise) : Outcome
        data class Review(val local: Exercise, val differences: List<Difference>) : Outcome
        data class Conflict(val local: Exercise) : Outcome
    }

    sealed interface Difference {
        data class Category(val local: String, val file: String) : Difference
        data class Muscles(val local: MuscleFiling, val file: MuscleFiling) : Difference
        data class Sides(val local: ExerciseSides, val file: ExerciseSides) : Difference
        data class Assistance(val local: Boolean, val file: Boolean) : Difference
        data class FieldOrder(val local: List<String>, val file: List<String>) : Difference
    }

    val openItems: List<Item> get() = exercises.filter { it.outcome is Outcome.Review || it.outcome is Outcome.Conflict }

    /** Why a name cannot be taken for an exercise of the file; null when it can. */
    fun refusal(name: String, item: Item, decisions: ImportDecisions): String? = when {
        name.exerciseKey.isEmpty() -> "The exercise needs a name."
        !isFree(name, item, decisions) -> "There is an exercise of this name already."
        else -> null
    }

    fun suggestedName(item: Item, decisions: ImportDecisions): String {
        val name = item.record.name
        val isCatalog = (item.outcome as? Outcome.Conflict)?.local?.catalogKey != null
        if (isCatalog && isFree("$name (Mine)", item, decisions)) return "$name (Mine)"
        return generateSequence(2) { it + 1 }.map { "$name ($it)" }.first { isFree(it, item, decisions) }
    }

    private fun isFree(name: String, item: Item, decisions: ImportDecisions): Boolean {
        val arriving = exercises.filter { it.id != item.id }.mapNotNull { other ->
            when (other.outcome) {
                Outcome.Add -> other.record.name
                is Outcome.Conflict -> (decisions.conflicts[other.id] as? Resolution.Rename)?.name
                else -> null
            }
        }
        return (ownNames + arriving).none { it.exerciseKey == name.exerciseKey }
    }

    companion object {
        fun of(
            file: BackupFile,
            existing: List<Exercise>,
            knownWorkoutIds: Set<String>,
            knownTemplateIds: Set<String>,
            catalogKeys: Set<String>,
        ): ImportPlan {
            val candidates = existing.map { it.identity to it.name }
            val records = file.exercises.orEmpty().filter { it.name.exerciseKey.isNotEmpty() }
            val identitiesInFile = records.map { it.identity }.toSet()

            // A file that lists one exercise twice means one; the first wins.
            val items = records.distinctBy { it.identity }.mapNotNull { record ->
                // One the catalog does not have is the user's own here, and
                // where the file has an own one of that name, that is the one.
                if (record.catalogKey != null && record.catalogKey !in catalogKeys &&
                    ExerciseIdentity.Own(record.name.exerciseKey) in identitiesInFile
                ) {
                    return@mapNotNull null
                }
                var local = ExerciseIdentity.match(record.identity, record.name, candidates)?.let { existing[it] }
                // The file tells its own exercise and the catalog's of one
                // name apart, so they are two.
                if (record.catalogKey == null && local?.catalogKey != null && local.identity in identitiesInFile) local = null
                Item(record, outcome(record, local))
            }

            // The known ones are told apart without regard to case: a UUID has none.
            val (knownWorkouts, workouts) = file.workouts.orEmpty().distinctBy { it.id.uppercase() }.partition { it.id.uppercase() in knownWorkoutIds }
            val (knownTemplates, templates) = file.templates.orEmpty().distinctBy { it.id.uppercase() }.partition { it.id.uppercase() in knownTemplateIds }
            return ImportPlan(
                exercises = items,
                workouts = workouts, knownWorkoutCount = knownWorkouts.size,
                templates = templates, knownTemplateCount = knownTemplates.size,
                gyms = file.gyms.orEmpty(), machines = file.machines.orEmpty(),
                ownNames = existing.filter { it.catalogKey == null }.map { it.name },
            )
        }

        private fun outcome(record: ExerciseRecord, local: Exercise?): Outcome {
            if (local == null) return Outcome.Add
            val here = local.record()
            if (here.shape != record.shape) return Outcome.Conflict(local)
            val differences = differences(here, record)
            return when {
                differences.isEmpty() -> Outcome.Same(local)
                // The catalog's exercise stays as the catalog has it.
                local.catalogKey != null -> Outcome.Conflict(local)
                else -> Outcome.Review(local, differences)
            }
        }

        fun differences(local: ExerciseRecord, file: ExerciseRecord): List<Difference> = buildList {
            if (local.category.exerciseKey != file.category.exerciseKey) add(Difference.Category(local.category, file.category))
            if (file.muscleGroupNames.isNotEmpty() && local.muscleFiling != file.muscleFiling) {
                add(Difference.Muscles(local.muscleFiling, file.muscleFiling))
            }
            if (local.catalogKey == null) {
                val sides = ExerciseSides.of(local.sides) to ExerciseSides.of(file.sides)
                if (sides.first != sides.second) add(Difference.Sides(sides.first, sides.second))
                if (local.offersAssistance != file.offersAssistance) add(Difference.Assistance(local.offersAssistance, file.offersAssistance))
            }
            if (local.fields.map { it.label.exerciseKey } != file.fields.map { it.label.exerciseKey }) {
                add(Difference.FieldOrder(local.fields.map { it.label }, file.fields.map { it.label }))
            }
        }
    }
}

/** The user's answers. Without one, what is here stays as it is. */
data class ImportDecisions(
    /** The differences in which an exercise takes the file's side. */
    val fromFile: Map<ExerciseIdentity, Set<ImportPlan.Difference>> = emptyMap(),
    val conflicts: Map<ExerciseIdentity, Resolution> = emptyMap(),
)

sealed interface Resolution {
    /** The file's exercise stays out; its workouts are logged under the one here. */
    data object Skip : Resolution
    data class Rename(val name: String) : Resolution

    /** The file's fields fold into the exercise here, matched by title and type. */
    data object Merge : Resolution
}

/** Which field of the exercise here each field of the file's is; null for one it does not have. */
fun matchingFields(source: List<Field>, target: List<Field>): Map<String, String?> {
    val free = target.toMutableList()
    return source.associate { field ->
        val match = free.find { it.label.exerciseKey == field.label.exerciseKey && it.type == field.type }
        free.remove(match)
        field.key to match?.key
    }
}

class MergedFields(val fields: List<Field>, val keyRewrite: Map<String, String>)

/** The fields of both; null when an exercise cannot hold as many. */
fun mergedFields(source: List<Field>, target: List<Field>): MergedFields? {
    val matches = matchingFields(source, target)
    val fields = target.toMutableList()
    val rewrite = mutableMapOf<String, String>()
    for (field in source) {
        rewrite[field.key] = matches[field.key] ?: run {
            val taken = fields.map { it.key }.toSet()
            val key = field.key.takeIf { it !in taken }
                ?: generateSequence(taken.size + 1) { it + 1 }.map { "f$it" }.first { it !in taken }
            fields += field.copy(key = key)
            key
        }
    }
    return MergedFields(fields, rewrite).takeIf { fields.size <= Exercise.MAX_FIELDS }
}
