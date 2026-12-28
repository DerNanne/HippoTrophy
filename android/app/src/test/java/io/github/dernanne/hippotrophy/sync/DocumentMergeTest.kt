package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.repository
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Two versions of a document brought together, on the cases the iPhone merges:
 * a file each in `export/merge/`. What each case is there to show, the iOS
 * app's `DocumentMergeTests` says; here the two only have to agree.
 */
class DocumentMergeTest {
    @Serializable data class Problem(val kind: String, val record: String)

    @Serializable
    data class Case(
        val name: String, val base: SyncDocument, val own: SyncDocument, val server: SyncDocument,
        /** Absent where the merge ends with [problem]. */
        val result: SyncDocument? = null, val report: DocumentMerge.Report? = null, val problem: Problem? = null,
    )

    private val files = repository.resolve("export/merge").listFiles()!!.sorted()
    private val cases = files.map { SyncCoding.json.decodeFromString<Case>(it.readText()) }
    private val mergeable = cases.filter { it.problem == null }

    private fun merge(base: SyncDocument, own: SyncDocument, server: SyncDocument) = DocumentMerge.merge(base, own, server)

    /** Without what depends on the side: the stamps, and who wrote, which is the server's to say. */
    private fun SyncDocument.withoutStamps() = copy(stamps = SyncDocument.Stamps(), writes = emptyMap())

    /** Every file is a case, and nothing in it is passed over: neither a whole file nor a key this test does not know. */
    @Test
    fun everyFileIsChecked() {
        assertTrue("${files.size} files", files.size >= 33)
        for ((file, case) in files.zip(cases)) {
            assertEquals("${file.name} is no case", "json", file.extension)
            assertEquals(file.nameWithoutExtension, case.name.lowercase().replace("'", "").replace(Regex("[^a-z0-9]+"), "-"))
            val outcome = if (case.problem != null) setOf("problem") else setOf("result", "report")
            assertEquals(file.name, setOf("name", "base", "own", "server") + outcome, Json.parseToJsonElement(file.readText()).jsonObject.keys)
        }
        assertEquals(1, cases.size - mergeable.size)
    }

    @Test
    fun everyCaseComesToTheSame() {
        for (case in cases) {
            if (case.problem != null) {
                val problem = assertThrows(case.name, DocumentMerge.Problem::class.java) { merge(case.base, case.own, case.server) }
                val found = when (problem) {
                    is DocumentMerge.Problem.RedirectCycle -> Problem("redirectCycle", problem.record)
                    is DocumentMerge.Problem.UnnamedEntry -> Problem("unnamedEntry", problem.id.text)
                }
                assertEquals(case.name, case.problem, found)
                continue
            }
            val (result, report) = merge(case.base, case.own, case.server)
            assertSame(case.result!!, result, case.name)
            assertEquals(case.name, case.report, report)
            // Written, it is the file's to the last key.
            val file = Json.parseToJsonElement(files[cases.indexOf(case)].readText()).jsonObject
            assertEquals(case.name, file["result"], Json.parseToJsonElement(result.encoded().decodeToString()))
        }
    }

    // What holds of every case

    @Test
    fun aDocumentMergedWithItselfIsItself() {
        for (case in mergeable) {
            val (result, report) = merge(case.base, case.base, case.base)
            assertSame(case.base, result, case.name)
            assertEquals(case.name, DocumentMerge.Report(), report)
        }
        assertSame(coverageDocument, merge(coverageDocument, coverageDocument, coverageDocument).result)
    }

    @Test
    fun withoutAChangeHereTheServersComesOut() {
        for (case in mergeable) {
            val (result, report) = merge(case.base, case.base, case.server)
            assertSame(merge(case.server, case.server, case.server).result, result, case.name)
            assertTrue(case.name, report.conflicts.isEmpty() && report.kept.isEmpty())
        }
    }

    @Test
    fun withoutAChangeThereThisDevicesComesOut() {
        for (case in mergeable) {
            val (result, report) = merge(case.base, case.own, case.base)
            assertSame(merge(case.own, case.own, case.own).result.withoutStamps(), result.withoutStamps(), case.name)
            assertEquals(case.name, DocumentMerge.Report(), report.copy(folded = emptyList(), renamed = emptyList()))
        }
    }

    @Test
    fun aSecondMergeChangesNothing() {
        for (case in mergeable) {
            val first = merge(case.base, case.own, case.server).result
            assertSame(first, merge(case.server, first, case.server).result, "${case.name}, before the upload")
            assertEquals(case.name, DocumentMerge.Outcome(first, DocumentMerge.Report()), merge(first, first, first))
            assertSame(first, merge(case.server, case.server, first).result, "${case.name}, on the other device")
            assertSame(first, merge(case.base, case.base, first).result, "${case.name}, on a third device")
        }
    }

