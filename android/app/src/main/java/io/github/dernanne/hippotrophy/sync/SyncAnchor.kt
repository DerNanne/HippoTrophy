@file:UseSerializers(MomentSerializer::class)

package io.github.dernanne.hippotrophy.sync

import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID
import kotlinx.serialization.Required
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

fun newSyncID(): SyncID = SyncID.of(UUID.randomUUID().toString())

/**
 * What this device remembers of the server between two runs. It belongs
 * together and is written and replaced as one.
 *
 * Three documents:
 * - [base]: as the server last gave or confirmed it.
 * - [own]: the base with what was changed on this device since, each changed
 *   record stamped. Where it differs from the base is what the server has yet
 *   to get.
 * - [reading]: what the store read as when it was last looked at.
 *
 * A change is found by comparing the store with the last reading, never with
 * the base. A record the store spells its own way reads the same every time,
 * so it is no change, and the server's version of it goes back up untouched.
 */
@Serializable
data class SyncAnchor(
    @Required val version: Int = CURRENT_VERSION,
    /** What this device goes by in [SyncDocument.writes]. */
    @Required val device: SyncID = newSyncID(),
    /** The server's set of data. Under another id it is another set, and nothing here says anything about it. */
    val datasetId: SyncID,
    /** The server's tag for the base; null until it has a document. */
    val etag: String? = null,
    val base: SyncDocument,
    val own: SyncDocument,
    val reading: SyncDocument,
    /**
     * Records of [own] that did not go into the store, which holds what
     * [reading] says instead: what was measured, on a device that is to have no
     * health data, and what was set on a catalog exercise this app is too old
     * to know. They go in once they may.
     */
    @Required val withheld: Set<SyncRecord> = emptySet(),
    /**
     * Withheld records that were changed here all the same, as they were
     * before: that is what both sides' versions come from, so the merge sees
     * two changes and says so.
     */
    @Required val origins: Versions = Versions(),
    /**
     * What was sent over [etag] and not answered, each under the name it has in
     * [SyncDocument.writes]. At most one of them got there, or will.
     */
    @Required val sent: List<Write> = emptyList(),
    /** Whether this is all a device has, offered to a server that had none. */
    @Required val isOffer: Boolean = false,
    /** The deletions the user said yes to — see [DeletionBrake]. */
    @Required val confirmed: DeletionBrake.Deletions = DeletionBrake.Deletions(),
    /** Another one with every run that did something: whose report is whose. */
    @Required val turn: SyncID = newSyncID(),
) {
    /** Some records as they were at some time; one [document] does not have was not there. */
    @Serializable
    data class Versions(@Required val records: Set<SyncRecord> = emptySet(), @Required val document: SyncDocument = SyncDocument()) {
        fun noting(record: SyncRecord, from: SyncDocument): Versions = noting(setOf(record), from)

        fun noting(records: Collection<SyncRecord>, from: SyncDocument): Versions =
            if (records.isEmpty()) this else Versions(this.records + records, document.changed { records.forEach { take(it, from) } })

        fun forgetting(records: Collection<SyncRecord>): Versions =
            if (records.isEmpty()) this else Versions(this.records - records.toSet(), document.changed { records.forEach { take(it, SyncDocument()) } })
    }

    @Serializable
    data class Write(val id: SyncID, val changes: Versions)

    // What changed here

    /**
     * Notes what changed in the store since the last reading. Each record that
     * did is this device's from now on, stamped with [at] — unless it is back
     * to what the server has: then there is nothing to tell it.
     */
    fun stamped(store: SyncDocument, withHealthData: Boolean, at: Instant): SyncAnchor {
        val sent = sent.flatMap { it.changes.records }.toSet()
        val new = visible(store, withHealthData)
        // The document carries moments to the second.
        val moment = at.truncatedTo(ChronoUnit.SECONDS)
        val changed = new.differingFrom(reading)
        val stamped = own.changed {
            for (record in changed) {
                if (record !in sent && new.isSame(record, base)) {
                    take(record, base)
                } else {
                    take(record, new)
                    stamp(record, moment.takeIf { new.holds(record) })
                }
            }
        }
        return copy(
            // The catalog is no record: the newest app's counts.
            own = if (new.catalog.writtenByBuild > own.catalog.writtenByBuild) stamped.copy(catalog = new.catalog) else stamped,
            reading = new,
            withheld = withheld - changed,
            origins = origins.noting(changed.filter { it in withheld && !new.isSame(it, own) }, reading),
        )
    }

    /**
     * The store as the sync may see it. Without health data, what was measured
     * stays as it was last seen, whatever the store says — so none of it ever
     * looks changed, or deleted.
     */
    fun visible(store: SyncDocument, withHealthData: Boolean): SyncDocument =
        if (withHealthData) store else store.copy(measurements = reading.measurements.filterKeys { it in store.workouts })

    /** What of [own] is in the store: all but what was withheld. */
    val held: SyncDocument get() = if (withheld.isEmpty()) own else own.changed { withheld.forEach { take(it, reading) } }

    /** The records the server has yet to hear of. */
    val pending: Set<SyncRecord> get() = own.differingFrom(base)

    /**
     * Marks [own] as the next write of this device and remembers what is in it.
     * The answer may get lost, and what is done here until the next run is done
     * to this: a workout made, sent and deleted would otherwise look like one
     * that never was, and come back as somebody else's.
     */
    fun sending(): SyncAnchor {
        val changes = Versions().noting(pending, own)
        // The same once more is the same write: whichever gets there.
        val write = sent.find { it.changes == changes } ?: Write(newSyncID(), changes)
        return copy(sent = (sent.filter { it != write } + write).takeLast(MOST_SENT), own = own.copy(writes = own.writes + (device to write.id)))
    }

    /** What of what was sent went into [server], whoever wrote since. */
    private fun arrived(server: SyncDocument): Write? = server.writes[device]?.let { id -> sent.find { it.id == id } }

    /**
     * Where a write got to the server without this device hearing of it, the
     * base is what that write made of it: what others did there since, they did
     * to this.
     */
    fun recognizing(server: SyncDocument): SyncAnchor = arrived(server)?.let { copy(base = base.taking(it.changes)) } ?: this

    /**
     * On a device that is no longer to have health data: what was measured
     * before, and did not get to the server by then, does not go up. Once it
     * may again it is news again.
     */
    fun withoutWhatWasMeasured(): SyncAnchor {
        val unsent = pending.filter { it.kind == SyncRecord.Kind.Measurements && own.holds(SyncRecord(SyncRecord.Kind.Workouts, it.id)) }
        if (unsent.isEmpty()) return this
        fun SyncDocument.asBefore() = changed { unsent.forEach { take(it, base) } }
        return copy(own = own.asBefore(), reading = reading.asBefore())
    }

    /** Whether there is anything to write to the server. A stamp alone is nothing: nobody would read another thing. */
    val hasNews: Boolean
        get() = etag == null || own.redirects != base.redirects || own.catalog.writtenByBuild > base.catalog.writtenByBuild || pending.isNotEmpty()

    /** The server has taken [document] and calls it [etag]. What was changed here since it was sent is still to be told. */
    fun confirming(document: SyncDocument, etag: String): SyncAnchor =
        copy(base = document, etag = etag, sent = emptyList(), confirmed = DeletionBrake.Deletions())

    /**
     * This file was another device's: a phone set up from it has it too. Under
     * one name, each would take the other's writes for its own. What was sent
     * and not answered was the other's to hear about.
     */
    fun becoming(device: SyncID): SyncAnchor = if (device == this.device) this else copy(device = device, sent = emptyList())

    // A no to deletions

    /**
     * The user's no to what a run stopped for: the next one brings it back.
     *
     * What was deleted here is as the server has it again, and not in the store
     * yet. What the server no longer has counts as made here just now, so it
     * goes up again. What was measured goes with its workout. Only the records
     * themselves come back: a workout that lost its gym on the way does not get
     * it back with the gym.
     *
     * [server] is the document the question was about. The base is not enough:
     * what was sent and never answered is not in it.
     */
    fun refusing(deletions: DeletionBrake.Deletions, server: SyncDocument): SyncAnchor {
        val gone = deletions.onServer.withMeasurements().filter { server.holds(it) && !own.holds(it) }
        val back = copy(own = own.changed { gone.forEach { take(it, server) } }, withheld = withheld + gone)
        val held = back.held
        val staying = deletions.here.withMeasurements().filter(held::holds)
        return back.copy(
            own = back.own.changed { staying.forEach { take(it, held) } }, withheld = back.withheld - staying.toSet(),
            origins = back.origins.noting(staying, SyncDocument()),
        )
    }

    private fun Set<SyncRecord>.withMeasurements(): Set<SyncRecord> =
        this + filter { it.kind == SyncRecord.Kind.Workouts }.map { SyncRecord(SyncRecord.Kind.Measurements, it.id) }

    // A run broken off

    /**
     * What to go on from where this is the anchor a run was to end with, and
     * nobody knows how far it got: what of it [store] says is done. What it
     * still says as [known] read it is withheld, for the next run to bring;
     * anything else the user did since, and the next look finds it.
     *
     * Null where nothing is done. Then the run never was, and [known] stands.
     *
     * A record that only just came and was deleted at once looks like one that
     * did not come, and comes again. The other way round, what others did would
     * count as undone here, and be undone everywhere.
     */
    fun reached(known: SyncAnchor, store: SyncDocument, withHealthData: Boolean): SyncAnchor? {
        val visible = known.visible(store, withHealthData)
        val planned = reading.differingFrom(known.reading)
        if (planned.none { visible.isSame(it, reading) }) return null
        val missing = planned.filter { visible.isSame(it, known.reading) }
        if (missing.isEmpty()) return this
        return copy(
            reading = reading.changed { missing.forEach { take(it, known.reading) } }, withheld = withheld + missing,
            confirmed = confirmed.copy(here = known.confirmed.here),
        )
    }

    // Which state of the server

    /**
     * Whether the server's state — null for none — came after the one this
     * device knows. If it is older, or another one under the same number,
     * somebody put an earlier copy back: merged with that, what was done since
     * would look undone by the server.
     */
    fun canGoOn(from: String?): Boolean {
        val known = etag ?: return true
        if (from == null) return false
        if (known == from) return true
        val (revision, knownRevision) = (revision(from) ?: return true) to (revision(known) ?: return true)
        return revision > knownRevision
    }

    /**
     * Whether the server was empty when this device offered it everything, and
     * what is there now did not begin with that: another device came first.
     */
    fun isStranger(to: SyncDocument?): Boolean = isOffer && etag == null && to != null && !to.holdsNothing && arrived(to) == null

    /** The server's tags begin with the revision: `8-d40e81b0`. */
    private fun revision(etag: String): Int? = etag.substringBefore("-").toIntOrNull()

    /**
     * Whose data stand where both this device and the server have some and
     * neither began with the other's. Only the user can say.
     */
    enum class Choice { Server, Device }

    companion object {
        /** Rises when this file changes, and with every new format of the document: there are three of them in it. */
        const val CURRENT_VERSION = 1

        /**
         * Of writes that all went unanswered, as many as are remembered: a
         * server that can be read and not written to would fill the device.
         */
        const val MOST_SENT = 10

        /**
         * The anchor a run goes on from: the one there is, with what changed
         * here since, or the first; null where the user has to choose.
         *
         * [document] is the server's, null where it has none, and [isKnown]
         * whether it is the base of the anchor there is.
         */
        fun begin(
            known: SyncAnchor?, datasetId: SyncID, etag: String?, document: SyncDocument?, isKnown: Boolean,
            store: SyncDocument, withHealthData: Boolean, choice: Choice?, at: Instant,
        ): SyncAnchor? {
            // The very document this device knows may be there under another set
            // of data: a copy put back that nobody had written over.
            if (known != null && (isKnown || (known.datasetId == datasetId && known.canGoOn(etag) && !known.isStranger(document)))) {
                return known.copy(datasetId = datasetId).stamped(store, withHealthData, at)
            }
            if (document == null || etag == null) return offering(store, datasetId, withHealthData, at)
            return when {
                // Where one of the two has nothing, there is nothing to choose.
                store.holdsNothing -> givingWay(store, datasetId, withHealthData)
                document.holdsNothing -> offering(store, datasetId, withHealthData, at)
                choice == Choice.Server -> givingWay(store, datasetId, withHealthData)
                choice == Choice.Device -> replacing(document, etag, store, datasetId, withHealthData, at)
                else -> null
            }
        }

        /** With a server that has nothing: all there is here is new to it. */
        fun offering(store: SyncDocument, datasetId: SyncID, withHealthData: Boolean, at: Instant): SyncAnchor =
            SyncAnchor(datasetId = datasetId, base = SyncDocument(), own = SyncDocument(), reading = SyncDocument(), isOffer = true)
                .stamped(store, withHealthData, at)

        /** With a server whose data take the place of what is here: nothing here is news to it, so the merge finds only what the server did. */
        fun givingWay(store: SyncDocument, datasetId: SyncID, withHealthData: Boolean): SyncAnchor {
            val reading = if (withHealthData) store else store.copy(measurements = emptyMap())
            return SyncAnchor(
                datasetId = datasetId, base = reading, own = reading, reading = reading,
                confirmed = DeletionBrake.Deletions(here = reading.differingFrom(SyncDocument())),
            )
        }

        /** With a server whose data give way to what is here: as if this device had known them and changed everything since. */
        fun replacing(server: SyncDocument, etag: String, store: SyncDocument, datasetId: SyncID, withHealthData: Boolean, at: Instant): SyncAnchor {
            val stamped = SyncAnchor(datasetId = datasetId, etag = etag, base = server, own = server, reading = server).stamped(store, withHealthData, at)
            val withheld = stamped.withheld.toMutableSet()
            var (reading, own) = stamped.reading to stamped.own
            // What was measured stays the server's on a device that is not to
            // say anything about it.
            if (!withHealthData) {
                withheld += reading.measurements.keys.map { SyncRecord(SyncRecord.Kind.Measurements, it) }
                reading = reading.copy(measurements = emptyMap())
            }
            // Nor does it say anything about an exercise it does not know.
            val unknown = server.catalogSettings.keys.filter { it !in store.catalog.exercises }.map { SyncRecord(SyncRecord.Kind.CatalogSettings, it) }
            // What went into another record there goes into it here, too, and as
            // this device has it: under the new id, which may be gone there.
            val moved = server.redirects.records.filter { (record, _) -> store.holds(record) }
            own = own.changed { (unknown + moved.map { it.first }).forEach { take(it, server) } }
            withheld += unknown + moved.map { it.first }
            for ((record, target) in moved.distinctBy { (record, target) -> target ?: record }) {
                if (target == null || store.holds(target)) continue
                own = own.moving(record, target, store, server.redirects).changed { stamp(target, at.truncatedTo(ChronoUnit.SECONDS)) }
                withheld += target
            }
            return stamped.copy(
                own = own, reading = reading, withheld = withheld, confirmed = DeletionBrake.Deletions(onServer = server.differingFrom(SyncDocument())),
            )
        }
    }
}

internal fun SyncDocument.taking(versions: SyncAnchor.Versions): SyncDocument = changed { versions.records.forEach { take(it, versions.document) } }
