package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.displayText
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

val Entry.identity: ExerciseIdentity get() = ExerciseIdentity.of(name, catalogKey)

/** What was trained before, by exercise. [excluding] is the workout on screen, which is not its own history. */
class History(workouts: List<WorkoutWithEntries>, excluding: String? = null) {
    data class Logged(val workout: Workout, val entry: Entry) {
        val date: Instant get() = workout.date
    }

    /** Newest first. */
    private val logged: Map<ExerciseIdentity, List<Logged>> = workouts
        .filter { !it.workout.isTemplate && it.workout.id != excluding }
        .sortedByDescending { it.workout.date }
        .flatMap { workout -> workout.sortedEntries.filter { it.belongsInHistory }.map { Logged(workout.workout, it) } }
        .groupBy { it.entry.identity }

    /** Every time it was trained, or a note on it was written. */
    fun of(identity: ExerciseIdentity): List<Logged> = logged[identity].orEmpty()

    /** The last time something was measured; a note alone is nothing to beat. */
    fun last(identity: ExerciseIdentity): Logged? = of(identity).find { it.entry.loggedSetCount > 0 }

    /** The machine last used for it at a gym. */
    fun machine(identity: ExerciseIdentity, gymId: String?): String? =
        if (gymId == null) null else of(identity).find { it.workout.gymId == gymId && it.entry.machineId != null }?.entry?.machineId
}

/** "3 days ago: 60 kg × 8, 8 · 62.5 kg × 6"; null when nothing was logged. */
fun History.Logged.lastTimeText(today: LocalDate, unit: WeightUnit, zone: ZoneId = ZoneId.systemDefault()): String? =
    entry.performance(unit)?.let { "${dayAge(date.atZone(zone).toLocalDate(), today)}: $it" }

fun dayAge(day: LocalDate, today: LocalDate): String {
    val days = ChronoUnit.DAYS.between(day, today).toInt()
    return when (days) {
        0 -> "today"
        1 -> "yesterday"
        in 2..13 -> "${countText(days, "day")} ago"
        in 14..62 -> "${countText(days / 7, "week")} ago"
        else -> DateTimeFormatter.ofPattern(if (day.year == today.year) "d MMM" else "d MMM yyyy").format(day)
    }
}

/** What was done in one line. Weight training reads as sets, anything else as the values of its last set. */
fun Entry.performance(unit: WeightUnit): String? {
    val done = sortedSets.filter { it.done }
    val lifts = done.filter { it.isLift }
    if (lifts.isEmpty()) {
        return done.lastOrNull()?.values?.filter { !it.isEmpty }?.joinToString(" · ") { "${it.label} ${it.displayText(unit)}" }?.ifEmpty { null }
    }
    return when (mode) {
        UnilateralMode.Bilateral -> lifts.liftText(unit)
        UnilateralMode.OneSided -> "${lifts.liftText(unit)} per side"
        UnilateralMode.PerSide -> listOf(SetSide.Left, SetSide.Right)
            .map { side -> side to lifts.filter { it.side == side.raw } }.filter { it.second.isNotEmpty() }
            .joinToString(" — ") { (side, sets) -> "${side.short}\u00A0${sets.liftText(unit)}" }.ifEmpty { lifts.liftText(unit) }
    }
}

private fun LoggedSet.number(type: FieldType): Double? = values.find { it.type == type.raw }?.number

/** Whether it is a set of weight and reps, or of reps alone, with something in it. */
private val LoggedSet.isLift: Boolean
    get() {
        val types = values.map { it.type }
        val hasLoad = FieldType.Weight.raw in types || FieldType.Assistance.raw in types
        val entered = values.filter { !it.isEmpty }
        val isReps = entered.isNotEmpty() && entered.all { it.type == FieldType.Reps.raw }
        if (!(hasLoad && FieldType.Reps.raw in types) && !isReps) return false
        return (number(FieldType.Reps) ?: 0.0) > 0 || (number(FieldType.Weight) ?: 0.0) > 0 || number(FieldType.Assistance) != null
    }

/** "60 kg", "20 kg assist"; null at bodyweight, as "0 kg" would claim a measurement. */
private fun LoggedSet.load(unit: WeightUnit): String? =
    values.find { it.type == FieldType.Assistance.raw && it.number != null }?.let { "${it.displayText(unit)} assist" }
        ?: values.find { it.type == FieldType.Weight.raw && (it.number ?: 0.0) > 0 }?.displayText(unit)

/** Sets in a row at the same weight share it. */
private fun List<LoggedSet>.liftText(unit: WeightUnit): String {
    val runs = mutableListOf<MutableList<LoggedSet>>()
    forEach { set -> if (runs.lastOrNull()?.last()?.let { it.load(unit) == set.load(unit) } == true) runs.last() += set else runs += mutableListOf(set) }
    return runs.joinToString(" · ") { run ->
        val reps = run.map { (it.number(FieldType.Reps) ?: 0.0).toInt() }
        val load = run.first().load(unit)
        when {
            load == null -> if (reps.size == 1) countText(reps.single(), "rep") else "${reps.joinToString()} reps"
            reps.all { it == 0 } -> load
            else -> "$load × ${reps.joinToString()}"
        }
    }
}
