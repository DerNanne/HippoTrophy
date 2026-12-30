package io.github.dernanne.hippotrophy.server

import android.content.SharedPreferences
import androidx.core.content.edit
import io.github.dernanne.hippotrophy.sync.DeletionBrake
import io.github.dernanne.hippotrophy.sync.SyncAnchor
import io.github.dernanne.hippotrophy.sync.SyncFiles
import io.github.dernanne.hippotrophy.sync.SyncID
import io.github.dernanne.hippotrophy.sync.SyncRecord
import io.github.dernanne.hippotrophy.sync.SyncRun
import io.github.dernanne.hippotrophy.sync.SyncStore
import java.io.File
import java.time.Instant
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** The values imports left without a field — see `ExtraValues`. With a server they are settled only after a sync that got through. */
interface DueValues {
    var areDue: Boolean

    /** True where that changed something. */
    suspend fun settle(): Boolean
}

/**
 * The sync with the user's own HippoTrophy server, for the whole app: whether
 * there is one, what the last run came to, what it waits for, and the one run
 * at a time. [SyncRun] does the work, and [ServerState] says what it means.
 * Without a server it does nothing at all.
 *
 * All of it is for the main thread, which [scope] runs on.
 */
class ServerCenter(
    private val store: SyncStore,
    private val preferences: SharedPreferences,
    private val token: Secret,
    /** What this phone goes by. Not in a copy of its files, as [token]. */
    private val device: Secret,
    /** The sync's own. */
    private val folder: File,
    private val scope: CoroutineScope,
    /** Held while the store is worked on. */
    private val lock: Mutex,
    private val edits: OpenEdits,
    private val isTraining: () -> Boolean,
    private val dueValues: DueValues,
    private val isKeptFrom: (host: String) -> Boolean = { false },
    private val now: () -> Instant = Instant::now,
) {
    private val current = MutableStateFlow(read())
    val state: StateFlow<ServerState> = current.asStateFlow()

    /** Whether what was measured during a workout goes along. */
    var syncsHealthData: Boolean
        get() = preferences.getBoolean(HEALTH, true)
        set(value) = preferences.edit { putBoolean(HEALTH, value) }

    /** Until the store is in order nothing is synced. */
    private val opened = CompletableDeferred<Unit>()
    private var engine: SyncRun? = null
    private var running: Job? = null

    /** Asked for while a run was going on: what came up since is for the next. */
    private var isDue = false

    /** For the user to be done with what they have open. */
    private var waiting: Job? = null
    private var stamping: Job? = null

    private fun read(): ServerState {
        val address = preferences.getString(ADDRESS, null)?.let(ServerAddress::parse) as? ServerAddress.Parsed.Address
        val user = preferences.getString(USER, null)
        if (address == null || user == null) return ServerState()
        return ServerState(
            Connection(address.address, user), preferences.getLong(LAST_SYNC, 0).takeIf { it != 0L }?.let(Instant::ofEpochMilli),
            preferences.getString(LAST_ERROR, null), preferences.getBoolean(SIGNED_OUT, false),
        )
    }

    /** One place for every change, so that what outlives the app is kept with it. */
    private fun change(change: (ServerState) -> ServerState) {
        val before = current.value
        val after = change(before).following(before)
        current.value = after
        if (after.connection == null || (before.lastSync == after.lastSync && before.lastError == after.lastError && before.isSignedOut == after.isSignedOut)) return
        preferences.edit {
            putLong(LAST_SYNC, after.lastSync?.toEpochMilli() ?: 0)
            putString(LAST_ERROR, after.lastError)
            putBoolean(SIGNED_OUT, after.isSignedOut)
        }
    }

    // The start

    /**
     * The first thing after the store is open, before anything else writes
     * into it: a run the end of the app broke off is brought in order.
     */
    suspend fun recover() {
        if (!current.value.isOn) return
        trying { currentEngine()?.let(::took) }
    }

    /** The store is as it is to be: from here on it is synced. */
    fun open() {
        opened.complete(Unit)
    }

    /** Asked by an import: with a server, the values it leaves without a field wait for the next run that gets through. */
    fun settlesDueValues(): Boolean = current.value.isOn.also { if (it) dueValues.areDue = true }

    // Connecting

    /**
     * Finds out whether there is a HippoTrophy server before the password goes
     * anywhere. What is kept is what the server gives for it.
     */
    suspend fun connect(address: String, user: String, password: String): ServerProblem? = problemOf {
        val to = when (val parsed = ServerAddress.parse(address)) {
            is ServerAddress.Parsed.Refused -> throw ServerException(ServerProblem.Address(parsed.problem))
            is ServerAddress.Parsed.Address -> parsed.address
        }
        val login = signIn(to, user, password)
        // From here on it is not left half done, whoever stops waiting.
        withContext(NonCancellable) {
            withContext(Dispatchers.IO) {
                // Of an earlier connection nothing may be left: it would be
                // taken for what this device knows of this server.
                lock.withLock { SyncFiles(folder).dropAll() }
                token.write(login.token)
                forgetConnection()
                preferences.edit(commit = true) { putString(ADDRESS, to.url).putString(USER, login.user) }
            }
            engine = null
            change { ServerState(Connection(to, login.user)) }
        }
    }

    /** Goes on where it stopped: everything the sync remembers stays. */
    suspend fun signInAgain(password: String): ServerProblem? = problemOf {
        val connection = current.value.connection ?: return@problemOf
        val login = signIn(connection.address, connection.user, password)
        withContext(NonCancellable) {
            withContext(Dispatchers.IO) { token.write(login.token) }
            stamping?.join()
            // What was asked is asked again, over what is there by then.
            engine = null
            change { it.copy(question = null, isSignedOut = false, lastError = null) }
        }
    }

    private suspend fun signIn(address: ServerAddress, user: String, password: String): ServerClient.Login {
        val client = client(address, null)
        client.check()
        return client.signIn(user.trim(), password)
    }

    /** Forgets the server. What is here stays here, and what is there, there. */
    suspend fun disconnect() = withContext(NonCancellable) {
        isDue = false
        while (true) {
            // Whoever waited for one of them may begin another.
            val job = listOfNotNull(waiting, stamping, running).firstOrNull { !it.isCompleted } ?: break
            job.cancel()
            job.join()
        }
        waiting = null
        val connection = current.value.connection ?: return@withContext
        engine = null
        change { ServerState() }
        val old = withContext(Dispatchers.IO) {
            val old = trying { token.read() }
            trying { token.write(null) }
            forgetConnection()
            trying { lock.withLock { SyncFiles(folder).dropAll() } }
            old
        }
        // Where it cannot be reached it forgets this device in its own time.
        if (old != null) scope.launch { trying { client(connection.address, old).signOut() } }
    }

    private fun forgetConnection() = preferences.edit(commit = true) { listOf(ADDRESS, USER, LAST_SYNC, LAST_ERROR, SIGNED_OUT).forEach(::remove) }

    // When

    /**
     * A workout is over, something was brought in, or the app goes away: notes
     * what changed, at about the time it did, and goes to the server.
     */
    fun syncAfterChanges() {
        if (!current.value.isOn) return
        val before = stamping
        stamping = scope.launch {
            before?.join()
            opened.await()
            // Where this fails, the next run finds the changes all the same.
            if (!isResting) trying { currentEngine()?.stamp() }
        }.also { stamp ->
            scope.launch {
                stamp.join()
                sync()
            }
        }
    }

    /** The app is back, and other devices may have written since. */
    fun syncWhatCame() {
        if (current.value.isOn) scope.launch { sync() }
    }

    /**
     * One run, or the next one where one is going on already. Back once that
     * is over, whoever asked for it; and it goes on if they stop waiting.
     *
     * [choice] is the answer to [SyncRun.Question.WhoseData].
     */
    suspend fun sync(choice: SyncAnchor.Choice? = null) {
        opened.await()
        while (true) {
            val run = running ?: break
            // An answer is for a run of its own; anything else goes along.
            if (choice == null) isDue = true
            run.join()
            if (choice == null) return
        }
        if (!current.value.isOn || current.value.isSignedOut) return
        alone {
            var answer = choice
            do {
                isDue = false
                run(answer)
                answer = null
            } while (isDue && currentCoroutineContext().isActive && !current.value.isSignedOut)
        }
    }

    /** Nothing else goes on while [work] does. Only for where nothing is [running]. */
    private suspend fun alone(work: suspend () -> Unit) {
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                work()
            } finally {
                running = null
                current.update { it.copy(isSyncing = false) }
            }
        }
        running = job
        current.update { it.copy(isSyncing = true) }
        job.join()
    }

    /** The user's answer to [SyncRun.Question.Deletions]. */
    suspend fun answer(deletions: DeletionBrake.Deletions, deletes: Boolean) {
        running?.join()
        val problem = problemOf {
            val engine = currentEngine() ?: return
            if (deletes) engine.confirm(deletions) else engine.refuse(deletions)
        }
        if (problem != null) return failed(problem)
        change { it.copy(question = null) }
        sync()
    }

    // One run

    private val isResting: Boolean get() = isTraining() || edits.areThere

    private suspend fun run(choice: SyncAnchor.Choice?) {
        val outcome = try {
            val engine = currentEngine() ?: return
            if (withContext(Dispatchers.IO) { token.read() } == null) throw ServerException(ServerProblem.SignedOut)
            try {
                withinMemory { engine.run(choice) }
            } finally {
                // Wherever it ends, it knows what is still to be answered.
                if (currentCoroutineContext().isActive) took(engine)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            return failed(ServerProblem.of(e))
        }
        // Disconnected meanwhile: nobody is asking any more.
        currentCoroutineContext().ensureActive()
        took(outcome)
    }

    private fun took(engine: SyncRun) = change { it.copy(question = engine.question, notice = engine.notice) }

    private suspend fun took(outcome: SyncRun.Outcome) {
        change { it.copy(lastProblem = null) }
        when (outcome) {
            SyncRun.Outcome.Synced -> {
                change { it.copy(lastSync = now(), lastError = null) }
                settleDueValues()
            }
            SyncRun.Outcome.Resting -> goOnOnceFree()
            SyncRun.Outcome.NeedsChoice, is SyncRun.Outcome.NeedsConfirmation -> change { it.copy(lastError = null) }
            SyncRun.Outcome.NeedsUpdate -> failed(ServerProblem.AppTooOld)
            SyncRun.Outcome.Later -> failed(ServerProblem.Busy)
            SyncRun.Outcome.AlreadyRunning -> isDue = true
        }
    }

    /**
     * Only now that this device holds what the others do: they come to the
     * same, and what it changes here goes to them with the next run. Where the
     * user began something meanwhile, a run after that does it.
     */
    private suspend fun settleDueValues() {
        if (!dueValues.areDue) return
        // An editor opened from here on waits for the lock before it reads.
        val changed = lock.withLock { if (isResting) null else trying { dueValues.settle() } ?: return }
        if (changed == null) goOnOnceFree() else if (changed) isDue = true
    }

    private fun failed(problem: ServerProblem) =
        change { it.copy(isSignedOut = it.isSignedOut || problem == ServerProblem.SignedOut, lastError = problem.text, lastProblem = problem) }

    /** Runs once the user is done with what they have open. After a workout the app asks for a run by itself. */
    private fun goOnOnceFree() {
        if (isTraining() || waiting != null) return
        // Begun only once it is noted: on the main thread it may be over at
        // once, and would be noted for good.
        scope.launch(start = CoroutineStart.LAZY) {
            edits.areGone()
            waiting = null
            sync()
        }.also { waiting = it }.start()
    }

    // The notice

    /** The user has read it. It can still be looked up in the settings. */
    suspend fun closeNotice() {
        // On screen at once: a run may be working on the store.
        change { it.copy(undoProblem = null, notice = it.notice?.copy(isClosed = true)) }
        // Where its file cannot be written, that holds until the app ends.
        trying { currentEngine()?.let { it.closeNotice(); if (it === engine) took(it) } }
    }

    fun closeReminder() = change { it.copy(isReminderClosed = true) }
    fun remindAgain() = change { it.copy(isReminderClosed = false) }

    /**
     * Takes back one item of the notice, or all that came, and brings that to
     * the other devices; with [evenIfChanged] also where the item was changed
     * here since.
     */
    suspend fun undo(item: SyncRecord? = null, evenIfChanged: Boolean = false) {
        opened.await()
        while (true) (running ?: break).join()
        if (!current.value.isOn) return
        change { it.copy(undoProblem = null) }
        alone {
            val problem = problemOf {
                val engine = currentEngine() ?: return@problemOf
                engine.undo(item, evenIfChanged) {
                    if (isTraining()) throw ServerException(ServerProblem.WorkoutRuns)
                    if (edits.areThere) throw ServerException(ServerProblem.PageIsOpen)
                }
                currentCoroutineContext().ensureActive()
                took(engine)
            }
            if (problem != null) change { it.copy(undoProblem = problem) }
        }
        sync()
    }

    // What a run needs

    private suspend fun currentEngine(): SyncRun? {
        engine?.let { return it }
        val connection = current.value.connection ?: return null
        val (token, device) = withContext(Dispatchers.IO) { token.read() to deviceId() }
        // Another one may have been made meanwhile, or the server be gone.
        engine?.let { return it }
        if (current.value.connection != connection) return null
        val made = SyncRun(
            store, client(connection.address, token), SyncFiles(folder), device, lock, isResting = { isResting }, withHealthData = { syncsHealthData },
            brings = { dueValues.areDue = true }, now = now,
        )
        engine = made
        // Before anybody asks it for the notice. Where this fails, the next
        // run does it, and says so.
        trying { made.recover() }
        return made
    }

    private fun client(address: ServerAddress, token: String?) = ServerClient(address, token, isKeptFrom)

    /** Made once for this phone, and not for one set up from it. Where it cannot be read, none is made. */
    private fun deviceId(): SyncID = device.read()?.let(SyncID::orNull) ?: SyncID.of(UUID.randomUUID().toString()).also { device.write(it.text) }

    private suspend inline fun problemOf(block: () -> Unit): ServerProblem? = try {
        withinMemory(block)
        null
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        currentCoroutineContext().ensureActive()
        ServerProblem.of(e)
    }

    /** For what may fail without harm. */
    private suspend inline fun <T> trying(block: () -> T): T? = try {
        withinMemory(block)
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    /**
     * A document may be too large for what a phone gives an app: that is a
     * problem to be said, and no end of the app, which would come again with
     * every start.
     */
    private inline fun <T> withinMemory(block: () -> T): T = try {
        block()
    } catch (e: OutOfMemoryError) {
        throw ServerException(ServerProblem.Unreadable, e)
    }

    private companion object {
        const val ADDRESS = "address"
        const val USER = "user"
        const val LAST_SYNC = "lastSync"
        const val LAST_ERROR = "lastError"
        const val SIGNED_OUT = "isSignedOut"

        /** A setting, not a state: it outlives the connection. */
        const val HEALTH = "syncsHealthData"
    }
}
