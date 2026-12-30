package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.WeightUnit.Kilograms
import io.github.dernanne.hippotrophy.model.WeightUnit.Pounds
import io.github.dernanne.hippotrophy.model.displayText
import io.github.dernanne.hippotrophy.training.editText
import io.github.dernanne.hippotrophy.training.typed
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `WeightUnitTests.swift`, and what they mean for a field. */
class WeightUnitTest {
    private val english = Locale.US
    private val german = Locale.GERMANY

    private fun weight(kilograms: Double?) = LoggedValue("weight", "Weight", "weight", number = kilograms)

    /** What the field shows is written with the phone's separator, which the tests do not choose. */
    private fun LoggedValue.shown(unit: WeightUnit) = editText(unit).replace(',', '.')

    @Test
    fun kilogramsPassThroughUntouched() {
        assertEquals(60.0, Kilograms.value(60.0), 0.0)
        assertEquals(60.0, Kilograms.kilograms(60.0), 0.0)
    }

    @Test
    fun bothSurviveTheRoundTrip() {
        for (pounds in listOf(45.0, 135.0, 225.0, 1.5, 0.0)) assertEquals(pounds, Pounds.value(Pounds.kilograms(pounds)), 0.000_001)
        for (kilograms in listOf(20.0, 60.0, 102.5)) assertEquals(kilograms, Pounds.kilograms(Pounds.value(kilograms)), 0.000_001)
    }

    @Test
    fun onlyTheFractionThereIsIsWritten() {
        assertEquals(listOf("60 kg", "62.5 kg", "11.25 kg", "0 kg"), listOf(60.0, 62.5, 11.25, 0.0).map { Kilograms.formatted(it, english) })
        assertEquals("132.28 lb", Pounds.formatted(60.0, english))
        assertEquals("100 kg", Kilograms.formatted(100.0, english))
    }

    /** As Swift rounds: a half goes to the even digit, of the number as it is written. */
    @Test
    fun aHalfIsRoundedToTheEvenDigit() {
        assertEquals(listOf("1", "1.02", "1.02", "1.04"), listOf(1.005, 1.015, 1.025, 1.035).map { Kilograms.number(it, english) })
    }

    @Test
    fun theSeparatorIsThePhonesAndThousandsHaveNone() {
        assertEquals("11,25 kg", Kilograms.formatted(11.25, german))
        assertEquals("1250", Kilograms.number(1250.0, german))
        assertEquals("1000", Pounds.number(Pounds.kilograms(1000.0), english))
    }

    @Test
    fun poundsComeBackAsTyped() {
        for (pounds in listOf("45", "135", "225", "2.5", "1.25", "0.01", "999.99")) {
            val stored = weight(null).typed(pounds, Pounds)
            assertEquals(pounds, stored.shown(Pounds))
            assertEquals(pounds.toDouble() * 0.45359237, stored.number!!, 0.000_001)
        }
    }

    /** 60 kg shown as 132.28 lb and typed back must not become 60.001 kg. */
    @Test
    fun aWeightShownInPoundsIsNoEdit() {
        val stored = weight(60.0)
        assertNotEquals(60.0, Pounds.kilograms(132.28), 0.0)
        assertSame(stored, stored.typed(stored.shown(Pounds), Pounds))
        assertEquals(Pounds.kilograms(132.3), stored.typed("132.3", Pounds).number!!, 0.0)
        assertTrue(Kilograms.isSame(60.0, 60.004) && !Kilograms.isSame(60.0, 60.006))
        assertTrue(Pounds.isSame(60.0, 60.002) && !Pounds.isSame(60.0, 60.003))
    }

    @Test
    fun theHelpIsAWeightTooAndARepIsNone() {
        assertEquals("44.09 lb", LoggedValue("weight", "Assist", "assistance", number = 20.0).displayText(Pounds).replace(',', '.'))
        assertEquals("8", LoggedValue("reps", "Reps", "reps", number = 8.0).displayText(Pounds))
        assertEquals(5.0, LoggedValue("k", "Distance", "number").typed("5", Pounds).number!!, 0.0)
        assertNull(weight(60.0).typed("", Pounds).number)
    }

    @Test
    fun theSettingIsReadByItsSymbol() {
        assertEquals(listOf(Kilograms, Pounds, null, null), listOf("kg", "lb", "st", null).map(WeightUnit::of))
    }
}
