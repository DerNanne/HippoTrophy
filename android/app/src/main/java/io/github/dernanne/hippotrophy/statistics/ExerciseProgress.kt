package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.training.History
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant

/** What the graph of an exercise plots, one number a workout. [raw] is the setting's and the export's name for it. */
enum class ProgressMetric(val raw: String, val title: String) {
    EstimatedMax("estimatedMax", "Est. 1RM"), MaxWeight("maxWeight", "Max Weight"), Volume("volume", "Volume"), MostReps("mostReps", "Most Reps");

    /** Otherwise it is a count of reps. */
    val isWeight: Boolean get() = this != MostReps

    /** On the graph's own scale. */
    fun shown(value: Double, unit: WeightUnit): Double = if (isWeight) unit.value(value) else value

    /** Around the values as they are shown: what is round in kilograms is not in pounds. */
    fun axis(points: List<ExerciseProgress.Point>, unit: WeightUnit): ValueAxis = ValueAxis.around(points.map { shown(it.value, unit) }, inWholeSteps = !isWeight)

    /** An estimate in whole units: a decimal would claim a precision the formula does not have. */
    fun text(value: Double, unit: WeightUnit): String = when (this) {
        EstimatedMax -> "≈ ${whole(unit.value(value), isGrouped = false)} ${unit.symbol}"
        MaxWeight -> unit.formatted(value)
        Volume -> "${whole(unit.value(value), isGrouped = true)} ${unit.symbol}"
        MostReps -> countText(value.toInt(), "rep")
    }

    private fun whole(value: Double, isGrouped: Boolean): String = NumberFormat.getIntegerInstance().apply {
        roundingMode = RoundingMode.HALF_EVEN
        isGroupingUsed = isGrouped
    }.format(value)

    fun explanation(countsAssistance: Boolean, unit: WeightUnit): String = when (this) {
        EstimatedMax -> "The best set of each workout, as an estimated one-rep max: weight × (1 + reps ÷ 30). Warm-up sets do not pull it down." +
            if (countsAssistance) " Assisted sets are left out." else ""
        MaxWeight ->
            if (!countsAssistance) "The heaviest weight of each workout, lifted for at least one rep."
            else "The heaviest load of each workout, lifted for at least one rep. Help counts below zero: 20 ${unit.symbol} of assistance is −20, bodyweight is 0."
        Volume -> "Weight × reps, added up over every set of each workout. One-sided sets count one side, as logged." +
            if (countsAssistance) " Assisted sets add nothing." else ""
        MostReps -> "The most reps in a single set of each workout."
    }

    companion object {
        fun of(raw: String?): ProgressMetric = entries.find { it.raw == raw } ?: EstimatedMax
    }
}

/**
 * The progress of one exercise: which numbers its graph can show, and the
 * points of each. The rules are those of `ExerciseProgress.swift`.
 *
 * Only sets of weight and reps with at least one rep count. Help is a load
 * below zero, so that the way from help over bodyweight to weight is one line.
 * A workout gives one point a line: left and right each have theirs when they
 * were logged apart, everything else is one line. A switch between a weight
 * shared by both sides and one side's is marked, not converted.
 */
class ExerciseProgress(history: List<History.Logged>) {
    data class Lift(val weightKg: Double, val reps: Int, val assistanceKg: Double?) {
        /** What the set put on the body to lift. */
        val loadKg: Double get() = assistanceKg?.let { -it } ?: weightKg

        /** By Epley. A single rep is its own max. */
        val estimatedMax: Double get() = if (reps == 1) weightKg else weightKg * (1 + reps / 30.0)
    }

    /** [value] in kilograms or reps. [best] is the set it comes from; null for the volume, which comes from all [setCount]. */
    data class Point(val date: Instant, val line: SetSide, val mode: UnilateralMode, val value: Double, val best: Lift?, val setCount: Int) {
        /** "60 kg × 8"; null for a set without weight, whose reps are the value already. */
        fun source(unit: WeightUnit): String? = when {
            best == null -> countText(setCount, "set")
            best.assistanceKg != null -> "${unit.formatted(best.assistanceKg)} assist × ${best.reps}"
            best.weightKg > 0 -> "${unit.formatted(best.weightKg)} × ${best.reps}"
            else -> null
        }
    }

