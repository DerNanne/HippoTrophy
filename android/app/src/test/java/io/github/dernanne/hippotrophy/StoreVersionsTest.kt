package io.github.dernanne.hippotrophy

import androidx.room.RoomOpenDelegate
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.LibraryStore
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.HealthImport
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.UnilateralMode
import java.io.File
import java.sql.Connection
import java.sql.DriverManager
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Holds the database to its versions, without a device: once a store was
 * written in a version, that version keeps its shape. Room alone does not see
 * to that. It rewrites `schemas/…/1.json` when an entity changes, and knows
 * nothing of what is inside a JSON column, where a key of another name would
 * read as a value that was never there.
 *
 * When this turns red, do not write a store again. The change needs a new
 * version; see `android/README.md`. `StoreFixtureTest` opens the stores.
 */
class StoreVersionsTest {
    private val app = repository.resolve("android/app")
    private val dueForANewVersion =
        "The database is not the one its newest store was written in. Take the change back, or add a version: android/README.md, \"A new version of the database\"."

    /** The version and the hash of its tables that Room compiled into the app. */
    private val today: RoomOpenDelegate = Class.forName("${LibraryDatabase::class.java.name}_Impl").let { type ->
        type.getDeclaredMethod("createOpenDelegate").apply { isAccessible = true }.invoke(type.getDeclaredConstructor().newInstance()) as RoomOpenDelegate
    }

    /** What is stored as JSON. */
    private val json = mapOf(
        "Exercise.muscles" to ListSerializer(String.serializer()).descriptor,
        "Exercise.secondaryMuscles" to ListSerializer(String.serializer()).descriptor,
        "Exercise.fields" to ListSerializer(Field.serializer()).descriptor,
        "Workout.heartRate" to HeartRate.serializer().descriptor,
        "Workout.energy" to BurnedEnergy.serializer().descriptor,
        "Workout.healthImport" to HealthImport.serializer().descriptor,
        "Entry.sets" to ListSerializer(LoggedSet.serializer()).descriptor,
    )

    /** What Room stores by the name of its constant. */
    private val enums = mapOf(
        "Exercise.sides" to ExerciseSides.entries, "Entry.mode" to UnilateralMode.entries,
        "Entry.assistance" to Assistance.entries, "Entry.effortScale" to EffortScale.entries,
    ).mapValues { (_, constants) -> constants.map { it.name }.toSet() }

    /** Works on a copy: SQLite may write to a store it opens. */
    private fun <T> store(version: Int, work: Connection.() -> T): T {
        val copy = File.createTempFile("store", ".db")
        try {
            app.resolve("stores/$version.db").copyTo(copy, overwrite = true)
            return DriverManager.getConnection("jdbc:sqlite:$copy").use(work)
        } finally {
            copy.delete()
        }
    }

    private fun Connection.strings(query: String): List<String?> =
        createStatement().use { statement -> statement.executeQuery(query).use { rows -> buildList { while (rows.next()) add(rows.getString(1)) } } }

    /** Each column with its values, those that are null left out. */
    private fun Connection.columns(): Map<String, List<String>> =
        strings("SELECT name FROM sqlite_master WHERE type = 'table'").filter { it != "room_master_table" && it != "android_metadata" }.flatMap { table ->
            strings("SELECT name FROM pragma_table_info('$table')").map { "$table.$it" to strings("SELECT `$it` FROM `$table` WHERE `$it` IS NOT NULL").filterNotNull() }
        }.toMap()

    /** Every value inside, by its path and kind: `[].timing.seconds number`. */
    private fun paths(type: SerialDescriptor, path: String = ""): Set<String> = when (val kind = type.kind) {
        StructureKind.LIST -> paths(type.getElementDescriptor(0), "$path[]")
        StructureKind.CLASS -> (0 until type.elementsCount).flatMap { paths(type.getElementDescriptor(it), "$path.${type.getElementName(it)}") }.toSet()
        PrimitiveKind.STRING -> setOf("$path text")
        PrimitiveKind.BOOLEAN -> setOf("$path boolean")
        is PrimitiveKind -> setOf("$path number")
        else -> error("Say here how $kind at $path looks as JSON.")
    }

    private fun paths(value: JsonElement, path: String = ""): Set<String> = when (value) {
        is JsonArray -> value.flatMap { paths(it, "$path[]") }.toSet()
        is JsonObject -> value.flatMap { (key, inside) -> paths(inside, "$path.$key") }.toSet()
        is JsonNull -> emptySet()
        is JsonPrimitive -> setOf(if (value.isString) "$path text" else if (value.booleanOrNull != null) "$path boolean" else "$path number")
    }

    private fun jsonIn(text: String): JsonElement? =
        runCatching { Json.parseToJsonElement(text) }.getOrNull()?.takeIf { it is JsonArray || it is JsonObject }

    @Test
    fun everyVersionHasAStoreAndTheSchemaItWasWrittenIn() {
        val versions = 1..today.version
        assertEquals("One store for each version.", versions.map { "$it.db" }.toSet() + versions.map { "$it.zip" }, app.resolve("stores").list()!!.toSet())
        for (version in versions) {
            val (number, hash) = store(version) { strings("PRAGMA user_version").single() to strings("SELECT identity_hash FROM room_master_table").single() }
            assertEquals("$version.db is of another version.", "$version", number)
            val schema = Json.parseToJsonElement(app.resolve("schemas/${LibraryDatabase::class.java.name}/$version.json").readText()).jsonObject["database"]!!.jsonObject
            assertEquals("schemas/…/$version.json is not the one of $version.db: Room wrote it anew. $dueForANewVersion", hash, schema["identityHash"]!!.jsonPrimitive.content)
        }
    }

    @Test
    fun theNewestStoreHasTheTablesOfToday() =
        assertEquals(dueForANewVersion, store(today.version) { strings("SELECT identity_hash FROM room_master_table").single() }, today.identityHash)

    /** Read off the store itself, so this also says that the store holds each of them. */
    @Test
    fun theNewestStoreHasTheJsonOfToday() {
        val stored = store(today.version) { columns() }.mapValues { (_, values) -> values.mapNotNull(::jsonIn) }.filterValues { it.isNotEmpty() }
        assertEquals("The columns with JSON; a new one belongs into `json` here.", json.keys, stored.keys)
        json.forEach { (column, type) -> assertEquals("$column. $dueForANewVersion", stored.getValue(column).flatMap(::paths).toSortedSet(), paths(type).toSortedSet()) }
    }

    /** A new constant needs no new version: what is stored already reads as before. */
    @Test
    fun everyStoredConstantIsStillKnown() = store(today.version) {
        val stored = columns()
        enums.forEach { (column, names) -> assertEquals("$column. $dueForANewVersion", emptySet<String>(), stored.getValue(column).toSet() - names) }
    }

    @Test
    fun theNewestStoreHasSomethingInEveryColumn() =
        assertEquals("Empty in ${today.version}.db: give the coverage backup one first.", emptySet<String>(), store(today.version) { columns() }.filterValues { it.isEmpty() }.keys)

    @Test
    fun everyVersionHasAStepToTheNext() {
        assertTrue(today.version >= 1)
        assertEquals((1 until today.version).map { it to it + 1 }, LibraryStore.migrations.map { it.startVersion to it.endVersion })
    }
}