    @Test
    fun swappingTheSidesGivesTheSameUnlessTwoStampsAreTheSame() {
        for (case in mergeable.filter { it.name != "the same workout changed on both sides at the same moment" }) {
            val one = merge(case.base, case.own, case.server)
            val other = merge(case.base, case.server, case.own)
            assertSame(one.result.withoutStamps(), other.result.withoutStamps(), case.name)
            assertEquals(case.name, one.report.conflicts.map { it.record }, other.report.conflicts.map { it.record })
            assertEquals(case.name, one.report.folded to one.report.renamed, other.report.folded to other.report.renamed)
        }
    }

    // What the cases do not reach

    @Test
    fun twoRedirectsOfOneIdAreSettledTheSameWayOnBothSides() {
        val one = SyncDocument.Redirects(gyms = mapOf(id("c", 3) to id("c", 2)))
        val other = SyncDocument.Redirects(gyms = mapOf(id("c", 3) to id("c", 1)))
        assertEquals(union(listOf(one, other)), union(listOf(other, one)))
        assertEquals(id("c", 1), union(listOf(one, other)).gyms[id("c", 3)])
    }

    /** `A → B` moved a field; `B → C` moved it on. */
    @Test
    fun fieldsFollowAChainOfRedirects() {
        fun move(from: String, to: String? = null) = SyncDocument.FieldMove(from, to)
        val redirects = SyncDocument.Redirects(
            exercises = mapOf(
                id("e", 1) to SyncDocument.ExerciseRedirect(ExerciseRef.Own(id("e", 2)), listOf(move("a", "b"), move("kept"))),
                id("e", 2) to SyncDocument.ExerciseRedirect(ExerciseRef.Catalog("pull-up"), listOf(move("b", "weight"), move("kept", "reps"))),
            ),
        )
        val expected = SyncDocument.ExerciseRedirect(ExerciseRef.Catalog("pull-up"), listOf(move("a", "weight"), move("kept", "reps")))
        assertEquals(expected, redirects.resolved().exercises[id("e", 1)])
    }

    @Test
    fun aChainOfGymsThatLeadsBackIsNoDocument() {
        val redirects = SyncDocument.Redirects(gyms = mapOf(id("c", 1) to id("c", 2), id("c", 2) to id("c", 1)))
        assertEquals("gyms/${id("c", 1)}", assertThrows(DocumentMerge.Problem.RedirectCycle::class.java) { redirects.resolved() }.record)
    }

    @Test
    fun anEntryNobodyHasANameForIsAProblem() {
        val nameless = entry(id("f", 1), ExerciseRef.Own(id("e", 9)))
        val server = SyncDocument(workouts = mapOf(id("d", 1) to workout("Legs", nameless)))
        val problem = assertThrows(DocumentMerge.Problem.UnnamedEntry::class.java) { merge(SyncDocument(), SyncDocument(), server) }
        assertEquals(nameless.id, problem.id)
    }

    /** A second "… 2" does not take a name that is taken. */
    @Test
    fun theNewNameIsOneNobodyHas() {
        val reps = SyncDocument.Field("reps", "Reps", "reps")
        val own = SyncDocument(exercises = mapOf(id("e", 1) to exercise("Sled Push"), id("e", 3) to exercise("sled push 2")))
        val server = SyncDocument(exercises = mapOf(id("e", 2) to exercise(" SLED Push ", reps)))
        val (result, report) = merge(SyncDocument(), own, server)
        assertEquals("SLED Push 3", result.exercises.getValue(id("e", 2)).name)
        assertEquals(listOf(DocumentMerge.Report.Rename("exercises/${id("e", 2)}", "SLED Push 3")), report.renamed)
    }

    @Test
    fun unlistedTemplatesStandInTheOrderTheyWereChanged() {
        val templates = (1..4).associate { id("7", it) to SyncDocument.Template("Template $it", "", exercises = emptyList()) }
        val document = SyncDocument(
            templates = templates, templateOrder = listOf(id("7", 1)),
            stamps = SyncDocument.Stamps(templates = mapOf(id("7", 3) to moment("2026-12-14T10:00:00Z"), id("7", 4) to moment("2026-12-15T10:00:00Z"))),
        )
        assertEquals(listOf(4, 3, 2, 1).map { id("7", it) }, merge(document, document, document).result.templateOrder)
    }

    /** As Swift sees it: the same text, so the same machine, and no change to it either. */
    @Test
    fun aNameInAnotherSpellingIsNoOtherName() {
        val (composed, decomposed) = "R\u00fcckenzug" to "Ru\u0308ckenzug"
        fun with(id: SyncID, name: String) = SyncDocument(machines = mapOf(id to SyncDocument.Machine(name)))
        val base = with(id("a", 1), "Zug")
        val same = merge(base, with(id("a", 1), composed), with(id("a", 1), decomposed))
        assertEquals(DocumentMerge.Report(), same.report)
        // The server's, to the letter: what is not changed is not written anew.
        assertEquals(decomposed, same.result.machines.getValue(id("a", 1)).name)
        val folded = merge(SyncDocument(), with(id("a", 1), composed), with(id("a", 2), decomposed)).report.folded
        assertEquals(listOf(DocumentMerge.Report.Fold("machines/${id("a", 2)}", id("a", 1).text)), folded)
    }
}
