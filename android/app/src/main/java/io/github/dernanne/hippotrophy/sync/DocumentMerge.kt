package io.github.dernanne.hippotrophy.sync

import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Brings two versions of a document together, knowing the one both began
 * with: what this device holds, what the server holds, and the document the
 * server last gave this device.
 *
 * A record is the unit: a workout with all its sets wins or loses as a whole.
 * Which one wins is said once, in [Merger.table].
 *
 * Pure: no store, no clock, no network. The iPhone (`DocumentMerge.swift`) and
 * the web app (`merge.ts`) compute the same; the cases in `export/merge/` hold
 * the three together.
 */
object DocumentMerge {
    @Serializable
    enum class Side {
        @SerialName("own") Own,
        @SerialName("server") Server,
    }

    /**
     * What the merge did that somebody may want to be told. Records are named
     * `<kind>/<id>`, the order of the shelf `templateOrder`.
     */
    @Serializable
    data class Report(
        /** What only the server had done since the base, taken as it is. */
        val serverCreated: List<String> = emptyList(),
        val serverChanged: List<String> = emptyList(),
        val serverDeleted: List<String> = emptyList(),
        /** Records both sides changed, or both made, each its own way. */
        val conflicts: List<Conflict> = emptyList(),
        /** Records one side deleted and the other changed: they stay. */
        val kept: List<Kept> = emptyList(),
        /** Two records under one name, made one. */
        val folded: List<Fold> = emptyList(),
        /** Two exercises under one name that log different things: the second one goes by another name. */
        val renamed: List<Rename> = emptyList(),
    ) {
        @Serializable data class Conflict(val record: String, val winner: Side)
        @Serializable data class Kept(val record: String, val deletedBy: Side)
        @Serializable data class Fold(val record: String, val into: String)
        @Serializable data class Rename(val record: String, val name: String)
    }

    data class Outcome(val result: SyncDocument, val report: Report)

    /** The three cannot be brought together, and nothing may be applied or written. */
    sealed class Problem(message: String) : Exception(message) {
        /** A redirect that leads back to where it began, named by the record it begins at. */
        class RedirectCycle(val record: String) : Problem("A redirect leads back to $record.")

        /** An entry that says no name, of an exercise nobody knows a name for. */
        class UnnamedEntry(val id: SyncID) : Problem("Entry $id has no name.")
    }

    fun merge(base: SyncDocument, own: SyncDocument, server: SyncDocument): Outcome = Merger(base, own, server).run()
}

/** The records of one kind, with their stamps. */
internal class Merged<K, V>(val records: MutableMap<K, V> = mutableMapOf(), val stamps: MutableMap<K, Instant> = mutableMapOf())

internal class Merger(private val base: SyncDocument, private val own: SyncDocument, private val server: SyncDocument) {
    private val serverCreated = mutableListOf<String>()
    private val serverChanged = mutableListOf<String>()
    private val serverDeleted = mutableListOf<String>()
    private val conflicts = mutableListOf<DocumentMerge.Report.Conflict>()
    private val kept = mutableListOf<DocumentMerge.Report.Kept>()

