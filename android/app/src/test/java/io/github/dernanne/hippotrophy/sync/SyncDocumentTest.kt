package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.repository
import java.time.LocalDate
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The document's own spelling: ids, moments, days, numbers, references, versions. */
class SyncDocumentTest {
    private val file = repository.resolve("export/coverage-document.json").readText()

    private inline fun <reified T> read(json: String): T = SyncCoding.json.decodeFromString(json)

    private fun changed(change: (MutableMap<String, JsonElement>) -> Unit): ByteArray =
        JsonObject(Json.parseToJsonElement(file).jsonObject.toMutableMap().also(change)).toString().encodeToByteArray()

    private fun assertUnreadable(bytes: ByteArray) {
        assertThrows(SyncReadException.Unreadable::class.java) { SyncDocument.read(bytes) }
    }

    /** Not a key lost, none added, and every number as the others write it. */
    @Test
    fun whatIsReadIsWrittenAsItWas() {
        for (name in listOf("coverage-document.json", "web-edited-document.json")) {
            val text = repository.resolve("export/$name").readText()
            assertEquals(name, Json.parseToJsonElement(text), Json.parseToJsonElement(documentOf(name).encoded().decodeToString()))
        }
    }

    @Test
    fun theSameDocumentIsTheSameFile() {
        val turned = coverageDocument.copy(workouts = coverageDocument.workouts.entries.reversed().associate { it.key to it.value })
        assertEquals(coverageDocument.encoded().decodeToString(), turned.encoded().decodeToString())
        assertEquals(coverageDocument, coverageDocument.canonical())
    }

    // Versions

    @Test
    fun aNewerDocumentIsNotHalfRead() {
        val problem = assertThrows(SyncReadException.TooNew::class.java) { SyncDocument.read(changed { it["syncFormat"] = JsonPrimitive(4) }) }
        assertEquals(4, problem.format)
        // Whatever else it says.
        assertThrows(SyncReadException.TooNew::class.java) { SyncDocument.read("""{"syncFormat":4,"workouts":"elsewhere"}""".encodeToByteArray()) }
    }

    @Test
    fun whatIsNoDocumentOfThisFormatIsUnreadable() {
        assertUnreadable(changed { it["syncFormat"] = JsonPrimitive(2) })
        assertUnreadable(changed { it -= "syncFormat" })
        assertUnreadable("""{"syncFormat":3}""".encodeToByteArray())
        assertUnreadable("backup".encodeToByteArray())
        assertUnreadable(ByteArray(0))
        assertUnreadable(byteArrayOf(0x7B, 0x22, 0xFF.toByte()))
    }

    /** A table that is not there would read as one that is empty: everything deleted. */
    @Test
    fun everyTableHasToBeThere() {
        val document = Json.parseToJsonElement(file).jsonObject
        for (name in document.keys) assertUnreadable(changed { it -= name })
        for (outer in listOf("catalog", "redirects", "stamps")) {
            for (name in document.getValue(outer).jsonObject.keys) assertUnreadable(changed { it[outer] = JsonObject(it.getValue(outer).jsonObject - name) })
        }
    }

    @Test
    fun aRecordWithoutWhatItNeedsIsNotRead() {
        assertThrows(SerializationException::class.java) { read<SyncDocument.Gym>("""{"name":"Home"}""") }
        assertThrows(SerializationException::class.java) { read<SyncDocument.Value>("""{"key":"weight","label":"Weight"}""") }
        assertEquals(SyncDocument.Machine("Sled"), read<SyncDocument.Machine>("""{"name":"Sled","photo":null}"""))
    }

    @Test
    fun whatIsNotThereIsNotWritten() {
        val template = SyncDocument.Template(name = "", notes = "", plannedFor = LocalDate.of(2026, 3, 9), exercises = emptyList())
        assertEquals("""{"name":"","notes":"","plannedFor":"2026-03-09","exercises":[]}""", SyncCoding.json.encodeToString(template))
        // An empty text is something else than none.
        assertNotEquals(SyncDocument.Value("f1", "Areas", "text", text = ""), SyncDocument.Value("f1", "Areas", "text"))
        assertTrue("\"text\":\"\"" in SyncCoding.json.encodeToString(SyncDocument.Value("f1", "Areas", "text", text = "")))
    }

    // Ids

    @Test
    fun anIdIsWrittenInLowerCaseAndReadInEither() {
        val (upper, lower) = "0C0FFEE0-0000-4000-8000-00000000ABCD" to "0c0ffee0-0000-4000-8000-00000000abcd"
        assertEquals(listOf(SyncID.of(lower), SyncID.of(lower)), read<List<SyncID>>("""["$upper","$lower"]"""))
        assertEquals("""["$lower"]""", SyncCoding.json.encodeToString(listOf(SyncID.of(upper))))
        assertEquals(upper, SyncID.of(lower).stored)
        val table = mapOf(SyncID.of(upper) to SyncDocument.Machine("Cable Tower"))
        assertEquals("""{"$lower":{"name":"Cable Tower"}}""", SyncCoding.json.encodeToString(table))
        assertEquals(table, read<Map<SyncID, SyncDocument.Machine>>("""{"$upper":{"name":"Cable Tower"}}"""))
    }

