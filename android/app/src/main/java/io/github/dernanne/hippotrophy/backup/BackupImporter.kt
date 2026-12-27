package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.converted
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant

data class ImportSelection(val exercises: Boolean = true, val workouts: Boolean = true, val templates: Boolean = true) {
    val isEmpty: Boolean get() = !exercises && !workouts && !templates
}

/** What of the store an import has to know. */
class ImportState(
    val exercises: List<Exercise>,
    val gyms: List<Gym>,
    val machines: List<Machine>,
    val gymMachines: Set<GymMachine>,
    /** The exercises and machines that have a photo. */
    val photoOwners: Set<String>,
)

/** What an import writes. */
class ImportResult(
    val exercises: List<Exercise>,
    val gyms: List<Gym>,
    val machines: List<Machine>,
    val gymMachines: List<GymMachine>,
    val photos: List<Photo>,
    val workouts: List<WorkoutWithEntries>,
    /** How far the templates already here move back, behind the new ones. */
    val templateShift: Int,
    val summary: ImportSummary,
)

/**
 * Works out what a plan and the answers to it write into the store, without
 * writing it. The rules are those of `BackupImporter.swift`.
 *
 * [arrivingPhoto] makes a picture of the file one the app stores, or null.
 */
class BackupImporter(
    private val state: ImportState,
    private val plan: ImportPlan,
    private val decisions: ImportDecisions = ImportDecisions(),
    private val selection: ImportSelection = ImportSelection(),
    private val photos: Map<String, ByteArray> = emptyMap(),
    private val arrivingPhoto: (ByteArray) -> ByteArray? = { it },
) {
    /** Where an entry of the file ends up. */
    private class Target(
        val exerciseId: String,
        /** The file's field keys → the exercise's, where that is known. */
        val keyRewrite: Map<String, String> = emptyMap(),
        /**
         * Whether the entry's values are lined up with the exercise's fields.
         * Not when the file's exercise was not brought in: its values then
         * stay as they were logged.
         */
        val aligns: Boolean = true,
    )

    private val summary = ImportSummary()
    private val exercises = state.exercises.associateByTo(LinkedHashMap()) { it.id }
    private val gyms = state.gyms.toMutableList()
    private val machines = state.machines.toMutableList()
    private val gymMachines = state.gymMachines.toMutableSet()
    private val newPhotos = LinkedHashMap<String, Photo>()
    private val resolved = mutableMapOf<ExerciseIdentity, Target>()

    fun run(): ImportResult {
        if (selection.exercises) plan.exercises.forEach(::bring)
        bringGyms()

        val written = mutableListOf<WorkoutWithEntries>()
        if (selection.workouts) {
            plan.workouts.mapTo(written) { record ->
                val workout = Workout(
                    id = record.id.uppercase(), name = record.name, date = record.date, notes = record.notes,
                    durationSeconds = record.durationSeconds, gymId = record.gym?.let(::gym)?.id,
                    heartRate = record.heartRate, energy = record.energy, healthImport = record.healthImport,
                )
                WorkoutWithEntries(workout, entries(workout.id, record.exercises))
            }
            summary.workoutsAdded = plan.workouts.size
            summary.workoutsSkipped = plan.knownWorkoutCount
        }
        if (selection.templates) {
            // The file's stand first, in its order: what was just brought in
            // is what is wanted next.
            plan.templates.mapIndexedTo(written) { index, record ->
                val template = Workout(
                    id = record.id.uppercase(), name = record.name, date = Instant.EPOCH, notes = record.notes,
                    gymId = record.gym?.let(::gym)?.id, isTemplate = true, templateOrder = index,
                    plannedFor = record.plannedFor, deletedAt = record.deletedAt,
                )
                WorkoutWithEntries(template, entries(template.id, record.exercises))
            }
            summary.templatesAdded = plan.templates.size
            summary.templatesSkipped = plan.knownTemplateCount
        }
        return ImportResult(
            exercises.values.toList(), gyms, machines, gymMachines.toList(), newPhotos.values.toList(), written,
            templateShift = if (selection.templates) plan.templates.size else 0, summary,
        )
    }

    // Exercises

    private fun bring(item: ImportPlan.Item) {
        val record = item.record
        when (val outcome = item.outcome) {
            ImportPlan.Outcome.Add -> {
                add(item, record.name)
                summary.exercisesAdded++
            }
            is ImportPlan.Outcome.Same -> {
                adopt(record, outcome.local.id)
                resolved[item.id] = byTitle(record, outcome.local)
                // Every app has the catalog: one found unchanged is no news.
                if (record.catalogKey == null) summary.exercisesUnchanged++
            }
            is ImportPlan.Outcome.Review -> {
                adopt(record, outcome.local.id)
                val target = byTitle(record, outcome.local)
                val taken = outcome.differences.filter { it in decisions.fromFile[item.id].orEmpty() }
                taken.forEach { take(it, record, target) }
                resolved[item.id] = target
                if (taken.isEmpty()) summary.exercisesUnchanged++ else summary.exercisesUpdated++
            }
            is ImportPlan.Outcome.Conflict -> settle(item, outcome.local)
        }
    }

    private fun settle(item: ImportPlan.Item, local: Exercise) {
        val record = item.record
        when (val resolution = decisions.conflicts[item.id]) {
            is Resolution.Rename -> if (plan.refusal(resolution.name, item, decisions) == null) {
                add(item, resolution.name.trim())
                summary.exercisesRenamed++
                return
            }
            Resolution.Merge -> mergedFields(record.fields, local.fields)?.let { merged ->
                update(local.id) { it.copy(fields = merged.fields) }
                adopt(record, local.id)
                resolved[item.id] = Target(local.id, merged.keyRewrite)
                summary.exercisesMerged++
                return
            }
            Resolution.Skip, null -> {}
        }
        // Also what an answer that cannot be carried out comes to.
        resolved[item.id] = Target(local.id, aligns = false)
        if (local.catalogKey != null) {
            adoptRest(record, local.id)
            summary.exercisesMatchedToCatalog++
        } else {
            summary.exercisesSkipped++
        }
    }

    private fun take(difference: ImportPlan.Difference, record: ExerciseRecord, target: Target) = update(target.exerciseId) { exercise ->
        when (difference) {
            is ImportPlan.Difference.Category -> exercise.copy(category = categoryName(difference.file))
            is ImportPlan.Difference.Muscles -> exercise.copy(
                muscles = muscles(record.muscleGroupNames), secondaryMuscles = muscles(record.secondaryMuscleGroupNames),
            )
            is ImportPlan.Difference.Sides -> exercise.copy(sides = difference.file)
            is ImportPlan.Difference.Assistance -> exercise.copy(offersAssistance = difference.file)
            is ImportPlan.Difference.FieldOrder -> {
                val order = record.fields.mapNotNull { target.keyRewrite[it.key] }
                exercise.copy(fields = exercise.fields.sortedBy { field -> order.indexOf(field.key).let { if (it < 0) order.size else it } })
            }
        }
    }

    private fun add(item: ImportPlan.Item, name: String) {
        val added = insert(item.record, name)
        adoptPhoto(item.record.photo, item.record.photoFraming, added.id)
        resolved[item.id] = Target(added.id)
    }

    private fun insert(record: ExerciseRecord, name: String): Exercise {
        val exercise = Exercise(
            name = name,
            orderIndex = (exercises.values.maxOfOrNull { it.orderIndex } ?: -1) + 1,
            category = categoryName(record.category),
            muscles = muscles(record.muscleGroupNames),
            secondaryMuscles = muscles(record.secondaryMuscleGroupNames),
            tracksSets = record.tracksSets,
            sides = ExerciseSides.of(record.sides),
            offersAssistance = record.offersAssistance,
            fields = record.fields,
            // Only if nothing here has the key; the catalog sync settles the rest.
            catalogKey = record.catalogKey?.takeIf { key -> exercises.values.none { it.catalogKey == key } },
            restSeconds = record.restSeconds,
        )
        exercises[exercise.id] = exercise
        return exercise
    }

    private inline fun update(id: String, change: (Exercise) -> Exercise) {
        exercises[id] = change(exercises.getValue(id))
    }

    /** Never a question: a rest or a photo here stays, and one lacking here comes from the file. */
    private fun adopt(record: ExerciseRecord, id: String) {
        adoptRest(record, id)
        // A catalog exercise has the catalog's picture.
        if (exercises.getValue(id).catalogKey == null) adoptPhoto(record.photo, record.photoFraming, id)
    }

    private fun adoptRest(record: ExerciseRecord, id: String) = update(id) { it.copy(restSeconds = it.restSeconds ?: record.restSeconds) }

    private fun adoptPhoto(name: String?, framing: FramingRecord?, ownerId: String) {
        if (name == null || ownerId in state.photoOwners || ownerId in newPhotos) return
        val data = photos[name]?.let(arrivingPhoto)
        if (data == null) {
            summary.photosMissing++
            return
        }
        newPhotos[ownerId] = if (framing == null) Photo(ownerId, data) else Photo(ownerId, data, framing.x, framing.y, framing.zoom)
        summary.photosAdded++
    }

    /** Two devices key the same field differently, so a field is found by title and type. */
    private fun byTitle(record: ExerciseRecord, local: Exercise): Target {
        val rewrite = matchingFields(record.fields, local.fields)
        return Target(local.id, rewrite.mapNotNull { (from, to) -> to?.let { from to it } }.toMap())
    }

    private fun categoryName(raw: String): String = ExerciseCategory.resolve(raw)?.title ?: ""

    private fun muscles(raw: List<String>): List<String> {
        val names = raw.map { it.trim() }.filter { it.isNotEmpty() }
        summary.unknownMuscles += names.filter { MuscleGroup.of(it) == null }.map { it.exerciseKey }
        return names.mapNotNull { MuscleGroup.of(it)?.raw }.distinct()
    }

    // Gyms and machines: found by name, and made where there is none

    private fun gym(name: String): Gym? {
        if (name.exerciseKey.isEmpty()) return null
        return gyms.find { it.name.exerciseKey == name.exerciseKey } ?: Gym(name = name.trim()).also {
            gyms += it
            summary.gymsAdded++
        }
    }

    private fun machine(name: String): Machine? {
        if (name.exerciseKey.isEmpty()) return null
        return machines.find { it.name.exerciseKey == name.exerciseKey } ?: Machine(name = name.trim()).also {
            machines += it
            summary.machinesAdded++
        }
    }

    private fun bringGyms() {
        for (record in plan.machines) {
            machine(record.name)?.let { adoptPhoto(record.photo, record.photoFraming, it.id) }
        }
        for (record in plan.gyms) {
            val gym = gym(record.name) ?: continue
            record.machines.mapNotNull(::machine).forEach { gymMachines += GymMachine(gym.id, it.id) }
        }
    }

    // Workouts and templates

    private val newInFile = plan.exercises.filter { it.outcome == ImportPlan.Outcome.Add }.map { it.id }.toSet()

    /**
     * The exercise an entry hangs on when the file's exercises did not settle
     * it: one here of that name — unless the plan found that it is another
     * one —, or else one made from the entry, so none is left without one.
     */
    private fun target(entry: EntryRecord): Target = resolved.getOrPut(entry.identity) {
        if (entry.identity !in newInFile) {
            val candidates = exercises.values.toList()
            ExerciseIdentity.match(entry.identity, entry.exercise, candidates.map { it.identity to it.name })?.let {
                return@getOrPut Target(candidates[it].id, aligns = false)
            }
        }
        // What the exercise was like is not in the file; the entry is the
        // only evidence there is.
        val first = entry.sets.firstOrNull()?.values.orEmpty()
        fun fieldType(value: LoggedValue) = if (value.type == FieldType.Assistance.raw) FieldType.Weight.raw else value.type
        val types = first.map(::fieldType)
        val isWeightTraining = FieldType.Weight.raw in types && FieldType.Reps.raw in types
        val tracksSets = entry.sets.size > 1 || isWeightTraining
        val hasSides = entry.sets.any { it.side != SetSide.Both.raw } || isWeightTraining
        val record = ExerciseRecord(
            name = entry.exercise,
            category = if (tracksSets) ExerciseCategory.Strength.title else "",
            muscleGroupNames = emptyList(), secondaryMuscleGroupNames = emptyList(),
            tracksSets = tracksSets,
            sides = (if (hasSides) ExerciseSides.Either else ExerciseSides.Both).raw,
            offersAssistance = Assistance.of(entry.assistance) != Assistance.Unassisted,
            fields = first.map {
                if (it.type == FieldType.Assistance.raw) Field(it.key, FieldType.Weight.displayName, FieldType.Weight.raw) else Field(it.key, it.label, it.type)
            },
        )
        summary.exercisesAdded++
        Target(insert(record, entry.exercise).id)
    }

    private fun entries(workoutId: String, records: List<EntryRecord>): List<Entry> {
        // The file's group numbers mean nothing outside this workout.
        val supersetIds = mutableMapOf<Int, String>()
        return records.mapIndexed { index, record ->
            val target = target(record)
            val exercise = exercises.getValue(target.exerciseId)
            val assistance = Assistance.of(record.assistance)
            val scale = EffortScale.of(record.effortScale)
            val numbers = mutableMapOf<String, Int>()
            val sets = record.sets.map { set ->
                val number = numbers.merge(set.side, 1, Int::plus)!!
                LoggedSet(
                    number = number, side = set.side, effort = scale.accepted(set.effort),
                    supersetPosition = set.supersetPosition.takeIf { record.supersetGroup != null },
                    sideOrder = set.sideOrder, done = set.done, doneAt = set.doneAt.takeIf { set.done },
                    timing = set.timing?.let { timing -> timing.copy(pauses = timing.pauses.filter { it.from <= it.to }) },
                    values = if (target.aligns) aligned(set.values, exercise.fields, target.keyRewrite, assistance) else set.values,
                )
            }
            Entry(
                workoutId = workoutId, orderIndex = index, exerciseId = exercise.id, name = exercise.name, catalogKey = exercise.catalogKey,
                notes = record.notes, instructions = record.instructions, mode = UnilateralMode.of(record.mode),
                assistance = assistance, effortScale = scale,
                supersetId = record.supersetGroup?.let { supersetIds.getOrPut(it, ::newId) },
                machineId = record.machine?.let(::machine)?.id, startSide = record.startSide, sets = sets,
            )
        }
    }
}

/**
 * Lines a set's values up with an exercise's fields: a value for every field,
 * titled, typed and placed like it. A value of no field stays where it was.
 */
fun aligned(values: List<LoggedValue>, fields: List<Field>, keyRewrite: Map<String, String>, assistance: Assistance): List<LoggedValue> {
    val placed = values.mapIndexedTo(mutableListOf()) { index, value -> index to value.copy(key = keyRewrite[value.key] ?: value.key) }
    fields.forEachIndexed { index, field ->
        val type = assistance.loggedType(field.type)
        val label = assistance.loggedLabel(field.type, field.label)
        val at = placed.indexOfFirst { it.second.key == field.key }
        if (at >= 0) {
            placed[at] = index to placed[at].second.converted(type).copy(label = label)
        } else {
            placed += index to LoggedValue(field.key, label, type)
        }
    }
    return placed.sortedBy { it.first }.map { it.second }
}
