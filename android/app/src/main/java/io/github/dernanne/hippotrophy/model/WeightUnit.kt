package io.github.dernanne.hippotrophy.model

import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormatSymbols
import java.util.Locale

/**
 * The unit weights are entered and shown in. What is stored stays kilograms
 * everywhere, so that everything that compares or adds up weights never has to
 * ask for a unit. This is the only place that converts and rounds.
 */
enum class WeightUnit(val symbol: String, /** For the settings. */ val title: String, private val inKilograms: Double) {
    Kilograms("kg", "Kilograms (kg)", 1.0),

    /** The exact international definition: 135 lb comes back as 135 lb. */
    Pounds("lb", "Pounds (lb)", 0.45359237);

    /** A stored weight in this unit, as exact as it is stored. */
    fun value(fromKilograms: Double): Double = fromKilograms / inKilograms

    /** A weight in this unit on its way into the store. */
    fun kilograms(from: Double): Double = from * inKilograms

    /**
     * The one way a weight is written: "60", "62.5", "11.25", with the phone's
     * decimal separator. No separator between thousands, as fields are read
     * back from this text.
     */
    fun number(kilograms: Double, locale: Locale = Locale.getDefault()): String =
        BigDecimal(value(kilograms).toString()).setScale(DIGITS, RoundingMode.HALF_EVEN).let { if (it.signum() == 0) BigDecimal.ZERO else it.stripTrailingZeros() }
            .toPlainString().replace('.', DecimalFormatSymbols.getInstance(locale).decimalSeparator)

    /** "60 kg", "132.28 lb" */
    fun formatted(kilograms: Double, locale: Locale = Locale.getDefault()): String = "${number(kilograms, locale)} $symbol"

    /**
     * Whether two weights in kilograms are the same one, written twice: half of
     * the smallest step shown apart, at most. Without this, 60 kg shown as
     * 132.28 lb would come back from its field as 60.001 kg.
     */
    fun isSame(one: Double, other: Double): Boolean = Math.abs(one - other) <= kilograms(0.005)

    companion object {
        private const val DIGITS = 2

        /** Of the setting, "kg" or "lb"; null for anything else. */
        fun of(symbol: String?): WeightUnit? = entries.find { it.symbol == symbol }
    }
}
