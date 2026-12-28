package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncNews.Remark
import kotlinx.serialization.Required
import kotlinx.serialization.Serializable

/**
 * What the runs since the user last closed it did here, and what stood before:
 * what the notice over the bottom bar says, and what can be taken back.
 *
 * Decides only; [SyncRun] writes what comes of it into the store. What taking
 * it back makes of the store is in [undoing].
 */
@Serializable
data class SyncNotice(
    @Required val version: Int = SyncAnchor.CURRENT_VERSION,
    /** The last run in it: news told twice is in it once. */
    val turn: SyncID,
    /**
     * No longer shown over the bottom bar. The next news begins a new one;
     * until then this one can still be looked up.
     */
    @Required val isClosed: Boolean = false,
    /** See [SyncNews]. Over several runs [other] is what was there before the first of them, unless the user changed it in between. */
    @Required val stands: SyncAnchor.Versions = SyncAnchor.Versions(),
    @Required val other: SyncAnchor.Versions = SyncAnchor.Versions(),
    @Required val remarks: Map<SyncRecord, Remark> = emptyMap(),
    @Required val labels: Map<SyncRecord, SyncLabel> = emptyMap(),
    @Required val exerciseNames: Map<SyncID, String> = emptyMap(),
    /** Records found to have changed here since: not taken back without another word. */
    @Required val overtaken: Set<SyncRecord> = emptySet(),
) {
    private fun adding(news: SyncNews): SyncNotice {
        val remarks = remarks.toMutableMap()
        val replaced = mutableListOf<SyncRecord>()
        for (record in news.stands.records) {
            // Where the user did something to it in between, that is what they
            // would want back.
            val goesOn = record in stands.records && remarks[record] != Remark.Clashed(DocumentMerge.Side.Own) && stands.document.isSame(record, news.other.document)
            if (!goesOn) replaced += record
            val remark = news.remarks[record]
            when {
                remark == Remark.Follows && goesOn -> {}
                // That both did something to it stays worth knowing, as long as
                // it is there.
                remark == null && goesOn && remarks[record]?.isOfBothSides == true && news.stands.document.holds(record) -> {}
                remark == null -> remarks -= record
                else -> remarks[record] = remark
            }
        }
        remarks += news.remarks.filterKeys { it !in news.stands.records }
        return copy(
            turn = news.turn, stands = stands.noting(news.stands.records, news.stands.document), other = other.noting(replaced, news.other.document),
            remarks = remarks, labels = labels + news.labels, exerciseNames = exerciseNames + news.exerciseNames, overtaken = overtaken - news.stands.records,
        ).forgettingWhatIsAsBefore()
    }

    /** Back to what it was before: nothing happened. */
    private fun forgettingWhatIsAsBefore(): SyncNotice {
        val same = stands.records.filter { stands.document.isSame(it, other.document) }.toSet()
        return copy(stands = stands.forgetting(same), other = other.forgetting(same), remarks = remarks - same, overtaken = overtaken - same)
    }

    // What it says

    enum class Change { Deleted, Changed, Added }

    /** One thing the user reads, whatever records it takes. */
    data class Item(
        /** A workout where only what was measured over it changed, too. */
        val id: SyncRecord,
        val change: Change,
        val remark: Remark?,
        val label: SyncLabel,
        /** What is different, in words: "notes", "sets". */
        val differences: List<String> = emptyList(),
        val isOvertaken: Boolean = false,
    ) {
        /** Whether a version of it was set aside, or brought back unasked. */
        val isWarning: Boolean get() = remark?.isOfBothSides == true

        /** Whether taking back the notice takes this back: what came from another device, and can go again. */
        val cameHere: Boolean get() = remark == null || remark == Remark.Clashed(DocumentMerge.Side.Server) || remark == Remark.Kept(DocumentMerge.Side.Own)

        /** What the user can do about it. */
        enum class Action {
            /** Both have a version, and the other one is taken. */
            UseOther,
            BringBack, Undo, Delete,
        }

        /** Null where there is no other version to be had. */
        val action: Action?
            get() = when {
                remark !is Remark.Clashed && !cameHere -> null
                change == Change.Added -> Action.Delete
                remark is Remark.Clashed -> Action.UseOther
                change == Change.Deleted -> Action.BringBack
                else -> Action.Undo
            }

        /** Whether something goes with it that cannot be had back here. */
        val asksFirst: Boolean get() = isOvertaken || action == Action.Delete
    }

    /** What was set aside first, then what is gone, what is different, and what is new. */
    val items: List<Item> by lazy {
        (stands.records + remarks.keys).map(::shown).toSet().mapNotNull(::item).sortedWith(
            compareByDescending<Item> { it.isWarning }.thenBy { it.change }.thenBy { it.id.kind.rank }.thenBy(SyncLabel.order) { it.label to it.id },
        )
    }

    private fun item(record: SyncRecord): Item? {
        val measured = SyncRecord(SyncRecord.Kind.Measurements, record.id)
        fun said(record: SyncRecord) = remarks[record].takeIf { it != Remark.Follows }
        val isItself = record in stands.records && remarks[record] != Remark.Follows
        val isMeasured = record.kind == SyncRecord.Kind.Workouts && measured in stands.records && remarks[measured] != Remark.Follows
        if (!(isItself || isMeasured || said(record) != null) || remarks[record] == Remark.TookIn) return null
        val remark = said(record) ?: if (isItself) null else remarks[measured]
        val label = labels[record] ?: labels[measured] ?: SyncLabel("")
        if (remark is Remark.Merged) return Item(record, Change.Changed, remark, label)
        // Made and thrown away on the other device: nobody saw it here.
        if (isItself && isInTrash(record, stands.document) && !isOnShelf(record, other.document)) return null

        val change = if (isItself) changeOf(record) else Change.Changed
        val differences = if (change != Change.Changed) emptyList() else {
            (if (isItself) SyncDifference.words(record, other.document, stands.document) else emptyList()) + if (isMeasured) listOf("heart rate and calories") else emptyList()
        }
        return Item(record, change, remark, label, differences, isOvertaken = overtaken.any { shown(it) == record })
    }

    private fun changeOf(record: SyncRecord): Change {
        val (was, isNow) = isOnShelf(record, other.document) to isOnShelf(record, stands.document)
        return if (was == isNow) Change.Changed else if (isNow) Change.Added else Change.Deleted
    }

    /** The photos of what can be taken back. */
    val photoHashes: Set<String> get() = other.document.photoHashes

    // Taking it back

    data class Undo(
        /** What the store is to say. */
        val target: SyncDocument,
        /** The records that get back what they were before, as far as what they point at is there. */
        val undone: Set<SyncRecord>,
        /** Those that were changed here since, and stay. */
        val overtaken: Set<SyncRecord>,
        /** Those of the notice nobody had changed here until now. */
        val untouched: Set<SyncRecord>,
        /** What was undone, as the store had it until now. */
        val givenUp: SyncAnchor.Versions,
        /** The one item it was about; null for all that came. */
        val item: SyncRecord?,
    )

    /**
     * Puts back what was there before, as if the user had done it by hand. What
     * was changed here since stays.
     *
     * - [item]: one alone, or null for all that came from other devices.
     * - [evenIfChanged]: whether the item goes back all the same.
     * - [store]: how the store reads, with where ids went.
     */
    fun undoing(item: SyncRecord?, evenIfChanged: Boolean = false, store: SyncDocument): Undo {
        val untouched = stands.records.filter { isUntouched(it, store) }.toSet()
        val (causes, overtaken) = recordsOf(item).partition { evenIfChanged || it in untouched }.let { (one, other) -> one.toSet() to other.toSet() }
        // With a gym, a machine or an exercise what pointed at it: all of a
        // record that only followed, and the link alone of any other.
        val along = (stands.records - causes).filter { record ->
            remarks[record] == Remark.Follows && record in untouched &&
                if (record == SyncRecord.templateOrder) causes.any { it.kind == SyncRecord.Kind.Templates } else other.document.references(record).any(causes::contains)
        }
        val undone = causes + along
        var wanted = store.changed { undone.forEach { take(it, other.document) } }
        for (record in stands.records - causes) {
            if (!(remarks[record] == Remark.Follows && record in untouched) && !isOurs(record)) wanted = wanted.relinking(record, causes, other.document, stands.document)
        }
        wanted = wanted.namingEntries(undone, exerciseNames)
        return Undo(
            // As a merge with nobody on the other side: what it points at may be
            // gone by now, or under another id, and its name taken.
            DocumentMerge.merge(store, wanted, store).result,
            undone, overtaken, untouched, SyncAnchor.Versions().noting(undone, store), item,
        )
    }

    /** What an item is made of: a workout with what was measured over it, as far as it is the same side that stands. */
    private fun recordsOf(item: SyncRecord?): Set<SyncRecord> {
        if (item == null) {
            val came = items.filter { it.cameHere }.map { it.id }.toSet()
            return stands.records.filter { shown(it) in came && remarks[it] != Remark.Follows && !isOurs(it) }.toSet()
        }
        val leads = if (item in stands.records) item else SyncRecord(SyncRecord.Kind.Measurements, item.id)
        return stands.records.filter { shown(it) == item && remarks[it] != Remark.Follows && isOurs(it) == isOurs(leads) }.toSet()
    }

    /** Whether this device's version of it stood against another. */
    private fun isOurs(record: SyncRecord): Boolean = remarks[record] == Remark.Clashed(DocumentMerge.Side.Own)

    /** Whether it is as the runs left it. For a template, going from Recently Deleted for good is no change. */
    private fun isUntouched(record: SyncRecord, store: SyncDocument): Boolean = store.isSame(record, stands.document) ||
        (record.kind == SyncRecord.Kind.Templates && !isOnShelf(record, store) && !isOnShelf(record, stands.document))

    /** The notice once [undo] is done; null where nothing is left to say. [store] is how the store reads since. */
    fun having(undo: Undo, store: SyncDocument): SyncNotice? {
        val remarks = remarks.toMutableMap()
        val turned = mutableListOf<SyncRecord>()
        for (record in undo.undone) {
            // Of two versions the user goes back and forth between, the one
            // given up now is the other one.
            val clash = if (undo.item != null && shown(record) == undo.item) (this.remarks[undo.item] ?: this.remarks[record]) as? Remark.Clashed else null
            // Where what it points at is still gone, it is back only in part:
            // the rest follows once that is back, too.
            remarks[record] = if (clash == null) Remark.Follows else {
                turned += record
                Remark.Clashed(if (clash.stands == DocumentMerge.Side.Own) DocumentMerge.Side.Server else DocumentMerge.Side.Own)
            }
        }
        val notice = copy(
            // What this did to others is no change of the user's.
            stands = stands.noting(undo.undone + undo.untouched, store), other = other.noting(turned, undo.givenUp.document),
            remarks = remarks, overtaken = overtaken - undo.undone,
        ).forgettingWhatIsAsBefore()
        // All that came is gone again: what is left is for looking it up.
        val isDone = undo.item == null && undo.overtaken.isEmpty()
        return notice.copy(overtaken = notice.overtaken + undo.overtaken, isClosed = isClosed || isDone).takeIf { it.items.isNotEmpty() }
    }

    companion object {
        /** The notice with what one more run did; null where there is nothing to say, or no longer. */
        fun after(news: SyncNews, known: SyncNotice?): SyncNotice? {
            if (known?.turn == news.turn) return known
            val open = known?.takeIf { !it.isClosed }
            val notice = (open ?: SyncNotice(turn = news.turn)).adding(news)
            return if (notice.items.isNotEmpty()) notice else if (open != null) null else known
        }

        /** What was measured is shown with its workout. */
        fun shown(record: SyncRecord): SyncRecord =
            if (record.kind == SyncRecord.Kind.Measurements) SyncRecord(SyncRecord.Kind.Workouts, record.id) else record

        /** Whether it is there, for the user: a template in Recently Deleted is not. */
        private fun isOnShelf(record: SyncRecord, document: SyncDocument): Boolean = document.holds(record) && !isInTrash(record, document)

        private fun isInTrash(record: SyncRecord, document: SyncDocument): Boolean =
            record.kind == SyncRecord.Kind.Templates && document.templates[record.syncId]?.deletedAt != null
    }
}

