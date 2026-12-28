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
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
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

    @Test
    fun whatIsNoPictureIsNone() = assertEquals(null, PhotoFile.arriving(byteArrayOf(1, 2, 3)))
}
