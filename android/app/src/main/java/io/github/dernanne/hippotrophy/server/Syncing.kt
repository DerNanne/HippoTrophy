package io.github.dernanne.hippotrophy.server

import android.content.Context
import android.content.SharedPreferences
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.sync.SyncStore
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.sync.Mutex

/** All of the sync that the app deals with. */
class Syncing(val edits: OpenEdits, val center: ServerCenter, val pull: PullToSync, val network: LocalNetworkAccess) {
    companion object {
        fun of(
            context: Context, scope: CoroutineScope, store: SyncStore, preferences: SharedPreferences, isTraining: () -> Boolean, dueValues: DueValues,
            /** Of this phone alone. */
            secrets: File = context.noBackupFilesDir,
            folder: File = File(context.filesDir, "sync"),
            /** The name of the token's key: there is one of a name for the whole app. */
            key: String = "server-token",
        ): Syncing {
            val lock = Mutex()
            val edits = OpenEdits(lock)
            val network = LocalNetworkAccess(context)
            val center = ServerCenter(
                store, preferences, SealedFile(File(secrets, "server-token"), key), LocalFile(File(secrets, "device-id")), folder, scope, lock, edits,
                isTraining, dueValues, network::mayKeepFrom,
            )
            return Syncing(edits, center, PullToSync(center, scope, isTraining), network)
        }
    }
}

/** What a sync leaves for [Library.settleExtraValues]. */
class LibraryDueValues(private val library: () -> Library, private val settings: Settings) : DueValues {
    override var areDue: Boolean by settings::extraValuesAreDue

    override suspend fun settle(): Boolean = library().settleExtraValues().also { areDue = false }
}
