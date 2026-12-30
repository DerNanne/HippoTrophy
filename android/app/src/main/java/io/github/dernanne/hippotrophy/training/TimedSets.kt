package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.UnilateralMode
import java.time.Duration
import java.time.Instant
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

// What a clock does to the set it runs on: its tick and the two fields it
// fills. The same rules as `SetTiming.swift` and `timedSets.ts`.

private fun LoggedSet.whole(type: FieldType): Int? = values.find { it.type == type.raw }?.number?.toInt()

private fun LoggedSet.withWhole(type: FieldType, number: Int?): LoggedSet {
    val key = values.find { it.type == type.raw }?.key
    if (key == null || whole(type) == number) return this
    return copy(values = values.map { if (it.key == key) it.copy(number = number?.toDouble()) else it })
}

/** What its duration field says. */
val LoggedSet.seconds: Int? get() = whole(FieldType.Time)

private val LoggedSet.beats: Int? get() = whole(FieldType.HeartRate)

/**
 * The set as its clock starts, and the clock. Its fields say what is planned.
 * Started once more after the tick was taken back, that is the plan of
 * [before], not the time trained then.
 */
fun LoggedSet.starting(now: Instant, before: SetPlan?): Pair<LoggedSet, SetClock> {
    val last = timing
    val planned = if (last == null) this else {
        val time = if (seconds == last.seconds) withWhole(FieldType.Time, before?.seconds) else this
        (if (beats == last.heartRate) time.withWhole(FieldType.HeartRate, before?.heartRate) else time).copy(timing = null)
    }
    return planned to SetClock(id, now, SetPlan(planned.seconds?.takeIf { it > 0 }, planned.beats))
}

/**
 * Done: what the clock counted takes the place of what was planned, and what
 * was typed since Start stays. [answer] is the time given to the question
 * whether it still goes on, which is the last word.
 *
 * With [mode] one-sided the set stays open after the first of the two sides,
 * and its time is the plan of the other. It says one time for both, which is
 * the shorter: so long both were held.
 */
fun LoggedSet.ending(
    clock: SetClock, now: Instant, answer: Int? = null, isOneSideDone: Boolean = false, mode: UnilateralMode = UnilateralMode.Bilateral, measured: HeartRate? = null,
): LoggedSet {
    if (done) return this
    val ended = clock.ended(now, answer)
    val otherSide = clock.plannedSeconds.takeIf { isOneSideDone && answer == null }
    val timed = if (answer != null || seconds == clock.plannedSeconds) withWhole(FieldType.Time, minOf(ended.seconds, otherSide ?: ended.seconds)) else this
    if (mode == UnilateralMode.OneSided && !isOneSideDone) return timed.copy(timing = null)
    // The plan is no measurement: without one the field is empty.
    return (if (beats == clock.plan.heartRate) timed.withWhole(FieldType.HeartRate, null) else timed)
        .copy(timing = ended, done = true, doneAt = clock.dateAfter(ended.seconds)).measured(measured)
}

/**
 * Nobody answered: it took as long as planned, which is what the field says.
 * Without a plan nobody knows, and it was not done. Standing still, it is what
 * was trained until then.
 */
fun LoggedSet.givingUp(clock: SetClock, now: Instant): LoggedSet {
    if (clock.isPaused) return ending(clock, now)
    return (seconds ?: clock.plannedSeconds)?.let { ending(clock, now, answer = it) } ?: this
}

/**
 * Writes the average over the time trained into the heart rate field, from the
 * start on and as long as the duration field says: when the duration was
 * corrected, or the tick set again. A value typed in stays, and so does one
 * whose measurement is not here.
 */
fun LoggedSet.measured(heartRate: HeartRate?): LoggedSet {
    val timing = timing ?: return this
    if (!done || heartRate == null || values.none { it.type == FieldType.HeartRate.raw } || beats != timing.heartRate) return this
    val average = when (val found = heartRate.average(SetClock.stretches(timing.startedAt, timing.pauses.map { Stretch(it.from, it.to) }, seconds ?: timing.seconds))) {
        Average.Nothing -> return this
        Average.TooLittle -> null
        is Average.Beats -> found.perMinute
    }
    return withWhole(FieldType.HeartRate, average).copy(timing = timing.copy(heartRate = average))
}

private sealed interface Average {
    /** Nothing at all was measured then. */
    data object Nothing : Average

    /** Less than half of it was: no average to speak of. */
    data object TooLittle : Average
    data class Beats(val perMinute: Int) : Average
}

private fun Duration.exact(): Double = toMillis() / 1000.0

/** The average over [stretches], from the thinned values. */
private fun HeartRate.average(stretches: List<Stretch>): Average {
    val length = stretches.sumOf { Duration.between(it.from, it.to).exact() }
    if (length <= 0) return Average.Nothing
    var covered = 0.0
    var sum = 0.0
    for (part in parts) for (stretch in stretches) {
        val each = part.secondsPerValue.toDouble()
        val from = Duration.between(part.startedAt, stretch.from).exact()
        val to = Duration.between(part.startedAt, stretch.to).exact()
        for (index in maxOf(0, floor(from / each).toInt())..<minOf(part.values.size, ceil(to / each).toInt())) {
            val overlap = minOf(to, (index + 1) * each) - maxOf(from, index * each)
            if (overlap <= 0) continue
            covered += overlap
            sum += overlap * part.values[index]
        }
    }
    return if (covered <= 0) Average.Nothing else if (covered * 2 < length) Average.TooLittle else Average.Beats((sum / covered).roundToInt())
}