    private data class Key(val workoutId: String, val line: SetSide, val mode: UnilateralMode)
    private class Group(val key: Key, val date: Instant, val lifts: List<Lift>)

    private val groups: List<Group> = history
        .flatMap { logged ->
            val mode = logged.entry.mode
            logged.entry.sortedSets.mapNotNull { set ->
                val line = line(set, mode) ?: return@mapNotNull null
                set.lift?.let { Triple(Key(logged.workout.id, line, mode), logged.date, it) }
            }
        }
        .groupBy { it.first }.map { (key, lifts) -> Group(key, lifts.first().second, lifts.map { it.third }) }
        .sortedWith(compareBy({ it.date }, { it.key.line }))

    /** Then bodyweight is a load too, and the top load may run below zero. */
    val countsAssistance: Boolean = groups.any { group -> group.lifts.any { it.assistanceKg != null } }

    /** Those worth offering: without a single weight all but the reps would be a flat zero. */
    val metrics: List<ProgressMetric> = when {
        groups.isEmpty() -> emptyList()
        groups.any { group -> group.lifts.any { it.weightKg > 0 } } -> ProgressMetric.entries
        countsAssistance -> listOf(ProgressMetric.MaxWeight, ProgressMetric.MostReps)
        else -> listOf(ProgressMetric.MostReps)
    }

    /** The one picked last where the exercise offers it, otherwise the first it does. */
    fun metric(preferred: ProgressMetric): ProgressMetric? = preferred.takeIf { it in metrics } ?: metrics.firstOrNull()

    /** The earliest first, left before right. A workout that has nothing for the metric has no point rather than a zero. */
    fun points(metric: ProgressMetric): List<Point> = groups.mapNotNull { group ->
        fun point(value: Double, best: Lift?) = Point(group.date, group.key.line, group.key.mode, value, best, group.lifts.size)
        val weighted = group.lifts.filter { it.weightKg > 0 }
        // The first of two that are as good: it got there first.
        when (metric) {
            ProgressMetric.EstimatedMax -> weighted.maxByOrNull { it.estimatedMax }?.let { point(it.estimatedMax, it) }
            ProgressMetric.MaxWeight -> (if (countsAssistance) group.lifts else weighted)
                .maxWithOrNull(compareBy({ it.loadKg }, { it.reps }))?.let { point(it.loadKg, it) }
            ProgressMetric.Volume -> if (weighted.isEmpty()) null else point(weighted.sumOf { it.weightKg * it.reps }, null)
            ProgressMetric.MostReps -> group.lifts.maxWithOrNull(compareBy({ it.reps }, { it.loadKg }))?.let { point(it.reps.toDouble(), it) }
        }
    }

    companion object {
        private fun line(set: LoggedSet, mode: UnilateralMode): SetSide? =
            SetSide.of(set.side).takeIf { (it == SetSide.Both) == (mode != UnilateralMode.PerSide) }

        private val LoggedSet.lift: Lift?
            get() {
                fun value(type: FieldType) = values.find { it.type == type.raw }
                val (weight, help) = value(FieldType.Weight) to value(FieldType.Assistance)
                val reps = value(FieldType.Reps)?.number?.toInt() ?: 0
                return if (!done || reps <= 0 || (weight == null && help == null)) null else Lift(weight?.number ?: 0.0, reps, help?.number)
            }

        /** The points of the workout closest to [date], one a line. */
        fun nearest(date: Instant, points: List<Point>): List<Point> {
            val nearest = points.minByOrNull { Duration.between(it.date, date).abs() } ?: return emptyList()
            return points.filter { it.date == nearest.date }
        }
    }
}