    fun run(): DocumentMerge.Outcome {
        // 1. Where ids went, as all three know it.
        val known = union(listOf(base.redirects, own.redirects, server.redirects)).resolved()

        // 2. Master data, each record by the table.
        val machines = table("machines", { it.machines }, { it.machines }, SyncDocument.Machine.serializer()) { it in known.machines }
        // A gym lists machines: one that went into another earlier is that
        // other one in all three, before anybody compares.
        val gyms = table("gyms", { listed(it.gyms, known.machines) }, { it.gyms }, SyncDocument.Gym.serializer()) { it in known.gyms }
        val exercises = table("exercises", { it.exercises }, { it.exercises }, SyncDocument.Exercise.serializer()) { it in known.exercises }
        val settings = table("catalogSettings", { it.catalogSettings }, { it.catalogSettings }, SyncDocument.CatalogSetting.serializer())
        // The catalog is no record: the newest app's stands.
        val catalog = if (own.catalog.writtenByBuild > server.catalog.writtenByBuild) own.catalog else server.catalog

        // 3. One name, one record.
        val folding = Folding(known)
        folding.foldMachines(machines)
        folding.stand(gyms, machines.records)
        folding.foldGyms(gyms)
        folding.foldExercises(exercises)
        val redirects = folding.redirects

        // 4. The three say the same thing the same way: references follow the
        // redirects, names follow the exercises and the catalog there are now.
        // What that changes in a record is no change of anybody's.
        val normalizer = SessionNormalizer(exercises.records, catalog.exercises, redirects, base, own, server)
        val templatesOf = listOf(base, own, server).associateWithIdentity(normalizer::templates)
        val workoutsOf = listOf(base, own, server).associateWithIdentity(normalizer::workouts)

        // 5. Templates, workouts, what was measured, the shelf.
        val templates = table("templates", { templatesOf.getValue(it) }, { it.templates }, SyncDocument.Template.serializer())
        val workouts = table("workouts", { workoutsOf.getValue(it) }, { it.workouts }, SyncDocument.Workout.serializer())
        val measurements = table("measurements", { it.measurements }, { it.measurements }, SyncDocument.Measurements.serializer())
        val (order, orderStamp) = templateOrder()

        // 6. What has to hold of any document: a gym, a machine or a workout
        // that is gone takes nothing with it but what pointed at it.
        dropOrphans(measurements, workouts.records.keys)
        fun List<SyncDocument.Entry>.withoutGoneMachines() = map { if (it.machine == null || it.machine in machines.records) it else it.copy(machine = null) }
        val result = SyncDocument(
            exercises = exercises.records,
            machines = machines.records,
            gyms = gyms.records,
            templates = templates.records.mapValues { (_, it) -> it.copy(gym = it.gym?.takeIf(gyms.records::containsKey), exercises = it.exercises.withoutGoneMachines()) },
            templateOrder = shelved(order, templates),
            workouts = workouts.records.mapValues { (_, it) -> it.copy(gym = it.gym?.takeIf(gyms.records::containsKey), exercises = it.exercises.withoutGoneMachines()) },
            measurements = measurements.records,
            catalog = catalog,
            catalogSettings = settings.records,
            redirects = redirects,
            stamps = SyncDocument.Stamps(
                exercises.stamps, machines.stamps, gyms.stamps, templates.stamps, workouts.stamps, measurements.stamps, settings.stamps, orderStamp,
            ),
            // Nor is who wrote: what got to the server, the server knows.
            writes = server.writes,
        )
        return DocumentMerge.Outcome(
            result, DocumentMerge.Report(serverCreated, serverChanged, serverDeleted, conflicts, kept, folding.folded, folding.renamed),
        )
    }

    /** By which of the three it is, though two of them may be equal. */
    private fun <T> List<SyncDocument>.associateWithIdentity(transform: (SyncDocument) -> T): Map<SyncDocument, T> =
        associateWithTo(java.util.IdentityHashMap(), transform)

    /**
     * Which version of every record stands:
     *
     * - both sides have the same: that one;
     * - only the server did something to it (made, changed, deleted): the server's;
     * - only this device did: this device's;
     * - both changed it, or both made it, each its own way: the one stamped
     *   later, the server's when the stamps are the same;
     * - one deleted it and the other changed it: the changed one stays —
     *   unless it went into another record, then it is gone.
     */
    private fun <K : Comparable<K>, V : Any> table(
        kind: String,
        records: (SyncDocument) -> Map<K, V>,
        stamps: (SyncDocument.Stamps) -> Map<K, Instant>,
        serializer: KSerializer<V>,
        wentElsewhere: (K) -> Boolean = { false },
    ): Merged<K, V> {
        val (bases, owns, servers) = listOf(base, own, server).map(records)
        val (ownStamps, serverStamps) = listOf(own, server).map { stamps(it.stamps) }
        val merged = Merged<K, V>()
        for (id in (bases.keys + owns.keys + servers.keys).sorted()) {
            val (b, e, s) = Triple(bases[id], owns[id], servers[id])
            val record = "$kind/$id"
            val isSettled = isSame(e, s, serializer)
            val winner = when {
                isSettled -> DocumentMerge.Side.Server
                isSame(e, b, serializer) -> {
                    (if (b == null) serverCreated else if (s == null) serverDeleted else serverChanged) += record
                    DocumentMerge.Side.Server
                }
                isSame(s, b, serializer) -> DocumentMerge.Side.Own
                e != null && s != null -> later(ownStamps[id], serverStamps[id]).also { conflicts += DocumentMerge.Report.Conflict(record, it) }
                wentElsewhere(id) -> continue
                else -> {
                    val (changedBy, deletedBy) = if (e == null) DocumentMerge.Side.Server to DocumentMerge.Side.Own else DocumentMerge.Side.Own to DocumentMerge.Side.Server
                    kept += DocumentMerge.Report.Kept(record, deletedBy)
                    changedBy
                }
            }
            val taken = (if (winner == DocumentMerge.Side.Own) e else s) ?: continue
            merged.records[id] = taken
            // The server's stamp where both have the same: a document that
            // says nothing new is not written again.
            val stamp = if (winner == DocumentMerge.Side.Own) ownStamps[id] else serverStamps[id] ?: ownStamps[id].takeIf { isSettled }
            if (stamp != null) merged.stamps[id] = stamp
        }
        return merged
    }

