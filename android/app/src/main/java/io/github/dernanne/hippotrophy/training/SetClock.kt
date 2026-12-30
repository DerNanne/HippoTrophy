package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.Timing
import java.time.Duration
import java.time.Instant
import java.time.temporal.ChronoUnit
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable

/** What a set's fields said before its clock started. [seconds] is what it counts towards, never 0. */
@Serializable
data class SetPlan(val seconds: Int? = null, val heartRate: Int? = null)

/** From one moment to another. */
data class Stretch(val from: Instant, val to: Instant)

/**
 * The clock running on a set, from Start to Done: for cardio and isometrics,
 * where how long it took is the point. It counts from a moment rather than
 * ticking, so it is right after the app was killed too. Every question takes
 * the time it is asked at. Once it is over the set keeps a [Timing]; until
 * then neither a backup nor the sync has a place for it.
 */
@Serializable
data class SetClock(
    val setId: String,
    @Serializable(MillisSerializer::class) val startedAt: Instant,
    val plan: SetPlan = SetPlan(),
    /** Stretches it stood still, over. */
    val pauses: List<Pause> = emptyList(),
    /** Since when it stands still now. */
    @Serializable(MillisSerializer::class) val pausedAt: Instant? = null,
    /** The trained time at which to ask again, after Keep Going. */
    val asksAgainAt: Int? = null,
) {
    @Serializable
    data class Pause(@Serializable(MillisSerializer::class) val from: Instant, @Serializable(MillisSerializer::class) val to: Instant)

    val isPaused: Boolean get() = pausedAt != null

    val plannedSeconds: Int? get() = plan.seconds

    /** The time trained until [now], without the pauses. */
    fun elapsedMillis(now: Instant): Long =
        (Duration.between(startedAt, pausedAt ?: now).toMillis() - pauses.sumOf { Duration.between(it.from, it.to).toMillis() }).coerceAtLeast(0)

    /** The number to show. */
    fun shownSeconds(now: Instant): Int = (elapsedMillis(now) / 1000).toInt()

    /** What Done counts: to the nearest second. */
    fun countedSeconds(now: Instant): Int = (elapsedMillis(now) / 1000.0).roundToInt()

    /** Where a clock that never stood still would have started, for a text that counts by itself. */
    fun countsFrom(now: Instant): Instant = now.minusMillis(elapsedMillis(now))

    fun paused(now: Instant): SetClock = if (isPaused) this else copy(pausedAt = maxOf(now, startedAt))

    fun resumed(now: Instant): SetClock {
        val from = pausedAt ?: return this
        return copy(pausedAt = null, pauses = if (now > from) pauses + Pause(from, now) else pauses)
    }

    /** When [seconds] were reached, the pauses on the way included. */
    fun dateAfter(seconds: Int): Instant = stretches(startedAt, pauses.map { Stretch(it.from, it.to) }, seconds).lastOrNull()?.to ?: startedAt

    /** Over, with [answer] trained or with all it counted; never more than that. In whole seconds, as it is stored. */
    fun ended(now: Instant, answer: Int? = null): Timing {
        val counted = countedSeconds(now)
        val trained = (answer ?: counted).coerceIn(0, counted)
        val end = dateAfter(trained)
        fun Instant.whole() = truncatedTo(ChronoUnit.SECONDS)
        return Timing(startedAt.whole(), pauses.filter { it.from < end }.map { Timing.Pause(it.from.whole(), it.to.whole()) }, trained)
    }

    // Forgotten

    /** The trained time at which to ask whether it still goes on: half as long again as planned, and no sooner than five minutes past it. */
    val asksAtSeconds: Int get() = asksAgainAt ?: plannedSeconds?.let { maxOf(it + it / 2, it + 5 * 60) } ?: ASKS_WITHOUT_PLAN

    /** When to ask; null while it stands still. */
    val asksAt: Instant? get() = if (isPaused) null else dateAfter(asksAtSeconds)

    /** When the planned time is reached; null without a plan and while it stands still. */
    val plannedEnd: Instant? get() = if (isPaused) null else plannedSeconds?.let(::dateAfter)

    /** One that stands still was not forgotten, and is left to what [WorkoutIdle] says of the workout. */
    fun verdict(now: Instant): WorkoutIdle.Verdict {
        val asksAt = asksAt ?: return WorkoutIdle.Verdict.Active
        return when {
            now >= asksAt + WorkoutIdle.endsAfter -> WorkoutIdle.Verdict.End
            now >= asksAt -> WorkoutIdle.Verdict.Ask
            else -> WorkoutIdle.Verdict.Active
        }
    }

    /** When the verdict changes next. */
    fun nextChange(now: Instant): Instant? = asksAt?.let { at -> listOf(at, at + WorkoutIdle.endsAfter).find { it > now } }

    /** Asked early, at a tick elsewhere, it still asks when it would have. */
    fun keptGoing(now: Instant): SetClock = shownSeconds(now).let { if (it < asksAtSeconds) this else copy(asksAgainAt = it + ASKS_AGAIN_AFTER) }

    /** "15:00 on the clock, 10:00 planned." */
    fun question(elapsed: Int): String =
        "${DurationText.of(elapsed)} on the clock" + (plannedSeconds?.let { ", ${DurationText.of(it)} planned." } ?: ".")

    companion object {
        private const val ASKS_WITHOUT_PLAN = 60 * 60
        private const val ASKS_AGAIN_AFTER = 60 * 60

        private val timed = setOf(ExerciseCategory.Cardio, ExerciseCategory.Isometrics)
        private val filled = setOf(FieldType.Time.raw, FieldType.HeartRate.raw)

        /** Whether the sets of an exercise offer Start: trained for a time, with a field for the clock to fill. */
        fun times(exercise: Exercise): Boolean = times(exercise.category, exercise.fields.map { it.type })

        fun times(category: String, fieldTypes: List<String>): Boolean = ExerciseCategory.resolve(category) in timed && fieldTypes.any { it in filled }

        /** The first [seconds] trained as they lay in the day, one stretch between each two pauses. */
        fun stretches(startedAt: Instant, pauses: List<Stretch>, seconds: Int): List<Stretch> {
            var left = Duration.ofSeconds(seconds.toLong())
            var from = startedAt
            val found = mutableListOf<Stretch>()
            for (pause in pauses.sortedBy { it.from }) {
                if (left <= Duration.ZERO) break
                val length = minOf(left, Duration.between(from, pause.from))
                if (length > Duration.ZERO) {
                    found += Stretch(from, from + length)
                    left -= length
                }
                from = maxOf(from, pause.to)
            }
            if (left > Duration.ZERO) found += Stretch(from, from + left)
            return found
        }
    }
}
