package io.github.dernanne.hippotrophy

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.server.DueValues
import io.github.dernanne.hippotrophy.server.Syncing
import io.github.dernanne.hippotrophy.sync.DocumentStore
import io.github.dernanne.hippotrophy.sync.SyncStore
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext

val testContext: Context get() = InstrumentationRegistry.getInstrumentation().targetContext

fun emptyDatabase(): LibraryDatabase = Room.inMemoryDatabaseBuilder(testContext, LibraryDatabase::class.java).build()

/** A sync that begins without a server, beside that of the app itself. */
fun syncing(
    database: LibraryDatabase, scope: CoroutineScope, dueValues: DueValues = NothingDue, store: SyncStore = DocumentStore(database),
    /** What an earlier life of the app left: its settings and the sync's files. */
    before: (SharedPreferences, File) -> Unit = { _, _ -> }, isTraining: () -> Boolean = { false },
): Syncing {
    val place = File(testContext.cacheDir, "test-sync").apply { deleteRecursively(); mkdirs() }
    val preferences = testContext.getSharedPreferences("test-server", Context.MODE_PRIVATE).apply { edit(commit = true) { clear() } }
    before(preferences, File(place, "sync"))
    return Syncing.of(testContext, scope, store, preferences, isTraining, dueValues, secrets = place, folder = File(place, "sync"), key = "test-server-token").also {
        runBlocking { withContext(Dispatchers.Main) { it.center.open() } }
    }
}

object NothingDue : DueValues {
    override var areDue: Boolean
        get() = false
        set(_) {}

    override suspend fun settle() = false
}
