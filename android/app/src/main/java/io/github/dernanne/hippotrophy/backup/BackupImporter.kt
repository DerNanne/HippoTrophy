package io.github.dernanne.hippotrophy.backup

import io.github.dernanne.hippotrophy.exercises.ExerciseShelf
import io.github.dernanne.hippotrophy.exercises.FieldFit
import io.github.dernanne.hippotrophy.exercises.asFields
import io.github.dernanne.hippotrophy.exercises.sureKeys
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
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant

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
    catalogKeys: Set<String>,
    private val plan: ImportPlan,
    private val decisions: ImportDecisions = ImportDecisions(),
    private val selection: ImportSelection = ImportSelection(),
    private val photos: Map<String, ByteArray> = emptyMap(),
    private val arrivingPhoto: (ByteArray) -> ByteArray? = { it },
) {
    /** Where an entry of the file ends up, as long as that has a field for each of its values. */
    private class Target(
        val exerciseId: String,
        /** The fields the file describes the exercise with; none where it does not. */
        val source: List<Field> = emptyList(),
        /** Their keys → those of the exercise's fields. */
        val keyRewrite: Map<String, String> = emptyMap(),
        /** Whether it is one of the user's own in the file. */
        val isOwn: Boolean = false,
        /** Whether the file says what the exercise is. */
        val isDescribed: Boolean = true,
    )

    private val summary = ImportSummary()
    private val shelf = ExerciseShelf(state.exercises, catalogKeys)
    private val questions = plan.questions(selection, decisions).associateBy { it.id }
    private val gyms = state.gyms.toMutableList()
    private val machines = state.machines.toMutableList()
    private val gymMachines = state.gymMachines.toMutableSet()
    private val newPhotos = LinkedHashMap<String, Photo>()
    private val resolved = mutableMapOf<ExerciseIdentity, Target>()

    fun run(): ImportResult {
        plan.items(selection).forEach { resolved[it.id] = bring(it) }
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
            shelf.exercises, gyms, machines, gymMachines.toList(), newPhotos.values.toList(), written,
            templateShift = if (selection.templates) plan.templates.size else 0, summary,
        )
    }

    // Exercises

    private fun bring(item: ImportPlan.Item): Target {
        val record = item.record
        return when (val outcome = item.outcome) {
            // One the catalog has, or a newer one, keeps its key.
            ImportPlan.Outcome.Add -> if (record.catalogKey == null) settle(record) else {
                val added = shelf.insert(known(record), record.name)
                adoptPhoto(record.photo, record.photoFraming, added.id)
                summary.exercisesAdded++
                same(record, added.id)
            }
            is ImportPlan.Outcome.Same -> {
                // Every app has the catalog: one found unchanged is no news.
                if (record.catalogKey == null && selection.exercises) summary.exercisesUnchanged++
                same(record, outcome.local.id)
            }
            is ImportPlan.Outcome.Review -> same(record, outcome.local.id).also { target ->
                if (!selection.exercises) return@also
                val taken = outcome.differences.filter { it in decisions.fromFile[item.id].orEmpty() }
                taken.forEach { take(it, record, target) }
                if (taken.isEmpty()) summary.exercisesUnchanged++ else summary.exercisesUpdated++
            }
            is ImportPlan.Outcome.Catalog -> if (item.id in decisions.keepsOwn) settle(record).also { summary.keptAsOwn += it.exerciseId } else {
                summary.exercisesMatchedToCatalog++
                same(record, outcome.local.id)
            }
            is ImportPlan.Outcome.Question -> {
                val answer = decisions.answers[outcome.question.id]
                val rewrite = outcome.question.keyRewrite(record.fields, outcome.places, answer)
                // Without an answer nobody guesses: it stays what it was.
                if (rewrite == null) settle(record).also { if (answer == ImportQuestion.Answer.Own) summary.keptAsOwn += it.exerciseId } else {
                    summary.exercisesMatchedToCatalog++
                    same(record, outcome.local.id, rewrite)
                }
            }
            is ImportPlan.Outcome.Own, is ImportPlan.Outcome.Another -> settle(record)
            is ImportPlan.Outcome.Merge -> {
                val name = decisions.renames[item.id]?.takeIf { plan.refusal(it, item, decisions) == null }
                val mapping = decisions.mappings[item.id].takeIf { name == null }
                val merged = mapping?.let { shelf.merge(known(record), into = shelf[outcome.local.id]!!, it) }
                if (merged != null) settled(record, merged) else settle(if (name == null) record else record.copy(name = name.trim()), isRenamed = name != null)
            }
        }
    }

    /** The exercise here that is the file's. Two devices key the same field differently, so a field is found by title and type. */
    private fun same(
        record: ExerciseRecord, id: String,
        keyRewrite: Map<String, String> = sureKeys(record.fields, FieldFit(record.fields, shelf[id]!!.fields).places),
    ): Target {
        adopt(record, id)
        return Target(id, record.fields, keyRewrite, isOwn = record.catalogKey == null)
    }

    /** The user's own exercise that the file's is here. */
    private fun settle(record: ExerciseRecord, isRenamed: Boolean = false): Target = settled(record, shelf.settle(known(record)), isRenamed)

    private fun settled(record: ExerciseRecord, settled: ExerciseShelf.Settled, isRenamed: Boolean = false): Target {
        val exercise = settled.exercise
        if (settled.isNew) {
            adoptPhoto(record.photo, record.photoFraming, exercise.id)
            if (isRenamed || exercise.name.exerciseKey != record.name.exerciseKey) summary.exercisesRenamed++ else summary.exercisesAdded++
        } else {
            adopt(record, exercise.id)
            summary.exercisesMerged++
        }
        return Target(exercise.id, record.fields, settled.keyRewrite, isOwn = record.catalogKey == null)
    }

    private fun take(difference: ImportPlan.Difference, record: ExerciseRecord, target: Target) = update(target.exerciseId) { exercise ->
        when (difference) {
            is ImportPlan.Difference.Category -> exercise.copy(category = ExerciseCategory.resolve(difference.file)?.title ?: "")
            is ImportPlan.Difference.Muscles -> known(record).let {
                exercise.copy(muscles = it.muscleGroupNames, secondaryMuscles = it.secondaryMuscleGroupNames)
            }
            is ImportPlan.Difference.Sides -> exercise.copy(sides = difference.file)
            is ImportPlan.Difference.Assistance -> exercise.copy(offersAssistance = difference.file)
            is ImportPlan.Difference.FieldOrder -> {
                val order = record.fields.mapNotNull { target.keyRewrite[it.key] }
                exercise.copy(fields = exercise.fields.sortedBy { field -> order.indexOf(field.key).let { if (it < 0) order.size else it } })
            }
        }
    }

    private fun update(id: String, change: (Exercise) -> Exercise) = shelf.put(change(shelf[id]!!))

    /**
     * Never a question: a rest or a photo here stays, and one lacking here
     * comes from the file. Without My Exercises, one that is here gains the
     * fields the workouts need, and nothing else.
     */
    private fun adopt(record: ExerciseRecord, id: String) {
        if (!selection.exercises) return
        update(id) { it.copy(restSeconds = it.restSeconds ?: record.restSeconds) }
        // A catalog exercise has the catalog's picture.
        if (shelf[id]!!.catalogKey == null) adoptPhoto(record.photo, record.photoFraming, id)
    }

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

    /** The file's exercise with the muscles the app knows. */
    private fun known(record: ExerciseRecord) =
        record.copy(muscleGroupNames = muscles(record.muscleGroupNames), secondaryMuscleGroupNames = muscles(record.secondaryMuscleGroupNames))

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

    /**
     * The exercise an entry hangs on when the file's exercises did not settle
     * it: one here of that name, or else one made from the entry, so none is
     * left without one. Nothing says then how the file's fields relate to its:
     * every entry speaks for itself.
     */
    private fun target(entry: EntryRecord): Target = resolved.getOrPut(entry.identity) {
        val here = shelf.exercises
        val known = ExerciseIdentity.match(entry.identity, entry.exercise, here.map { it.identity to it.name })?.let { here[it] }
        val exercise = known ?: shelf.settle(madeUp(entry)).exercise.also { summary.exercisesAdded++ }
        Target(exercise.id, isDescribed = false)
    }

    /** The entry on its exercise, or on an own one where that has no field for something logged in it. */
    private fun hung(entry: Entry, record: EntryRecord): Entry {
        val target = target(record)
        val exercise = shelf[target.exerciseId]!!
        val id: ImportQuestion.Id = ImportQuestion.Id.Logged(exercise.catalogKey.orEmpty())
        // Several sets of what the catalog has logged once: only where nothing
        // but the entry says what it is.
        val fitsSets = exercise.tracksSets || target.isDescribed || record.catalogKey != null || record.sets.size < 2
        val answer = decisions.answers[id]
        var isAsked = false
        val hung = shelf.hang(entry, exercise, target.source, target.keyRewrite, target.isOwn, fitsSets) {
            isAsked = !it.hasNowhere
            questions[id]?.moves(it, answer)
        }
        if (hung.instead?.isNew == true) summary.exercisesAdded++
        if (isAsked && answer == ImportQuestion.Answer.Own && shelf.isCatalogs(exercise)) hung.instead?.let { summary.keptAsOwn += it.exercise.id }
        return hung.entry
    }

    private fun entries(workoutId: String, records: List<EntryRecord>): List<Entry> {
        // The file's group numbers mean nothing outside this workout.
        val supersetIds = mutableMapOf<Int, String>()
        return records.mapIndexed { index, record ->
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
                    values = set.values,
                )
            }
            val entry = Entry(
                workoutId = workoutId, orderIndex = index, exerciseId = "", name = record.exercise,
                notes = record.notes, instructions = record.instructions, mode = UnilateralMode.of(record.mode),
                assistance = assistance, effortScale = scale,
                supersetId = record.supersetGroup?.let { supersetIds.getOrPut(it, ::newId) },
                machineId = record.machine?.let(::machine)?.id, startSide = record.startSide, sets = sets,
            )
            hung(entry, record)
        }
    }
}

/**
 * An exercise nobody describes, as far as an entry says it. Several sets say
 * that it has sets, and weight with reps almost certainly does; that some were
 * logged is the only evidence that it has sides.
 */
private fun madeUp(entry: EntryRecord): ExerciseRecord {
    val fields = entry.sets.firstOrNull()?.values.orEmpty().distinctBy { it.key }.asFields
    val types = fields.map { it.type }
    val isWeightTraining = FieldType.Weight.raw in types && FieldType.Reps.raw in types
    val tracksSets = entry.sets.size > 1 || isWeightTraining
    val hasSides = entry.sets.any { it.side != SetSide.Both.raw } || isWeightTraining
    return ExerciseRecord(
        name = entry.exercise,
        category = if (tracksSets) ExerciseCategory.Strength.title else "",
        muscleGroupNames = emptyList(), secondaryMuscleGroupNames = emptyList(),
        tracksSets = tracksSets,
        sides = (if (hasSides) ExerciseSides.Either else ExerciseSides.Both).raw,
        offersAssistance = Assistance.of(entry.assistance) != Assistance.Unassisted,
        fields = fields,
    )
}
