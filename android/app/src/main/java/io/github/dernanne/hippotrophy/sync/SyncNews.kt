package io.github.dernanne.hippotrophy.sync

import kotlinx.serialization.Required
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** What one run did here, for the user: kept in a file until it was told, or the end of the app would keep it from them. */
@Serializable
data class SyncNews(
    @Required val version: Int = SyncAnchor.CURRENT_VERSION,
    /** The anchor's `turn` once the run is done. */
    val turn: SyncID,
    val report: DocumentMerge.Report,
    /** The records the run changed here, as they are since, and those on which this device's version stood against another. */
    @Required val stands: SyncAnchor.Versions = SyncAnchor.Versions(),
    /** The same records in the version that does not stand: what was here before, or what the other device had. */
    @Required val other: SyncAnchor.Versions = SyncAnchor.Versions(),
    @Required val remarks: Map<SyncRecord, Remark> = emptyMap(),
    @Required val labels: Map<SyncRecord, SyncLabel> = emptyMap(),
    /**
     * What the own exercises in [other] were called: an entry leaves its name
     * to the exercise, which may be gone when it is taken back.
     */
    @Required val exerciseNames: Map<SyncID, String> = emptyMap(),
) {
    /** What there is to say of a record beside what became of it. */
    @Serializable
    sealed interface Remark {
        /** Both sides changed it, each its own way. One version stands, the other is in [other]. */
        @Serializable @SerialName("clashed") data class Clashed(val stands: DocumentMerge.Side) : Remark

        /** One side deleted it and the other changed it: it is there. */
        @Serializable @SerialName("kept") data class Kept(val deletedBy: DocumentMerge.Side) : Remark

        /** It went into another record, for good. */
        @Serializable @SerialName("merged") data class Merged(val name: String, val into: String) : Remark

        /** Another record went into it. */
        @Serializable @SerialName("tookIn") data object TookIn : Remark

        /** It goes by another name now: one of its name logs other things. */
        @Serializable @SerialName("renamed") data object Renamed : Remark

        /** It only follows another record: a workout whose gym is gone. */
        @Serializable @SerialName("follows") data object Follows : Remark

        /** Whether this device and another one did something to it. */
        val isOfBothSides: Boolean get() = this is Clashed || this is Kept
    }

    companion object {
        /**
         * - [changed]: the records the run writes into the store.
         * - [before]: how the store read, and [after] how it reads since.
         * - [merged]: what both sides came to, with where ids went.
         * - [server]: the document there.
         * - [unseen]: what was measured here over workouts that go, where the
         *   sync may not look at it. It goes with them.
         *
         * Where this device was given everything there is, nobody wants to read
         * all of it, let alone take it back: then there is only the report.
         */
        fun of(
            turn: SyncID, report: DocumentMerge.Report, changed: Set<SyncRecord>,
            before: SyncDocument, after: SyncDocument, merged: SyncDocument, server: SyncDocument, unseen: SyncAnchor.Versions,
        ): SyncNews {
            val remarks = mutableMapOf<SyncRecord, Remark>()
            val named = named(report)
            val told = changed.filter { !isOldTrash(it, before, after) }
            for (record in told) if (record !in named || onlyFollows(record, before, after)) remarks[record] = Remark.Follows
            var stands = SyncAnchor.Versions().noting(told, after).noting(unseen.records, after)
            var other = SyncAnchor.Versions().noting(told, before).noting(unseen.records, unseen.document)
            remarks -= unseen.records

            val conflicts = report.conflicts.mapNotNull { conflict -> SyncRecord.orNull(conflict.record)?.let { it to conflict.winner } }
                .filter { (record) -> record != SyncRecord.templateOrder }
            val won = conflicts.filter { (record, winner) -> winner == DocumentMerge.Side.Own && before.holds(record) }.map { it.first }
            stands = stands.noting(won, after)
            other = other.noting(won, server)
            for ((record, winner) in conflicts) if (record in stands.records) remarks[record] = Remark.Clashed(winner)
            for ((name, deletedBy) in report.kept) SyncRecord.orNull(name)?.takeIf(after::holds)?.let { remarks[it] = Remark.Kept(deletedBy) }
            noteRedirects(remarks, merged.redirects, report.folded, stands.records, before, after, server)
            for ((name) in report.renamed) SyncRecord.orNull(name)?.takeIf(after::holds)?.let { remarks[it] = Remark.Renamed }

            val labels = (stands.records + remarks.keys)
                .mapNotNull { record -> (after.label(record) ?: before.label(record) ?: server.label(record))?.let { record to it } }.toMap()
            val used = other.document.ownExercises
            val names = (server.exercises + before.exercises).filterKeys { it in used }.mapValues { it.value.name }
            return SyncNews(turn = turn, report = report, stands = stands, other = other, remarks = remarks, labels = labels, exerciseNames = names)
        }

        /** Records that went into others: those folded just now, and those that are gone here because another device merged them. */
        private fun noteRedirects(
            remarks: MutableMap<SyncRecord, Remark>, redirects: SyncDocument.Redirects, folds: List<DocumentMerge.Report.Fold>, standing: Set<SyncRecord>,
            before: SyncDocument, after: SyncDocument, server: SyncDocument,
        ) {
            val folded = folds.mapNotNull { SyncRecord.orNull(it.record) }.toSet()
            for ((record, target) in redirects.records) {
                if (record !in folded && !(before.holds(record) && !after.holds(record))) continue
                val name = (before.label(record) ?: server.label(record))?.name ?: continue
                val goal = if (target != null) (after.label(target) ?: server.label(target))?.name else redirects.exercises[record.syncId]?.let { after.name(it.into) }
                remarks[record] = Remark.Merged(name, goal ?: name)
                if (target != null && record in folded && target in standing) remarks[target] = Remark.TookIn
            }
        }

        private fun named(report: DocumentMerge.Report): Set<SyncRecord> =
            (report.serverCreated + report.serverChanged + report.serverDeleted + report.conflicts.map { it.record } + report.kept.map { it.record })
                .mapNotNull(SyncRecord::orNull).toSet()

        /** Gone from Recently Deleted: it was thrown away long before. */
        private fun isOldTrash(record: SyncRecord, before: SyncDocument, after: SyncDocument): Boolean =
            record.kind == SyncRecord.Kind.Templates && before.templates[record.syncId]?.deletedAt != null && record.syncId !in after.templates

        /**
         * Whether the two versions of a record differ only in what another one
         * brought with it: a gym or a machine that is gone, a field that has
         * another title.
         */
        private fun onlyFollows(record: SyncRecord, before: SyncDocument, after: SyncDocument): Boolean {
            fun <V : Any> isPlainlySame(records: (SyncDocument) -> Map<SyncID, V>, plain: (V) -> V): Boolean {
                val (one, other) = (records(before)[record.syncId] ?: return false) to (records(after)[record.syncId] ?: return false)
                return plain(one) == plain(other)
            }
            return when (record.kind) {
                SyncRecord.Kind.Workouts ->
                    isPlainlySame({ it.workouts }) { it.copy(gym = it.gym?.takeIf(after.gyms::containsKey), exercises = it.exercises.map { entry -> entry.plain(after) }) }
                SyncRecord.Kind.Templates ->
                    isPlainlySame({ it.templates }) { it.copy(gym = it.gym?.takeIf(after.gyms::containsKey), exercises = it.exercises.map { entry -> entry.plain(after) }) }
                SyncRecord.Kind.Gyms -> isPlainlySame({ it.gyms }) { it.copy(machines = it.machines.filter(after.machines::containsKey)) }
                SyncRecord.Kind.TemplateOrder -> {
                    val (one, other) = before.templateOrder to after.templateOrder
                    one.filter(other.toSet()::contains) == other.filter(one.toSet()::contains)
                }
                else -> false
            }
        }

        /**
         * Without its name, which is its exercise's, and without the titles of
         * the fields and those with nothing in them, which are, too.
         */
        private fun SyncDocument.Entry.plain(document: SyncDocument): SyncDocument.Entry = copy(
            name = null, machine = machine?.takeIf(document.machines::containsKey),
            sets = sets.map { set ->
                set.copy(values = set.values.filter { it.text != null || it.number != null }.map { it.copy(label = "", type = "") }.sortedBy { it.key })
            },
        )
    }
}

