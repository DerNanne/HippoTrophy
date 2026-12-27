package io.github.dernanne.hippotrophy

import android.app.Application
import androidx.room.Room
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

class HippoTrophyApp : Application() {
    val library: Library by lazy {
        val catalog = Catalog.read(assets.open("Catalog.json").bufferedReader().use { it.readText() })
        Library(Room.databaseBuilder(this, LibraryDatabase::class.java, "library.db").build(), catalog, PhotoFile::arriving)
    }

    override fun onCreate() {
        super.onCreate()
        CoroutineScope(SupervisorJob() + Dispatchers.Default).launch { library.syncCatalog() }
    }
}
