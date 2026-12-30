package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.displayText
import java.time.Instant

/** The best set ever logged, and when. [side] is Left or Right for a side's own record. */
data class PersonalRecord(val date: Instant, val mode: UnilateralMode, val side: SetSide, val setId: String, val weight: LoggedValue?, val reps: Int) {
    val weightKg: Double get() = weight?.number ?: 0.0

    /** "65 kg × 10", or "12 reps" without weight. */
    fun text(unit: WeightUnit): String = if (weightKg > 0) "${weight!!.displayText(unit)} × $reps" else countText(reps, "rep")
}

/**
 * The personal records: the heaviest weight, and at the same weight the most
 * reps; the earlier set wins a tie. Once a set with weight is logged,
 * bodyweight sets set no record, and one with help never does.
 *
 * A weight shared by both sides and one side's weight are no measure of each
 * other, so each has its own record, the one logged last first. Once the sides
 * were logged apart, each side has its own too, and a set of the same weight
 * on both counts for either.
 */
fun List<History.Logged>.personalRecords(): List<PersonalRecord> {
    val sidesApart = any { it.entry.mode == UnilateralMode.PerSide }
    val best = mutableMapOf<Pair<Boolean, SetSide>, PersonalRecord>()
    val lastLogged = mutableMapOf<Boolean, Instant>()
    for (logged in sortedBy { it.date }) {
        val mode = logged.entry.mode
        val isPerSide = mode != UnilateralMode.Bilateral
        for (set in logged.entry.sortedSets) {
            val reps = set.liftedReps ?: continue
            val sides = when (mode) {
                UnilateralMode.PerSide -> listOf(SetSide.of(set.side)).filter { it != SetSide.Both }
                UnilateralMode.OneSided -> if (sidesApart) listOf(SetSide.Left, SetSide.Right) else listOf(SetSide.Both)
                UnilateralMode.Bilateral -> listOf(SetSide.Both)
            }
            for (side in sides) {
                lastLogged[isPerSide] = logged.date
                val record = PersonalRecord(logged.date, mode, side, set.id, set.values.find { it.type == FieldType.Weight.raw }, reps)
                val before = best[isPerSide to side]
                if (before == null || compareValuesBy(record, before, { it.weightKg }, { it.reps }) > 0) best[isPerSide to side] = record
            }
        }
    }
    return best.entries.sortedWith(compareByDescending<Map.Entry<Pair<Boolean, SetSide>, PersonalRecord>> { lastLogged[it.key.first] }.thenBy { it.key.second })
        .map { it.value }
}

/** The reps of a set of weight and reps that was done without help; null for anything else. */
private val LoggedSet.liftedReps: Int?
    get() {
        if (!done || values.none { it.type == FieldType.Weight.raw }) return null
        return values.find { it.type == FieldType.Reps.raw }?.number?.toInt()?.takeIf { it > 0 }
    }
