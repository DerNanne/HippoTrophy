package io.github.dernanne.hippotrophy.training

import android.content.SharedPreferences
import androidx.core.content.edit
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Duration
import java.time.Instant
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** The workout being trained. */
data class Running(
    val workout: WorkoutWithEntries,
    /** For its clock; null once its date was set by hand, as it is then logged afterwards. */
    val startedAt: Instant?,
    val rest: RestTimer? = null,
    /** The sets of one-sided exercises with one side done. */
    val halfDone: Set<String> = emptySet(),
    /** The planned workout it was started from, gone once this one is finished. */
    val usesUp: String? = null,
)

/** Shows a rest outside the app and announces its end; null for none. */
fun interface RestDisplay {
    fun show(rest: RestTimer?)
}

/**
 * The one workout being trained, for the whole app. It is stored with every
 * change, and outlives the screen and the process; only Finish and Discard
 * end it. For the main thread.
 */
class Training(
    private val library: Library,
    private val settings: Settings,
    private val store: SharedPreferences,
    private val display: RestDisplay,
    private val scope: CoroutineScope,
    clock: () -> Instant = Instant::now,
) {
    /** To the millisecond, as it is stored. */
    private val now: () -> Instant = { clock().truncatedTo(ChronoUnit.MILLIS) }

    private val state = MutableStateFlow<Running?>(null)
    val running: StateFlow<Running?> = state.asStateFlow()

    /** False until it is known whether a workout was left running. */
    private val restored = MutableStateFlow(false)
    val isRestored: StateFlow<Boolean> = restored.asStateFlow()

    /** The set to go on with, when a rest is over. */
    private val goOn = MutableSharedFlow<String>(extraBufferCapacity = 1)
    val nextSet: SharedFlow<String> = goOn.asSharedFlow()

    private val exercises: StateFlow<Map<String, Exercise>> =
        library.dao.watchExercises().map { all -> all.associateBy { it.id } }.stateIn(scope, SharingStarted.Eagerly, emptyMap())

    /** One write at a time, so that none lands after the workout ended. */
    private val writing = Mutex()

    /** Takes up a workout left running. Until then none can be started. */
    fun open() {
        scope.launch {
            restore()
            restored.value = true
            launch { state.map { it?.workout }.distinctUntilChanged().collect { if (it != null) save(it.workout.id) } }
            launch { state.map { it?.rest }.distinctUntilChanged().collectLatest(::waitForEnd) }
            state.map { it?.record() }.distinctUntilChanged().collect(::remember)
        }
    }

    /** [source] is the workout or template it was copied from. */
    fun start(workout: WorkoutWithEntries, source: Workout? = null) {
        if (state.value == null && restored.value) state.value = Running(workout, workout.workout.date, usesUp = source?.takeIf { it.plannedFor != null }?.id)
    }

    fun startEmpty(): String = Workout(name = "", date = now(), notes = "").also { start(WorkoutWithEntries(it, emptyList())) }.id

    fun update(change: (WorkoutWithEntries) -> WorkoutWithEntries) = set { it.copy(workout = change(it.workout)) }

    /** Dated by hand, it is logged afterwards: no clock and no duration. */
    fun setDate(date: Instant) = set { it.copy(workout = it.workout.copy(workout = it.workout.workout.copy(date = date)), startedAt = null) }

    /** A tap on a set's tick. A one-sided set takes two, one per side. */
    fun tick(setId: String) = set { running ->
        val (entry, set) = running.workout.setsInOrder.find { it.set.id == setId } ?: return@set running
        val rests = settings.editor.value.rest
        when {
            set.done -> running.marking(setId, false).let { if (it.rest?.setId == setId) it.withoutCountingUp() else it }
            entry.mode == UnilateralMode.OneSided && setId !in running.halfDone ->
                running.copy(halfDone = running.halfDone + setId).resting(running.workout.restBetweenSides(setId, rests), setId)
            else -> finishSet(running, setId)
        }
    }

    /** Ticks a set off whole, from the keyboard. */
    fun finishSet(setId: String) = set { finishSet(it, setId) }

    private fun finishSet(running: Running, setId: String): Running {
        val done = running.marking(setId, true)
        val rest = done.workout.restAfter(setId, settings.editor.value.rest) { exercises.value[it]?.restSeconds }
        return done.copy(rest = done.rest?.takeUnless { it.kind == RestKind.BetweenSides && it.setId == setId }).resting(rest, setId)
    }

    private fun Running.marking(setId: String, done: Boolean) = copy(
        workout = workout.withSet(setId) { it.marked(done, now().takeIf { startedAt != null }) }, halfDone = halfDone - setId,
    )

    private fun Running.resting(rest: PlannedRest?, setId: String) =
        if (rest == null) withoutCountingUp() else copy(rest = RestTimer.start(rest, setId, now()))

    /** One that counts up ends with the next set, as nothing else would end it. */
    private fun Running.withoutCountingUp() = if (rest?.countsUp == true) copy(rest = null) else this

    fun startRest(seconds: Int) = set { it.copy(rest = RestTimer.start(PlannedRest(seconds, RestKind.AfterSet, "", null), null, now())) }

    fun pauseRest() = set { it.copy(rest = it.rest?.paused(now())) }

    fun resumeRest() = set { it.copy(rest = it.rest?.resumed(now())) }

    fun adjustRest(seconds: Int) {
        set { it.copy(rest = it.rest?.adjusted(seconds, now())) }
        refresh()
    }

    /** Skip, and Ready on the way to another exercise. */
    fun endRest() {
        val rest = state.value?.rest ?: return
        set { it.copy(rest = null) }
        // With one side to go, the set is still the one to do.
        state.value?.workout?.setsInOrder?.let { order ->
            if (order.any { it.set.id == rest.setId && !it.set.done }) return
            (rest.setId?.let { Guide.next(it, order) } ?: Guide.current(order))?.let { goOn.tryEmit(it.set.id) }
        }
    }

    /** Ends a rest that ran out while the phone slept. */
    fun refresh() {
        val rest = state.value?.rest ?: return
        if (!rest.countsUp && rest.isOver(now())) endRest()
    }

    private suspend fun waitForEnd(rest: RestTimer?) {
        display.show(rest)
        if (rest == null || rest.isPaused || rest.countsUp) return
        delay(rest.remainingMillis(now()))
        refresh()
    }

    /** Ends the training and keeps the workout, with the time it took. */
    suspend fun finish(open: OpenSets) {
        val running = state.value ?: return
        val seconds = running.startedAt?.let { Duration.between(it, now()).seconds.coerceAtLeast(0).toInt() }
        val settled = running.workout.settling(open)
        val finished = settled.copy(
            workout = settled.workout.copy(name = settled.workout.name.trim(), notes = settled.workout.notes.trim(), durationSeconds = seconds),
        )
        // Stored first: should that fail, the workout is still running.
        writing.withLock {
            library.finish(finished, running.usesUp)
            state.value = null
        }
    }

    suspend fun discard() {
        val id = state.value?.workout?.workout?.id ?: return
        writing.withLock {
            library.deleteWorkout(id)
            state.value = null
        }
    }

    private fun set(change: (Running) -> Running) {
        state.value = change(state.value ?: return)
    }

    /** As it is once it is its turn. */
    private suspend fun save(id: String) = writing.withLock {
        state.value?.workout?.takeIf { it.workout.id == id }?.let { library.save(it) }
    }

    /**
     * Runs a [change] that reaches into every workout, the running one included:
     * stored before it, and taken up again as it is after. Once begun it is not
     * given up when a screen closes: the workout in memory would be the old one.
     */
    suspend fun <T> reaching(change: suspend () -> T): T {
        restored.first { it }
        return withContext(NonCancellable) {
            writing.withLock {
                state.value?.let { library.save(it.workout) }
                val result = change()
                state.value?.let { running -> library.dao.workout(running.workout.workout.id) }?.let { stored -> set { it.copy(workout = stored) } }
                result
            }
        }
    }

    // Across launches

    @Serializable
    private data class Record(
        val workoutId: String, @Serializable(MillisSerializer::class) val startedAt: Instant? = null, val rest: RestTimer? = null,
        val halfDone: Set<String> = emptySet(), val usesUp: String? = null,
    )

    private fun Running.record() = Record(workout.workout.id, startedAt, rest, halfDone, usesUp)

    private fun remember(record: Record?) =
        store.edit { if (record == null) remove(KEY) else putString(KEY, Json.encodeToString(record)) }

    private suspend fun restore() {
        val record = store.getString(KEY, null)?.let { runCatching { Json.decodeFromString<Record>(it) }.getOrNull() } ?: return
        val workout = library.dao.workout(record.workoutId) ?: return
        val rest = record.rest?.takeIf { it.countsUp || !it.isOver(now()) }
        state.value = Running(workout, record.startedAt, rest, record.halfDone, record.usesUp)
    }

    private companion object {
        const val KEY = "runningWorkout"
    }
}
