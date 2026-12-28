package io.github.dernanne.hippotrophy.data

import androidx.room.withTransaction
import io.github.dernanne.hippotrophy.backup.BackupExporter
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ExportContents
import io.github.dernanne.hippotrophy.backup.ExportSelection
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.backup.ImportSummary
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.ExerciseNaming
import io.github.dernanne.hippotrophy.exercises.ExtraValues
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.exercises.following
import io.github.dernanne.hippotrophy.exercises.merged
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.photos.PhotoEdit
import io.github.dernanne.hippotrophy.sync.DocumentDao
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.TemplateShelf
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The one way to change what is stored. Each change is one transaction. */
class Library(
    private val database: LibraryDatabase,
    private val catalog: Catalog,
    private val arrivingPhoto: (ByteArray) -> ByteArray?,
    /** Told of exercises that are the user's own for good, so that the review does not ask about them. */
    private val onKeptOwn: (Set<String>) -> Unit = {},
    /** Whether the extra values of an import wait for a sync, which settles them then; without a server they are settled with it. */
    private val leavesExtraValues: () -> Boolean = { false },
) {
    val dao: LibraryDao = database.library()
    internal val documents: DocumentDao = database.documents()

    suspend fun syncCatalog() = onKeptOwn(change { applyCatalog() })

    /** Gives every value in a workout or template a field of its exercise — see [ExtraValues]. True where one had none. */
    suspend fun settleExtraValues(): Boolean = change { applyExtraValues() }

    suspend fun plan(backup: BackupPackage): ImportPlan = withContext(Dispatchers.Default) {
        ImportPlan.of(
            backup.file, dao.exercises(), dao.workoutIds(templates = false).toSet(), dao.workoutIds(templates = true).toSet(),
            catalog.byKey.keys,
        )
    }

    suspend fun import(backup: BackupPackage, plan: ImportPlan, decisions: ImportDecisions, selection: ImportSelection, at: Instant = Instant.now()): ImportSummary {
        val (summary, made) = change { bring(backup, plan, decisions, selection, at) }
        // Only once it is stored.
        onKeptOwn(summary.keptAsOwn + made)
        return summary
    }

    /** And the exercises that the catalog made of the user's own. */
    private suspend fun bring(backup: BackupPackage, plan: ImportPlan, decisions: ImportDecisions, selection: ImportSelection, at: Instant): Pair<ImportSummary, Set<String>> {
        val state = ImportState(dao.exercises(), dao.gyms(), dao.machines(), dao.gymMachines().toSet(), dao.photoOwners().toSet())
        val result = BackupImporter(state, catalog.byKey.keys, plan, decisions, selection, backup.photos, arrivingPhoto).run()
        dao.putExercises(result.exercises)
        dao.putGyms(result.gyms)
        dao.putMachines(result.machines)
        dao.putGymMachines(result.gymMachines)
        dao.putPhotos(result.photos)
        if (result.templateShift > 0) dao.shiftTemplates(result.templateShift)
        dao.insertWorkouts(result.workouts.map { it.workout })
        dao.putEntries(result.workouts.flatMap { it.entries })
        val made = applyCatalog()
        if (!leavesExtraValues()) applyExtraValues()
        // The file may bring what has had its time.
        tidyUp(at)
        return result.summary to made
    }

    suspend fun exportable(): ExportContents = change {
        val own = dao.exercises().filter { it.catalogKey == null }.map { it.id }.toSet()
        val machines = dao.machines().map { it.id }.toSet()
        val photos = dao.photoSizes()
        val (templates, trained) = dao.workouts().map { it.workout }.partition { it.isTemplate }
        ExportContents(
            exercises = own.size, workouts = trained.size, measured = trained.count { it.heartRate != null || it.energy != null }, templates = templates.size,
            exercisePhotos = photos.filter { it.ownerId in own }.map { it.bytes }, machinePhotos = photos.filter { it.ownerId in machines }.map { it.bytes },
        )
    }

    suspend fun export(selection: ExportSelection = ExportSelection(), at: Instant = Instant.now()): BackupPackage = change {
        BackupExporter(
            dao.exercises(), dao.workouts(), dao.gyms(), dao.machines(), dao.gymMachines(),
            if (selection.photos) dao.photoOwners().mapNotNull { dao.photo(it) } else emptyList(), selection,
        ).run(at)
    }

    /** Stores a workout as it is: entries it no longer has are deleted. */
    suspend fun save(workout: WorkoutWithEntries) = change { store(workout) }

    /** Stores a workout that was trained. The planned workout it came from goes for good. */
    suspend fun finish(workout: WorkoutWithEntries, usesUp: String?) = change {
        store(workout)
        // Unless it was made a template kept for good in the meantime.
        val planned = dao.templates().find { it.id == usesUp && it.plannedFor != null } ?: return@change
        dao.putWorkouts(shelf().closingUp(setOf(planned.id)))
        dao.deleteWorkout(planned.id)
    }

    // Templates

    private suspend fun shelf() = TemplateShelf(dao.templates())

    /** A new template, first on the shelf or right behind [after]. */
    suspend fun addTemplate(template: WorkoutWithEntries, after: String? = null) = change {
        store(template)
        dao.putWorkouts(shelf().let { if (after == null) it.placingFirst(template.workout) else it.placing(template.workout, after) })
    }

    suspend fun renameTemplate(id: String, name: String) = change {
        dao.templates().find { it.id == id }?.let { dao.putWorkout(it.copy(name = name)) }
        Unit
    }

    suspend fun moveTemplate(id: String, by: Int) = change { dao.putWorkouts(shelf().moving(id, by)) }

    /** Into Recently Deleted. */
    suspend fun deleteTemplate(id: String, at: Instant = Instant.now()) = change { dao.putWorkouts(shelf().deleting(id, at.truncatedTo(ChronoUnit.MILLIS))) }

    suspend fun restoreTemplate(id: String) = change { dao.putWorkouts(shelf().restoring(id, LocalDate.now())) }

    /** Of [ids] those still in Recently Deleted: one may have been restored since they were listed, here or on another device. */
    suspend fun deleteForGood(ids: Set<String>) = change { shelf().deleted.map { it.id }.filter { it in ids }.forEach { dao.deleteWorkout(it) } }

    suspend fun tidyUpTemplates(at: Instant = Instant.now()) = change { tidyUp(at) }

    private suspend fun tidyUp(at: Instant) {
        val result = shelf().tidyUp(at.atZone(ZoneId.systemDefault()).toLocalDate())
        dao.putWorkouts(result.changed)
        result.gone.forEach { dao.deleteWorkout(it) }
    }

    private suspend fun store(asked: WorkoutWithEntries) {
        val workout = asked.where(gyms = dao.gyms().map { it.id }.toSet(), machines = dao.machines().map { it.id }.toSet())
        dao.putWorkout(workout.workout)
        val kept = workout.entries.map { it.id }.toSet()
        dao.entryIds(workout.workout.id).filter { it !in kept }.forEach { dao.deleteEntry(it) }
        dao.putEntries(workout.entries)
    }

    /** Without a gym or machine that another device deleted a moment ago, as the store itself leaves them out. */
    private fun WorkoutWithEntries.where(gyms: Set<String>, machines: Set<String>) = copy(
        workout = if (workout.gymId in gyms) workout else workout.copy(gymId = null),
        entries = entries.map { if (it.machineId in machines) it else it.copy(machineId = null) },
    )

    suspend fun deleteWorkout(id: String) = change { dao.deleteWorkout(id) }

    /** What was trained before, without the workout on screen. */
    suspend fun history(excluding: String?): History = withContext(Dispatchers.Default) { History(dao.workouts(), excluding) }

    /** An exercise of the user's own with weight and reps, or the one that already has the name. */
    suspend fun addExercise(name: String): Exercise = change {
        val exercises = dao.exercises()
        exercises.find { it.name.exerciseKey == name.exerciseKey } ?: Exercise(
            name = name.trim(), orderIndex = (exercises.maxOfOrNull { it.orderIndex } ?: -1) + 1, category = ExerciseCategory.Strength.title,
            muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = true, sides = ExerciseSides.Both, offersAssistance = false,
            fields = Exercise.standardFields,
        ).also { dao.putExercises(listOf(it)) }
    }

    /** The workouts and templates an exercise is in. */
    suspend fun logged(exerciseId: String): List<WorkoutWithEntries> =
        withContext(Dispatchers.Default) { dao.workouts().filter { workout -> workout.entries.any { it.exerciseId == exerciseId } } }

    /**
     * Stores an exercise of the user's own as the editor has it, with everything
     * logged with it: the one with [id], or a new one. Null when another has the
     * name, and nothing is changed then.
     */
    suspend fun saveExercise(draft: ExerciseDraft, id: String?, photo: PhotoEdit = PhotoEdit.Keep): Exercise? = change {
        val exercises = dao.exercises()
        val before = exercises.find { it.id == id && it.catalogKey == null }
        if (!draft.canSave || !ExerciseNaming.isFree(draft.name, exercises, except = before?.id) || (id != null && before == null)) return@change null
        val after = if (before == null) draft.created((exercises.maxOfOrNull { it.orderIndex } ?: -1) + 1) else draft.applied(before)
        dao.putExercises(listOf(after))
        if (before != null) putChanged(dao.workouts()) { it.following(before, after) }
        applyPhoto(after.id, photo)
        after
    }

    private suspend fun putChanged(workouts: List<WorkoutWithEntries>, change: (WorkoutWithEntries) -> WorkoutWithEntries) =
        dao.putEntries(workouts.flatMap { change(it).entries - it.entries.toSet() })

    /** Takes an exercise of the user's own off the list. What was logged with it stays as it is. */
    suspend fun deleteExercise(id: String) = change {
        if (dao.exercises().none { it.id == id && it.catalogKey == null }) return@change
        dao.deleteExercise(id)
        dao.deletePhoto(id)
    }

    /** Merges an exercise of the user's own into another. False when [mapping] does not hold up, and nothing is changed then. */
    suspend fun mergeExercises(source: String, into: String, mapping: FieldMapping): Boolean = change {
        val exercises = dao.exercises().associateBy { it.id }
        val (from, target) = (exercises[source] ?: return@change false) to (exercises[into] ?: return@change false)
        val workouts = dao.workouts()
        val merged = merged(from, target, mapping, workouts) ?: return@change false
        val after = merged.workouts.associateBy { it.workout.id }
        dao.putExercises(listOf(merged.exercise))
        putChanged(workouts) { after.getValue(it.workout.id) }
        // The target keeps its own picture; only one without takes this one.
        val photo = dao.photo(source)
        if (photo != null && merged.exercise.catalogKey == null && into !in dao.photoOwners()) {
            dao.putPhotos(listOf(Photo(into, photo.data, photo.x, photo.y, photo.zoom)))
        }
        dao.deletePhoto(source)
        dao.deleteExercise(source)
        true
    }

    /** The exercises of the user's own that it made. */
    private suspend fun applyCatalog(): Set<String> {
        val changes = CatalogSync(catalog, dao.exercises(), dao.entries()).run()
        if (changes.isEmpty) return emptySet()
        dao.putExercises(changes.exercises)
        dao.putEntries(changes.entries)
        changes.deletedEntryIds.forEach { dao.deleteEntry(it) }
        changes.deletedExerciseIds.forEach {
            dao.deleteExercise(it)
            dao.deletePhoto(it)
        }
        return changes.madeOwn
    }

    private suspend fun applyExtraValues(): Boolean {
        val changes = ExtraValues(dao.exercises(), dao.workouts(), catalog.byKey.keys).settle()
        if (changes.isEmpty) return false
        dao.putExercises(changes.exercises)
        dao.putEntries(changes.entries)
        return true
    }

    internal suspend fun <T> change(block: suspend () -> T): T = withContext(Dispatchers.Default) { database.withTransaction { block() } }
}
