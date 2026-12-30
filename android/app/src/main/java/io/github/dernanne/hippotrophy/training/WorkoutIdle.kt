package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.Duration
import java.time.Instant

/**
 * A workout nobody does anything in any more: when to ask about it, and when
 * it is over without an answer. Cardio can go an hour and more without a tick,
 * so neither is in a hurry.
 */
object WorkoutIdle {
    val asksAfter: Duration = Duration.ofHours(1)
    val endsAfter: Duration = Duration.ofHours(2)

    enum class Verdict {
        Active,

        /** Ask whether it goes on. */
        Ask,

        /** Nobody answered: it ended with its last set. */
        End,
    }

    fun verdict(idleSince: Instant, now: Instant): Verdict = when {
        now >= idleSince + endsAfter -> Verdict.End
        now >= idleSince + asksAfter -> Verdict.Ask
        else -> Verdict.Active
    }

    /** When the verdict changes next, null once it is over. */
    fun nextChange(idleSince: Instant, now: Instant): Instant? = listOf(idleSince + asksAfter, idleSince + endsAfter).find { it > now }

    /**
     * When a forgotten workout was over: with its last set. With sets done but
     * no time on any, with the last thing that happened. Null with nothing
     * done: then there is nothing to finish, and it stays open.
     * [countsEntered] where a value is enough to say that a set was done.
     */
    fun end(workout: WorkoutWithEntries, idleSince: Instant, countsEntered: Boolean): Instant? {
        val done = workout.setsInOrder.map { it.set }.filter { it.done || countsEntered && it.hasValues }
        return if (done.isEmpty()) null else done.mapNotNull { it.doneAt }.maxOrNull() ?: idleSince
    }
}
