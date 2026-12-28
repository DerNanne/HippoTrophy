package io.github.dernanne.hippotrophy.sync

/**
 * What a run does with the server's document, worked out before any of it is
 * done: what the store is to say, what it would cost, and what the anchor says
 * once it is through.
 */
class SyncPlan private constructor(
    /** What of the sync's data is in the store, and what is to be. */
    val held: SyncDocument,
    val target: SyncDocument,
    val report: DocumentMerge.Report,
    /** What the user has to say yes to first. */
    val question: DeletionBrake.Deletions?,
    /** The anchor once the store says [target], all but its reading. */
    private val anchor: SyncAnchor,
    private val server: SyncDocument,
    /** Whether this device is being given what the server has, for the first time or in place of what it had. */
    private val isFirst: Boolean,
) {
    private val changed: Set<SyncRecord> = target.differingFrom(held)

    val changesStore: Boolean get() = changed.isNotEmpty()

    /** Whether workouts, templates or exercises are about to come into the store. */
    val bringsEntries: Boolean
        get() = changed.any { it.kind in setOf(SyncRecord.Kind.Workouts, SyncRecord.Kind.Templates, SyncRecord.Kind.Exercises) }

    /**
     * What the user is told of it; null where that is nothing. [next] is the
     * anchor from now on, as far as it is known; for [unseen] see [SyncNews].
     */
    fun news(next: SyncAnchor, unseen: SyncAnchor.Versions = SyncAnchor.Versions()): SyncNews? = when {
        report == DocumentMerge.Report() -> null
        isFirst -> SyncNews(turn = next.turn, report = report)
        else -> SyncNews.of(
            next.turn, report, changed, before = anchor.reading, after = next.reading, merged = anchor.own, server = server, unseen = unseen,
        )
    }

    /**
     * The anchor from now on. [store] is what the store reads as with [target]
     * in it. Null before that: then it is what it should read as, if it spelled
     * everything as it is told.
     */
    fun anchor(store: SyncDocument? = null, withHealthData: Boolean): SyncAnchor {
        val reading = if (store != null) anchor.visible(store, withHealthData) else anchor.reading.changed { changed.forEach { take(it, target) } }
        // Only what the sync says is stamped, never what the store does.
        return anchor.copy(reading = reading.copy(stamps = SyncDocument.Stamps()))
    }

    companion object {
        /**
         * [known] is the anchor, with what changed here up to now stamped;
         * [server] the document there, or the base where it is still that.
         */
        fun of(known: SyncAnchor, server: SyncDocument, etag: String?, withHealthData: Boolean): SyncPlan {
            // Only once it is known what did get there: that is the server's.
            val anchor = known.recognizing(server).let { if (withHealthData) it else it.withoutWhatWasMeasured() }
            val (result, report) = DocumentMerge.merge(anchor.base.taking(anchor.origins), anchor.own, server)
            val held = anchor.held

            val withheld = result.differingFrom(held).filter { !isStorable(it, result, anchor.reading, withHealthData) }.toSet()
            val target = if (withheld.isEmpty()) result else result.changed { withheld.forEach { take(it, held) } }
            val deletions = DeletionBrake.Deletions(here = DeletionBrake.deletions(held, target), onServer = DeletionBrake.deletions(server, result))

            val next = anchor.copy(
                base = server, etag = etag, own = result, withheld = withheld, origins = SyncAnchor.Versions(),
                // Under another tag, none of what was sent over the old one can
                // get there any more.
                sent = if (etag == known.etag) anchor.sent else emptyList(),
                // A yes is to what is being deleted, not to whatever comes later.
                confirmed = DeletionBrake.Deletions(onServer = anchor.confirmed.onServer intersect deletions.onServer),
                turn = if (target != held || report != DocumentMerge.Report()) newSyncID() else anchor.turn,
            )
            return SyncPlan(
                held, target, report, DeletionBrake.question(deletions, anchor.confirmed, held, server),
                if (next.hasNews) next.sending() else next, server, isFirst = known.etag == null && !known.isOffer,
            )
        }

        /** Whether this device may and can put the record into its store. */
        private fun isStorable(record: SyncRecord, result: SyncDocument, device: SyncDocument, withHealthData: Boolean): Boolean = when (record.kind) {
            // What was measured goes with its workout.
            SyncRecord.Kind.Measurements -> withHealthData || !result.holds(SyncRecord(SyncRecord.Kind.Workouts, record.id))
            SyncRecord.Kind.CatalogSettings -> record.id in device.catalog.exercises
            else -> true
        }
    }
}
