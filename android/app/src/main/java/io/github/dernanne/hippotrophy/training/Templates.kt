package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

/**
 * The templates in their order: planned workouts first, by their day, then
 * those kept for good, in the user's own order.
 *
 * That order is `templateOrder`, numbered 0, 1, 2 … across the shelf after
 * every move. The moves return the templates they change, to be stored.
 */
class TemplateShelf(workouts: List<Workout>) {
    private val all = workouts.filter { it.isTemplate }
    private val onShelf = all.filter { it.deletedAt == null }.sortedWith(compareBy<Workout> { it.templateOrder }.thenByDescending { it.date })

    val planned: List<Workout> = onShelf.filter { it.plannedFor != null }.sortedBy { it.plannedFor }
    val kept: List<Workout> = onShelf.filter { it.plannedFor == null }
    val templates: List<Workout> = planned + kept

    /** In Recently Deleted, the latest first. */
    val deleted: List<Workout> = all.filter { it.deletedAt != null }.sortedWith(compareByDescending<Workout> { it.deletedAt }.thenBy { it.name.lowercase() })

    /** A new or restored one stands first among its kind: it is what is wanted next. */
    fun placingFirst(template: Workout): List<Workout> =
        numbering(listOf(template.copy(deletedAt = null)) + templates.filter { it.id != template.id })

    fun placing(template: Workout, after: String): List<Workout> {
        val order = templates.filter { it.id != template.id }.toMutableList()
        val index = order.indexOfFirst { it.id == after }
        order.add(if (index < 0) order.size else index + 1, template)
        return numbering(order)
    }

    /** Moves one kept for good; a planned workout stands by its day. */
    fun moving(id: String, by: Int): List<Workout> {
        val order = kept.toMutableList()
        val from = order.indexOfFirst { it.id == id }
        if (from < 0 || from + by !in order.indices) return emptyList()
        order.add(from + by, order.removeAt(from))
        return numbering(planned + order)
    }

    fun deleting(id: String, at: Instant): List<Workout> =
        templates.filter { it.id == id }.map { it.copy(deletedAt = at) } + closingUp(setOf(id))

    /** The rest of the shelf once [without] are gone. */
    fun closingUp(without: Set<String>): List<Workout> = numbering(templates.filter { it.id !in without })

    /** One whose day is over comes back as today's: on its old day it would be gone again at once. */
    fun restoring(id: String, today: LocalDate, zone: ZoneId = ZoneId.systemDefault()): List<Workout> {
        val template = deleted.find { it.id == id } ?: return emptyList()
        val start = today.atStartOfDay(zone).toInstant()
        return placingFirst(if (template.plannedFor?.isBefore(start) == true) template.copy(plannedFor = start) else template)
    }

    class TidyUp(val changed: List<Workout>, val gone: List<String>)

    /**
     * Clears away what has had its time: a planned workout not trained within
     * its week goes to Recently Deleted as of the day the week was over, and
     * what lay there for [Trash.DAYS] days goes for good.
     */
    fun tidyUp(today: LocalDate, zone: ZoneId = ZoneId.systemDefault()): TidyUp {
        val expired = planned.mapNotNull { template ->
            val day = template.plannedFor!!.atZone(zone).toLocalDate()
            if (PlannedDay.isExpired(day, today)) template.copy(deletedAt = PlannedDay.expiry(day)) else null
        }
        val gone = (deleted + expired).filter { Trash.daysLeft(it.deletedAt!!, today, zone) == 0 }.map { it.id }.toSet()
        val rest = if (expired.isEmpty()) emptyList() else closingUp(expired.map { it.id }.toSet())
        return TidyUp((expired + rest).filter { it.id !in gone }, gone.toList())
    }

    private fun numbering(order: List<Workout>): List<Workout> {
        val stored = all.associateBy { it.id }
        return order.mapIndexed { index, template -> template.copy(templateOrder = index) }.filter { it != stored[it.id] }
    }
}

/** Something deleted can be restored for a while. */
object Trash {
    const val DAYS = 90

    /** In calendar days: all of them on the day itself, none once it is to go. */
    fun daysLeft(deletedAt: Instant, today: LocalDate, zone: ZoneId = ZoneId.systemDefault()): Int =
        (DAYS - ChronoUnit.DAYS.between(deletedAt.atZone(zone).toLocalDate(), today)).coerceIn(0L, DAYS.toLong()).toInt()
}

/**
 * The day of a planned workout, which is a template for that one day. It goes
 * once a workout was trained from it.
 */
object PlannedDay {
    /** How long one not trained stays, its own day included. */
    private const val DAYS_ON_SHELF = 7L

