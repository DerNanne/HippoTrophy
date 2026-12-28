package io.github.dernanne.hippotrophy.data

import android.content.Context
import androidx.room.Room
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory

/**
 * The database as a file. A device can hold any version there ever was, so
 * each has to open. How a version is added is in `android/README.md`.
 *
 * What cannot be opened is an error and stays where it is. Never add one of
 * Room's `fallbackToDestructiveMigration…`: they start over with an empty
 * database and say nothing.
 */
object LibraryStore {
    const val FILE_NAME = "library.db"

    /** One for each step from a version to the next, in order. */
    val migrations: List<Migration> = emptyList()

    fun open(context: Context, name: String = FILE_NAME): LibraryDatabase =
        Room.databaseBuilder(context, LibraryDatabase::class.java, name)
            .addMigrations(*migrations.toTypedArray())
            .openHelperFactory(KeepingDamagedFiles)
            .build()
}

/** As Room's own, which deletes a damaged file, so that the app would start empty. */
private object KeepingDamagedFiles : SupportSQLiteOpenHelper.Factory {
    override fun create(configuration: SupportSQLiteOpenHelper.Configuration): SupportSQLiteOpenHelper {
        val room = configuration.callback
        val callback = object : SupportSQLiteOpenHelper.Callback(room.version) {
            override fun onConfigure(db: SupportSQLiteDatabase) = room.onConfigure(db)
            override fun onCreate(db: SupportSQLiteDatabase) = room.onCreate(db)
            override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = room.onUpgrade(db, oldVersion, newVersion)
            override fun onDowngrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = room.onDowngrade(db, oldVersion, newVersion)
            override fun onOpen(db: SupportSQLiteDatabase) {
                // Android's own is NORMAL, where a power cut may take back what
                // was saved. The sync remembers what the store holds, and has
                // to find it there.
                db.execSQL("PRAGMA synchronous = FULL")
                room.onOpen(db)
            }

            /** Whoever asked the database gets the exception all the same. */
            override fun onCorruption(db: SupportSQLiteDatabase) = Unit
        }
        return FrameworkSQLiteOpenHelperFactory().create(
            SupportSQLiteOpenHelper.Configuration.builder(configuration.context).name(configuration.name).callback(callback)
                .noBackupDirectory(configuration.useNoBackupDirectory).allowDataLossOnRecovery(configuration.allowDataLossOnRecovery).build(),
        )
    }
}
