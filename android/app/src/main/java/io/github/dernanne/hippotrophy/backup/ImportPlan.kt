package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.exercises.CatalogFit
import io.github.dernanne.hippotrophy.exercises.EntryFit
import io.github.dernanne.hippotrophy.exercises.FieldFit
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.exercises.Misfit
import io.github.dernanne.hippotrophy.exercises.OwnExercises
import io.github.dernanne.hippotrophy.exercises.freeKey
import io.github.dernanne.hippotrophy.exercises.sureKeys
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.exerciseKey

data class ImportSelection(val exercises: Boolean = true, val workouts: Boolean = true, val templates: Boolean = true) {
    val isEmpty: Boolean get() = !exercises && !workouts && !templates
}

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
    private val existing: List<Exercise>,
) {
    class Item(val record: ExerciseRecord, val outcome: Outcome) {
        val id: ExerciseIdentity get() = record.identity
    }

    sealed interface Outcome {
        /** Nothing here is this exercise. */
        data object Add : Outcome

        /** The same exercise. */
        data class Same(val local: Exercise) : Outcome

        /** The same exercise, disagreeing on things that are not its identity. */
        data class Review(val local: Exercise, val differences: List<Difference>) : Outcome

        /** The catalog's, with every field in its place, but filed otherwise: the catalog's unless the user wants it as their own. */
        data class Catalog(val local: Exercise, val differences: List<Difference>) : Outcome

        /** The catalog's, or the user's own: only the user can say. */
        class Question(val local: Exercise, val places: List<FieldFit.Place>, val question: ImportQuestion) : Outcome

        /** Not the catalog's of its name: the user's own beside it. */
        data class Own(val local: Exercise, val misfit: Misfit) : Outcome

        /** The user's own of its name, with other fields: they are merged unless the user wants two. */
        data class Merge(val local: Exercise) : Outcome

        /** Neither can it be merged into the user's own of its name: another, under the next name. */
        data class Another(val local: Exercise, val misfit: Misfit) : Outcome
    }

    sealed interface Difference {
        data class Category(val local: String, val file: String) : Difference
        data class Muscles(val local: MuscleFiling, val file: MuscleFiling) : Difference
        data class Sides(val local: ExerciseSides, val file: ExerciseSides) : Difference
        data class Assistance(val local: Boolean, val file: Boolean) : Difference
        data class FieldOrder(val local: List<String>, val file: List<String>) : Difference
    }

    /** What the workouts and templates that come in have logged. */
    private fun entries(selection: ImportSelection): List<EntryRecord> =
        (if (selection.workouts) workouts.flatMap { it.exercises } else emptyList()) +
            if (selection.templates) templates.flatMap { it.exercises } else emptyList()

    /**
     * The exercises that come in: all of them, or without My Exercises those
     * that what was logged needs, so that no value is left without a field.
     */
    fun items(selection: ImportSelection = ImportSelection()): List<Item> {
        if (selection.exercises) return exercises
        val inFile = exercises.map { it.id }.toSet()
        val here = existing.map { it.identity }.toSet()
        val needed = mutableSetOf<ExerciseIdentity>()
        for (entry in entries(selection).distinctBy { it.identity }) {
            if (entry.identity in inFile) {
                needed += entry.identity
            } else if (entry.identity !in here) {
                needed += exercises.filter { it.record.name.exerciseKey == entry.exercise.exerciseKey }.map { it.id }
            }
        }
        return exercises.filter { it.id in needed }
    }

    /** The exercises there is something to say of before they come in. */
    fun openItems(selection: ImportSelection = ImportSelection()): List<Item> = items(selection).filter {
        when (it.outcome) {
            Outcome.Add, is Outcome.Same, is Outcome.Question -> false
            // Without My Exercises nothing about the ones here changes but the fields they gain.
            is Outcome.Review -> selection.exercises
            is Outcome.Catalog, is Outcome.Own, is Outcome.Merge, is Outcome.Another -> true
        }
    }

    /** What the user has to answer before anything is brought in. */
    fun questions(selection: ImportSelection = ImportSelection(), decisions: ImportDecisions = ImportDecisions()): List<ImportQuestion> =
        items(selection).mapNotNull { (it.outcome as? Outcome.Question)?.question } + loggedQuestions(selection, decisions)

    /** What was logged under a catalog exercise with a value it may have a field for. */
    private fun loggedQuestions(selection: ImportSelection, decisions: ImportDecisions): List<ImportQuestion> {
        val candidates = existing.map { it.identity to it.name }
        val found = LinkedHashMap<Exercise, MutableList<Pair<EntryRecord, EntryFit>>>()
        for (entry in entries(selection)) {
            val item = exercises.find { it.id == entry.identity }
            val catalogs = when (val outcome = item?.outcome) {
                null -> ExerciseIdentity.match(entry.identity, entry.exercise, candidates)?.let { existing[it] }
                is Outcome.Same -> outcome.local
                is Outcome.Catalog -> outcome.local.takeIf { item.id !in decisions.keepsOwn }
                else -> null
            }?.takeIf { it.catalogKey != null } ?: continue
            val source = item?.record?.fields.orEmpty()
            val fit = EntryFit(
                entry.sets.map { it.values }, source, sureKeys(source, FieldFit(source, catalogs.fields).places),
                isOwn = item != null && item.record.catalogKey == null, catalogs.fields,
            )
            if (fit.moves == null && !fit.hasNowhere) found.getOrPut(catalogs) { mutableListOf() } += entry to fit
        }
        return found.mapNotNull { (catalogs, entries) -> ImportQuestion.logged(catalogs.catalogKey!!, catalogs.record(), entries) }
    }

    /** Why a name cannot be taken for an exercise of the file; null when it can. */
    fun refusal(name: String, item: Item, decisions: ImportDecisions): String? = when {
        name.exerciseKey.isEmpty() -> "The exercise needs a name."
        !isFree(name, item, decisions) -> "There is an exercise of this name already."
        else -> null
    }

    /** The name the field starts with: the first that is free. */
    fun suggestedName(item: Item, decisions: ImportDecisions): String =
        generateSequence(2) { it + 1 }.map { "${item.record.name.trim()} ($it)" }.first { isFree(it, item, decisions) }

    /** What an exercise that cannot go into the user's own of its name is called: the next that is free, or can take it in. */
    fun nextName(item: Item): String {
        val own = existing.filter { it.catalogKey == null }
        return when (val place = OwnExercises.place(item.record, own.map { it.record() })) {
            is OwnExercises.Place.New -> place.name
            is OwnExercises.Place.Into -> own[place.index].name
        }
    }

    private fun isFree(name: String, item: Item, decisions: ImportDecisions): Boolean {
        val arriving = exercises.filter { it.id != item.id }.mapNotNull { other ->
            when (other.outcome) {
                // The user's own here even with a key: one the catalog lacks.
                Outcome.Add, is Outcome.Own, is Outcome.Question -> other.record.name
                is Outcome.Catalog -> other.record.name.takeIf { other.id in decisions.keepsOwn }
                is Outcome.Another -> nextName(other)
                is Outcome.Merge -> decisions.renames[other.id]
                is Outcome.Same, is Outcome.Review -> null
            }
        }
        return (existing.filter { it.catalogKey == null }.map { it.name } + arriving).none { it.exerciseKey == name.exerciseKey }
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
            val records = file.exercises.orEmpty().filter { it.name.exerciseKey.isNotEmpty() }.map { it.withAKeyForEachField() }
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
                Item(
                    record,
                    when {
                        local == null -> Outcome.Add
                        local.catalogKey == null -> outcomeForOwn(record, local)
                        else -> outcomeForCatalogs(record, local, file)
                    },
                )
            }

            // The known ones are told apart without regard to case: a UUID has none.
            val (knownWorkouts, workouts) = file.workouts.orEmpty().distinctBy { it.id.uppercase() }.partition { it.id.uppercase() in knownWorkoutIds }
            val (knownTemplates, templates) = file.templates.orEmpty().distinctBy { it.id.uppercase() }.partition { it.id.uppercase() in knownTemplateIds }
            return ImportPlan(
                exercises = items,
                workouts = workouts, knownWorkoutCount = knownWorkouts.size,
                templates = templates, knownTemplateCount = knownTemplates.size,
                gyms = file.gyms.orEmpty(), machines = file.machines.orEmpty(), existing = existing,
            )
        }

        /** An exercise that is the catalog's only where every field has its place there: the catalog's keeps its own. */
        private fun outcomeForCatalogs(record: ExerciseRecord, local: Exercise, file: BackupFile): Outcome {
            val here = local.record()
            // Under one key it is one exercise, and how that is trained is the
            // catalog's: a file from an older one says it otherwise.
            val theirs = if (record.catalogKey == local.catalogKey) record.copy(sides = here.sides) else record
            return when (val fit = CatalogFit.of(theirs, here)) {
                CatalogFit.Fits -> differences(here, record).let { if (it.isEmpty()) Outcome.Same(local) else Outcome.Catalog(local, it) }
                is CatalogFit.Maybe -> {
                    val logged = file.workouts.orEmpty().flatMap { it.exercises } + file.templates.orEmpty().flatMap { it.exercises }
                    Outcome.Question(local, fit.places, ImportQuestion.described(record, fit.places, here, logged.filter { it.identity == record.identity }))
                }
                is CatalogFit.Not -> Outcome.Own(local, fit.misfit)
            }
        }

        private fun outcomeForOwn(record: ExerciseRecord, local: Exercise): Outcome {
            val here = local.record()
            OwnExercises.misfit(record, here)?.let { return Outcome.Another(local, it) }
            if (here.shape != record.shape) return Outcome.Merge(local)
            return differences(here, record).let { if (it.isEmpty()) Outcome.Same(local) else Outcome.Review(local, it) }
        }

        /**
         * The ways two exercises that are one can still disagree. The sides,
         * the help and the fields of a catalog exercise are the catalog's.
         */
        fun differences(local: ExerciseRecord, file: ExerciseRecord): List<Difference> = buildList {
            if (local.category.exerciseKey != file.category.exerciseKey) add(Difference.Category(local.category, file.category))
            if (file.muscleGroupNames.isNotEmpty() && local.muscleFiling != file.muscleFiling) {
                add(Difference.Muscles(local.muscleFiling, file.muscleFiling))
            }
            if (local.catalogKey != null) return@buildList
            val sides = ExerciseSides.of(local.sides) to ExerciseSides.of(file.sides)
            if (sides.first != sides.second) add(Difference.Sides(sides.first, sides.second))
            if (local.offersAssistance != file.offersAssistance) add(Difference.Assistance(local.offersAssistance, file.offersAssistance))
            if (local.fields.map { it.label.exerciseKey } != file.fields.map { it.label.exerciseKey }) {
                add(Difference.FieldOrder(local.fields.map { it.label }, file.fields.map { it.label }))
            }
        }
    }
}

