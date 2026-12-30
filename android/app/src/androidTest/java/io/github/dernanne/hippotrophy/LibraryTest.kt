package io.github.dernanne.hippotrophy

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.addGym
import io.github.dernanne.hippotrophy.data.addMachine
import io.github.dernanne.hippotrophy.data.delete
import io.github.dernanne.hippotrophy.exercises.ExerciseDraft
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.TemplateShelf
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The same yardstick as `CoverageBackupTest`, through the real database and with real pictures. */
@RunWith(AndroidJUnit4::class)
class LibraryTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val database = Room.inMemoryDatabaseBuilder(instrumentation.targetContext, LibraryDatabase::class.java).build()
    private val catalog = Catalog.read(instrumentation.targetContext.assets.open("Catalog.json").bufferedReader().readText())
    private val library = Library(database, catalog, PhotoFile::arriving)

    @After fun close() = database.close()

    private fun asset(name: String) = instrumentation.context.assets.open(name)

    @Test
    fun importIsStoredAndExportedAsTheIosAppDoes() = runBlocking {
        val expected = BackupCoding.read(asset("coverage-backup.json").bufferedReader().readText())
        val photos = asset("CoverageBackup.zip").use(BackupPackage::read).photos
        val backup = BackupPackage(expected, photos)
        library.syncCatalog()

        val summary = library.import(backup, library.plan(backup), ImportDecisions(), ImportSelection(), at = expected.exportedAt)
        assertEquals(0, summary.photosMissing)
        val exported = library.export(at = expected.exportedAt)
        assertEquals(expected.inOrder().workouts, exported.file.inOrder().workouts)
        assertEquals(expected.inOrder().templates, exported.file.inOrder().templates)
        assertEquals(expected.gyms, exported.file.gyms)
        assertEquals(expected.machines!!.map { it.name }, exported.file.machines!!.map { it.name })
        assertEquals(photos.size, exported.photos.size)

        // Once more brings nothing new.
        val before = library.dao.exercises()
        val again = library.import(backup, library.plan(backup), ImportDecisions(), ImportSelection(), at = expected.exportedAt)
        assertEquals(0, again.workoutsAdded + again.templatesAdded + again.gymsAdded + again.machinesAdded + again.photosAdded)
        assertEquals(before, library.dao.exercises())
        assertTrue(library.dao.workouts().size == expected.workouts!!.size + expected.templates!!.size)
    }

    /** Left behind by an import before the fields were looked at. */
    @Test
    fun aValueWithoutAFieldIsSettledAndStored() = runBlocking {
        library.syncCatalog()
        val running = library.dao.exercises().first { it.catalogKey == "running" }
        val workout = Workout(name = "Outside", date = Instant.parse("2026-12-20T08:00:00Z"), notes = "")
        val values = listOf(LoggedValue("f1", "Duration", "time", number = 1745.0), LoggedValue("f4", "Route", "text", text = "Old Mill"))
        val entry = Entry(
            workoutId = workout.id, orderIndex = 0, exerciseId = running.id, name = running.name, catalogKey = running.catalogKey,
            sets = listOf(LoggedSet(number = 1, values = values)),
        )
        library.save(WorkoutWithEntries(workout, listOf(entry)))

        library.settleExtraValues()
        val settled = library.dao.entries().single()
        val own = library.dao.exercises().single { it.catalogKey == null }
        assertEquals(own.id to null, settled.exerciseId to settled.catalogKey)
        assertEquals(entry.id to "Running", settled.id to own.name)
        assertEquals(listOf("Duration" to 1745.0, "Route" to "Old Mill"), settled.sets.single().values.filter { !it.isEmpty }.map { it.label to (it.number ?: it.text) })

        val before = library.dao.exercises() to library.dao.workouts()
        library.settleExtraValues()
        assertEquals(before, library.dao.exercises() to library.dao.workouts())
    }

    /** With a server they wait until this device holds what the others do. */
    @Test
    fun anImportLeavesValuesWithoutAFieldWhereTheyAreToWait() = runBlocking {
        var waits = true
        val library = Library(database, catalog, PhotoFile::arriving) { waits }
        library.syncCatalog()
        val running = library.dao.exercises().first { it.catalogKey == "running" }
        val workout = Workout(name = "Outside", date = Instant.parse("2026-12-20T08:00:00Z"), notes = "")
        val values = listOf(LoggedValue("f4", "Route", "text", text = "Old Mill"))
        val entry = Entry(
            workoutId = workout.id, orderIndex = 0, exerciseId = running.id, name = running.name, catalogKey = running.catalogKey, sets = listOf(LoggedSet(number = 1, values = values)),
        )
        library.save(WorkoutWithEntries(workout, listOf(entry)))
        val nothing = library.export().let { BackupPackage(it.file.copy(workouts = emptyList()), emptyMap()) }
        suspend fun own(): List<String> {
            library.import(nothing, library.plan(nothing), ImportDecisions(), ImportSelection())
            return library.dao.exercises().filter { it.catalogKey == null }.map { it.name }
        }
        assertEquals(emptyList<String>(), own())
        assertEquals(entry, library.dao.entries().single())
        waits = false
        assertEquals(listOf("Running"), own())
    }

    /** Deleted on another device while the workout was open here. */
    @Test
    fun aWorkoutIsSavedWithoutTheGymAndMachineThatAreGone() = runBlocking {
        val exercise = own("Otter Swim", laps).also { library.dao.putExercises(listOf(it)) }
        val (gym, gone) = library.addGym("Otter Gym")!! to library.addGym("Heron Gym")!!
        val (machine, broken) = library.addMachine("Otter Press", emptySet())!! to library.addMachine("Heron Press", emptySet())!!
        library.delete(PlaceKind.Gym, gone.id)
        library.delete(PlaceKind.Machine, broken.id)
        suspend fun save(gymId: String, vararg machineIds: String): WorkoutWithEntries {
            val workout = Workout(name = "Outside", date = Instant.parse("2026-12-20T08:00:00Z"), notes = "", gymId = gymId)
            val entries = machineIds.mapIndexed { index, id -> Entry(workoutId = workout.id, orderIndex = index, exerciseId = exercise.id, name = exercise.name, machineId = id, sets = emptyList()) }
            library.save(WorkoutWithEntries(workout, entries))
            return library.dao.workout(workout.id)!!
        }
        val stored = save(gone.id, machine.id, broken.id)
        assertEquals(null to listOf(machine.id, null), stored.workout.gymId to stored.sortedEntries.map { it.machineId })
        assertEquals(gym.id, save(gym.id).workout.gymId)
    }

    /** "Delete All" was asked with a list, and one of it was restored on another device by the time of the answer. */
    @Test
    fun aTemplateRestoredMeanwhileIsNotDeletedForGood() = runBlocking {
        fun template(name: String) = WorkoutWithEntries(Workout(name = name, date = Instant.parse("2026-12-20T08:00:00Z"), notes = "", isTemplate = true), emptyList())
        val (legs, pull) = template("Legs") to template("Pull")
        for (template in listOf(legs, pull)) {
            library.addTemplate(template)
            library.deleteTemplate(template.workout.id)
        }
        val asked = TemplateShelf(library.dao.templates()).deleted.map { it.id }.toSet()
        library.restoreTemplate(pull.workout.id)
        library.deleteForGood(asked)
        assertEquals(setOf(legs.workout.id, pull.workout.id), asked)
        assertEquals(listOf("Pull"), library.dao.templates().map { it.name })
    }

    private val laps = Field("f_00000001", "Laps", "number")
    private val shoes = Field("f_00000002", "Shoes", "text")

    private fun own(name: String, vararg fields: Field) = Exercise(
        name = name, orderIndex = 500, category = "Cardio", muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = false, sides = ExerciseSides.Both,
        offersAssistance = false, fields = fields.toList(),
    )

    private suspend fun log(exercise: Exercise, vararg values: LoggedValue) {
        val workout = Workout(name = "Outside", date = Instant.parse("2026-12-20T08:00:00Z"), notes = "")
        val entry = Entry(workoutId = workout.id, orderIndex = 0, exerciseId = exercise.id, name = exercise.name, sets = listOf(LoggedSet(number = 1, values = values.toList())))
        library.save(WorkoutWithEntries(workout, listOf(entry)))
    }

    @Test
    fun anExerciseIsSavedWithItsWorkoutsAndDeletedWithoutThem() = runBlocking {
        library.syncCatalog()
        assertNull("A field has no title.", library.saveExercise(ExerciseDraft.new("Fox Run").let { it.copy(fields = it.fields.adding(FieldType.Text)) }, null))
        val made = library.saveExercise(ExerciseDraft.new("Fox Run"), null)!!
        assertEquals(library.dao.exercises().last(), made)
        val run = own("Otter Swim", laps, shoes)
        library.dao.putExercises(listOf(run))
        library.dao.putPhotos(listOf(Photo(run.id, byteArrayOf(1))))
        log(run, laps.value(12.0), shoes.value("red"))

        val draft = ExerciseDraft.of(run)
        assertNull(library.saveExercise(draft.copy(name = "fox run"), run.id))
        assertEquals(run, library.dao.exercises().first { it.id == run.id })
        val saved = library.saveExercise(draft.copy(name = "Otter Dive", fields = draft.fields.removing(shoes.key)), run.id)!!
        assertEquals(run.copy(name = "Otter Dive", fields = listOf(laps)), saved)
        val entry = library.dao.entries().single()
        assertEquals("Otter Dive" to listOf(laps.value(12.0)), entry.name to entry.sets.single().values)

        library.deleteExercise(library.dao.exercises().first { it.catalogKey != null }.id)
        library.deleteExercise(run.id)
        assertEquals(listOf(made.id), library.dao.exercises().filter { it.catalogKey == null }.map { it.id })
        assertEquals(entry, library.dao.entries().single())
        assertTrue(library.dao.photoOwners().isEmpty())
        assertEquals(catalog.exercises.size + 1, library.dao.exercises().size)
    }

    @Test
    fun aMergedExerciseLeavesItsWorkoutsAndItsPhoto() = runBlocking {
        val (swim, dive, run) = listOf(own("Otter Swim", laps), own("Otter Dive", shoes), own("Fox Run", laps))
        library.dao.putExercises(listOf(swim, dive, run))
        library.dao.putPhotos(listOf(Photo(swim.id, byteArrayOf(1), 0.2, 0.3, 2.0), Photo(run.id, byteArrayOf(2))))
        log(swim, laps.value(12.0))
        log(run, laps.value(5.0))

        assertFalse(library.mergeExercises(swim.id, dive.id, FieldMapping(mapOf(laps.key to shoes.key))))
        assertEquals(3, library.dao.exercises().size)
        assertTrue(library.mergeExercises(swim.id, dive.id, FieldMapping(mapOf(laps.key to null))))
        val merged = library.dao.exercises().first { it.id == dive.id }
        assertEquals(dive.copy(fields = listOf(shoes, laps)), merged)
        val photo = library.dao.photo(dive.id)!!
        assertEquals(listOf(0.2, 0.3, 2.0), listOf(photo.x, photo.y, photo.zoom))
        assertNull(library.dao.photo(swim.id))

        // This one has a photo by now, and keeps it.
        assertTrue(library.mergeExercises(run.id, dive.id, FieldMapping.suggested(run.fields, merged.fields)))
        assertEquals(listOf<Byte>(1), library.dao.photo(dive.id)!!.data.toList())
        assertEquals(listOf(dive.id), library.dao.photoOwners())
        assertEquals(listOf(merged), library.dao.exercises())
        assertEquals(setOf(5.0, 12.0), library.dao.entries().map { it.sets.single().values.last().number }.toSet())
        assertTrue(library.dao.entries().all { it.exerciseId == dive.id && it.name == "Otter Dive" })
    }

    private fun Field.value(number: Double) = LoggedValue(key, label, type, number = number)
    private fun Field.value(text: String) = LoggedValue(key, label, type, text = text)

    @Test
    fun whatIsNoPictureIsNone() = assertEquals(null, PhotoFile.arriving(byteArrayOf(1, 2, 3)))
}
