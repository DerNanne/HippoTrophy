package io.github.dernanne.hippotrophy.model

import java.time.Instant
import java.time.OffsetDateTime
import java.time.temporal.ChronoUnit
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** ISO 8601 in whole seconds, the only spelling the iOS app reads. */
object InstantSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("Instant", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) =
        encoder.encodeString(value.truncatedTo(ChronoUnit.SECONDS).toString())

    override fun deserialize(decoder: Decoder): Instant = try {
        OffsetDateTime.parse(decoder.decodeString()).toInstant()
    } catch (e: java.time.format.DateTimeParseException) {
        throw SerializationException("Not a date: ${e.parsedString}", e)
    }
}

@Serializable
data class HeartRate(val average: Int, val maximum: Int, val parts: List<Part>) {
    @Serializable
    data class Part(
        @Serializable(InstantSerializer::class) val startedAt: Instant,
        val secondsPerValue: Int,
        val values: List<Int>,
    )
}

/** In kilocalories. */
@Serializable
data class BurnedEnergy(val active: Int, val resting: Int? = null)

/** What a workout has from Apple Health. Kept so that a backup carries it back. */
@Serializable
data class HealthImport(val createdWorkout: Boolean, val entries: List<Entry>) {
    @Serializable
    data class Entry(
        val id: String,
        val activity: Int,
        val isIndoor: Boolean? = null,
        val source: String,
        @Serializable(InstantSerializer::class) val startedAt: Instant,
        val seconds: Int,
        val gaveHeartRate: Boolean,
        val gaveEnergy: Boolean,
    )
}

/** How a set was timed from Start to Done; `seconds` leaves the pauses out. */
@Serializable
data class Timing(
    @Serializable(InstantSerializer::class) val startedAt: Instant,
    val pauses: List<Pause>,
    val seconds: Int,
    val heartRate: Int? = null,
) {
    @Serializable
    data class Pause(
        @Serializable(InstantSerializer::class) val from: Instant,
        @Serializable(InstantSerializer::class) val to: Instant,
    )
}
