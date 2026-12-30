package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.time.LocalDate

/** The sets that count: those done, with something logged in them. */
val WorkoutWithEntries.setCount: Int get() = entries.sumOf { it.loggedSetCount }

/** Strength training from Apple Health with nothing logged: it was trained, and nobody knows what. */
val WorkoutWithEntries.isBareStrengthTraining: Boolean
    get() = entries.isEmpty() && workout.healthImport?.let { from -> from.createdWorkout && from.entries.any { it.activity in strengthActivities } } == true

/** Functional and traditional strength training, as HealthKit numbers them. */
private val strengthActivities = setOf(20, 50)

/** What each workout is worth to each category's graph. */
class Activity(workouts: List<WorkoutWithEntries>, exercises: List<Exercise>, private val clock: StatisticsClock) {
    /** [sets] is 0 where nobody knows them. */
    data class Counted(val workout: WorkoutWithEntries, val day: LocalDate, val sets: Int)

    private val byCategory: Map<CategoryFilter, List<Counted>>

    /** The day of the first workout, of any category. */
    val firstDay: LocalDate? = workouts.minOfOrNull { it.workout.date }?.let(clock::day)

    init {
        val filed = FiledCategories(exercises)
        val found = mutableMapOf<CategoryFilter, MutableList<Counted>>()
        for (workout in workouts.sortedBy { it.workout.date }) {
            val day = clock.day(workout.workout.date)
            val sets = mutableMapOf<CategoryFilter, Int>()
            for (entry in workout.entries) entry.loggedSetCount.takeIf { it > 0 }?.let { sets.merge(filed.of(entry), it, Int::plus) }
            if (workout.isBareStrengthTraining) sets[CategoryFilter(ExerciseCategory.Strength)] = 0
            sets.forEach { (category, count) -> found.getOrPut(category) { mutableListOf() } += Counted(workout, day, count) }
        }
        byCategory = found
    }

    /** The earliest first. A workout with nothing in the category is left out. */
    fun of(category: CategoryFilter): List<Counted> = byCategory[category].orEmpty()

    fun grid(category: CategoryFilter, monthName: (LocalDate) -> String) = ActivityGrid(tally(category), ActivityGrid.WEEKS, clock, monthName)

    fun years(category: CategoryFilter, monthName: (LocalDate) -> String) = ActivityYears(tally(category), firstDay, clock, monthName)

    private fun tally(category: CategoryFilter) = ActivityTally(of(category).map { it.day to it.sets }, clock.today)
}

/** A day in a graph. [bareWorkouts] are those nobody knows any sets of. */
data class ActivityDay(val date: LocalDate, val sets: Int, val bareWorkouts: Int, val isToday: Boolean, val isFuture: Boolean) {
    val isTrained: Boolean get() = sets > 0 || bareWorkouts > 0

    /** "12 sets", or what there was where there are none to count. */
    val text: String get() = if (sets == 0 && bareWorkouts > 0) countText(bareWorkouts, "workout") else countText(sets, "set")

    /** The lightest shade for a day trained without any sets known. */
    fun level(highest: Int): Int = maxOf(QuartileLevel.of(sets.toDouble(), highest.toDouble()), if (bareWorkouts > 0) 1 else 0)
}

/** Workouts added up by day. */
class ActivityTally(counts: List<Pair<LocalDate, Int>>, private val today: LocalDate) {
    private val byDay: Map<LocalDate, List<Int>> = counts.groupBy({ it.first }, { it.second })

    fun day(date: LocalDate): ActivityDay {
        val counts = byDay[date].orEmpty()
        return ActivityDay(date, counts.sum(), counts.count { it == 0 }, date == today, date > today)
    }
}

/** A column of a graph: seven places from the first weekday on, those outside a calendar year empty. */
data class ActivityWeek(val start: LocalDate, val days: List<ActivityDay?>, val month: String?)

/** What both graphs draw: weeks side by side, shaded against the busiest day. */
interface ActivityWeeks {
    val weeks: List<ActivityWeek>
    val highest: Int
}

/** The days trained, the earliest first. */
val ActivityWeeks.trainedDays: List<ActivityDay> get() = weeks.flatMap { it.days }.filterNotNull().filter { it.isTrained }

fun ActivityWeeks.day(on: LocalDate): ActivityDay? = weeks.firstNotNullOfOrNull { week -> week.days.find { it?.date == on } }

