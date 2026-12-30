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
import kotlin.math.roundToInt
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

/** Shows a rest outside the app and announces its end; null for none. */
fun interface RestDisplay {
    fun show(rest: RestTimer?)
}

/** Shows a set's clock outside the app, and asks there what the app would. */
fun interface TrainingAlerts {
    fun show(alerts: Alerts?)
}

/**
 * The one workout being trained, for the whole app. It is stored with every
 * change, and outlives the screen and the process. Finish and Discard end it,
 * and being forgotten: `Running` says when, this carries it out. For the main
 * thread.
 */
class Training(
    private val library: Library,
    private val settings: Settings,
    private val store: SharedPreferences,
    private val display: RestDisplay,
    private val scope: CoroutineScope,
    clock: () -> Instant = Instant::now,
    private val alerts: TrainingAlerts = TrainingAlerts {},
) {
    /** To the millisecond, as it is stored. */
    private val now: () -> Instant = { clock().truncatedTo(ChronoUnit.MILLIS) }

    private val state = MutableStateFlow<Running?>(null)
    val running: StateFlow<Running?> = state.asStateFlow()

    private val asked = MutableStateFlow<TrainingQuestion?>(null)

    /** What to ask over whatever is on screen. */
    val question: StateFlow<TrainingQuestion?> = asked.asStateFlow()

    private val finished = MutableStateFlow(store.getString(LAST, null)?.let { runCatching { Json.decodeFromString<FinishedWorkout>(it) }.getOrNull() })

    /** Until the next one starts. */
    val lastFinished: StateFlow<FinishedWorkout?> = finished.asStateFlow()

    /** False until it is known whether a workout was left running. */
    private val restored = MutableStateFlow(false)
    val isRestored: StateFlow<Boolean> = restored.asStateFlow()

    suspend fun awaitRestored() {
        restored.first { it }
    }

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
            launch { state.collect(::keep) }
            launch { state.map { it?.rest }.distinctUntilChanged().collectLatest(::waitForEnd) }
            launch { state.map { it?.alerts }.distinctUntilChanged().collect(alerts::show) }
            launch { settings.editor.collect { change { it } } }
            state.collectLatest { lookAfter() }
        }
    }

    /** [source] is the workout or template it was copied from. */
    fun start(workout: WorkoutWithEntries, source: Workout? = null) =
        begin(Running(workout, workout.workout.date, usesUp = source?.takeIf { it.plannedFor != null }?.id, lastActivityAt = now()))

    private fun begin(running: Running) {
        if (state.value != null || !restored.value) return
        state.value = running
        remember(null)
    }

    fun startEmpty(): String = Workout(name = "", date = now(), notes = "")
        .also { begin(Running(WorkoutWithEntries(it, emptyList()), it.date, startedEmpty = true, lastActivityAt = it.date)) }.id

    /** Whether the workout is the one finished last, a short while ago. */
    fun canResume(id: String): Boolean = state.value == null && finished.value?.let { it.workoutId == id && it.canResume(now()) } == true

    /** Takes up a finished workout again. The time since is no training: its clock goes on from how long it took. */
    suspend fun resume(id: String): Boolean {
        val workout = library.dao.workout(id)
        val last = finished.value
        if (workout == null || last == null || !canResume(id)) return false
        val now = now()
        begin(Running(workout, now.minusSeconds((workout.workout.durationSeconds ?: 0).toLong()), startedEmpty = last.startedEmpty, lastActivityAt = now, resumedAt = now))
        return state.value != null
    }

    /** The word that a workout ended by itself was read. */
    fun closeNotice() = remember(finished.value?.copy(isNoticeClosed = true))

    fun update(change: (WorkoutWithEntries) -> WorkoutWithEntries) = change { it.copy(workout = change(it.workout)) }

    /** Dated by hand, it is logged afterwards: no clocks and no duration. */
    fun setDate(date: Instant) = change { it.copy(workout = it.workout.copy(workout = it.workout.workout.copy(date = date)), startedAt = null, clock = null) }

    /** Changes the editor's settings for this workout alone. */
    fun setOverrides(overrides: EditorOverrides) = change { it.copy(overrides = overrides) }

    /** A tap on a set's tick. A one-sided set takes two, one per side; with the clock on it, it is Done. */
    fun tick(setId: String) = change { running ->
        val (entry, set) = running.found(setId) ?: return@change running
        when {
            running.clock?.setId == setId -> running.endingClock()
            set.done -> running.marking(setId, false).let { if (it.rest?.setId == setId) it.withoutCountingUp() else it }
            entry.mode == UnilateralMode.OneSided && setId !in running.halfDone -> running.copy(halfDone = running.halfDone + setId).goingOnAfter(setId)
            else -> running.marking(setId, true).goingOnAfter(setId)
        }
    }

    /** Ticks a set off whole, from the keyboard. Typed while its clock runs, it is done when the clock is. */
    fun finishSet(setId: String) = change { if (it.clock?.setId == setId) it else it.marking(setId, true).goingOnAfter(setId) }

    /** The rest after a set or one of its sides. While the clock of another runs, it is asked first whether that goes on. */
    private fun Running.goingOnAfter(setId: String): Running = if (clock != null) copy(askedByTickOn = setId) else restingAfter(setId)

    private fun Running.restingAfter(setId: String): Running {
        val rests = settings(settings.editor.value).rest
        if (found(setId)?.set?.done != true) return resting(workout.restBetweenSides(setId, rests), setId)
        val rest = workout.restAfter(setId, rests) { exercises.value[it]?.restSeconds }
        return copy(rest = this.rest?.takeUnless { it.kind == RestKind.BetweenSides && it.setId == setId }).resting(rest, setId)
    }

    private fun Running.marking(setId: String, done: Boolean) = copy(
        workout = workout.withSet(setId) { it.marked(done, now().takeIf { startedAt != null }) }, halfDone = halfDone - setId,
    )

    private fun Running.resting(rest: PlannedRest?, setId: String) =
        if (rest == null) withoutCountingUp() else copy(rest = RestTimer.start(rest, setId, now()))

    /** One that counts up ends with the next set, as nothing else would end it. */
    private fun Running.withoutCountingUp() = if (rest?.countsUp == true) copy(rest = null) else this

    // The clock of a set

    /** Times a set until Done. It takes the place of a rest still running; there is one clock at a time. */
    fun startClock(setId: String) = change { running ->
        val set = running.found(setId)?.set
        if (set == null || set.done || running.clock != null || running.startedAt == null) return@change running
        val (planned, clock) = set.starting(now(), running.plans[setId])
        running.copy(workout = running.workout.withSet(setId) { planned }, clock = clock, rest = null)
    }

    fun pauseClock() = change { it.copy(clock = it.clock?.paused(now())) }

    fun resumeClock() = change { it.copy(clock = it.clock?.resumed(now())) }

    /** As before Start. */
    fun cancelClock() = change { it.copy(clock = null) }

    /** Keep Going, said to the question. */
    fun keepGoing() = change { it.copy(clock = it.clock?.keptGoing(now()), askedByTickOn = null) }

    private var picksTime = false

    /** Set Time…, said to the question about this set: it is asked how long it was. Null takes that back. */
    fun pickTime(setId: String?) {
        picksTime = setId != null && setId == state.value?.clock?.setId
        refresh()
    }

    /** Done; [seconds] is the time given to the question whether it still goes on. */
    fun finishClock(seconds: Int? = null) = change { it.endingClock(seconds) }

    private fun Running.endingClock(seconds: Int? = null): Running {
        val clock = clock ?: return this
        val (entry, set) = found(clock.setId) ?: return this
        val ended = set.ending(clock, now(), seconds, isOneSideDone = set.id in halfDone, entry.mode)
        val without = copy(
            workout = workout.withSet(set.id) { ended }, clock = null, askedByTickOn = null, halfDone = if (ended.done) halfDone - set.id else halfDone + set.id,
            plans = if (ended.done) plans + (set.id to clock.plan) else plans,
        )
        // One that was over long ago is rested from by now.
        val rested = askedByTickOn ?: set.id.takeIf { seconds == null }
        val after = rested?.let { without.restingAfter(it) } ?: without
        if (after.rest == null) after.goOnAfter(rested ?: set.id)
        return after
    }

    // The rest

    fun startRest(seconds: Int) = change { it.copy(rest = RestTimer.start(PlannedRest(seconds, RestKind.AfterSet, "", null), null, now())) }

    fun pauseRest() = change { it.copy(rest = it.rest?.paused(now())) }

    fun resumeRest() = change { it.copy(rest = it.rest?.resumed(now())) }

    fun adjustRest(seconds: Int) {
        change { it.copy(rest = it.rest?.adjusted(seconds, now())) }
        refresh()
    }

    /** Skip, and Ready on the way to another exercise. */
    fun endRest() {
        val rest = state.value?.rest ?: return
        change { it.copy(rest = null) }
        state.value?.goOnAfter(rest.setId)
    }

    /** Shows the set to go on with. With one side to go, that is still the same. */
    private fun Running.goOnAfter(setId: String?) {
        val order = workout.setsInOrder
        if (order.any { it.set.id == setId && !it.set.done }) return
        (setId?.let { Guide.next(it, order) } ?: Guide.current(order))?.let { goOn.tryEmit(it.set.id) }
    }

    /** Catches up with what happened while the phone slept: a rest that ran out, a question to ask, a workout that was forgotten. */
    fun refresh() {
        val now = now()
        state.value?.rest?.let { if (!it.countsUp && it.isOver(now)) endRest() }
        val question = state.value?.question(now)
        if (state.value?.clock == null) picksTime = false
        asked.value = if (picksTime) TrainingQuestion.HowLong else question
        if (state.value?.isForgotten(now) == true) scope.launch { endForgotten() }
    }

    private suspend fun lookAfter() {
        while (true) {
            refresh()
            val now = now()
            val next = state.value?.nextChange(now) ?: return
            delay(Duration.between(now, next).toMillis().coerceAtLeast(1))
        }
    }

    private suspend fun waitForEnd(rest: RestTimer?) {
        display.show(rest)
        if (rest == null || rest.isPaused || rest.countsUp) return
        delay(rest.remainingMillis(now()))
        refresh()
    }

    // The end

    private fun tracksSets(exerciseId: String): Boolean? = exercises.value[exerciseId]?.tracksSets

    /** Ends the training and keeps the workout, with the time it took until [at], when Finish was tapped. */
    suspend fun finish(open: OpenSets, at: Instant = now()) {
        writing.withLock {
            val running = state.value ?: return
            close(running, running.finished(at, open, settings.editor.value, ::tracksSets), automatically = false)
        }
    }

    /** Still Training, said to the question. */
    fun stillTraining() = change { it.copy(lastActivityAt = now()) }

    /** Finish, said to the question: with the last set, or now if none is done. Sets not done stay as planned. */
    suspend fun finishForgotten() = endForgotten(isAnswer = true)

    /** Where nothing was done it stays open: there is nothing to finish, and nothing is ever deleted by itself. */
    private suspend fun endForgotten(isAnswer: Boolean = false) {
        writing.withLock {
            val running = state.value ?: return
            val now = now()
            // Somebody may have gone on while this waited.
            if (!isAnswer && !running.isForgotten(now)) return
            val ending = running.forgotten(now, isAnswer, settings.editor.value, ::tracksSets)
            if (ending == null) state.value = running.givingUpTheClock(now) else close(running, ending, automatically = !isAnswer)
        }
    }

    private suspend fun close(running: Running, ending: Ending, automatically: Boolean) {
        val workout = ending.workout.workout
        val seconds = running.startedAt?.let { (Duration.between(it, ending.at).toMillis() / 1000.0).roundToInt().coerceAtLeast(0) }
        // Stored first: should that fail, the workout is still running.
        library.finish(ending.workout.copy(workout = workout.copy(name = workout.name.trim(), notes = workout.notes.trim(), durationSeconds = seconds)), running.usesUp)
        // One logged afterwards has no clock to go on with.
        over(if (seconds == null) null else FinishedWorkout(workout.id, ending.at, automatically, startedEmpty = running.startedEmpty))
    }

    suspend fun discard() {
        val id = state.value?.workout?.workout?.id ?: return
        writing.withLock {
            library.deleteWorkout(id)
            over(null)
        }
    }

    /** Nothing runs any more, for the next launch too. */
    private fun over(last: FinishedWorkout?) {
        state.value = null
        noted = null
        store.edit { remove(KEY) }
        remember(last)
    }

    private fun change(change: (Running) -> Running) {
        val before = state.value ?: return
        val after = change(before).inOrder()
        val isActive = after.clock != before.clock || after.workout.entries.map { it.sets } != before.workout.entries.map { it.sets }
        state.value = if (isActive) after.copy(lastActivityAt = now()) else after
    }

    /** Without what no longer goes together: a clock on a set that is gone or done, a rest where none is timed any more. */
    private fun Running.inOrder(): Running {
        val timed = clock?.takeIf { found(it.setId)?.set?.done == false }
        return copy(clock = timed, askedByTickOn = askedByTickOn.takeIf { timed != null }, rest = rest?.takeIf { settings(settings.editor.value).rest.isOn })
    }

    private var stored: WorkoutWithEntries? = null
    private var noted: Record? = null

    /**
     * The workout first, then what is not in it: killed in between, a clock
     * is found on a set that is done already, and not a set without its time.
     */
    private suspend fun keep(running: Running?) {
        if (running != null && running.workout !== stored) {
            save(running.workout.workout.id)
            stored = running.workout
        }
        val record = running?.takeIf { state.value != null }?.record()
        if (record == noted) return
        noted = record
        store.edit { if (record == null) remove(KEY) else putString(KEY, Json.encodeToString(record)) }
    }

    private fun remember(last: FinishedWorkout?) {
        finished.value = last
        store.edit { if (last == null) remove(LAST) else putString(LAST, Json.encodeToString(last)) }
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
        awaitRestored()
        return withContext(NonCancellable) {
            writing.withLock {
                state.value?.let { library.save(it.workout) }
                val result = change()
                state.value?.let { running -> library.dao.workout(running.workout.workout.id) }?.let { stored -> state.value = state.value?.copy(workout = stored)?.inOrder() }
                result
            }
        }
    }

    /** All of it is stored, for who has to know before the process may end. */
    suspend fun keepNow() = keep(state.value)

    // Across launches

    @Serializable
    private data class Record(
        val workoutId: String, @Serializable(MillisSerializer::class) val startedAt: Instant? = null, val rest: RestTimer? = null,
        val halfDone: Set<String> = emptySet(), val usesUp: String? = null, val clock: SetClock? = null, val plans: Map<String, SetPlan> = emptyMap(),
        val overrides: EditorOverrides = EditorOverrides(), val startedEmpty: Boolean = false,
        @Serializable(MillisSerializer::class) val lastActivityAt: Instant? = null, @Serializable(MillisSerializer::class) val resumedAt: Instant? = null,
    )

    private fun Running.record() = Record(workout.workout.id, startedAt, rest, halfDone, usesUp, clock, plans, overrides, startedEmpty, lastActivityAt, resumedAt)

    private suspend fun restore() {
        val record = store.getString(KEY, null)?.let { runCatching { Json.decodeFromString<Record>(it) }.getOrNull() }
        val workout = record?.let { library.dao.workout(it.workoutId) } ?: return store.edit { remove(KEY) }
        val rest = record.rest?.takeIf { it.countsUp || !it.isOver(now()) }
        state.value = Running(
            workout, record.startedAt, rest, record.halfDone, record.usesUp, record.clock, record.plans, overrides = record.overrides, startedEmpty = record.startedEmpty,
            // Of a version that did not keep it: counted from here.
            lastActivityAt = record.lastActivityAt ?: now(), resumedAt = record.resumedAt,
        ).inOrder()
    }

    private companion object {
        const val KEY = "runningWorkout"
        const val LAST = "lastFinishedWorkout"
    }
}
