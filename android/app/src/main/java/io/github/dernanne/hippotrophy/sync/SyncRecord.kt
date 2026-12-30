package io.github.dernanne.hippotrophy.sync

import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/**
 * One record of a document, by its kind and its id: `workouts/<id>`, as the
 * merge names it in its report. The order of the shelf is one too, the only
 * one of its kind, named `templateOrder`.
 */
@Serializable(SyncRecordSerializer::class)
data class SyncRecord(
    val kind: Kind,
    /** Empty for the order of the shelf. */
    val id: String,
) : Comparable<SyncRecord> {
    enum class Kind(val raw: String) {
        Exercises("exercises"), Machines("machines"), Gyms("gyms"), Templates("templates"), Workouts("workouts"),
        Measurements("measurements"), CatalogSettings("catalogSettings"), TemplateOrder("templateOrder"),
    }

    /** Null for the order of the shelf and the settings of a catalog exercise. */
    val syncId: SyncID? get() = SyncID.orNull(id)

    override fun toString(): String = if (kind == Kind.TemplateOrder) kind.raw else "${kind.raw}/$id"
    override fun compareTo(other: SyncRecord): Int = toString().compareTo(other.toString())

    companion object {
        val templateOrder = SyncRecord(Kind.TemplateOrder, "")

        operator fun invoke(kind: Kind, id: SyncID) = SyncRecord(kind, id.text)

        fun orNull(text: String): SyncRecord? {
            val (name, id) = text.split("/", limit = 2).let { it.first() to it.getOrNull(1) }
            val kind = Kind.entries.find { it.raw == name } ?: return null
            return when {
                kind == Kind.TemplateOrder -> if (id == null) templateOrder else null
                id.isNullOrEmpty() -> null
                else -> SyncRecord(kind, id)
            }
        }
    }
}

/** As its name, in a file. */
object SyncRecordSerializer : KSerializer<SyncRecord> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("SyncRecord", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SyncRecord) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): SyncRecord =
        decoder.decodeString().let { SyncRecord.orNull(it) ?: throw SerializationException("Not a record: $it") }
}

/** The records of one kind without their type. The kinds are named once, in [tables]. */
private class Table<K : Any, V : Any>(
    val serializer: KSerializer<V>,
    val key: (String) -> K?,
    val records: (SyncDocument) -> Map<K, V>,
    val stamps: (SyncDocument.Stamps) -> Map<K, Instant>,
    /** The document with these in the place of its own. */
    val placed: (SyncDocument, Map<K, V>, Map<K, Instant>) -> SyncDocument,
) {
    fun holds(id: String, document: SyncDocument): Boolean = key(id)?.let { it in records(document) } ?: false

    fun isSame(id: String, one: SyncDocument, other: SyncDocument): Boolean {
        val key = key(id) ?: return true
        return isSame(records(one)[key], records(other)[key], serializer)
    }

    fun differing(one: SyncDocument, other: SyncDocument): List<String> {
        val (ones, others) = records(one) to records(other)
        if (ones === others) return emptyList()
        return (ones.keys + others.keys).filter { !isSame(ones[it], others[it], serializer) }.map { it.toString() }
    }

    fun opened(document: SyncDocument) = Opened(this, records(document).toMutableMap(), stamps(document.stamps).toMutableMap())
}

/** A table being changed. */
private class Opened<K : Any, V : Any>(private val table: Table<K, V>, private val records: MutableMap<K, V>, private val stamps: MutableMap<K, Instant>) {
    fun take(id: String, from: SyncDocument) {
        val key = table.key(id) ?: return
        records.set(key, table.records(from)[key])
        stamps.set(key, table.stamps(from.stamps)[key])
    }

    fun stamp(id: String, moment: Instant?) {
        stamps.set(table.key(id) ?: return, moment)
    }

    private fun <T : Any> MutableMap<K, T>.set(key: K, value: T?) {
        if (value == null) remove(key) else put(key, value)
    }

    fun placedIn(document: SyncDocument): SyncDocument = table.placed(document, records, stamps)
}

private val tables: Map<SyncRecord.Kind, Table<*, *>> = mapOf(
    SyncRecord.Kind.Exercises to Table(SyncDocument.Exercise.serializer(), SyncID::orNull, { it.exercises }, { it.exercises }) { document, records, stamps ->
        document.copy(exercises = records, stamps = document.stamps.copy(exercises = stamps))
    },
    SyncRecord.Kind.Machines to Table(SyncDocument.Machine.serializer(), SyncID::orNull, { it.machines }, { it.machines }) { document, records, stamps ->
        document.copy(machines = records, stamps = document.stamps.copy(machines = stamps))
    },
    SyncRecord.Kind.Gyms to Table(SyncDocument.Gym.serializer(), SyncID::orNull, { it.gyms }, { it.gyms }) { document, records, stamps ->
        document.copy(gyms = records, stamps = document.stamps.copy(gyms = stamps))
    },
    SyncRecord.Kind.Templates to Table(SyncDocument.Template.serializer(), SyncID::orNull, { it.templates }, { it.templates }) { document, records, stamps ->
        document.copy(templates = records, stamps = document.stamps.copy(templates = stamps))
    },
    SyncRecord.Kind.Workouts to Table(SyncDocument.Workout.serializer(), SyncID::orNull, { it.workouts }, { it.workouts }) { document, records, stamps ->
        document.copy(workouts = records, stamps = document.stamps.copy(workouts = stamps))
    },
    SyncRecord.Kind.Measurements to Table(SyncDocument.Measurements.serializer(), SyncID::orNull, { it.measurements }, { it.measurements }) { document, records, stamps ->
        document.copy(measurements = records, stamps = document.stamps.copy(measurements = stamps))
    },
    SyncRecord.Kind.CatalogSettings to Table<String, SyncDocument.CatalogSetting>(
        SyncDocument.CatalogSetting.serializer(), { it }, { it.catalogSettings }, { it.catalogSettings },
    ) { document, records, stamps -> document.copy(catalogSettings = records, stamps = document.stamps.copy(catalogSettings = stamps)) },
)

