package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncAnchor.Choice
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a device remembers of the server, and what stops a run. After the iOS app's `SyncAnchorTests` and `SyncStandTests`; what comes of it over several runs is in the tests of [SyncRun]. */
class SyncAnchorTest {
    private val dataset = newSyncID()
    private val legs = SyncRecord(SyncRecord.Kind.Workouts, legsId)
    private val pull = SyncRecord(SyncRecord.Kind.Workouts, pullId)
    private fun anchor(document: SyncDocument = small, etag: String? = "5-aaaaaaaa") =
        SyncAnchor(datasetId = dataset, etag = etag, base = document, own = document, reading = document)

    private fun SyncAnchor.at(minute: Int, store: SyncDocument) = stamped(store, withHealthData = true, at(minute).plusMillis(400))

    // What changed here

    @Test
    fun aChangedAMadeAndADeletedRecordArePendingWithTheTimeOfTheLook() {
        val anchor = anchor()
        assertEquals("what reads as before is no change", anchor, anchor.at(1, small))
        val changed = anchor.at(1, small.note(legsId, "Slept badly").without(pullId).with(north, gym("North")))
        assertEquals(setOf(legs, pull, SyncRecord(SyncRecord.Kind.Gyms, north)), changed.pending)
        assertEquals("to the second", at(1), changed.own.stamps.workouts[legsId])
        assertNull("the iPhone does not stamp what is gone either", changed.own.stamps.workouts[pullId])
        assertEquals("the first look that finds it", at(1), changed.at(9, changed.reading).own.stamps.workouts[legsId])
    }

    @Test
    fun aChangeTakenBackIsTheServersVersionAgain() {
        val back = anchor().at(1, small.note(legsId, "Slept badly")).at(2, small)
        assertTrue(back.pending.isEmpty() && !back.hasNews)
    }

    @Test
    fun theCatalogOfANewerBuildIsNewsAndThatOfAnOlderIsNot() {
        val anchor = anchor(small.copy(catalog = SyncDocument.Catalog(writtenByBuild = 5)))
        assertTrue(anchor.at(1, small.copy(catalog = SyncDocument.Catalog(writtenByBuild = 6))).hasNews)
        assertFalse(anchor.at(1, small.copy(catalog = SyncDocument.Catalog(writtenByBuild = 4))).hasNews)
    }

    // Which state of the server

    private fun begins(known: SyncAnchor?, etag: String?, document: SyncDocument?, store: SyncDocument = small, choice: Choice? = null, dataset: SyncID = this.dataset, isKnown: Boolean = false) =
        SyncAnchor.begin(known, dataset, etag, document, isKnown, store, withHealthData = true, choice, at(1))

    @Test
    fun aLaterRevisionGoesOnAndAnEarlierOneIsTheUsersToChoose() {
        val there = small.note(legsId, "From there")
        assertEquals(small, begins(anchor(), "6-bbbbbbbb", there)!!.base)
        for (etag in listOf("5-bbbbbbbb", "4-aaaaaaaa")) assertNull(begins(anchor(), etag, there))
        assertNull("another set", begins(anchor(), "6-bbbbbbbb", there, dataset = newSyncID()))
        val other = newSyncID()
        assertEquals("another set with what is known", other, begins(anchor(), "5-aaaaaaaa", small, dataset = other, isKnown = true)!!.datasetId)
        assertEquals("the server's", small, begins(anchor(), "4-aaaaaaaa", there, choice = Choice.Server)!!.base)
        assertEquals("this device's", there, begins(anchor(), "4-aaaaaaaa", there, choice = Choice.Device)!!.base)
    }

    @Test
    fun whoHasNothingDoesNotAsk() {
        assertTrue(begins(null, null, null)!!.isOffer)
        assertTrue(begins(null, "1-a", SyncDocument())!!.isOffer)
        assertEquals(SyncDocument(), begins(null, "1-a", small, store = SyncDocument())!!.base)
        assertNull(begins(null, "1-a", small))
    }

    @Test
    fun aWriteThatGotThereUnheardIsTheBase() {
        val sent = anchor().at(1, small.note(legsId, "Slept badly")).sending()
        val server = sent.own.with(north, gym("North"))
        val known = sent.at(2, small).recognizing(server)
        assertEquals("Slept badly", known.base.workouts[legsId]?.notes)
        assertEquals("taken back since", setOf(legs), known.pending)
        assertEquals("the same once more is the same write", sent.sent, sent.sending().sent)
        assertTrue("another device's name", sent.becoming(newSyncID()).sent.isEmpty())
        val many = (1..15).fold(sent) { anchor, number -> anchor.at(number, small.note(legsId, "$number")).sending() }
        assertEquals(SyncAnchor.MOST_SENT, many.sent.size)
    }

