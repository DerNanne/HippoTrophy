package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupExporter
import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.BackupReadException
import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportQuestion
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The iOS app's own yardstick: `CoverageBackup` holds a bit of everything a
 * backup can, and `export/coverage-backup.json` is what the iOS app exports
 * after importing it. This app has to make the same of it.
 */
class CoverageBackupTest {
    private val folder = repository.resolve("HippoTrophyTests/Backup")
    private val expected = BackupCoding.read(repository.resolve("export/coverage-backup.json").readText())
    private val empty = ImportState(emptyList(), emptyList(), emptyList(), emptySet(), emptySet())

    private fun plan(file: BackupFile, state: ImportState = empty, known: Set<String> = emptySet()) =
        ImportPlan.of(file, state.exercises, known, known, catalog.byKey.keys)

    /** Imports into a store and exports it again, without a database. */
    private fun roundTrip(backup: BackupPackage, state: ImportState): BackupFile {
        val result = BackupImporter(state, catalog.byKey.keys, plan(backup.file, state), photos = backup.photos).run()
        assertTrue(result.summary.unknownMuscles.isEmpty())
        assertEquals(0, result.summary.photosMissing)
        val changes = CatalogSync(catalog, result.exercises, result.workouts.flatMap { it.entries }).run()
        assertTrue(changes.deletedEntryIds.isEmpty())
        val exercises = (result.exercises.associateBy { it.id } + changes.exercises.associateBy { it.id } - changes.deletedExerciseIds).values.toList()
        val entries = changes.entries.associateBy { it.id }
        val workouts = result.workouts.map { WorkoutWithEntries(it.workout, it.entries.map { entry -> entries[entry.id] ?: entry }) }
        return BackupExporter(exercises, workouts, result.gyms, result.machines, result.gymMachines, result.photos).run(expected.exportedAt).file
    }

    private fun assertSame(expected: BackupFile, actual: BackupFile) {
        // Part by part, so a difference says where it is.
        assertEquals(expected.exercises, actual.exercises)
        expected.workouts!!.zip(actual.workouts!!).forEach { (a, b) -> assertEquals(a, b) }
        expected.templates!!.zip(actual.templates!!).forEach { (a, b) -> assertEquals(a, b) }
        assertEquals(expected, actual)
    }

    @Test
    fun importAndExportMatchTheIosApp() {
        val zip = folder.resolve("CoverageBackup.zip").inputStream().use(BackupPackage::read)
        val json = BackupCoding.read(folder.resolve("CoverageBackup.json").readText())
        assertSame(expected, roundTrip(BackupPackage(json, zip.photos), empty))
    }

    /** As it is on a phone: the catalog is there before the backup comes. */
    @Test
    fun importOverTheCatalogLogsTheSame() {
        val exercises = CatalogSync(catalog, emptyList(), emptyList()).run().exercises
        assertEquals(catalog.exercises.size, exercises.size)
        val state = ImportState(exercises, emptyList(), emptyList(), emptySet(), emptySet())
        val photos = folder.resolve("CoverageBackup.zip").inputStream().use(BackupPackage::read).photos
        assertEquals(emptyList<ImportPlan.Item>(), plan(expected, state).openItems())
        assertEquals(emptyList<ImportQuestion>(), plan(expected, state).questions())
        val actual = roundTrip(BackupPackage(expected, photos), state)
        // The file has the fields of Pull-Up in another order than the catalog, whose order it is here.
        fun lined(entry: EntryRecord) =
            if (entry.catalogKey != "pull-up") entry else entry.copy(sets = entry.sets.map { set -> set.copy(values = set.values.sortedBy { it.key != "weight" }) })
        assertEquals(expected.workouts!!.map { it.copy(exercises = it.exercises.map(::lined)) }, actual.workouts)
        assertEquals(expected.templates!!.map { it.copy(exercises = it.exercises.map(::lined)) }, actual.templates)
        // The numbers of the photos follow the order of the exercises, which is another one here.
        fun inOrder(file: BackupFile) = file.exercises.orEmpty().map { it.copy(photo = null, fields = it.fields.sortedBy { field -> field.key }) }.sortedBy { it.identity.toString() }
        assertEquals(inOrder(expected), inOrder(actual))

        // Said is what is filed otherwise than the catalog's of its name, or cannot be that.
        val without = BackupCoding.read(folder.resolve("CoverageBackup.json").readText())
        assertEquals(listOf("Barbell Bench Press", "Pull-Up", "Push-Up", "Dumbbell Row", "Running", "Nordic Curl"), plan(without, state).openItems().map { it.record.name })
    }

    @Test
    fun whatIsKnownIsNotImportedAgain() {
        val ids = (expected.workouts!!.map { it.id } + expected.templates!!.map { it.id }).toSet()
        val plan = plan(expected, known = ids)
        assertTrue(plan.workouts.isEmpty() && plan.templates.isEmpty())
        assertEquals(expected.workouts.orEmpty().size, plan.knownWorkoutCount)
    }

    @Test
    fun packageReadsBackWhatItWrote() {
        val zip = folder.resolve("CoverageBackup.zip").inputStream().use(BackupPackage::read)
        assertTrue(zip.photos.isNotEmpty() && zip.missingPhotoCount == 0)
        val again = BackupPackage.read(zip.encoded().inputStream())
        assertEquals(zip.file, again.file)
        assertEquals(zip.photos.mapValues { it.value.toList() }, again.photos.mapValues { it.value.toList() })
    }

    @Test
    fun otherFilesAreRefused() {
        assertThrows(BackupReadException::class.java) { BackupCoding.read(folder.resolve("CoverageBackup-v30.json").readText()) }
        assertThrows(BackupReadException::class.java) { BackupCoding.read("""{"formatVersion": 32}""") }
        assertThrows(BackupReadException::class.java) { BackupCoding.read("""{"formatVersion": 31}""") }
        assertThrows(BackupReadException::class.java) { BackupCoding.read("not json") }
        assertThrows(BackupReadException::class.java) { BackupPackage.read(byteArrayOf(0x50, 0x4B, 3, 4, 0).inputStream()) }
    }
}
