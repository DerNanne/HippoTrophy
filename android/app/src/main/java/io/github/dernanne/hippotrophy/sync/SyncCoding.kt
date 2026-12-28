package io.github.dernanne.hippotrophy.sync

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.temporal.ChronoUnit
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/**
 * An id in the document: a UUID in lower case, read in either. The store
 * spells the same id in capitals ([stored]).
 */
@JvmInline
@Serializable(SyncIDSerializer::class)
value class SyncID private constructor(val text: String) : Comparable<SyncID> {
    /** As the store spells a new one. */
    val stored: String get() = text.uppercase()

    override fun compareTo(other: SyncID): Int = text.compareTo(other.text)
    override fun toString(): String = text

    companion object {
        // `UUID.fromString` takes "1-1-1-1-1" for one.
        private val spelling = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")

        fun orNull(text: String): SyncID? = if (spelling.matches(text)) SyncID(text.lowercase()) else null
        fun of(text: String): SyncID = requireNotNull(orNull(text)) { "Not an id: $text" }
    }
}

object SyncIDSerializer : KSerializer<SyncID> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("SyncID", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SyncID) = encoder.encodeString(value.text)
    override fun deserialize(decoder: Decoder): SyncID =
        decoder.decodeString().let { SyncID.orNull(it) ?: throw SerializationException("Not an id: $it") }
}

/** `2026-12-14T08:00:00Z`: in UTC and to the second, as every app writes it. The iPhone reads no fractions. */
object MomentSerializer : KSerializer<Instant> {
    private val spelling = Regex("""\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ""")

    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("Moment", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.truncatedTo(ChronoUnit.SECONDS).toString())
    override fun deserialize(decoder: Decoder): Instant = parsed(decoder.decodeString(), spelling, "moment", Instant::parse)
}

/** `2026-12-16`: a day of the calendar, without a time and without a time zone. */
object DaySerializer : KSerializer<LocalDate> {
    private val spelling = Regex("""\d{4}-\d\d-\d\d""")

    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("Day", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: LocalDate) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): LocalDate = parsed(decoder.decodeString(), spelling, "day", LocalDate::parse)
}

private fun <T> parsed(text: String, spelling: Regex, what: String, parse: (String) -> T): T {
    if (!spelling.matches(text)) throw SerializationException("Not a $what: $text")
    return try {
        parse(text)
    } catch (e: DateTimeException) {
        throw SerializationException("Not a $what: $text", e)
    }
}

/**
 * 20, not 20.0, as the others write it. There is one zero: Kotlin takes -0.0
 * for another number than 0.0, Swift and JavaScript do not.
 */
object NumberSerializer : KSerializer<Double> {
    private const val LARGEST_WHOLE = 9_007_199_254_740_992.0

    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("Number", PrimitiveKind.DOUBLE)
    override fun serialize(encoder: Encoder, value: Double) =
        if (value == Math.rint(value) && Math.abs(value) < LARGEST_WHOLE) encoder.encodeLong(value.toLong()) else encoder.encodeDouble(value)

    override fun deserialize(decoder: Decoder): Double = decoder.decodeDouble() + 0.0
}

/** `{ "own": "<id>" }` or `{ "catalog": "<key>" }`, exactly one of the two. */
object ExerciseRefSerializer : KSerializer<ExerciseRef> {
    @Serializable
    private class Spelled(val own: SyncID? = null, val catalog: String? = null)

    override val descriptor: SerialDescriptor = SerialDescriptor("ExerciseRef", Spelled.serializer().descriptor)

    override fun serialize(encoder: Encoder, value: ExerciseRef) = encoder.encodeSerializableValue(
        Spelled.serializer(),
        when (value) {
            is ExerciseRef.Own -> Spelled(own = value.id)
            is ExerciseRef.Catalog -> Spelled(catalog = value.key)
        },
    )

    override fun deserialize(decoder: Decoder): ExerciseRef {
        val (own, catalog) = decoder.decodeSerializableValue(Spelled.serializer()).let { it.own to it.catalog }
        return when {
            own != null && catalog == null -> ExerciseRef.Own(own)
            own == null && catalog != null -> ExerciseRef.Catalog(catalog)
            else -> throw SerializationException("An exercise is the user's own or the catalog's, one of the two.")
        }
    }
}

/** A document this app cannot read. It is left alone, never half-read. */
sealed class SyncReadException(message: String, cause: Throwable? = null) : Exception(message, cause) {
    /** Written in a newer format: the app has to be updated first. */
    class TooNew(val format: Int) : SyncReadException("The document has format $format, newer than ${SyncDocument.FORMAT}.")
    class Unreadable(cause: Throwable? = null) : SyncReadException("This is no document of format ${SyncDocument.FORMAT}, or it is damaged.", cause)
}

internal object SyncCoding {
    @OptIn(ExperimentalSerializationApi::class)
    val json = Json {
        ignoreUnknownKeys = true
        // What is not there is not written.
        explicitNulls = false
        encodeDefaults = true
    }

    @Serializable
    private class Version(val syncFormat: Int)

    /** The version is read first, and each version by exactly one type; so far there is one. */
    fun read(bytes: ByteArray): SyncDocument = try {
        val text = bytes.decodeToString(throwOnInvalidSequence = true)
        val version = json.decodeFromString<Version>(text).syncFormat
        if (version > SyncDocument.FORMAT) throw SyncReadException.TooNew(version)
        if (version < SyncDocument.FORMAT) throw SyncReadException.Unreadable()
        json.decodeFromString<SyncDocument>(text)
    } catch (e: IllegalArgumentException) { // a SerializationException is one
        throw SyncReadException.Unreadable(e)
    } catch (e: java.nio.charset.CharacterCodingException) {
        throw SyncReadException.Unreadable(e)
    }

    /** With sorted keys, as the iPhone writes it: the same document is the same file. */
    fun write(document: SyncDocument): ByteArray =
        sorted(json.encodeToJsonElement(SyncDocument.serializer(), document)).toString().encodeToByteArray()

    private fun sorted(element: JsonElement): JsonElement = when (element) {
        is JsonObject -> JsonObject(element.entries.sortedBy { it.key }.associate { it.key to sorted(it.value) })
        is JsonArray -> JsonArray(element.map(::sorted))
        else -> element
    }
}
