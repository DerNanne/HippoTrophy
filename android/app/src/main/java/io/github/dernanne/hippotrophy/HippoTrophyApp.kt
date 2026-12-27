package io.github.dernanne.hippotrophy

import android.app.Application
import androidx.room.Room
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.rest.RestNotifications
import io.github.dernanne.hippotrophy.training.Training
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** What the screens work with. */
class Services(val library: Library, val settings: Settings, val training: Training)

class HippoTrophyApp : Application() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val services: Services by lazy {
        val catalog = Catalog.read(assets.open("Catalog.json").bufferedReader().use { it.readText() })
        val library = Library(Room.databaseBuilder(this, LibraryDatabase::class.java, "library.db").build(), catalog, PhotoFile::arriving)
        val settings = Settings(getSharedPreferences("settings", MODE_PRIVATE))
        Services(library, settings, Training(library, settings, getSharedPreferences("training", MODE_PRIVATE), RestNotifications(this), scope))
    }

    override fun onCreate() {
        super.onCreate()
        scope.launch {
            // First, as it may change the entries of a workout left running.
            services.library.syncCatalog()
            services.training.open()
        }
    }
}
