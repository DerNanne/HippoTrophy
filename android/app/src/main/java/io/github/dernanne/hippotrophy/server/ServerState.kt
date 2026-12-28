package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.SyncNotice
import io.github.dernanne.hippotrophy.sync.SyncRun
import java.time.Instant

data class Connection(val address: ServerAddress, val user: String)

/** What the app knows of its server between the runs. */
data class ServerState(
    /** Null without a server. */
    val connection: Connection? = null,
    /** When both last held the same. */
    val lastSync: Instant? = null,
    val lastError: String? = null,
    /** The server does not know this device, or not any more. */
    val isSignedOut: Boolean = false,
    /** What the last run stopped for. */
    val question: SyncRun.Question? = null,
    /** What came from other devices. */
    val notice: SyncNotice? = null,
    /** Why taking something back did not work. */
    val undoProblem: ServerProblem? = null,
    /** What kept the last run from getting through; null where it did, or only waits. */
    val lastProblem: ServerProblem? = null,
    val isSyncing: Boolean = false,
    /** Closed once, it is not said again until there is something else to say. */
    val isReminderClosed: Boolean = false,
) {
    val isOn: Boolean get() = connection != null
    val waitsForUser: Boolean get() = isOn && (question != null || isSignedOut)

    /** What the app says over its tabs of what it waits for, until it is answered or closed: nothing is synced meanwhile. */
    val reminder: String?
        get() = when {
            !isOn || isReminderClosed -> null
            isSignedOut -> "The server no longer knows this phone. Sign in again to go on syncing."
            question is SyncRun.Question.WhoseData -> "This phone and the server both have data. Choose which of the two stands."
            question is SyncRun.Question.Deletions -> "A lot would be deleted. Nothing is synced until you say whether it may."
            else -> null
        }

    /** As it is after [before]: another question is said again. */
    fun following(before: ServerState): ServerState =
        if (question != before.question || isSignedOut != before.isSignedOut) copy(isReminderClosed = false) else this
}