    /** The yes to deletions was for all of them: what of them did not get into the store is not asked about again. */
    @Test
    fun aRunThatGotHalfwayKeepsTheYesToWhatItDidNotDo() {
        val yes = DeletionBrake.Deletions(here = setOf(legs, pull))
        val known = anchor().copy(confirmed = yes)
        val after = small.without(legsId).without(pullId)
        val next = known.copy(etag = "6-bbbbbbbb", base = after, own = after, reading = after, confirmed = DeletionBrake.Deletions())
        val reached = next.reached(known, small.without(legsId), withHealthData = true)!!
        assertEquals("the yes", yes, reached.confirmed)
        assertEquals("the rest is for the next run", setOf(pull), reached.withheld)
        assertEquals("all of it done", next, next.reached(known, after, withHealthData = true))
        assertNull("nothing of it done", next.reached(known, small, withHealthData = true))
    }

    // Too much

    private val sixOfEach = SyncDocument(workouts = (1..6).associate { id("d", it) to workout() }, gyms = (1..40).associate { id("c", it) to gym("Gym $it") })
    private fun SyncDocument.lessGyms(count: Int) = copy(gyms = gyms.entries.drop(count).associate { it.toPair() })
    private fun SyncDocument.lessWorkouts(count: Int) = copy(workouts = workouts.entries.drop(count).associate { it.toPair() })
    private fun isTooMuch(before: SyncDocument, after: SyncDocument) = DeletionBrake.isTooMuch(DeletionBrake.deletions(before, after), before)

    @Test
    fun moreThanTwentyOrMoreThanHalfOfAKindIsTooMuch() {
        assertFalse(isTooMuch(sixOfEach, sixOfEach.lessGyms(20)))
        assertTrue(isTooMuch(sixOfEach, sixOfEach.lessGyms(21)))
        assertTrue("of all kinds together", isTooMuch(sixOfEach, sixOfEach.lessGyms(18).lessWorkouts(3)))
        assertFalse(isTooMuch(sixOfEach, sixOfEach.lessWorkouts(3)))
        assertTrue(isTooMuch(sixOfEach, sixOfEach.lessWorkouts(4)))
        val four = SyncDocument(workouts = (1..4).associate { id("d", it) to workout() })
        assertFalse("few enough to do over", isTooMuch(four, SyncDocument()))
        assertTrue("five things, and nothing left", isTooMuch(four.with(north, gym("North")), SyncDocument()))
    }

    @Test
    fun whatWentIntoAnotherOrWithItsWorkoutIsNotCounted() {
        val before = small.with(north, gym("North")).copy(measurements = mapOf(legsId to energy(1), pullId to energy(2)))
        val after = before.without(legsId).without(north).copy(measurements = emptyMap(), redirects = SyncDocument.Redirects(gyms = mapOf(north to south)))
        assertEquals(setOf(legs, SyncRecord(SyncRecord.Kind.Measurements, pullId)), DeletionBrake.deletions(before, after))
    }

    @Test
    fun onlyTheSideOnWhichItIsTooMuchIsAskedAboutAndAYesCoversNoMore() {
        fun gone(document: SyncDocument) = DeletionBrake.deletions(sixOfEach, document)
        val (many, few) = gone(sixOfEach.lessGyms(21)) to gone(sixOfEach.lessGyms(1))
        fun question(here: Set<SyncRecord>, onServer: Set<SyncRecord>, yes: DeletionBrake.Deletions = DeletionBrake.Deletions()) =
            DeletionBrake.question(DeletionBrake.Deletions(here, onServer), yes, sixOfEach, sixOfEach)
        assertEquals(DeletionBrake.Deletions(here = many), question(many, few))
        assertEquals(DeletionBrake.Deletions(onServer = many), question(few, many))
        assertNull(question(few, few))
        assertNull(question(many, few, DeletionBrake.Deletions(here = many)))
        val more = gone(sixOfEach.lessGyms(22))
        assertEquals(DeletionBrake.Deletions(here = more), question(more, few, DeletionBrake.Deletions(here = many)))
    }

