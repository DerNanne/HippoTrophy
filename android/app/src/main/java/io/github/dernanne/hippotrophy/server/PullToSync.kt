package io.github.dernanne.hippotrophy.server

import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Where a pull on a list is, for the words under its wheel. */
enum class PullStage(val title: String) { Idle("Pull to sync"), Syncing("Syncing…"), Synced("Synced") }

/** What kept a pull on a list from getting through. That it did, the list says itself, under its wheel. */
sealed interface PullNote {
    /** Nothing is synced during a workout. */
    data object WorkoutRuns : PullNote
    data class Failed(val problem: ServerProblem) : PullNote

    /** Whether it is still so. */
    fun holds(state: ServerState, isTraining: Boolean): Boolean = when (this) {
        WorkoutRuns -> isTraining
        is Failed -> state.lastProblem == problem
    }

    companion object {
        /** Being signed out is no news here: the app has a reminder of its own for it. */
        fun of(problem: ServerProblem?): PullNote? = problem?.takeIf { it != ServerProblem.SignedOut }?.let(::Failed)
    }
}

/**
 * Pulling a list down: one run right now, and a word on what kept it from
 * getting through. The runs the app starts by itself say that in the settings
 * only. For the main thread.
 */
class PullToSync(
    private val server: ServerCenter,
    /** Of the app: a list that goes away does not end the run. */
    private val scope: CoroutineScope,
    private val isTraining: () -> Boolean,
    private val pause: suspend (Duration) -> Unit = { delay(it) },
) {
    private val current = MutableStateFlow(PullStage.Idle)
    val stage: StateFlow<PullStage> = current.asStateFlow()

    private val said = MutableStateFlow<PullNote?>(null)

    /** What the last pull came to, until it is closed. Shown only as long as it [PullNote.holds]. */
    val note: StateFlow<PullNote?> = said.asStateFlow()

    private var clearing: Job? = null

    /** Back once it is through and that could be seen. */
    suspend fun pull() = scope.launch { run() }.join()

    private suspend fun run() {
        said.value = null
        if (isTraining()) {
            said.value = PullNote.WorkoutRuns
            return
        }
        clearing?.cancel()
        current.value = PullStage.Idle
        val telling = scope.launch {
            pause(PATIENCE)
            current.value = PullStage.Syncing
        }
        val gotThrough = sync()
        telling.cancel()
        if (gotThrough) {
            current.value = PullStage.Synced
            pause(READING_TIME)
        }
        // Not at once: the words would change while the list goes up.
        clearing = scope.launch {
            pause(GOING_UP)
            current.value = PullStage.Idle
        }
    }

    /**
     * Whether all there is has been synced. A run that waits for the user, or
     * for a page to be closed, has not failed, but has not synced either.
     */
    private suspend fun sync(): Boolean {
        val before = server.state.value.lastSync
        server.sync()
        val state = server.state.value
        said.value = PullNote.of(state.lastProblem)
        // Closed before, it is what the pull was in vain for.
        if (state.waitsForUser) server.remindAgain()
        return said.value == null && !state.waitsForUser && state.lastSync != before
    }

    fun close() {
        said.value = null
    }

    companion object {
        /** How long a sync goes on before the list says so. A server at home answers sooner, and then "Synced" is all there is to say. */
        val PATIENCE = 300.milliseconds

        /** How long "Synced" stands before the list goes back up: a glance, so that a quick sync feels quick. */
        val READING_TIME = 250.milliseconds

        /** Until the list is back up and its words are out of sight. */
        val GOING_UP = 600.milliseconds
    }
}