/** Has the entries of some records say what their exercise was called, where it is not there to say it. */
private fun SyncDocument.namingEntries(records: Set<SyncRecord>, names: Map<SyncID, String>): SyncDocument {
    val ids = records.mapNotNull { it.takeIf { it.kind == SyncRecord.Kind.Workouts || it.kind == SyncRecord.Kind.Templates }?.syncId }.toSet()
    fun List<SyncDocument.Entry>.named() = map { entry ->
        val exercise = (entry.exercise as? ExerciseRef.Own)?.id
        if (entry.name != null || exercise == null || exercise in exercises) entry else entry.copy(name = names[exercise])
    }
    return copy(
        workouts = workouts.mapValues { (id, it) -> if (id in ids) it.copy(exercises = it.exercises.named()) else it },
        templates = templates.mapValues { (id, it) -> if (id in ids) it.copy(exercises = it.exercises.named()) else it },
    )
}

/**
 * Points a record at the gym and the machines again that are [back], where it
 * lost them with their going and has no others by now. All else of it stays.
 * [before] is where it had them, [after] where it had lost them.
 */
private fun SyncDocument.relinking(record: SyncRecord, back: Set<SyncRecord>, before: SyncDocument, after: SyncDocument): SyncDocument {
    val id = record.syncId ?: return this
    fun link(kind: SyncRecord.Kind, had: SyncID?, lost: SyncID?, has: SyncID?): SyncID? =
        if (had != null && lost == null && has == null && SyncRecord(kind, had) in back) had else has

    fun link(entries: List<SyncDocument.Entry>, had: List<SyncDocument.Entry>, lost: List<SyncDocument.Entry>) = entries.map { entry ->
        val (one, other) = (had.find { it.id == entry.id } ?: return@map entry) to (lost.find { it.id == entry.id } ?: return@map entry)
        entry.copy(machine = link(SyncRecord.Kind.Machines, one.machine, other.machine, entry.machine))
    }
    return when (record.kind) {
        SyncRecord.Kind.Workouts -> {
            val (had, lost, has) = Triple(before.workouts[id] ?: return this, after.workouts[id] ?: return this, workouts[id] ?: return this)
            copy(workouts = workouts + (id to has.copy(gym = link(SyncRecord.Kind.Gyms, had.gym, lost.gym, has.gym), exercises = link(has.exercises, had.exercises, lost.exercises))))
        }
        SyncRecord.Kind.Templates -> {
            val (had, lost, has) = Triple(before.templates[id] ?: return this, after.templates[id] ?: return this, templates[id] ?: return this)
            copy(templates = templates + (id to has.copy(gym = link(SyncRecord.Kind.Gyms, had.gym, lost.gym, has.gym), exercises = link(has.exercises, had.exercises, lost.exercises))))
        }
        SyncRecord.Kind.Gyms -> {
            val (had, lost, has) = Triple(before.gyms[id] ?: return this, after.gyms[id] ?: return this, gyms[id] ?: return this)
            val again = had.machines.filter { SyncRecord(SyncRecord.Kind.Machines, it) in back && it !in lost.machines }
            copy(gyms = gyms + (id to has.copy(machines = (has.machines + again).distinct().sorted())))
        }
        else -> this
    }
}