    @Test
    fun whatWouldGoIsNamedByKind() {
        val document = SyncDocument(
            workouts = mapOf(legsId to workout("A"), pullId to workout("").copy(date = at(9_000))), gyms = mapOf(north to gym("Gym")),
            machines = mapOf(id("a", 1) to SyncDocument.Machine("Rack 10"), id("a", 2) to SyncDocument.Machine("Rack 2")),
        )
        fun list(vararg kinds: SyncRecord.Kind) = DeletionList.of(document.differingFrom(SyncDocument()).filter { it.kind in kinds }.toSet(), document)
        assertEquals("", list().summary)
        assertEquals("2 workouts", list(SyncRecord.Kind.Workouts).summary)
        assertEquals("2 workouts and 1 gym", list(SyncRecord.Kind.Workouts, SyncRecord.Kind.Gyms).summary)
        val all = list(*SyncRecord.Kind.entries.toTypedArray())
        assertEquals("2 workouts, 2 machines and 1 gym" to 5, all.summary to all.count)
        assertEquals("workouts newest first, the others by name", listOf(listOf("Workout", "A"), listOf("Rack 2", "Rack 10"), listOf("Gym")), all.groups.map { group -> group.labels.map { it.name } })
        assertEquals(SyncStand(2, 0, 0, at(9_000)), SyncStand.of(document))
        assertNull(SyncStand.of(SyncDocument()).lastWorkout)
        assertEquals("trash does not count", 3, SyncStand.of(threeTemplates.copy(templates = threeTemplates.templates + (id("9", 9) to template("Old", deletedAt = at(1))))).templates)
    }

    // The file

    private fun files(block: (SyncFiles, File) -> Unit) {
        val folder = Files.createTempDirectory("sync").toFile()
        try {
            block(SyncFiles(folder), folder)
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun theAnchorComesBackFromItsFileAsItWas() = files { files, folder ->
        val anchor = anchor(coverageDocument).at(1, coverageDocument.with(north, gym("North"))).sending().copy(
            confirmed = DeletionBrake.Deletions(setOf(pull), setOf(legs)), withheld = setOf(SyncRecord.templateOrder, SyncRecord(SyncRecord.Kind.CatalogSettings, "hover-press")),
            origins = SyncAnchor.Versions().noting(legs, small),
        )
        assertNull(files.anchor())
        files.keep(anchor)
        assertEquals(anchor, files.anchor())
        files.keepNext(anchor.copy(etag = "9-a"))
        assertTrue(files.hasOpenEnds)
        files.takeNext()
        assertEquals("9-a", files.anchor()!!.etag)
        assertTrue(files.next() == null && !files.hasOpenEnds)
        assertEquals("nothing left over", listOf("anchor.json"), folder.list()!!.toList())
        files.keepPhoto("photo".encodeToByteArray(), photoHash("photo".encodeToByteArray()), SyncFiles.Shelf.Coming)
        assertArrayEquals("photo".encodeToByteArray(), files.photo(photoHash("photo".encodeToByteArray()), SyncFiles.Shelf.Coming))
        files.dropAll()
        assertNull(files.anchor())
    }

    @Test
    fun aFileThatCannotBeReadIsNotTakenForNone() = files { files, folder ->
        for (text in listOf("", "{}", """{"version":2}""", """{"version":1}""")) {
            File(folder, "anchor.json").writeText(text)
            assertThrows(text, SyncFiles.Unreadable::class.java) { files.anchor() }
        }
    }

    /** All there and all in place, but another version's: what it means by that is not known here. */
    @Test
    fun aFileOfAnotherVersionIsNotRead() = files { files, folder ->
        val anchor = anchor()
        files.keep(anchor)
        val file = File(folder, "anchor.json")
        val text = file.readText()
        assertTrue(""""version":1""" in text)
        for (version in listOf(0, 2)) {
            file.writeText(text.replaceFirst(""""version":1""", """"version":$version"""))
            assertThrows(SyncFiles.Unreadable::class.java) { files.anchor() }
        }
        file.writeText(text)
        assertEquals(anchor, files.anchor())
    }

    @Test
    fun aRecordIsNamedAsTheMergeNamesIt() {
        for (name in listOf("workouts/$legsId", "templateOrder", "catalogSettings/hover-press")) assertEquals(name, SyncRecord.orNull(name).toString())
        for (name in listOf("workouts", "workouts/", "x/$legsId", "templateOrder/x", "")) assertNull(name, SyncRecord.orNull(name))
    }
}
