package io.github.dernanne.hippotrophy.sync

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Photo
import java.time.ZoneOffset
import kotlin.random.Random
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The yardsticks of `DocumentApplierTest`, through the real database and with real pictures. */
@RunWith(AndroidJUnit4::class)
class DocumentStoreTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val database = Room.inMemoryDatabaseBuilder(instrumentation.targetContext, LibraryDatabase::class.java).build()
    private val catalog = Catalog.read(instrumentation.targetContext.assets.open("Catalog.json").bufferedReader().readText())
    private val library = Library(database, catalog, PhotoFile::arriving)
    private val store = DocumentStore(database, catalogBuild = 1, zone = { ZoneOffset.UTC })

    private val coverage = document("coverage-document.json")
    private val photos = asset("CoverageBackup.zip").use(BackupPackage::read).photos.values.associateBy(::photoHash)

    @Before fun catalog() = runBlocking { library.syncCatalog() }

    @After fun close() = database.close()

    private fun asset(name: String) = instrumentation.context.assets.open(name)

    private fun document(name: String) = SyncDocument.read(asset(name).use { it.readBytes() })

    /** Applies it whole and reads it back: the catalog is the app's own, and the stamps are not in the store. */
    private suspend fun assertStored(document: SyncDocument) {
        val before = store.read()
        assertEquals(DocumentApplier.Report(), store.apply(document, before, photos::get))
        assertEquals(document.copy(catalog = before.catalog, stamps = SyncDocument.Stamps()), store.read())
    }

    @Test
    fun whatWasAppliedReadsAsItIs() = runBlocking {
        assertStored(coverage)
        assertStored(document("web-edited-document.json"))
        assertStored(coverage)
        // Everything goes again, with gyms and machines that were in use.
        assertStored(SyncDocument())
        assertTrue(library.dao.entries().isEmpty() && library.dao.gymMachines().isEmpty() && library.dao.photoSizes().isEmpty())
    }

    /** The same data under other ids, as another installation has them. */
    @Test
    fun aForeignStoreTakesTheDocument() = runBlocking {
        val otherIds = Regex("\"[0-9a-f]([0-9a-f]{7}(-[0-9a-f]{4}){3}-[0-9a-f]{12})\"").replace(coverage.encoded().decodeToString(), "\"c$1\"")
        val foreign = SyncDocument.read(otherIds.encodeToByteArray())
        assertTrue((foreign.workouts.keys intersect coverage.workouts.keys).isEmpty())
        assertStored(foreign)
        assertStored(coverage)
    }

    /** All of it in one go, as the sync will do it. */
    @Test
    fun twoSidesComeTogetherInTheStore() = runBlocking {
        store.apply(coverage, store.read(), photos::get)
        val base = store.read()
        val gym = base.gyms.keys.min()
        val workout = base.workouts.keys.min()
        val server = base.copy(gyms = base.gyms + (gym to base.gyms.getValue(gym).copy(name = "Harbour Gym")))
        library.dao.putWorkouts(library.dao.workouts().map { it.workout }.filter { SyncID.of(it.id) == workout }.map { it.copy(notes = "Typed here.") })

        val merged = store.inOneGo {
            val own = store.read()
            val merged = DocumentMerge.merge(base, own, server).result
            assertEquals(emptySet<String>(), store.photosNeeded(merged, own))
            store.apply(merged, own)
            merged
        }
        assertEquals("Harbour Gym" to "Typed here.", merged.gyms.getValue(gym).name to merged.workouts.getValue(workout).notes)
        assertEquals(merged, store.read())
    }

    /** Whether it fails before anything was written or in the middle of it. */
    @Test
    fun anApplyThatFailsLeavesTheStoreAsItWas() = runBlocking {
        store.apply(coverage, store.read(), photos::get)
        val before = store.read()
        val edited = document("web-edited-document.json")

        val (id, workout) = edited.workouts.entries.first { it.value.exercises.isNotEmpty() }
        val nameless = workout.exercises.first().copy(exercise = ExerciseRef.Own(SyncID.of("e0000009-0000-4000-8000-000000000000")), name = null)
        val broken = edited.copy(workouts = edited.workouts + (id to workout.copy(exercises = listOf(nameless) + workout.exercises.drop(1))))
        assertThrows(StoreProblem.UnnamedEntry::class.java) { runBlocking { store.apply(broken, before, photos::get) } }
        assertEquals(before, store.read())

        // The photo was there when it was asked for, and is not when it is written.
        val picture = "a picture".encodeToByteArray()
        val machine = before.machines.keys.min()
        val framed = edited.copy(machines = before.machines + (machine to SyncDocument.Machine("Renamed", SyncDocument.Photo(photoHash(picture)))), gyms = before.gyms, workouts = emptyMap(), measurements = emptyMap())
        var asked = 0
        assertThrows(StoreProblem.PhotoGone::class.java) {
            runBlocking { store.apply(framed, before) { hash -> picture.takeIf { hash == photoHash(picture) && asked++ == 0 } } }
        }
        assertNotEquals(0, asked)
        assertEquals(before, store.read())
    }

    /** The database holds a photo of any size, but hands out 2 MB at a time. */
    @Test
    fun aLargePhotoIsStoredByteForByte() = runBlocking {
        for (size in listOf(1 shl 20, (1 shl 20) + 1, 5_000_000)) {
            val picture = Random(size).nextBytes(size)
            val machine = SyncID.of("a0000001-0000-4000-8000-000000000000")
            val document = SyncDocument(machines = mapOf(machine to SyncDocument.Machine("Cable Tower", SyncDocument.Photo(photoHash(picture), SyncDocument.Framing(0.2, 0.4, 3.0)))))
            store.apply(document, store.read()) { picture }
            assertArrayEquals(picture, library.dao.photo(machine.stored)!!.data)
            assertEquals(document.machines, store.read().machines)
        }
    }

    /** It would be a wrong picture on every device. */
    @Test
    fun bytesThatAreNotThePhotoAreNotTaken() = runBlocking {
        val machine = Machine(name = "Cable Tower")
        library.dao.putMachines(listOf(machine))
        library.dao.putPhotos(listOf(Photo(machine.id, "old".encodeToByteArray(), 0.5, 0.5, 1.0)))
        val before = store.read()
        val wanted = photoHash("new".encodeToByteArray())
        val changed = before.copy(machines = mapOf(SyncID.of(machine.id) to SyncDocument.Machine("Cable Tower", SyncDocument.Photo(wanted))))
        assertEquals(setOf(wanted), store.photosNeeded(changed, before))
        assertEquals(setOf(wanted), store.apply(changed, before) { "another".encodeToByteArray() }.awaitedPhotos)
        assertEquals(before, store.read())
    }
}