    fun isExpired(day: LocalDate, today: LocalDate): Boolean = ChronoUnit.DAYS.between(day, today) >= DAYS_ON_SHELF

    /**
     * When one never trained went to Recently Deleted. A fixed moment rather
     * than the one the shelf was looked at, so that every device writes the
     * same; noon UTC, as it is that day in nearly every time zone.
     */
    fun expiry(day: LocalDate): Instant = day.plusDays(DAYS_ON_SHELF).atTime(12, 0).toInstant(ZoneOffset.UTC)

    /** "Today", "Thu", "3 Nov". Not the weekday a week from today: that one reads as today's. */
    fun label(day: LocalDate, today: LocalDate): String = when (ChronoUnit.DAYS.between(today, day)) {
        0L -> "Today"
        1L -> "Tomorrow"
        -1L -> "Yesterday"
        in 2L..6L -> DateTimeFormatter.ofPattern("EEE").format(day)
        else -> DateTimeFormatter.ofPattern(if (day.year == today.year) "d MMM" else "d MMM yyyy").format(day)
    }
}

/** "Template", or "Planned Workout" for one day. */
val Workout.kindName: String get() = if (!isTemplate) "Workout" else if (plannedFor != null) "Planned Workout" else "Template"

fun Workout.plannedDay(zone: ZoneId = ZoneId.systemDefault()): LocalDate? = plannedFor?.atZone(zone)?.toLocalDate()

/** Makes a template a planned workout for [day], or with null one kept for good. */
fun WorkoutWithEntries.plannedFor(day: LocalDate?, zone: ZoneId = ZoneId.systemDefault()): WorkoutWithEntries =
    copy(workout = workout.copy(plannedFor = day?.atStartOfDay(zone)?.toInstant()))

/** Its name, or one that asks to be changed: a template without one would be a blank card. */
fun templateName(name: String): String = name.trim().ifEmpty { "New Template" }

/** What is planned, every exercise and every set. */
fun WorkoutWithEntries.planSummary(): String = "${countText(entries.size, "exercise")} • ${countText(entries.sumOf { it.sets.size }, "set")}"

/** Whether a template would take anything from it. A note says what happened and stays behind. */
val WorkoutWithEntries.canBeKeptAsTemplate: Boolean
    get() = entries.any { entry -> entry.instructions.isNotBlank() || entry.sets.any { it.hasValues } }

/** A template of this workout or template. A copy of a planned workout is one for the same day. */
fun WorkoutWithEntries.templateCopy(name: String, at: Instant): WorkoutWithEntries {
    val copy = copyToTrain(at)
    return WorkoutWithEntries(
        copy.workout.copy(name = name, isTemplate = true, plannedFor = workout.plannedFor.takeIf { workout.isTemplate }),
        copy.entries.map { entry ->
            // The side a workout happened to start with prescribes nothing.
            if (workout.isTemplate || entry.hasChosenOrder) entry else entry.copy(startSide = null)
        },
    )
}

/** All of it with new ids and nothing done. An exercise's note stays behind: it says what happened then. */
private fun WorkoutWithEntries.copyToTrain(at: Instant): WorkoutWithEntries {
    val copy = workout.copy(
        id = newId(), date = at, durationSeconds = null, heartRate = null, energy = null, healthImport = null,
        isTemplate = false, templateOrder = 0, plannedFor = null, deletedAt = null,
    )
    // A superset gets an id of its own.
    val supersets = entries.mapNotNull { it.supersetId }.distinct().associateWith { newId() }
    return WorkoutWithEntries(
        copy,
        sortedEntries.map { entry ->
            entry.copy(
                id = newId(), workoutId = copy.id, notes = "", supersetId = entry.supersetId?.let(supersets::get),
                sets = entry.sortedSets.map { it.copy(id = newId(), done = false, doneAt = null, timing = null) },
            )
        },
    )
}

/** A new workout with this one's exercises, sets and values, to be trained. */
fun WorkoutWithEntries.trainingCopy(at: Instant, history: History): WorkoutWithEntries {
    val copy = copyToTrain(at)
    return copy.copy(
        entries = copy.entries.map { entry ->
            if (entry.mode == UnilateralMode.Bilateral || entry.hasChosenOrder) return@map entry
            val last = history.last(entry.identity)?.entry?.startSide
            // A template prescribes a side; a workout only says what happened once.
            val side = if (workout.isTemplate) entry.startSide ?: last else last ?: entry.startSide
            entry.copy(startSide = side ?: SetSide.Left.raw)
        },
    )
}
