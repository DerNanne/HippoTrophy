package io.github.dernanne.hippotrophy.statistics

import java.time.LocalDate
import java.time.Period
import java.time.temporal.ChronoUnit
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow

/** A vertical axis with round numbers at even steps, which hold every value. */
class ValueAxis private constructor(val ticks: List<Double>, private val step: Double) {
    val low: Double get() = ticks.first()
    val high: Double get() = ticks.last()

    /** From 0 at the bottom to 1 at the top. */
    fun share(value: Double): Float = ((value - low) / (high - low)).toFloat()

    /** As many decimals as the steps need. */
    val decimals: Int get() = if (step >= 1) 0 else ceil(-log10(step)).toInt()

    companion object {
        private const val STEPS = 3

        /** Around the values. It need not begin at zero: progress is the change, not the distance from nothing. */
        fun around(values: List<Double>, inWholeSteps: Boolean): ValueAxis {
            val (low, high) = (values.minOrNull() ?: 0.0) to (values.maxOrNull() ?: 0.0)
            if (low < high) return of(low, high, inWholeSteps)
            // One value, or one repeated, is a range of nothing.
            val margin = maxOf(abs(high) * 0.1, 1.0)
            return of(if (low >= 0) maxOf(0.0, low - margin) else low - margin, high + margin, inWholeSteps)
        }

        /** Counts, from zero. */
        fun counts(highest: Int): ValueAxis = of(0.0, maxOf(highest, 1).toDouble(), inWholeSteps = true)

        private fun of(low: Double, high: Double, inWholeSteps: Boolean): ValueAxis {
            val raw = (high - low) / STEPS
            val magnitude = 10.0.pow(floor(log10(raw)))
            val nice = listOf(1.0, 2.0, 5.0, 10.0).map { it * magnitude }.first { it >= raw * (1 - 1e-9) }
            val step = if (inWholeSteps) maxOf(1.0, nice) else nice
            val (from, to) = floor(low / step + 1e-9) to ceil(high / step - 1e-9)
            return ValueAxis((from.toLong()..to.toLong()).map { it * step }, step)
        }
    }
}

/** A horizontal axis of days, with the days that are named on it. */
class DayAxis private constructor(val first: LocalDate, val last: LocalDate, val ticks: List<LocalDate>, val unit: Unit) {
    enum class Unit { Day, Month, Year }

    private val days: Long get() = ChronoUnit.DAYS.between(first, last)

    /** From 0 on the left to 1 on the right. */
    fun share(day: LocalDate): Float = ChronoUnit.DAYS.between(first, day).toFloat() / days

    fun day(share: Float): LocalDate = first.plusDays(Math.round(share.coerceIn(0f, 1f) * days.toDouble()))

    companion object {
        private val steps = listOf(1, 2).map { Period.ofDays(it) to Unit.Day } + listOf(1, 2).map { Period.ofWeeks(it) to Unit.Day } +
            listOf(1, 2, 3, 6).map { Period.ofMonths(it) to Unit.Month } + listOf(1, 2, 5, 10, 20, 50).map { Period.ofYears(it) to Unit.Year }

        /** With at most [atMost] days named. Workouts within a week of each other stand in the middle of one. */
        fun around(days: List<LocalDate>, atMost: Int, clock: StatisticsClock): DayAxis {
            var (first, last) = days.min() to days.max()
            val span = ChronoUnit.DAYS.between(first, last)
            if (span < 7) {
                first = first.minusDays((8 - span) / 2)
                last = first.plusDays(8)
            }
            for ((step, unit) in steps) {
                val begin = when {
                    unit == Unit.Month -> first.withMonth((first.monthValue - 1) / step.months * step.months + 1).withDayOfMonth(1)
                    unit == Unit.Year -> LocalDate.of(first.year / step.years * step.years, 1, 1)
                    step.days >= 7 -> clock.week(first)
                    else -> first
                }
                val ticks = generateSequence(begin) { it.plus(step) }.takeWhile { it <= last }.take(atMost + 2).filter { it >= first }.toList()
                if (ticks.size in 1..atMost) return DayAxis(first, last, ticks, unit)
            }
            return DayAxis(first, last, listOf(last), Unit.Day)
        }
    }
}
