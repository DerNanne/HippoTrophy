package io.github.dernanne.hippotrophy

import android.database.sqlite.SQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.LibraryStore
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.UnilateralMode
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * In `app/stores/` lies one store per version of the database, `1.db` and so
 * on, with everything the app knew under that version, and beside it the
 * backup the app made of it then, `1.zip`. A device can hold any of them, so
 * each has to open under today's app and hold what it held.
 *
 * The files are written once, by [writeTheNewestStore], and never again.
 * `StoreVersionsTest` says when a new one is due, without a device.
 */
@RunWith(AndroidJUnit4::class)
class StoreFixtureTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val assets = instrumentation.context.assets
    private val versions = assets.list("")!!.mapNotNull { Regex("""(\d+)\.db""").matchEntire(it)?.groupValues?.get(1)?.toInt() }.sorted()
    private val file: File = context.getDatabasePath("fixture.db").also { it.parentFile!!.mkdirs() }

    @After fun delete() {
        context.deleteDatabase(file.name)
    }

    private fun put(version: Int) {
        delete()
        assets.open("$version.db").use { store -> file.outputStream().use(store::copyTo) }
    }

    /** Closes the database after [work], so that the next one reads the file. */
    private fun <T> opened(work: suspend (LibraryDatabase) -> T): T {
        val database = LibraryStore.open(context, file.name)
        return try { runBlocking { work(database) } } finally { database.close() }
    }

    private fun library(database: LibraryDatabase) =
        Library(database, Catalog.read(context.assets.open("Catalog.json").bufferedReader().use { it.readText() }), PhotoFile::arriving)

    /** What is in each column of the file, sorted, as SQLite writes it. */
    private fun columns(): Map<String, List<String>> = SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE).use { database ->
        fun rows(query: String) = database.rawQuery(query, null).use { rows -> buildList { while (rows.moveToNext()) add(rows.getString(0)) } }
        val tables = rows("SELECT name FROM sqlite_master WHERE type = 'table'").filter { it != "room_master_table" && it != "android_metadata" && !it.startsWith("sqlite_") }
        tables.flatMap { table ->
            rows("SELECT name FROM pragma_table_info('$table')").map { column -> "$table.$column" to rows("SELECT quote(`$column`) FROM `$table`").sorted() }
        }.toMap()
    }

    /**
     * Twice over: the backup made of the store today is the one made of it
     * then, and what no backup holds, like the ids, is still in its column. A
     * migration that changes a column on purpose says so here.
     */
    @Test
    fun everyVersionsStoreOpensWithEverythingInIt() {
        assertTrue("There is no store at all.", versions.isNotEmpty())
        for (version in versions) {
            put(version)
            val before = columns()
            val expected = assets.open("$version.zip").use(BackupPackage::read)
            val actual = opened { library(it).export(at = expected.file.exportedAt) }
            // Part by part, so a difference says where it is.
            assertEquals("$version.db", expected.file.exercises, actual.file.exercises)
            assertEquals("$version.db", expected.file.workouts, actual.file.workouts)
            assertEquals("$version.db", expected.file.templates, actual.file.templates)
            assertEquals("$version.db", expected.file, actual.file)
            assertEquals("$version.db", expected.photos.mapValues { it.value.toList() }, actual.photos.mapValues { it.value.toList() })

            val after = columns()
            before.forEach { (column, values) -> assertEquals("$column of $version.db", values, after[column]) }
        }
    }

    // Android deletes a database it finds damaged, and the app would start
    // empty. It has to fail instead: the file may still be rescued.

    private fun assertFailsAndKeeps(content: ByteArray) {
        file.writeBytes(content)
        val result = runCatching { opened { it.library().workouts() } }
        assertTrue("It opened with ${result.getOrNull()?.size} workouts.", result.isFailure)
        // The first page may change: SQLite notes there how it writes.
        fun pages(bytes: ByteArray) = bytes.copyOfRange(FIRST_PAGE, bytes.size)
        assertArrayEquals(pages(content), pages(file.readBytes()))
    }

    @Test
    fun aFileThatIsNoDatabaseIsKept() = assertFailsAndKeeps("SQLite format 3\u0000".toByteArray() + ByteArray(8192) { 7 })

    @Test
    fun aStoreDamagedInTheMiddleIsKept() {
        put(versions.last())
        val content = file.readBytes()
        // All but the first page, which says what tables there are.
        content.fill(7, fromIndex = FIRST_PAGE)
        assertFailsAndKeeps(content)
    }

    @Test
    fun aStoreOfALaterVersionIsKept() {
        put(versions.last())
        SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE).use { it.version = 1000 }
        val before = columns()
        assertTrue(runCatching { opened { it.library().workouts() } }.isFailure)
        assertEquals(before, columns())
    }

    /**
     * Writes the store of the newest version and its backup. Run by hand,
     * once, in the branch that adds the version; `android/README.md` has the
     * commands. Needs Android 11 or later for `VACUUM INTO`, which copies the
     * store into a single file, without the log SQLite keeps beside it.
     */
    @Test
    fun writeTheNewestStore() {
        val arguments = InstrumentationRegistry.getArguments()
        assumeTrue(arguments.getString("writeStore") != null)
        val target = File(arguments.getString("additionalTestOutputDir")!!)

        val source = BackupCoding.read(assets.open("coverage-backup.json").bufferedReader().use { it.readText() })
        val backup = BackupPackage(source, assets.open("CoverageBackup.zip").use(BackupPackage::read).photos)
        val exported = opened { database ->
            val library = library(database)
            library.syncCatalog()
            library.import(backup, library.plan(backup), ImportDecisions(), ImportSelection(), at = source.exportedAt)
            val entries = library.dao.entries()
            assertEquals(ExerciseSides.entries.toSet(), library.dao.exercises().map { it.sides }.toSet())
            assertEquals(UnilateralMode.entries.toSet(), entries.map { it.mode }.toSet())
            assertEquals(Assistance.entries.toSet(), entries.map { it.assistance }.toSet())
            assertEquals(EffortScale.entries.toSet(), entries.map { it.effortScale }.toSet())
            library.export(at = source.exportedAt)
        }
        SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE).use { database ->
            val version = database.version
            assertTrue("$version.db is written already, and stays as it is. A change needs a new version.", version !in versions)
            target.resolve("$version.db").delete()
            database.execSQL("VACUUM INTO ?", arrayOf(target.resolve("$version.db").path))
            target.resolve("$version.zip").writeBytes(exported.encoded())
        }
    }

    private companion object {
        const val FIRST_PAGE = 4096
    }
}