    /** The same table for the one value that is no record: the order of the shelf. It is always there, so nobody deletes it. */
    private fun templateOrder(): Pair<List<SyncID>, Instant?> {
        val name = "templateOrder"
        val (ownStamp, serverStamp) = own.stamps.templateOrder to server.stamps.templateOrder
        val winner = when {
            own.templateOrder == server.templateOrder -> return server.templateOrder to (serverStamp ?: ownStamp)
            own.templateOrder == base.templateOrder -> DocumentMerge.Side.Server.also { serverChanged += name }
            server.templateOrder == base.templateOrder -> DocumentMerge.Side.Own
            else -> later(ownStamp, serverStamp).also { conflicts += DocumentMerge.Report.Conflict(name, it) }
        }
        return if (winner == DocumentMerge.Side.Own) own.templateOrder to ownStamp else server.templateOrder to serverStamp
    }

    private fun later(ownStamp: Instant?, serverStamp: Instant?): DocumentMerge.Side =
        if (compareStamps(ownStamp, serverStamp) > 0) DocumentMerge.Side.Own else DocumentMerge.Side.Server

    /** The gyms with their machines under the ids they have now. */
    private fun listed(gyms: Map<SyncID, SyncDocument.Gym>, redirects: Map<SyncID, SyncID>): Map<SyncID, SyncDocument.Gym> =
        if (redirects.isEmpty()) gyms else gyms.mapValues { (_, gym) -> gym.copy(machines = gym.machines.map { redirects[it] ?: it }.distinct().sorted()) }

    /**
     * Every template on the shelf once, in the order given. One that does not
     * know stands first, as a new or restored template does: the one changed
     * last before the others.
     */
    private fun shelved(order: List<SyncID>, templates: Merged<SyncID, SyncDocument.Template>): List<SyncID> {
        val onShelf = templates.records.filterValues { it.deletedAt == null }.keys
        val listed = order.filter { it in onShelf }.distinct()
        val unlisted = (onShelf - listed.toSet()).sortedWith { one, other ->
            compareStamps(templates.stamps[other], templates.stamps[one]).takeIf { it != 0 } ?: one.compareTo(other)
        }
        return unlisted + listed
    }

    /**
     * What was measured goes with its workout, whatever the table said of it
     * alone — and the report says nothing of what is not there.
     */
    private fun dropOrphans(measurements: Merged<SyncID, SyncDocument.Measurements>, workouts: Set<SyncID>) {
        val orphaned = measurements.records.keys - workouts
        measurements.records -= orphaned
        measurements.stamps -= orphaned
        val names = orphaned.map { "measurements/$it" }.toSet()
        serverCreated -= names
        serverChanged -= names
        conflicts.removeAll { it.record in names }
        kept.removeAll { it.record in names }
    }
}

/** A record without a stamp is older than any with one. */
private fun compareStamps(one: Instant?, other: Instant?): Int = compareValues(one, other)