fun SyncDocument.name(exercise: ExerciseRef): String? = when (exercise) {
    is ExerciseRef.Own -> exercises[exercise.id]?.name
    is ExerciseRef.Catalog -> catalog.exercises[exercise.key]?.name
}

/** The records a workout, a template or a gym points at. */
internal fun SyncDocument.references(record: SyncRecord): Set<SyncRecord> {
    val (gym, entries) = when (record.kind) {
        SyncRecord.Kind.Workouts -> workouts[record.syncId]?.let { it.gym to it.exercises }
        SyncRecord.Kind.Templates -> templates[record.syncId]?.let { it.gym to it.exercises }
        SyncRecord.Kind.Gyms -> return gyms[record.syncId]?.machines.orEmpty().map { SyncRecord(SyncRecord.Kind.Machines, it) }.toSet()
        else -> null
    } ?: return emptySet()
    return setOfNotNull(gym?.let { SyncRecord(SyncRecord.Kind.Gyms, it) }) + entries.mapNotNull { entry -> entry.machine?.let { SyncRecord(SyncRecord.Kind.Machines, it) } } +
        entries.mapNotNull { entry -> (entry.exercise as? ExerciseRef.Own)?.let { SyncRecord(SyncRecord.Kind.Exercises, it.id) } }
}

/** The own exercises its workouts and templates are done with. */
internal val SyncDocument.ownExercises: Set<SyncID>
    get() = (workouts.values.flatMap { it.exercises } + templates.values.flatMap { it.exercises }).mapNotNull { (it.exercise as? ExerciseRef.Own)?.id }.toSet()