/** "212 sets on 48 days". A day whose sets nobody knows counts as a day all the same. */
val ActivityWeeks.summary: String
    get() {
        val trained = trainedDays
        val (sets, days) = trained.sumOf { it.sets } to countText(trained.size, "day")
        return when {
            trained.isEmpty() -> "nothing logged"
            sets == 0 -> days
            else -> "${countText(sets, "set")} on $days"
        }
    }

/** The last [count] weeks, the last one that of today. */
class ActivityGrid(tally: ActivityTally, count: Int, clock: StatisticsClock, monthName: (LocalDate) -> String) : ActivityWeeks {
    override val weeks: List<ActivityWeek>
    override val highest: Int

    init {
        val thisWeek = clock.week(clock.today)
        var named: Int? = null
        var weeksSinceName = Int.MAX_VALUE
        weeks = (count - 1 downTo 0).map { ago ->
            val start = thisWeek.minusWeeks(ago.toLong())
            // Three columns of air, so that two names never overlap. A month that
            // begins too soon after the last name gets its own a column later.
            val isNamed = start.monthValue != named && weeksSinceName >= 3
            if (isNamed) {
                named = start.monthValue
                weeksSinceName = 0
            } else if (weeksSinceName != Int.MAX_VALUE) {
                weeksSinceName++
            }
            ActivityWeek(start, (0L..6L).map { tally.day(start.plusDays(it)) }, if (isNamed) monthName(start) else null)
        }
        highest = weeks.maxOfOrNull { week -> week.days.maxOf { it?.sets ?: 0 } } ?: 0
    }

    companion object {
        /** Twelve months, and the week they began in. */
        const val WEEKS = 53
    }
}

/** A calendar year with its own days only, each month named over the week of its first. */
class ActivityYear(val year: Int, override val weeks: List<ActivityWeek>, override val highest: Int) : ActivityWeeks {
    /** Null for a year that is over. */
    val currentWeek: Int? = weeks.indexOfFirst { week -> week.days.any { it?.isToday == true } }.takeIf { it >= 0 }
}

/** The calendar years since the first workout, the newest first, all shaded on one scale so that they can be compared. */
class ActivityYears(tally: ActivityTally, firstDay: LocalDate?, clock: StatisticsClock, monthName: (LocalDate) -> String) {
    val years: List<ActivityYear>
    val highest: Int

    init {
        val thisYear = clock.today.year
        val weeks = (thisYear downTo minOf(firstDay?.year ?: thisYear, thisYear)).associateWith { year ->
            generateSequence(clock.week(LocalDate.of(year, 1, 1))) { it.plusWeeks(1) }.takeWhile { it.year <= year }.map { start ->
                val days = (0L..6L).map { start.plusDays(it) }.map { if (it.year == year) tally.day(it) else null }
                ActivityWeek(start, days, days.find { it?.date?.dayOfMonth == 1 }?.let { monthName(it.date) })
            }.toList()
        }
        highest = weeks.values.maxOf { year -> year.maxOf { week -> week.days.maxOf { it?.sets ?: 0 } } }
        years = weeks.map { (year, itsWeeks) -> ActivityYear(year, itsWeeks, highest) }
    }

    /** What the widest year takes: 53, seldom 54. */
    val columns: Int get() = years.maxOf { it.weeks.size }

    fun day(on: LocalDate): ActivityDay? = years.find { it.year == on.year }?.day(on)
}

/** Where the cells of a graph lie, each with the gap to the next one behind it. All in one unit, whichever. */
data class ActivityCells(val pitch: Float) {
    val gap: Float get() = pitch * GAP
    val size: Float get() = pitch - gap
    val height: Float get() = pitch * 7 - gap

    fun width(columns: Int): Float = pitch * columns

    /** The day a tap means. The gap belongs to the cell before it, so that a small cell leaves nowhere to miss. */
    fun day(x: Float, y: Float, weeks: List<ActivityWeek>): ActivityDay? =
        if (x < 0 || y < 0) null else weeks.getOrNull((x / pitch).toInt())?.days?.getOrNull((y / pitch).toInt())

    /** How far to scroll [columns] so that [week] is the last but one in sight, never past either end. */
    fun offset(week: Int, columns: Int, viewport: Float): Float =
        (width(week + 2) - viewport).coerceIn(0f, maxOf(width(columns) - viewport, 0f))

    companion object {
        private const val GAP = 0.18f
    }
}
