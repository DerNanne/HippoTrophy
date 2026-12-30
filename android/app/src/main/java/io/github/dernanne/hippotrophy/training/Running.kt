package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.Serializable

/** What the app asks by itself while a workout is being trained. */
enum class TrainingQuestion {
    /** Whether the clock of a set still goes on. */
    StillGoing,

    /** How long the set was, instead of what its clock says. */
    HowLong,

    /** Whether the workout does. */
    StillTraining,
}

/** The workout being trained, and what happens to it that its sets do not say. */
data class Running(
    val workout: WorkoutWithEntries,
    /** For its clock; null once its date was set by hand, as it is then logged afterwards. */
    val startedAt: Instant?,
    val rest: RestTimer? = null,
    /** The sets of one-sided exercises with one side done. */
    val halfDone: Set<String> = emptySet(),
    /** The planned workout it was started from, gone once this one is finished. */
    val usesUp: String? = null,
    /** The clock running on one of its sets. */
    val clock: SetClock? = null,
    /** What the sets timed so far had planned: Start goes back to it once their tick is taken back. */
    val plans: Map<String, SetPlan> = emptyMap(),
    /** The set ticked off while the clock of another ran. Its rest waits until it is said whether that goes on. */
    val askedByTickOn: String? = null,
    val overrides: EditorOverrides = EditorOverrides(),
    /** Whether it began without a plan, so that a value in a set can only have been trained. */
    val startedEmpty: Boolean = false,
    /** When a set or its clock last changed. */
    val lastActivityAt: Instant? = null,
    /** When it was last taken up again after it was finished. */
    val resumedAt: Instant? = null,
) {
    fun ticksSets(defaults: EditorSettings): Boolean = overrides.applied(defaults).ticksSets(isPlanned = !startedEmpty)

    /** What it goes by: the settings, and on top what it changed for itself. */
    fun settings(defaults: EditorSettings): EditorSettings = overrides.applied(defaults).inEffect(ticksSets(defaults))

    fun found(setId: String): SetInEntry? = workout.setsInOrder.find { it.set.id == setId }

    // Forgotten

    /** Since when nothing changed; null for one that is not timed. */
    private val idleSince: Instant? get() = lastActivityAt.takeIf { startedAt != null }

    /** While a clock runs, the question is whether that goes on. One that stands still says nothing. */
    private val timed: SetClock? get() = clock?.takeIf { !it.isPaused }

    fun question(now: Instant): TrainingQuestion? = when {
        clock != null && (askedByTickOn != null || clock.verdict(now) == WorkoutIdle.Verdict.Ask) -> TrainingQuestion.StillGoing
        timed == null && idleSince?.let { WorkoutIdle.verdict(it, now) } == WorkoutIdle.Verdict.Ask -> TrainingQuestion.StillTraining
        else -> null
    }

    /** Whether nobody answered for so long that it is over. */
    fun isForgotten(now: Instant): Boolean = (timed?.verdict(now) ?: idleSince?.let { WorkoutIdle.verdict(it, now) }) == WorkoutIdle.Verdict.End

    /** When there is something new to ask or to do. */
    fun nextChange(now: Instant): Instant? = timed?.nextChange(now) ?: if (timed != null) null else idleSince?.let { WorkoutIdle.nextChange(it, now) }

    /** What the system has to say when the app cannot. */
    val alerts: Alerts get() = Alerts(clock, clock?.let { found(it.setId) }?.entry?.name.orEmpty(), if (timed == null) idleSince else null)

    /** Its clock given up, as nobody answered. */
    fun givingUpTheClock(now: Instant): Running {
        val clock = clock ?: return this
        return copy(workout = workout.withSet(clock.setId) { it.givingUp(clock, now) }, clock = null, askedByTickOn = null)
    }

    /**
     * How it ends when nobody goes on with it, now or as the answer to the
     * question; null where it does not, as nothing was done.
     */
    fun forgotten(now: Instant, isAnswer: Boolean, defaults: EditorSettings, tracksSets: (String) -> Boolean?): Ending? {
        val idleSince = idleSince ?: return null
        val left = givingUpTheClock(now)
        val ticks = ticksSets(defaults)
        // Ended by itself, a plan's values say nothing of what was trained.
        val countsEntered = !ticks && (startedEmpty || isAnswer)
        val end = WorkoutIdle.end(left.workout, idleSince, countsEntered = !ticks && startedEmpty) ?: now.takeIf { isAnswer } ?: return null
        // Taken up again and left alone since, it ends where it was taken up: its clock went on from there.
        return Ending(if (countsEntered) left.workout.settlingWithoutTicks(tracksSets) else left.workout, maxOf(end, resumedAt ?: end))
    }

    /** How it ends with Finish, with the set whose clock still runs. */
    fun finished(now: Instant, open: OpenSets, defaults: EditorSettings, tracksSets: (String) -> Boolean?): Ending {
        val timed = clock?.let { clock -> workout.withSet(clock.setId) { it.ending(clock, now) } } ?: workout
        return Ending(if (ticksSets(defaults)) timed.settling(open) else timed.settlingWithoutTicks(tracksSets), now)
    }

    /** The sets Finish has to ask about. The one with the clock on it is done with the workout. */
    fun openSets(defaults: EditorSettings): List<LoggedSet> = if (ticksSets(defaults)) workout.openSets.filter { it.id != clock?.setId } else emptyList()
}

/** A workout as it ends, and when that was. */
class Ending(val workout: WorkoutWithEntries, val at: Instant)

/** [idleSince] is null while the clock is what is asked about. */
data class Alerts(val clock: SetClock?, val exercise: String, val idleSince: Instant?)

/** The workout trained last, for Resume and for the word that it ended by itself. */
@Serializable
data class FinishedWorkout(
    val workoutId: String,
    @Serializable(MillisSerializer::class) val endedAt: Instant,
    /** Forgotten, and ended by itself. */
    val automatically: Boolean = false,
    val isNoticeClosed: Boolean = false,
    val startedEmpty: Boolean = false,
) {
    /** On the same day; and as midnight ends no evening, for three hours at least. */
    fun canResume(now: Instant, zone: ZoneId = ZoneId.systemDefault()): Boolean =
        endedAt.atZone(zone).toLocalDate() == now.atZone(zone).toLocalDate() || Duration.between(endedAt, now) < Duration.ofHours(3)
}

