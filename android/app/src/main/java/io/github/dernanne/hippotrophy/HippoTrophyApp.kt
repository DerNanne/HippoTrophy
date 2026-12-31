package io.github.dernanne.hippotrophy

import android.app.Application
import android.util.Log
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryStore
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.data.Trained
import io.github.dernanne.hippotrophy.rest.RestNotifications
import io.github.dernanne.hippotrophy.rest.TrainingNotifications
import io.github.dernanne.hippotrophy.server.LibraryDueValues
import io.github.dernanne.hippotrophy.server.Syncing
import io.github.dernanne.hippotrophy.sync.DocumentStore
import io.github.dernanne.hippotrophy.training.Training
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** What the screens work with. */
class Services(val library: Library, val settings: Settings, val training: Training, val sync: Syncing) {
    /** What the list, the graphs and the heat map are made of. */
    val trained: StateFlow<Trained?> = Trained.watch(library.dao)

    /** What the app begins with, in this order. */
    suspend fun open() {
        // Before anything is changed: it has to see how far a run got.
        sync.center.recover()
        // Before the workout left running, whose entries it may change.
        library.syncCatalog()
        // With a server, after a sync.
        if (!sync.center.state.value.isOn) settleExtraValues()
        training.open()
        training.isRestored.first { it }
        sync.center.open()
    }

    /**
     * Takes up the workout finished last. Unlike a new one it is in the store
     * already, where a sync under way may be changing it just now.
     */
    suspend fun resume(id: String): Boolean = sync.edits.hold().use {
        sync.edits.afterTheSync()
        training.resume(id)
    }

    private suspend fun settleExtraValues() {
        val due = LibraryDueValues({ library }, settings)
        try {
            if (due.areDue) due.settle()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Nothing was changed, and the app works without.
            Log.e("ExtraValues", "Not settled.", e)
        }
    }
}

class HippoTrophyApp : Application() {
    /** As long as the process. */
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val services: Services by lazy {
        val catalog = Catalog.read(assets.open("Catalog.json").bufferedReader().use { it.readText() })
        val settings = Settings(getSharedPreferences("settings", MODE_PRIVATE))
        val database = LibraryStore.open(this)
        lateinit var sync: Syncing
        val library = Library(database, catalog, PhotoFile::arriving, settings::keepOwn) { sync.center.settlesDueValues() }
        val training = Training(library, settings, getSharedPreferences("training", MODE_PRIVATE), RestNotifications(this), scope, alerts = TrainingNotifications(this))
        sync = Syncing.of(
            this, scope, DocumentStore(database), getSharedPreferences("server", MODE_PRIVATE), { training.running.value != null },
            LibraryDueValues({ library }, settings),
        )
        Services(library, settings, training, sync)
    }

    override fun onCreate() {
        super.onCreate()
        val services = services
        scope.launch {
            services.open()
            // A workout that is over has something to send.
            services.training.running.map { it != null }.distinctUntilChanged().drop(1).collect { if (!it) services.sync.center.syncAfterChanges() }
        }
    }
}
