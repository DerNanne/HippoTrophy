package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.canonicalText
import java.text.DecimalFormatSymbols

// Typing a set's values. Durations are picked, not typed.

/** Whether a number of this kind has a fraction; null when it is no typed number. */
private val FieldType.allowsFraction: Boolean?
    get() = when (this) {
        FieldType.Text, FieldType.Time -> null
        FieldType.Reps, FieldType.HeartRate -> false
        FieldType.Weight, FieldType.Assistance, FieldType.Number -> true
    }

/** The number the input starts with, as typed. Null without one, or when more digits stand apart: "12-15" is not 1215. */
private fun numberPart(input: String, allowsFraction: Boolean): String? {
    val typed = input.trim()
    val part = Regex(if (allowsFraction) """^[0-9]*[.,]?[0-9]*""" else """^[0-9]*""").find(typed)?.value.orEmpty()
    return part.takeIf { it.isNotEmpty() && typed.drop(it.length).none(Char::isDigit) }
}

/**
 * What a field shows after [input] replaced [previous]; input without a number
 * is refused. A mark behind the number stays until the field is left: dropped
 * at once, it would let the next digits join.
 */
fun FieldType.accepted(input: String, previous: String): String {
    val allowsFraction = allowsFraction ?: return input
    return if (input.isEmpty() || numberPart(input, allowsFraction) != null) input else previous
}

/** What a field shows once it is left. */
fun FieldType.settled(input: String): String = allowsFraction?.let { numberPart(input, it) } ?: input

/** Whether it is stored in kilograms and typed in the user's unit. */
private val LoggedValue.isWeight: Boolean get() = type == FieldType.Weight.raw || type == FieldType.Assistance.raw

/** The value with what was typed, a weight in [unit]. One that only says what is stored already, written shorter, changes nothing. */
fun LoggedValue.typed(input: String, unit: WeightUnit): LoggedValue {
    val type = FieldType.of(type) ?: FieldType.Number
    val allowsFraction = type.allowsFraction ?: return if (type == FieldType.Text) copy(text = input.ifEmpty { null }) else this
    val typed = numberPart(input, allowsFraction)?.replace(',', '.')?.toDoubleOrNull()
    if (!isWeight || typed == null) return copy(number = typed)
    val kilograms = unit.kilograms(typed)
    return if (number != null && unit.isSame(kilograms, number)) this else copy(number = kilograms)
}

/** What the field shows for a stored value. */
fun LoggedValue.editText(unit: WeightUnit): String {
    val number = number ?: return text.orEmpty()
    return if (isWeight) unit.number(number) else canonicalText(number).replace('.', DecimalFormatSymbols.getInstance().decimalSeparator)
}
