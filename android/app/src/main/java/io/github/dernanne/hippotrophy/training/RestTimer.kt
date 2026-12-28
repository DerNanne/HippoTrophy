package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.DurationText
import java.time.Duration
import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

enum class RestKind(val title: String) {
    AfterSet("Rest"), BetweenSides("Switch Sides"),

    /** On the way to another exercise it counts up, as the way takes its own time. */
    NextExercise("Next Up"),
}

/**
 * A rest, counting to a moment rather than ticking, so that the screen, the
 * notification and a phone put away agree. Every question takes the time it
 * is asked at.
 */
@Serializable
data class RestTimer(
    /** The whole rest, adjustments included. */
    val durationMillis: Long,
    @Serializable(MillisSerializer::class) val endsAt: Instant,
    val kind: RestKind,
    /** The exercise it follows; "" for a rest started by hand. */
    val exercise: String,
    /** The exercise it leads to. */
    val next: String? = null,
    /** The set it follows. */
    val setId: String? = null,
    /** What was left when it was paused; null while it runs. */
    val pausedMillis: Long? = null,
) {
    val isPaused: Boolean get() = pausedMillis != null
    val countsUp: Boolean get() = kind == RestKind.NextExercise
    val startedAt: Instant get() = endsAt.minusMillis(durationMillis)
    val shownExercise: String get() = if (countsUp) next ?: exercise else exercise

    fun remainingMillis(now: Instant): Long = pausedMillis ?: Duration.between(now, endsAt).toMillis().coerceAtLeast(0)

    fun isOver(now: Instant): Boolean = remainingMillis(now) <= 0

    /** The number to show: seconds left, or where it counts up, seconds gone by. */
    fun shownSeconds(now: Instant): Int =
        if (countsUp) (Duration.between(startedAt, now).toMillis().coerceAtLeast(0) / 1000).toInt()
        else ((remainingMillis(now) + 999) / 1000).toInt()

    /** The share still to rest, 1 at the start and 0 at the end. */
    fun fractionLeft(now: Instant): Float = if (durationMillis <= 0) 0f else (remainingMillis(now).toFloat() / durationMillis).coerceAtMost(1f)

    fun paused(now: Instant): RestTimer = if (isPaused) this else copy(pausedMillis = remainingMillis(now))

    fun resumed(now: Instant): RestTimer = pausedMillis?.let { copy(endsAt = now.plusMillis(it), pausedMillis = null) } ?: this

    /** Moves the end. Taking off more than is left ends the rest now. */
    fun adjusted(bySeconds: Int, now: Instant): RestTimer {
        val left = remainingMillis(now)
        val change = maxOf(bySeconds * 1000L, -left)
        return copy(
            durationMillis = (durationMillis + change).coerceAtLeast(0), endsAt = now.plusMillis(left + change),
            pausedMillis = if (isPaused) left + change else null,
        )
    }

    /** What the notification at its end says: a title and a line. */
    val endMessage: Pair<String, String>
        get() = when (kind) {
            RestKind.AfterSet -> "Rest Over" to when {
                next.isNullOrEmpty() -> "Time for the next set."
                next == exercise -> "Time for the next set of $next."
                else -> "Next up: $next."
            }
            RestKind.BetweenSides -> "Switch Sides" to "Time for the other side of $exercise."
            RestKind.NextExercise -> "Next Up: $shownExercise" to "${DurationText.of((durationMillis / 1000).toInt())} since your last set."
        }

    companion object {
        /** How far one tap moves the end, in seconds. */
        const val STEP = 15

        fun start(rest: PlannedRest, setId: String?, now: Instant) =
            RestTimer(rest.seconds * 1000L, now.plusSeconds(rest.seconds.toLong()), rest.kind, rest.exercise, rest.next, setId)
    }
}

/** To the millisecond, which the backup's dates are not. */
object MillisSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("InstantMillis", PrimitiveKind.LONG)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeLong(value.toEpochMilli())
    override fun deserialize(decoder: Decoder): Instant = Instant.ofEpochMilli(decoder.decodeLong())
}
