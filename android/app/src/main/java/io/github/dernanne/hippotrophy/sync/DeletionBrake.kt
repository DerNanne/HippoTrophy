package io.github.dernanne.hippotrophy.sync

import kotlinx.serialization.Required
import kotlinx.serialization.Serializable

/**
 * Stops a run that would delete a lot, here or on the server, until the user
 * says yes.
 *
 * A deletion is a record that was there and is not any more. A store read
 * wrongly, an import that replaced everything, a mistake in the app look just
 * like the wish to delete it all, and would reach every device.
 */
object DeletionBrake {
    /** More than this many at once, of whatever kind … */
    const val MOST = 20

    /**
     * … or more than half of a kind, where there are at least this many, or
     * this many, of whatever kind, and nothing is left.
     */
    const val SMALLEST_KIND = 5

    /** What a run would delete. */
    @Serializable
    data class Deletions(
        /** On this device, because the server no longer has them. */
        @Required val here: Set<SyncRecord> = emptySet(),
        /** On the server, because this device no longer has them. */
        @Required val onServer: Set<SyncRecord> = emptySet(),
    )

    /**
     * What the user has to say yes to before the run may go on; null where that
     * is nothing. Only the side on which it is too much: the few that go on the
     * other one are nobody's question. A yes covers what it was said to: where
     * more has gone since, it is asked again.
     */
    fun question(deletions: Deletions, confirmed: Deletions, here: SyncDocument, onServer: SyncDocument): Deletions? = Deletions(
        here = if (isTooMuch(deletions.here, here) && !confirmed.here.containsAll(deletions.here)) deletions.here else emptySet(),
        onServer = if (isTooMuch(deletions.onServer, onServer) && !confirmed.onServer.containsAll(deletions.onServer)) deletions.onServer else emptySet(),
    ).takeIf { it != Deletions() }

    /**
     * What is in [before] and not in [after]. A record that went into another
     * one is not deleted, and what was measured over a workout goes with it:
     * that is one deletion.
     */
    fun deletions(before: SyncDocument, after: SyncDocument): Set<SyncRecord> = after.differingFrom(before).filter { record ->
        before.holds(record) && !after.holds(record) && when (record.kind) {
            SyncRecord.Kind.Exercises -> record.syncId !in after.redirects.exercises
            SyncRecord.Kind.Machines -> record.syncId !in after.redirects.machines
            SyncRecord.Kind.Gyms -> record.syncId !in after.redirects.gyms
            SyncRecord.Kind.Measurements -> after.holds(SyncRecord(SyncRecord.Kind.Workouts, record.id))
            else -> true
        }
    }.toSet()

    fun isTooMuch(deletions: Set<SyncRecord>, of: SyncDocument): Boolean {
        if (deletions.size > MOST) return true
        val kinds = SyncRecord.Kind.entries - setOf(SyncRecord.Kind.Measurements, SyncRecord.Kind.TemplateOrder)
        val gone = deletions.count { it.kind in kinds }
        if (gone >= SMALLEST_KIND && gone == kinds.sumOf(of::count)) return true
        return deletions.groupingBy { it.kind }.eachCount().any { (kind, deleted) -> of.count(kind).let { it >= SMALLEST_KIND && deleted * 2 > it } }
    }
}
