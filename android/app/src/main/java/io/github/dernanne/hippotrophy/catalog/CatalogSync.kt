package io.github.dernanne.hippotrophy.catalog

import io.github.dernanne.hippotrophy.backup.ExerciseShape
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.exerciseKey

/**
 * Brings the stored exercises in line with the catalog, at every start and
 * after an import. The rules are those of `CatalogSync.swift`.
 */
class CatalogSync(
    private val catalog: Catalog,
    private val storedExercises: List<Exercise>,
    private val storedEntries: List<Entry>,
) {
    private val exercises = storedExercises.sortedBy { it.orderIndex }.associateByTo(LinkedHashMap()) { it.id }
    private val entries = storedEntries.associateByTo(LinkedHashMap()) { it.id }

    /** What differs from the store. */
    class Changes(
        val exercises: List<Exercise>,
        val deletedExerciseIds: Set<String>,
        val entries: List<Entry>,
        val deletedEntryIds: Set<String>,
        /** Exercises of the user's own that were made here, beside the catalog's. */
        val madeOwn: Set<String>,
    ) {
        val isEmpty: Boolean get() = exercises.isEmpty() && deletedExerciseIds.isEmpty() && entries.isEmpty() && deletedEntryIds.isEmpty()
    }

    fun run(): Changes {
        settleExercises()
        moveEntriesToTheirSides()
        pullEntriesAlong()
        val exercisesBefore = storedExercises.associateBy { it.id }
        val entriesBefore = storedEntries.associateBy { it.id }
        return Changes(
            exercises = exercises.values.filter { it != exercisesBefore[it.id] },
            deletedExerciseIds = exercisesBefore.keys - exercises.keys,
            entries = entries.values.filter { it != entriesBefore[it.id] },
            deletedEntryIds = entriesBefore.keys - entries.keys,
            madeOwn = exercises.values.filter { it.catalogKey == null }.map { it.id }.toSet() - exercisesBefore.keys,
        )
    }

    private fun nextIndex() = (exercises.values.maxOfOrNull { it.orderIndex } ?: -1) + 1

    private fun settleExercises() {
        val used = entries.values.filter { it.belongsInHistory }.map { it.exerciseId }.toSet()
        val placed = mutableSetOf<String>()
        val own = exercises.values.filter { it.catalogKey == null }.reversed().associateBy { it.name.exerciseKey }

        for (exercise in exercises.values.toList()) {
            val key = exercise.catalogKey ?: continue
            val known = catalog.byKey[key]
            when {
                known != null && placed.add(key) -> exercises[exercise.id] = known.settle(exercise)
                // One the catalog dropped is the user's own from now on, if it was ever trained.
                exercise.id in used -> exercises[exercise.id] = exercise.copy(catalogKey = null)
                else -> delete(exercise.id)
            }
        }
        for (known in catalog.exercises) {
            if (!placed.add(known.key)) continue
            // The user's own that is the same exercise becomes the catalog's.
            val same = own[known.name.exerciseKey]?.takeIf { isSame(it, known) }
            val settled = same?.let(known::settle) ?: known.exercise(nextIndex())
            exercises[settled.id] = settled
        }
    }

    private fun isSame(own: Exercise, known: CatalogExercise): Boolean {
        val catalogs = known.exercise(0)
        return own.category.exerciseKey == (known.category ?: ExerciseCategory.Strength.title).exerciseKey &&
            ExerciseShape.of(own.tracksSets, own.fields) == ExerciseShape.of(catalogs.tracksSets, catalogs.fields) &&
            own.sides.canMerge(into = catalogs.sides) &&
            (own.muscles.isEmpty() || isFiledLike(own, known))
    }

    /** Without secondary muscles of its own, the main ones may name some of the catalog's secondary ones. */
    private fun isFiledLike(own: Exercise, known: CatalogExercise): Boolean {
        val main = known.muscleGroupNames.toSet()
        val secondary = known.secondaryMuscleGroupNames.toSet()
        val mine = own.muscles.toSet()
        if (own.secondaryMuscles.isNotEmpty()) return mine == main && own.secondaryMuscles.toSet() == secondary
        return mine.containsAll(main) && (main + secondary).containsAll(mine)
    }

    private fun delete(exerciseId: String) {
        exercises -= exerciseId
        for (entry in entries.values.filter { it.exerciseId == exerciseId }) {
            entries -= entry.id
            // What is left of a superset of two is none.
            val rest = entry.supersetId?.let { id -> entries.values.filter { it.supersetId == id } }.orEmpty()
            rest.singleOrNull()?.let { partner ->
                entries[partner.id] = partner.copy(supersetId = null, sets = partner.sets.map { it.copy(supersetPosition = null) })
            }
        }
    }

    /**
     * An entry logged one-sided on an exercise that is trained with both sides
     * belongs to the one-sided exercise, the catalog's or one of the user's own.
     */
    private fun moveEntriesToTheirSides() {
        for (entry in entries.values.toList()) {
            val exercise = exercises[entry.exerciseId]?.takeIf { it.tracksSets } ?: continue
            val known = catalog.byKey[exercise.catalogKey] ?: continue
            when (ExerciseSides.of(known.sides)) {
                ExerciseSides.Either -> {}
                ExerciseSides.One -> if (entry.mode == UnilateralMode.Bilateral) entries[entry.id] = entry.copy(mode = UnilateralMode.OneSided)
                ExerciseSides.Both -> if (entry.mode != UnilateralMode.Bilateral) {
                    val variant = catalog.exercises.find { it.unilateralOf == known.key }
                    val target = if (variant != null) exercises.values.find { it.catalogKey == variant.key } else ownVariant(known)
                    if (target != null) {
                        entries[entry.id] = entry.copy(exerciseId = target.id, catalogKey = target.catalogKey, name = target.name)
                    }
                }
            }
        }
    }

    /** The user's own one-sided exercise beside the catalog's; null when one of that name logs something else. */
    private fun ownVariant(known: CatalogExercise): Exercise? {
        val name = "${known.name} (Unilateral)"
        exercises.values.find { it.catalogKey == null && it.name.exerciseKey == name.exerciseKey }?.let { own ->
            return own.takeIf { it.isPlainSetsAndReps }
        }
        return Exercise(
            name = name, orderIndex = nextIndex(), category = ExerciseCategory.Strength.title,
            muscles = known.muscleGroupNames, secondaryMuscles = known.secondaryMuscleGroupNames, tracksSets = true,
            sides = ExerciseSides.One, offersAssistance = false, fields = Exercise.standardFields,
        ).also { exercises[it.id] = it }
    }

    private fun pullEntriesAlong() {
        for (entry in entries.values.toList()) {
            val exercise = exercises[entry.exerciseId] ?: continue
            val name = if (exercise.catalogKey != null) exercise.name else entry.name
            if (entry.catalogKey != exercise.catalogKey || entry.name != name) {
                entries[entry.id] = entry.copy(catalogKey = exercise.catalogKey, name = name)
            }
        }
    }
}