    @Test
    fun whatIsNoIdIsNotRead() {
        for (text in listOf("bench press", "1-1-1-1-1", "", "0c0ffee0-0000-4000-8000-00000000abcd ", "0c0ffee000004000800000000000abcd")) {
            assertThrows(text, SerializationException::class.java) { read<List<SyncID>>("""["$text"]""") }
            assertThrows(text, SerializationException::class.java) { read<Map<SyncID, Int>>("""{"$text":1}""") }
        }
    }

    // Moments and days

    @Test
    fun momentsAreCarriedToTheSecond() {
        val document = SyncDocument(workouts = mapOf(id("d", 1) to workout().copy(date = moment("2026-12-14T08:00:00.400Z"))))
        val canonical = document.canonical()
        assertNotEquals(document, canonical)
        assertEquals(moment("2026-12-14T08:00:00Z"), canonical.workouts.getValue(id("d", 1)).date)
        assertEquals(canonical, canonical.canonical())
        assertTrue("\"2026-12-14T08:00:00Z\"" in canonical.encoded().decodeToString())
    }

    /** The web app compares stamps as text and the iPhone reads no fraction. */
    @Test
    fun aMomentHasOneSpelling() {
        assertEquals(moment("2026-12-14T08:00:00Z"), read<SyncDocument.Pause>("""{"from":"2026-12-14T08:00:00Z","to":"2026-12-14T08:00:01Z"}""").from)
        for (text in listOf("2026-12-14T08:00:00.5Z", "2026-12-14T08:00:00+01:00", "2026-12-14T08:00Z", "2026-13-14T08:00:00Z", "2026-12-14")) {
            assertThrows(text, SerializationException::class.java) { read<SyncDocument.Pause>("""{"from":"$text","to":"2026-12-14T08:00:01Z"}""") }
        }
    }

    @Test
    fun whatIsNoDayIsNotRead() {
        fun planned(text: String) = read<SyncDocument.Template>("""{"name":"","notes":"","plannedFor":"$text","exercises":[]}""").plannedFor
        assertEquals(LocalDate.of(2026, 3, 9), planned("2026-03-09"))
        for (text in listOf("2026-13-01", "2026-00-10", "2026-10-32", "26-10-03", "2026-1-3", "2026-10-03T00:00:00Z", "tomorrow")) {
            assertThrows(text, SerializationException::class.java) { planned(text) }
        }
    }

    // Numbers

    @Test
    fun aNumberIsWrittenAsTheOthersWriteIt() {
        fun written(number: Double) = SyncCoding.json.encodeToString(SyncDocument.Value("weight", "", "weight", number = number)).substringAfter("\"number\":").dropLast(1)
        assertEquals(listOf("20", "82.5", "102.05828325", "0", "0", "-5"), listOf(20.0, 82.5, 102.05828325, 0.0, -0.0, -5.0).map(::written))
    }

    @Test
    fun oneNumberIsOneNumberHoweverItIsWritten() {
        fun value(number: String) = read<SyncDocument.Value>("""{"key":"weight","label":"","type":"weight","number":$number}""")
        assertEquals(value("20"), value("20.0"))
        assertEquals(value("20"), value("2e1"))
        assertEquals(value("0"), value("-0"))
        assertNotEquals(value("0"), value("null"))
    }

    // References

    @Test
    fun anExerciseIsTheUsersOwnOrTheCatalogs() {
        val own = "0c0ffee0-0000-4000-8000-00000000abcd"
        assertEquals(ExerciseRef.Own(SyncID.of(own)), read<ExerciseRef>("""{"own":"$own"}"""))
        assertEquals(ExerciseRef.Catalog("back-squat"), read<ExerciseRef>("""{"catalog":"back-squat"}"""))
        assertEquals("""{"own":"$own"}""", SyncCoding.json.encodeToString<ExerciseRef>(ExerciseRef.Own(SyncID.of(own))))
        assertThrows(SerializationException::class.java) { read<ExerciseRef>("""{"own":"$own","catalog":"back-squat"}""") }
        assertThrows(SerializationException::class.java) { read<ExerciseRef>("{}") }
    }

    // Sameness

    @Test
    fun twoSpellingsOfOneLetterAreTheSame() {
        val (one, other) = SyncDocument.Machine("R\u00fccken") to SyncDocument.Machine("Ru\u0308cken")
        assertNotEquals(one, other)
        assertTrue(isSame(one, other, SyncDocument.Machine.serializer()))
        assertFalse(isSame(one, SyncDocument.Machine("Rucken"), SyncDocument.Machine.serializer()))
        assertFalse(isSame(one, null, SyncDocument.Machine.serializer()))
    }

    @Test
    fun listsKeepTheirOrder() {
        val document = Json.parseToJsonElement(coverageDocument.encoded().decodeToString()).jsonObject
        assertEquals(coverageDocument.templateOrder.map { JsonPrimitive(it.text) }, document.getValue("templateOrder") as JsonArray)
    }
}
