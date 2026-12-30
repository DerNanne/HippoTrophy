@file:UseSerializers(MomentSerializer::class)

package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.backup.countText
import java.text.Collator
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

/** What a record is called where the user reads it. */
@Serializable
data class SyncLabel(
    val name: String,
    /** When it was, for a workout: there are many of one name. */
    val date: Instant? = null,
) {
    companion object {
        /** Workouts newest first, the others by name, "Set 2" before "Set 10". */
        val order: Comparator<Pair<SyncLabel, SyncRecord>> = Comparator<Pair<SyncLabel, SyncRecord>> { (one), (other) ->
            if (one.date != null && other.date != null) other.date.compareTo(one.date) else 0
        }.thenComparing({ it.first.name }, ::compareNames).thenBy { it.second }

        private val parts = Regex("""\d+|\D+""")

        private fun compareNames(one: String, other: String): Int {
            val (ones, others) = parts.findAll(one).map { it.value }.toList() to parts.findAll(other).map { it.value }.toList()
            val collator = Collator.getInstance()
            for ((a, b) in ones zip others) {
                val order = if (a[0].isDigit() && b[0].isDigit()) a.toBigInteger().compareTo(b.toBigInteger()) else collator.compare(a, b)
                if (order != 0) return order
            }
            return ones.size.compareTo(others.size)
        }
    }
}

/** A workout as a line names it: its name and day — "Push of 13 Nov" — or "the workout of 13 Nov" when it has no name. */
fun workoutLabel(name: String, date: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    "${name.trim().ifEmpty { "the workout" }} of ${DateTimeFormatter.ofPattern("d MMM").format(date.atZone(zone))}"

/**
 * Null for a record that is not in here, and for the order of the shelf, which
 * has no name. What was measured goes by its workout's.
 */
fun SyncDocument.label(record: SyncRecord): SyncLabel? = when (record.kind) {
    SyncRecord.Kind.Workouts, SyncRecord.Kind.Measurements -> workouts[record.syncId]?.let { SyncLabel(it.name.ifEmpty { "Workout" }, it.date) }
    SyncRecord.Kind.Templates -> templates[record.syncId]?.let { SyncLabel(it.name) }
    SyncRecord.Kind.Exercises -> exercises[record.syncId]?.let { SyncLabel(it.name) }
    SyncRecord.Kind.Machines -> machines[record.syncId]?.let { SyncLabel(it.name) }
    SyncRecord.Kind.Gyms -> gyms[record.syncId]?.let { SyncLabel(it.name) }
    SyncRecord.Kind.CatalogSettings -> SyncLabel(catalog.exercises[record.id]?.name ?: record.id)
    SyncRecord.Kind.TemplateOrder -> null
}

/** The kinds in the order the user would miss them in. */
private val order = listOf(
    SyncRecord.Kind.Workouts, SyncRecord.Kind.Templates, SyncRecord.Kind.Exercises, SyncRecord.Kind.Machines, SyncRecord.Kind.Gyms,
    SyncRecord.Kind.CatalogSettings, SyncRecord.Kind.Measurements, SyncRecord.Kind.TemplateOrder,
)

val SyncRecord.Kind.rank: Int get() = order.indexOf(this)

/** "1 workout", "10 workouts". */
fun SyncRecord.Kind.counted(count: Int): String = when (this) {
    SyncRecord.Kind.Workouts -> countText(count, "workout")
    SyncRecord.Kind.Templates -> countText(count, "template")
    SyncRecord.Kind.Exercises -> countText(count, "exercise") + " of your own"
    SyncRecord.Kind.Machines -> countText(count, "machine")
    SyncRecord.Kind.Gyms -> countText(count, "gym")
    SyncRecord.Kind.CatalogSettings -> if (count == 1) "1 catalog exercise's settings" else "$count catalog exercises' settings"
    SyncRecord.Kind.Measurements -> if (count == 1) "1 workout's measurements" else "$count workouts' measurements"
    SyncRecord.Kind.TemplateOrder -> "the order of the templates"
}

/** Over a list of them. */
val SyncRecord.Kind.title: String
    get() = when (this) {
        SyncRecord.Kind.Workouts -> "Workouts"
        SyncRecord.Kind.Templates -> "Templates"
        SyncRecord.Kind.Exercises -> "My Exercises"
        SyncRecord.Kind.Machines -> "Machines"
        SyncRecord.Kind.Gyms -> "Gyms"
        SyncRecord.Kind.CatalogSettings -> "Settings of Catalog Exercises"
        SyncRecord.Kind.Measurements -> "Heart Rate and Calories"
        SyncRecord.Kind.TemplateOrder -> "Order of the Templates"
    }

/** "a", "a and b", "a, b and c". */
fun List<String>.inWords(): String = if (size < 2) firstOrNull().orEmpty() else dropLast(1).joinToString(", ") + " and " + last()
