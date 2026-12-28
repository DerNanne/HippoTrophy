package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.sync.SyncNews.Remark

/** What it is, with its name: "Push of 13 Nov", "Template Pull". */
val SyncNotice.Item.title: String
    get() = when (id.kind) {
        SyncRecord.Kind.Workouts, SyncRecord.Kind.Measurements -> label.date?.let { workoutLabel(label.name, it) } ?: label.name
        SyncRecord.Kind.Templates -> "Template ${label.name}"
        SyncRecord.Kind.Exercises -> "Exercise ${label.name}"
        SyncRecord.Kind.Machines -> "Machine ${label.name}"
        SyncRecord.Kind.Gyms -> "Gym ${label.name}"
        SyncRecord.Kind.CatalogSettings -> "Your settings of ${label.name}"
        SyncRecord.Kind.TemplateOrder -> "The order of the templates"
    }

/** The whole of it in a line. */
val SyncNotice.Item.text: String
    get() = when (remark) {
        is Remark.Clashed ->
            "$title was changed here and on another device. " +
                if (remark.stands == DocumentMerge.Side.Own) "This phone's version stands." else "The other device's version stands."
        is Remark.Kept ->
            if (remark.deletedBy == DocumentMerge.Side.Own) "$title was deleted here and changed on another device, so it is back."
            else "$title was deleted on another device and changed here, so it stays."
        is Remark.Merged -> if (remark.name.exerciseKey == remark.into.exerciseKey) "$title was there twice and is one now." else "$title was merged into ${remark.into}."
        Remark.Renamed -> "$title got its number because another exercise of that name logs something else."
        Remark.TookIn, Remark.Follows, null -> {
            val verb = if (id.kind == SyncRecord.Kind.CatalogSettings) "were" else "was"
            "$title $verb ${change.name.lowercase()}."
        }
    }

/** What the button says. */
val SyncNotice.Item.Action.title: String
    get() = when (this) {
        SyncNotice.Item.Action.UseOther -> "Use the Other Version"
        SyncNotice.Item.Action.BringBack -> "Bring Back"
        SyncNotice.Item.Action.Undo -> "Undo"
        SyncNotice.Item.Action.Delete -> "Delete"
    }

/**
 * The notice in a few lines: each item by itself while they are few, otherwise
 * counted. What was set aside is always said by itself, as far as there is
 * room.
 */
data class NoticeSummary(val warnings: List<String> = emptyList(), val lines: List<String> = emptyList())

fun SyncNotice.summary(most: Int = 4): NoticeSummary {
    val (warnings, others) = items.partition { it.isWarning }
    val more = warnings.size - most + 1
    val said = when {
        warnings.size <= most -> warnings.map { it.text }
        most > 1 -> warnings.take(most - 1).map { it.text } + "$more more were changed on both sides."
        else -> listOf("$more things were changed on both sides.")
    }
    if (items.size <= most) return NoticeSummary(said, others.map { it.text })
    val lines = others.groupBy { it.change }.toSortedMap().map { (change, items) ->
        "${change.name}: " + items.groupBy { it.id.kind }.toSortedMap(compareBy { it.rank }).map { (kind, some) -> kind.counted(some.size) }.inWords()
    }
    return NoticeSummary(said, lines)
}

/**
 * What taking back all that came would do, for the question before it; null
 * where there is nothing to take back. What is known to have changed here since
 * stays.
 */
val SyncNotice.undoQuestion: String?
    get() {
        val came = items.filter { it.cameHere && !it.isOvertaken }.groupingBy { it.change }.eachCount().ifEmpty { return null }
        fun part(change: SyncNotice.Change, one: String, more: String) = came[change]?.let { "$it ${change.name.lowercase()} ${if (it == 1) one else more}" }
        return listOfNotNull(
            part(SyncNotice.Change.Deleted, "item comes back", "items come back"),
            part(SyncNotice.Change.Changed, "item goes back to how it was", "items go back to how they were"),
            part(SyncNotice.Change.Added, "item is deleted", "items are deleted"),
        ).inWords() + ". This goes to your other devices too."
    }
