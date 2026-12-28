package io.github.dernanne.hippotrophy

import android.content.Context
import android.os.Build
import android.security.NetworkSecurityPolicy
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.compose.ui.test.waitUntilDoesNotExist
import androidx.core.content.edit
import androidx.room.withTransaction
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryStore
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.server.FakeSyncHTTP
import io.github.dernanne.hippotrophy.server.LocalFile
import io.github.dernanne.hippotrophy.server.SealedFile
import io.github.dernanne.hippotrophy.sync.DocumentStore
import io.github.dernanne.hippotrophy.sync.SyncAnchor
import io.github.dernanne.hippotrophy.sync.SyncCoding
import io.github.dernanne.hippotrophy.sync.SyncDocument
import io.github.dernanne.hippotrophy.sync.SyncFiles
import io.github.dernanne.hippotrophy.sync.SyncStore
import io.github.dernanne.hippotrophy.sync.newSyncID
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.io.File
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URL
import java.time.Instant
import kotlin.concurrent.thread
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** A server of the user's own, through the screens and down to the database; and what of it only a phone can show. */
@OptIn(ExperimentalTestApi::class)
class ServerTest {
    @get:Rule val rule = createComposeRule()

    private val http = FakeSyncHTTP()
    private val process = CoroutineScope(Job() + Dispatchers.Main)
    private val database = emptyDatabase()
    private val library = Library(database, Catalog.read(testContext.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving)

    @After fun stop() {
        process.cancel()
        http.close()
    }

    private fun show(): Services = runBlocking {
        library.syncCatalog()
        val settings = Settings(testContext.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
        val store = testContext.getSharedPreferences("test-server-training", Context.MODE_PRIVATE)
        val training = Training(library, settings, store, {}, process).also { it.open() }
        training.isRestored.first { it }
        Services(library, settings, training, syncing(database, process) { training.running.value != null }).also { services -> rule.setContent { HippoTrophyRoot(services) } }
    }

    private fun wait(text: String) = rule.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun tap(text: String) = rule.onNodeWithText(text).performClick()

    private fun addWorkout(name: String) = runBlocking { library.save(WorkoutWithEntries(Workout(name = name, date = Instant.now(), notes = ""), emptyList())) }
    private fun workouts() = runBlocking { library.dao.workouts().map { it.workout.name }.sorted() }
    private fun onServer() = http.server.content!!

    private fun connect() {
        wait("Workouts")
        rule.onNodeWithContentDescription("Settings").performClick()
        rule.onNodeWithText("Server").performScrollTo().performClick()
        rule.onNodeWithText("Address").performTextInput(http.address)
        rule.onNodeWithText("User Name").performTextInput(http.user)
        rule.onNodeWithText("Password").performTextInput(http.password)
        rule.onNodeWithText("Connect").performScrollTo().performClick()
    }

    @Test fun aPhoneIsConnectedAndHearsOfTheOthers() {
        addWorkout("Morning")
        val services = show()
        connect()
        wait("Just now")
        assertEquals(listOf("Morning"), onServer().workouts.values.map { it.name })

        // Another device changes it.
        val changed = onServer().let { document -> document.copy(workouts = document.workouts.mapValues { it.value.copy(name = "Evening") }) }
        http.server.overwrite(SyncCoding.write(changed))
        rule.onNodeWithText("Sync Now").performScrollTo().performClick()
        wait("From Other Devices: 1")
        assertEquals(listOf("Evening"), workouts())
        repeat(2) { rule.onNodeWithContentDescription("Back").performClick() }
        wait("From Other Devices")
        tap("Undo")
        wait("Take back what came from other devices?")
        rule.onAllNodes(hasText("Undo")).let { it[1].performClick() }
        rule.waitUntilDoesNotExist(hasText("From Other Devices"), 10_000)
        rule.waitUntil(10_000) { !services.sync.center.state.value.isSyncing }
        assertEquals(listOf("Morning"), workouts())
        assertEquals(listOf("Morning"), onServer().workouts.values.map { it.name })
    }

    @Test fun bothHavingDataTheUserChooses() {
        addWorkout("Morning")
        val services = show()
        connect()
        wait("Just now")
        rule.onNodeWithText("Disconnect").performScrollTo().performClick()
        wait("Disconnect from the server?")
        rule.onAllNodes(hasText("Disconnect")).let { it[1].performClick() }
        wait("Password")
        assertFalse(services.sync.center.state.value.isOn)
        addWorkout("Noon")
        rule.onNodeWithText("Address").performTextInput(http.address)
        rule.onNodeWithText("User Name").performTextInput(http.user)
        rule.onNodeWithText("Password").performTextInput(http.password)
        rule.onNodeWithText("Connect").performScrollTo().performClick()
        wait("Whose Data?")
        rule.onNodeWithText("Sync Now").performScrollTo().assertIsNotEnabled()
        rule.onNodeWithText("Use the Server's Data").performScrollTo().performClick()
        wait("Replace what is on this phone?")
        rule.onAllNodes(hasText("Use the Server's Data")).let { it[1].performClick() }
        wait("Just now")
        assertEquals(listOf("Morning"), workouts())
    }

    @Test fun aWrongPasswordIsSaid() {
        show()
        http.change("another")
        wait("Workouts")
        rule.onNodeWithContentDescription("Settings").performClick()
        rule.onNodeWithText("Server").performScrollTo().performClick()
        rule.onNodeWithText("Address").performTextInput(http.address)
        rule.onNodeWithText("User Name").performTextInput(http.user)
        rule.onNodeWithText("Password").performTextInput("change-me")
        rule.onNodeWithText("Connect").performScrollTo().performClick()
        wait("The server did not accept the user name or password.")
    }

    /** A run was broken off, and what of it is in the store shows only as long as nothing else was changed there. */
    @Test fun theAppBeginsWithWhatARunLeftOpen() = runBlocking {
        var files: SyncFiles? = null
        var held: Int? = null
        val store = object : SyncStore by DocumentStore(database) {
            override suspend fun read(): SyncDocument {
                if (held == null) held = library.dao.exercises().size
                return DocumentStore(database).read()
            }
        }
        val sync = syncing(database, process, store = store, before = { preferences, folder ->
            preferences.edit(commit = true) { putString("address", http.address).putString("user", http.user) }
            val anchor = SyncAnchor(datasetId = newSyncID(), base = SyncDocument(), own = SyncDocument(), reading = SyncDocument())
            files = SyncFiles(folder).also { it.keep(anchor); it.keepNext(anchor.copy(etag = "1-aaaaaaaa")) }
        })
        val settings = Settings(testContext.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
        val training = Training(library, settings, testContext.getSharedPreferences("test-server-training", Context.MODE_PRIVATE), {}, process)
        assertTrue(sync.center.state.value.isOn && files!!.hasOpenEnds)
        withContext(Dispatchers.Main) { Services(library, settings, training, sync).open() }
        assertFalse(files!!.hasOpenEnds)
        assertEquals("before the catalog went into the store", 0, held)
        assertTrue(library.dao.exercises().isNotEmpty() && training.isRestored.value)
        assertEquals("without the server", emptyList<String>(), http.asked)
    }

    // What only a phone can show

    @Test fun whatIsSealedOpensOnThisPhoneOnly() {
        val file = File(testContext.cacheDir, "test-secret").apply { delete() }
        val secret = SealedFile(file, "test-secret")
        assertNull(secret.read())
        secret.write("a token")
        assertEquals("a token", SealedFile(file, "test-secret").read())
        assertFalse("a token" in file.readBytes().decodeToString())
        // Copied to a phone that has another key, or none.
        assertNull(SealedFile(file, "test-other").read())
        val sealed = file.readBytes()
        secret.write("another")
        file.writeBytes(sealed)
        assertNull("sealed with the key of before", secret.read())
        file.writeBytes(ByteArray(3))
        assertNull(secret.read())
        secret.write(null)
        assertFalse(file.exists())
    }

    @Test fun whatNoBackupTakesAlongIsKept() {
        val file = LocalFile(File(testContext.noBackupFilesDir, "test-word").apply { delete() })
        assertNull(file.read())
        file.write("one")
        assertEquals("one", file.read())
        file.write(null)
        assertNull(file.read())
    }

    /** What the sync remembers goes by the store: a change the store reported as saved has to be there after a power cut. */
    @Test fun aChangeIsOnTheDiskOnceItIsSaved() {
        val name = "test-durable.db"
        testContext.deleteDatabase(name)
        val database = LibraryStore.open(testContext, name)
        try {
            // Within one, it is the line that writes which answers, and none of those that only read.
            val synchronous = runBlocking {
                database.withTransaction {
                    database.library().putWorkout(Workout(name = "Morning", date = Instant.now(), notes = ""))
                    database.query("PRAGMA synchronous", null).use { it.moveToFirst(); it.getInt(0) }
                }
            }
            assertEquals("full", 2, synchronous)
        } finally {
            database.close()
            testContext.deleteDatabase(name)
        }
    }

    @Test fun onlyThisPhoneIsSpokenToInTheOpen() {
        val policy = NetworkSecurityPolicy.getInstance()
        for (local in listOf("localhost", "127.0.0.1")) assertTrue(local, policy.isCleartextTrafficPermitted(local))
        for (other in listOf("example.com", "10.0.2.2", "192.168.0.2", "localhost.example.com")) assertFalse(other, policy.isCleartextTrafficPermitted(other))
        // What the policy is asked for `http://[::1]` is up to the system, so it is tried.
        ServerSocket(0, 1, InetAddress.getByName("::1")).use { socket ->
            thread { runCatching { socket.accept().use { it.getOutputStream().write("HTTP/1.1 418 OK\r\nContent-Length: 0\r\n\r\n".toByteArray()) } } }
            assertEquals(418, (URL("http://[::1]:${socket.localPort}/").openConnection() as HttpURLConnection).responseCode)
        }
    }

    /** Every run hashes every photo. */
    @Test fun readingAStoreFullOfPhotosTakesNoTime() {
        val store = DocumentStore(database)
        runBlocking {
            library.syncCatalog()
            // As large as a photo the app keeps, and as many as few people have.
            val exercises = (1..60).map { library.addExercise("Exercise $it") }
            library.dao.putPhotos(exercises.mapIndexed { index, exercise -> Photo(exercise.id, ByteArray(400_000) { (it * 31 + index).toByte() }, 0.5, 0.5, 1.0) })
            store.read()
            val started = System.nanoTime()
            repeat(5) { store.read() }
            val millis = (System.nanoTime() - started) / 5_000_000
            android.util.Log.i("ServerTest", "60 photos of 400 kB on API ${Build.VERSION.SDK_INT}: $millis ms a read")
            assertTrue("$millis ms", millis < 2_000)
        }
    }
}
