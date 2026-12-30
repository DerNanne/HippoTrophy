package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.displayText

/** The one place where a weight of the statistics becomes what is shown, as a number on an axis or as text. */
object StatisticsWeight {
    const val SYMBOL = "kg"

    fun shown(kilograms: Double): Double = kilograms

    /** "62.5 kg", as everywhere in the app. */
    fun text(kilograms: Double): String = LoggedValue("", "", FieldType.Weight.raw, number = kilograms).displayText(WeightUnit.Kilograms)
}
