package io.github.dernanne.hippotrophy.statistics

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters

/** What every count by day, week or period goes by: the day it is, where a day begins, and with which day a week does. */
data class StatisticsClock(val today: LocalDate, val zone: ZoneId, val firstWeekday: DayOfWeek) {
    fun day(at: Instant): LocalDate = at.atZone(zone).toLocalDate()

    /** The first day of its week. */
    fun week(day: LocalDate): LocalDate = day.with(TemporalAdjusters.previousOrSame(firstWeekday))

    /** In the order the graphs stack them. */
    val weekdays: List<DayOfWeek> get() = (0L..6L).map(firstWeekday::plus)
}
