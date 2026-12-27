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
        assertEquals(expected.workouts, exported.file.workouts)
        assertEquals(expected.templates, exported.file.templates)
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

    @Test
    fun whatIsNoPictureIsNone() = assertEquals(null, PhotoFile.arriving(byteArrayOf(1, 2, 3)))
}
