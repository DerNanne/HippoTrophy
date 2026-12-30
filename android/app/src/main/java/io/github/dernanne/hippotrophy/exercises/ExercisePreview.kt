package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.WeightUnit

/**
 * How an exercise will look in a workout, made up out of its fields: three sets
 * for one with sets, as a single numbered row does not read as a list yet. The
 * values are those of `ExercisePreview.swift`.
 */
class ExercisePreview(fields: List<FieldDraft>, tracksSets: Boolean, unit: WeightUnit) {
    /** [title] is null where the value says itself what it is. */
    data class Cell(val title: String?, val value: String)

    /** [number] is null in an exercise without sets. */
    data class Row(val number: Int?, val cells: List<Cell>)

    val rows: List<Row> = when {
        fields.isEmpty() -> emptyList()
        tracksSets -> List(3) { set -> Row(set + 1, fields.map { cell(it, set, unit.symbol) }) }
        else -> listOf(Row(null, fields.map { cell(it, 0, unit.symbol) }))
    }

    private fun cell(field: FieldDraft, set: Int, unit: String): Cell {
        val type = FieldType.of(field.type) ?: FieldType.Text
        val value = when (type) {
            FieldType.Weight, FieldType.Assistance -> listOf("80 $unit", "80 $unit", "75 $unit")
            FieldType.Reps -> listOf("8 reps", "8 reps", "10 reps")
            FieldType.Number -> listOf("12", "12", "10")
            FieldType.Time -> listOf("1:30", "1:30", "1:15")
            FieldType.HeartRate -> listOf("142", "142", "148")
            FieldType.Text -> listOf("Text", "Text", "Text")
        }[set]
        return Cell(if (field.isStandard) null else field.label.trim().ifEmpty { type.displayName }, value)
    }
}