/** The app never gives two fields of an exercise one key. A file that somebody wrote by hand may, and must not end the import. */
private fun ExerciseRecord.withAKeyForEachField(): ExerciseRecord {
    val taken = mutableSetOf<String>()
    return copy(
        fields = fields.mapIndexed { index, field ->
            if (taken.add(field.key)) return@mapIndexed field
            field.copy(key = freeKey(index + 1, taken + fields.map { it.key })).also { taken += it.key }
        },
    )
}

/** The user's answers. Without one, what is here stays as it is, and nobody guesses. */
data class ImportDecisions(
    /** The differences in which an exercise takes the file's side. */
    val fromFile: Map<ExerciseIdentity, Set<ImportPlan.Difference>> = emptyMap(),
    /** The answers to [ImportPlan.questions]. */
    val answers: Map<ImportQuestion.Id, ImportQuestion.Answer> = emptyMap(),
    /** Those that are the catalog's and are to be the user's own all the same. */
    val keepsOwn: Set<ExerciseIdentity> = emptySet(),
    /** Another name for one that would be merged into the user's own of its name. */
    val renames: Map<ExerciseIdentity, String> = emptyMap(),
    /** Where the fields go of one that is merged; without one, as [FieldMapping.suggested] has it. */
    val mappings: Map<ExerciseIdentity, FieldMapping> = emptyMap(),
)