// Records whatever their kind: to say which ones differ between two documents,
// and to take one over from another. The order of the shelf is always there,
// so never gone.

/**
 * The records that are not the same in both, those only one of them has
 * included. Stamps, the catalog, where ids went and who wrote are no records.
 */
fun SyncDocument.differingFrom(other: SyncDocument): Set<SyncRecord> = buildSet {
    for ((kind, table) in tables) table.differing(this@differingFrom, other).mapTo(this) { SyncRecord(kind, it) }
    if (templateOrder != other.templateOrder) add(SyncRecord.templateOrder)
}

fun SyncDocument.holds(record: SyncRecord): Boolean = tables[record.kind]?.holds(record.id, this) ?: true

fun SyncDocument.isSame(record: SyncRecord, other: SyncDocument): Boolean =
    tables[record.kind]?.isSame(record.id, this, other) ?: (templateOrder == other.templateOrder)

fun SyncDocument.count(kind: SyncRecord.Kind): Int = tables[kind]?.records?.invoke(this)?.size ?: 1

/** The photos the records name. */
val SyncDocument.photoHashes: Set<String>
    get() = (exercises.values.mapNotNull { it.photo } + machines.values.mapNotNull { it.photo } + catalogSettings.values.mapNotNull { it.photo }).map { it.hash }.toSet()

/** Whether there is nothing of the user's in it. The catalog is the app's. */
val SyncDocument.holdsNothing: Boolean get() = differingFrom(SyncDocument()).isEmpty()

/** A document being changed record by record. A table is copied once, however many of its records change. */
class DocumentDraft internal constructor(private var document: SyncDocument) {
    private val opened = mutableMapOf<SyncRecord.Kind, Opened<*, *>>()

    private fun open(kind: SyncRecord.Kind): Opened<*, *>? = tables[kind]?.let { table -> opened.getOrPut(kind) { table.opened(document) } }

    /** The record as [from] has it, with its stamp: gone here if it is not there. */
    fun take(record: SyncRecord, from: SyncDocument) {
        open(record.kind)?.take(record.id, from) ?: run {
            document = document.copy(templateOrder = from.templateOrder, stamps = document.stamps.copy(templateOrder = from.stamps.templateOrder))
        }
    }

    fun stamp(record: SyncRecord, moment: Instant?) {
        open(record.kind)?.stamp(record.id, moment) ?: run { document = document.copy(stamps = document.stamps.copy(templateOrder = moment)) }
    }

    internal fun result(): SyncDocument = opened.values.fold(document) { document, table -> table.placedIn(document) }
}

fun SyncDocument.changed(change: DocumentDraft.() -> Unit): SyncDocument = DocumentDraft(this).apply(change).result()

/** Which record went into which: null for a catalog exercise. Always in the same order. */
val SyncDocument.Redirects.records: List<Pair<SyncRecord, SyncRecord?>>
    get() = machines.toSortedMap().map { (from, into) -> SyncRecord(SyncRecord.Kind.Machines, from) to SyncRecord(SyncRecord.Kind.Machines, into) } +
        gyms.toSortedMap().map { (from, into) -> SyncRecord(SyncRecord.Kind.Gyms, from) to SyncRecord(SyncRecord.Kind.Gyms, into) } +
        exercises.toSortedMap().map { (from, redirect) ->
            SyncRecord(SyncRecord.Kind.Exercises, from) to (redirect.into as? ExerciseRef.Own)?.let { SyncRecord(SyncRecord.Kind.Exercises, it.id) }
        }

/** Puts what [store] has as [record] under the id it went to, the fields of an exercise under the keys they went to. */
internal fun SyncDocument.moving(record: SyncRecord, target: SyncRecord, store: SyncDocument, redirects: SyncDocument.Redirects): SyncDocument {
    val (from, into) = (record.syncId ?: return this) to (target.syncId ?: return this)
    return when (record.kind) {
        SyncRecord.Kind.Machines -> store.machines[from]?.let { copy(machines = machines + (into to it)) } ?: this
        SyncRecord.Kind.Gyms -> store.gyms[from]?.let { copy(gyms = gyms + (into to it)) } ?: this
        SyncRecord.Kind.Exercises -> store.exercises[from]?.let { exercise ->
            val keys = redirects.exercises[from]?.fields.orEmpty().keys
            copy(exercises = exercises + (into to exercise.copy(fields = exercise.fields.map { it.copy(key = keys[it.key] ?: it.key) })))
        } ?: this
        else -> this
    }
}
