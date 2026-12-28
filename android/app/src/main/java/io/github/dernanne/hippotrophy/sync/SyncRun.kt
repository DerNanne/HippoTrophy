package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncFiles.Shelf
import java.time.Instant
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Brings this device and the server to the same state: fetches, merges, writes
 * into the store, writes to the server. What is decided on the way is decided
 * in [SyncPlan] and [SyncAnchor]; here it is done, in an order that can be
 * broken off anywhere.
 *
 * What happens to the store happens in one transaction — look at it, merge,
 * write, look again — so nothing the user does falls in between. Only
 * fetching, sending and loading photos take their time.
 */
class SyncRun(
    private val store: SyncStore,
    private val server: SyncServer,
    /** The sync's own folder, for this store alone. */
    private val files: SyncFiles,
    /** What this device goes by, kept where a backup does not carry it to another one. */
    private val device: SyncID,
    /** Whoever reads the store to change it later holds this while reading: then it is from before a run or from after it. */
    private val lock: Mutex = Mutex(),
    private val isResting: () -> Boolean,
    private val withHealthData: () -> Boolean,
    /** Workouts, templates or exercises are about to come into the store. */
    private val brings: () -> Unit = {},
    private val now: () -> Instant = Instant::now,
    private val pause: suspend (Duration) -> Unit = { delay(it) },
    /** For the tests: what a merge did to the store, once that is saved and in the notice. */
    private val tell: (SyncNews) -> Unit = {},
    /** For the tests, which end a run at every [Step]. */
    private val after: (Step) -> Unit = {},
) {
    sealed interface Outcome {
        /** Both hold the same now. */
        data object Synced : Outcome

        /** A workout is being trained, or something edited that rests on what the store says: nothing is looked at, fetched or sent. */
        data object Resting : Outcome

        /** Both this device and the server have data, and neither began with the other's: whose stand is the user's to say. */
        data object NeedsChoice : Outcome

        /** More would go than goes by accident: the user says yes first. */
        data class NeedsConfirmation(val deletions: DeletionBrake.Deletions) : Outcome

        /** Another device wrote a newer format: an update first. */
        data object NeedsUpdate : Outcome

        /** The server has too much to do, or others keep writing: again in a while. */
        data object Later : Outcome
        data object AlreadyRunning : Outcome
    }

    /** What the user is asked, with what they have to know for the answer. */
    sealed interface Question {
        /** Both have data, and one of the two has to give way. */
        data class WhoseData(val here: SyncStand, val onServer: SyncStand) : Question

        /** A lot would be deleted. */
        data class Deletions(val deletions: DeletionBrake.Deletions, val here: DeletionList, val onServer: DeletionList) : Question
    }

    sealed class Problem(message: String) : Exception(message) {
        /** What came as a photo is not the photo asked for. */
        class WrongPhoto(val hash: String) : Problem("The photo $hash is another one.")

        /** The server asks for photos this device does not have either. */
        class PhotosMissing(val hashes: Set<String>) : Problem("Nobody has the photos $hashes.")

        /** The server says the document is the one known here, and none is. */
        class UnaskedAnswer : Problem("The server knows of a document nobody asked about.")

        /**
         * One entry is in two workouts or templates of what the server has.
         * The store knows each by its id, and has room for one.
         */
        class EntryTwice(val holders: List<SyncLabel>) : Problem("An entry is in more than one place: ${holders.map { it.name }}.")
    }

    /** What a run has just done, each a place where it may end: the app is quit, the network goes. */
    enum class Step { Fetched, Stamped, GotPhoto, KeptNext, WroteStore, SavedStore, KeptAnchor, Told, SentPhoto, SentDocument, Confirmed }

    private val isRunning = AtomicBoolean()

    // Everything from here on is touched with the lock held only.

    /** What a run stopped for, until it is answered or a later one gets past it. One that does not even get there leaves it open. */
    @Volatile var question: Question? = null
        private set

    /** The server's document that was asked about. */
    private var asked: SyncDocument? = null

    /** What the user may want to know about, until they closed it, and to look up until there is something new. Null until it was loaded. */
    @Volatile var notice: SyncNotice? = null
        private set
    private var isNoticeLoaded = false

    /** Whether the notice is in its file as it is here. */
    private var isNoticeKept = true

    /** As it is in the file, once it was read. */
    private var anchor: SyncAnchor? = null
    private var isLoaded = false

    /** Whether nothing is left of a run that did not get to its end, in this life of the app or the one before: no next anchor, nothing untold. */
    private var isSettled = false

    /** Whether the store was saved and [anchor] is the next one already, for certain, whatever its file says. */
    private var isSaved = false

    /** Whether the file says what [anchor] does: not where it could not be written. */
    private var isKept = true

    /**
     * Alone with the store and the files, off the main thread, and to the end:
     * who asked for it may be gone meanwhile.
     */
    private suspend fun <T> exclusively(block: suspend () -> T): T = withContext(NonCancellable + Dispatchers.Default) { lock.withLock { block() } }

    // From outside

    /**
     * Finds out how far a run got that did not get to its end, and goes on from
     * there. The first thing after the store is open. It changes nothing in the
     * store: what did not get there, the next run brings. Where this fails it
     * is done with the next run or stamp.
     *
     * Where every run got to its end, no anchor is even read: this is part of
     * every launch.
     */
    suspend fun recover() = exclusively { if (files.hasOpenEnds) load() else loadNotice() }

    /**
     * Notes what changed here, without the server: at the end of a workout and
     * when the app goes away, so that a change carries about the time it was
     * made.
     */
    suspend fun stamp() = exclusively {
        if (isResting()) return@exclusively
        load()
        val anchor = anchor ?: return@exclusively
        keep(anchor.stamped(store.read(), withHealthData(), now()))
    }

    /** The user's yes to what a run stopped for. The next one goes on. */
    suspend fun confirm(deletions: DeletionBrake.Deletions) = exclusively {
        load()
        keep((anchor ?: return@exclusively).copy(confirmed = deletions))
        ask(null, null)
    }

    /** The user's no: the next run brings back what would have gone. */
    suspend fun refuse(deletions: DeletionBrake.Deletions) = exclusively {
        load()
        // Nothing was asked, or it has settled itself since.
        val server = asked ?: return@exclusively
        keep((anchor ?: return@exclusively).refusing(deletions, server))
        ask(null, null)
    }

    // The notice

    /** The user has seen it. */
    suspend fun closeNotice() = exclusively {
        loadNotice()
        notice?.let { keep(it.copy(isClosed = true)) }
        Unit
    }

    /**
     * Takes back what came, one item or all of it, as a change made here: the
     * next run brings it to the others. Needs the server only for a photo
     * nobody has here. Null where a run is going on, or there is nothing to
     * take back.
     *
     * [check] throws where this is no time for it.
     */
    suspend fun undo(item: SyncRecord? = null, evenIfChanged: Boolean = false, check: () -> Unit = {}): SyncNotice.Undo? = alone(orElse = null) {
        while (true) {
            // Once more after every photo: the user goes on meanwhile.
            val (undo, missing) = exclusively { check(); load(); undoOnce(item, evenIfChanged) }
            if (missing.isEmpty()) return@alone undo
            for (hash in missing.sorted()) fetchPhoto(hash, Shelf.Replaced)
        }
        @Suppress("UNREACHABLE_CODE") null
    }

    /** What was taken back, or the photos to be fetched first. */
    private suspend fun undoOnce(item: SyncRecord?, evenIfChanged: Boolean): Pair<SyncNotice.Undo?, Set<String>> {
        val (notice, anchor) = (notice ?: return null to emptySet()) to (anchor ?: return null to emptySet())
        var missing = emptySet<String>()
        val done = store.inOneGo {
            val before = store.read().copy(redirects = anchor.own.redirects)
            val undo = notice.undoing(item, evenIfChanged, before)
            missing = photosToFetch(undo.target, before, Shelf.Replaced)
            if (missing.isNotEmpty()) return@inOneGo null
            // What is given up now may be wanted back next.
            keepReplaced(undo.givenUp)
            if (bringsEntries(before, undo.target)) brings()
            store.apply(undo.target, before) { files.photo(it, Shelf.Replaced) }
            Triple(undo, before, store.read())
        } ?: return null to missing
        // Until here nothing is remembered: ended now, it is a change of the
        // user's like any other.
        val (undo, before, since) = done
        val stamped = anchor.copy(own = anchor.own.copy(redirects = undo.target.redirects)).stamped(since, withHealthData(), now())
        // They were asked already.
        keep(stamped.copy(confirmed = stamped.confirmed.copy(onServer = stamped.confirmed.onServer + DeletionBrake.deletions(before, undo.target))))
        keep(notice.having(undo, since))
        return undo to emptySet()
    }

    /** [choice] is the user's answer to [Outcome.NeedsChoice]; looked at only where the question still stands. */
    suspend fun run(choice: SyncAnchor.Choice? = null): Outcome = alone(orElse = Outcome.AlreadyRunning) {
        try {
            rounds(choice)
        } catch (_: SyncServer.Refusal.Busy) {
            Outcome.Later
        } catch (_: SyncReadException.TooNew) {
            Outcome.NeedsUpdate
        }
    }

    private suspend fun <T> alone(orElse: T, block: suspend () -> T): T {
        if (!isRunning.compareAndSet(false, true)) return orElse
        try {
            return block()
        } finally {
            isRunning.set(false)
        }
    }

    // One run

    private suspend fun rounds(choice: SyncAnchor.Choice?): Outcome {
        var missed = emptySet<String>()
        repeat(ROUNDS) { round ->
            if (round >= QUICK_ROUNDS) pause(2.seconds)
            if (isResting()) return Outcome.Resting
            val state = fetch(exclusively { load(); anchor })
            after(Step.Fetched)
            when (val next = bringIn(state, choice)) {
                is Next.Ended -> return next.outcome
                is Next.Send -> try {
                    send(next, state)?.let { return it }
                } catch (e: Problem.PhotosMissing) {
                    // Another photo took its place while the others went up:
                    // the next round knows. Missing once more, it is gone.
                    if (e.hashes.any(missed::contains)) throw e
                    missed = missed + e.hashes
                }
            }
        }
        return Outcome.Later
    }

    private class Fetched(
        val datasetId: SyncID,
        val etag: String? = null,
        /** Null where the server has none. */
        val document: SyncDocument? = null,
        val isUnchanged: Boolean = false,
    )

    private suspend fun fetch(anchor: SyncAnchor?): Fetched {
        val state = server.fetch(unless = anchor?.etag)
        return when (val content = state.content) {
            SyncServer.Content.Empty -> Fetched(state.datasetId)
            is SyncServer.Content.Document -> Fetched(state.datasetId, content.etag, withContext(Dispatchers.Default) { SyncCoding.read(content.data) })
            SyncServer.Content.Unchanged -> {
                if (anchor?.etag == null) throw Problem.UnaskedAnswer()
                Fetched(state.datasetId, anchor.etag, anchor.base, isUnchanged = true)
            }
        }
    }

    private sealed interface Next {
        class Ended(val outcome: Outcome) : Next
        class Send(val document: SyncDocument) : Next
    }

    /** How far one go at the store got. */
    private sealed interface Go {
        class Ended(val outcome: Outcome) : Go
        class NeedsPhotos(val hashes: Set<String>) : Go

        /** [anchor] is the one from now on. */
        class Through(val anchor: SyncAnchor, val hasPlan: Boolean, val changesStore: Boolean) : Go
    }

    /**
     * Merges and writes into the store, getting the photos that takes first.
     * With each that had to be fetched time has passed, so it begins anew.
     */
    private suspend fun bringIn(state: Fetched, choice: SyncAnchor.Choice?): Next {
        while (true) {
            val go = exclusively {
                if (isResting()) return@exclusively Go.Ended(Outcome.Resting)
                store.inOneGo { goAtTheStore(state, choice) }.also { if (it is Go.Through) conclude(it) }
            }
            when (go) {
                is Go.Ended -> return Next.Ended(go.outcome)
                is Go.NeedsPhotos -> for (hash in go.hashes.sorted()) if (!isResting()) fetchPhoto(hash, Shelf.Coming)
                is Go.Through -> return if (go.anchor.hasNews) Next.Send(go.anchor.own) else Next.Ended(Outcome.Synced)
            }
        }
    }

    private suspend fun goAtTheStore(state: Fetched, choice: SyncAnchor.Choice?): Go {
        // The switch may be turned any time: all of this goes by what it says now.
        val withHealthData = withHealthData()
        val here = store.read()
        val server = state.document ?: SyncDocument()
        // The anchor with what changed here since, or the first one.
        val anchor = SyncAnchor.begin(anchor, state.datasetId, state.etag, state.document, state.isUnchanged, here, withHealthData, choice, now())?.becoming(device)
        if (anchor == null) {
            ask(Question.WhoseData(SyncStand.of(here), SyncStand.of(server)), server)
            return Go.Ended(Outcome.NeedsChoice)
        }
        // Before anything is kept: where the two cannot be merged, the user's
        // choice was none.
        val isSame = state.isUnchanged && !anchor.hasNews && anchor.withheld.isEmpty()
        val plan = if (isSame) null else SyncPlan.of(anchor, server, state.etag, withHealthData)
        // From here on it is as the user chose, or nobody asks any more,
        // wherever the run ends.
        val deletions = plan?.question
        if (deletions != null) {
            ask(Question.Deletions(deletions, DeletionList.of(deletions.here, plan.held), DeletionList.of(deletions.onServer, server)), server)
        } else {
            ask(null, null)
        }
        keep(anchor)
        after(Step.Stamped)

        if (plan == null) return Go.Through(anchor, hasPlan = false, changesStore = false)
        if (deletions != null) return Go.Ended(Outcome.NeedsConfirmation(deletions))
        return sayingWhichIsTwice(plan.target) {
            val photos = photosToFetch(plan.target, plan.held, Shelf.Coming)
            if (photos.isNotEmpty()) Go.NeedsPhotos(photos) else Go.Through(carryOut(plan, here, withHealthData), hasPlan = true, plan.changesStore)
        }
    }

    private fun ask(question: Question?, server: SyncDocument?) {
        this.question = question
        asked = server
    }

    /**
     * Writes the plan into the store and returns the anchor that goes with it.
     * That one is in its file before the store is saved, and only takes the
     * place of the other after that: so whoever finds both knows that a run was
     * broken off, and sees in the store how far it got.
     *
     * The photos have to be there.
     */
    private suspend fun carryOut(plan: SyncPlan, here: SyncDocument, withHealthData: Boolean): SyncAnchor {
        val next = plan.anchor(withHealthData = withHealthData)
        isSettled = false
        isSaved = false
        val unseen = if (withHealthData) SyncAnchor.Versions() else measuredUnseen(plan, here)
        plan.news(next, unseen)?.let {
            keepReplaced(it.other)
            files.keep(it)
        }
        if (!plan.changesStore) return next
        files.keepNext(next)
        if (plan.bringsEntries) brings()
        after(Step.KeptNext)
        store.apply(plan.target, plan.held) { files.photo(it, Shelf.Coming) }
        // What the store spells its own way is no change of the user's.
        val reads = plan.anchor(store.read(), withHealthData)
        if (reads != next) {
            files.keepNext(reads)
            plan.news(reads, unseen)?.let(files::keep)
        }
        after(Step.WroteStore)
        return reads
    }

    /** Once the store is saved, or was not touched. */
    private suspend fun conclude(go: Go.Through) {
        if (!go.hasPlan) return
        if (go.changesStore) {
            anchor = go.anchor
            isSaved = true
            after(Step.SavedStore)
        } else {
            keep(go.anchor)
            after(Step.KeptAnchor)
        }
        settle()
    }

    private suspend fun <T> sayingWhichIsTwice(target: SyncDocument, block: suspend () -> T): T = try {
        block()
    } catch (e: StoreProblem.Twice) {
        throw Problem.EntryTwice(target.holdersOfTheSameEntry()).initCause(e)
    }

    private fun bringsEntries(before: SyncDocument, after: SyncDocument): Boolean =
        before.workouts != after.workouts || before.templates != after.templates || before.exercises != after.exercises

    /** What was measured over the workouts a run deletes, where the sync does not look at it: nobody else has it. */
    private fun measuredUnseen(plan: SyncPlan, here: SyncDocument): SyncAnchor.Versions =
        SyncAnchor.Versions().noting((plan.held.workouts.keys - plan.target.workouts.keys).map { SyncRecord(SyncRecord.Kind.Measurements, it) }, here)

    // The files

    private suspend fun load() {
        loadNotice()
        if (!isLoaded) {
            anchor = files.anchor()
            isLoaded = true
        }
        settle()
        anchor?.let { if (it.device != device) keep(it.becoming(device)) }
    }

    /** Brings to its end what a run left open, however far it got. */
    private suspend fun settle() {
        if (isSettled) return
        val next = files.next()
        if (next != null) {
            val reached = if (isSaved) null else anchor?.let { next.reached(it, store.read(), withHealthData()) }
            if (isSaved || reached != null) {
                if (reached != null && reached != next) files.keepNext(reached)
                files.takeNext()
                if (reached != null) anchor = reached
                after(Step.KeptAnchor)
            } else {
                files.dropNext()
            }
        }
        if (isSaved) files.dropPhotos(Shelf.Coming)
        tellNews()
        isSettled = true
    }

    /** Once the anchor says so. What was not told by the end of the app is told at the next start, and at worst twice. */
    private suspend fun tellNews() {
        val news = files.news()
        if (news != null && news.turn == anchor?.turn) {
            keep(SyncNotice.after(news, notice))
            tell(news)
        }
        if (!files.hasNews) return
        files.dropNews()
        after(Step.Told)
    }

    private fun loadNotice() {
        if (isNoticeLoaded) return
        notice = files.notice()
        isNoticeLoaded = true
    }

    private fun keep(notice: SyncNotice?) {
        if (notice == this.notice && isNoticeKept) return
        // As with the anchor: shown even if the file cannot be written.
        this.notice = notice
        isNoticeKept = false
        if (notice != null) files.keep(notice) else files.dropNotice()
        isNoticeKept = true
        files.dropPhotos(Shelf.Replaced, but = notice?.photoHashes.orEmpty())
    }

    private fun keep(anchor: SyncAnchor) {
        if (anchor == this.anchor && isKept) return
        // Remembered even if the file cannot be written: what the store says by
        // now is known, and the file is written with the next look at it.
        this.anchor = anchor
        isKept = false
        files.keep(anchor)
        isKept = true
    }

    // Photos

    /**
     * One the store has is kept beside it first. It may go from one record to
     * another, and the one it was on be deleted; and where nobody sent it yet,
     * the server does not have it.
     */
    private suspend fun photosToFetch(target: SyncDocument, held: SyncDocument, shelf: Shelf): Set<String> =
        keepPhotos(store.photosNeeded(target, held), shelf)

    /** Puts those the store has beside it, and says which nobody has here. */
    private suspend fun keepPhotos(hashes: Set<String>, shelf: Shelf): Set<String> =
        store.photos(hashes.filter { files.photo(it, shelf) == null }.toSet()) { hash, data -> files.keepPhoto(data, hash, shelf) }

    /** Before they go from the store: nobody else need have them. */
    private suspend fun keepReplaced(versions: SyncAnchor.Versions) {
        keepPhotos(versions.document.photoHashes, Shelf.Replaced)
    }

    private suspend fun fetchPhoto(hash: String, shelf: Shelf) {
        val data = server.photo(hash)
        withContext(Dispatchers.Default) {
            if (photoHash(data) != hash) throw Problem.WrongPhoto(hash)
            files.keepPhoto(data, hash, shelf)
        }
        after(Step.GotPhoto)
    }

    private suspend fun sendPhotos(hashes: Set<String>) {
        val missing = withContext(Dispatchers.Default) {
            store.photos(hashes) { hash, data ->
                if (!isResting()) {
                    server.putPhoto(data, hash)
                    after(Step.SentPhoto)
                }
            }
        }
        if (missing.isNotEmpty()) throw Problem.PhotosMissing(missing)
    }

    // The server

    /** Null where somebody else wrote since, and the run starts over. */
    private suspend fun send(next: Next.Send, over: Fetched): Outcome? {
        val document = next.document
        val hashes = document.photoHashes
        val new = hashes - over.document?.photoHashes.orEmpty()
        if (new.isNotEmpty()) sendPhotos(new - server.photos())
        val write = SyncServer.Write(
            over.datasetId, document.syncFormat, over.etag, hashes.sorted(), withContext(Dispatchers.Default) { SyncCoding.write(document) },
        )
        val asked = mutableSetOf<String>()
        while (true) {
            if (isResting()) return Outcome.Resting
            val answer = server.write(write)
            after(Step.SentDocument)
            when (answer) {
                is SyncServer.Answer.Stored -> {
                    exclusively {
                        // What changed here meanwhile was stamped, or will be:
                        // it differs from what is the base now.
                        val anchor = anchor?.takeIf { it.datasetId == over.datasetId } ?: return@exclusively
                        keep(anchor.confirming(document, answer.etag))
                        after(Step.Confirmed)
                    }
                    return Outcome.Synced
                }
                SyncServer.Answer.Outdated, SyncServer.Answer.DatasetChanged -> return null
                is SyncServer.Answer.FormatTooOld -> return Outcome.NeedsUpdate
                is SyncServer.Answer.PhotosMissing -> {
                    // One it had before: the server lost it.
                    if (answer.hashes.any { !asked.add(it) }) throw Problem.PhotosMissing(answer.hashes)
                    sendPhotos(answer.hashes)
                }
            }
        }
    }

    private companion object {
        /** How often a run starts over because somebody else wrote: at once, and then with a pause before each. */
        const val QUICK_ROUNDS = 3
        const val ROUNDS = 6
    }
}

/** The workouts and templates that share an entry with another one, or have one twice. */
internal fun SyncDocument.holdersOfTheSameEntry(): List<SyncLabel> {
    val holders = workouts.flatMap { (id, it) -> it.exercises.map { entry -> entry.id to SyncRecord(SyncRecord.Kind.Workouts, id) } } +
        templates.flatMap { (id, it) -> it.exercises.map { entry -> entry.id to SyncRecord(SyncRecord.Kind.Templates, id) } }
    return holders.groupBy({ it.first }, { it.second }).values.filter { it.size > 1 }.flatten().distinct()
        .mapNotNull { record -> label(record)?.let { it to record } }.sortedWith(SyncLabel.order).map { it.first }
}
