package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.exerciseKey
import io.github.dernanne.hippotrophy.training.identity
import java.time.LocalDate

/** What an exercise trains: the muscles it is for, and those it only helps. */
data class MuscleTargets(val main: List<MuscleGroup>, val secondary: List<MuscleGroup>) {
    val all: List<MuscleGroup> get() = main + secondary

    companion object {
        val none = MuscleTargets(emptyList(), emptyList())

        fun of(exercise: Exercise): MuscleTargets {
            val main = exercise.muscles.mapNotNull(MuscleGroup::of)
            return MuscleTargets(main, exercise.secondaryMuscles.mapNotNull(MuscleGroup::of) - main.toSet())
        }
    }
}

/** The sets a muscle got, from exercises that are for it and from those that only help it. Weighed only for the colour. */
data class MuscleSets(val main: Int = 0, val secondary: Int = 0) {
    val isEmpty: Boolean get() = main == 0 && secondary == 0

    val weighted: Double get() = main + secondary * 0.5

    operator fun plus(other: MuscleSets) = MuscleSets(main + other.main, secondary + other.secondary)

    /** "3 sets · 2 secondary" */
    val text: String
        get() = when {
            secondary == 0 -> countText(main, "set")
            main == 0 -> countText(secondary, "secondary set")
            else -> "${countText(main, "set")} · $secondary secondary"
        }
}

/** How far back the heat map looks, the longest first. */
enum class HeatMapPeriod(val short: String, val title: String, private val months: Long?) {
    All("All", "All Time", null), Year("1Y", "Last Year", 12), SixMonths("6M", "Last 6 Months", 6),
    ThreeMonths("3M", "Last 3 Months", 3), Month("1M", "Last Month", 1);

    /** The first day counted: the same day so many months ago, or that of the first workout. */
    fun start(today: LocalDate, firstDay: LocalDate?): LocalDate? = if (months == null) firstDay else today.minusMonths(months)
}

/**
 * What has been logged for each muscle. The muscles, like the category, are
 * those the exercise is filed under today: an entry whose exercise is gone, or
 * filed under none, counts for no muscle and is in [unfiled]. With [counted]
 * null, every category is read.
 */
class MuscleHistory(workouts: List<WorkoutWithEntries>, exercises: List<Exercise>, private val clock: StatisticsClock, counted: CountedCategories? = null) {
    /** An entry in a workout, and the sets it counts for each of its muscles. */
    class Logged(val workout: Workout, val entry: Entry, val day: LocalDate, val targets: MuscleTargets, private val sets: Int) {
        val isMeasured: Boolean get() = sets > 0

        fun sets(muscle: MuscleGroup): MuscleSets = when (muscle) {
            in targets.main -> MuscleSets(main = sets)
            in targets.secondary -> MuscleSets(secondary = sets)
            else -> MuscleSets()
        }
    }

    /** One workout as a muscle's history shows it. */
    class Trained(val workout: Workout, val entries: List<Logged>, val sets: MuscleSets)

    data class Week(val start: LocalDate, val sets: MuscleSets)

    /** The latest workout first, each in its own order. */
    private val logged: List<Logged>

    init {
        val targets: Map<ExerciseIdentity, MuscleTargets> = exercises.associate { it.identity to MuscleTargets.of(it) }
        val filed = FiledCategories(exercises)
        logged = workouts.filter { !it.workout.isTemplate }.sortedByDescending { it.workout.date }.flatMap { workout ->
            val day = clock.day(workout.workout.date)
            workout.sortedEntries.filter { it.belongsInHistory && (counted == null || filed.of(it) in counted.picked) }
                .map { Logged(workout.workout, it, day, targets[it.identity] ?: MuscleTargets.none, it.loggedSetCount) }
        }
    }

    private val byMuscle: Map<MuscleGroup, List<Logged>> = MuscleGroup.entries.associateWith { muscle -> logged.filter { muscle in it.targets.all } }

    private fun of(muscle: MuscleGroup): List<Logged> = byMuscle.getValue(muscle)

    private fun List<Logged>.sets(muscle: MuscleGroup): MuscleSets = fold(MuscleSets()) { sum, logged -> sum + logged.sets(muscle) }

    /** The latest first. A note alone keeps a workout in, as in an exercise's history. */
    fun workouts(muscle: MuscleGroup): List<Trained> =
        of(muscle).groupBy { it.workout.id }.values.map { Trained(it.first().workout, it, it.sets(muscle)) }

    /** The last [count] weeks, this one last. One without any sets is there with none. */
    fun weeks(muscle: MuscleGroup, count: Int = WEEKS): List<Week> {
        val byWeek = of(muscle).groupBy { clock.week(it.day) }
        return (count - 1 downTo 0).map { clock.week(clock.today).minusWeeks(it.toLong()) }.map { Week(it, byWeek[it].orEmpty().sets(muscle)) }
    }

    fun heat(period: HeatMapPeriod): MuscleHeat {
        val start = period.start(clock.today, logged.minOfOrNull { it.day })
        return MuscleHeat(start, byMuscle.mapValues { (muscle, itsLogged) -> itsLogged.filter { start == null || it.day >= start }.sets(muscle) })
    }

    /** The last day with a set for it; a note alone is no muscle trained. */
    fun lastTrained(muscle: MuscleGroup): LocalDate? = of(muscle).find { it.isMeasured }?.day

    /** The exercises that count for no muscle, each once, as its latest entry spells it. */
    val unfiled: List<String> = logged.filter { it.targets.all.isEmpty() }.distinctBy { it.entry.identity }.map { it.entry.name.trim() }.sortedBy { it.exerciseKey }

    companion object {
        /** Those the bars of a muscle show. */
        const val WEEKS = 12
    }
}

/** The sets each muscle got since [start], and its share of the most trained one's. */
class MuscleHeat(val start: LocalDate?, private val sets: Map<MuscleGroup, MuscleSets>) {
    private val highest: Double = sets.values.maxOfOrNull { it.weighted } ?: 0.0

    fun sets(muscle: MuscleGroup): MuscleSets = sets[muscle] ?: MuscleSets()

    /** From 0 for none to 1 for the most: what the colour is made of. */
    fun share(muscle: MuscleGroup): Double = if (highest > 0) sets(muscle).weighted / highest else 0.0

    /** What the colours say, in words. The list beside the map has every number. */
    val summary: String
        get() {
            val most = MuscleGroup.entries.filter { QuartileLevel.of(sets(it).weighted, highest) == QuartileLevel.HIGHEST }
            val none = MuscleGroup.entries.filter { sets(it).isEmpty }
            if (most.isEmpty()) return "Nothing trained in this period."
            return listOf("Most trained" to most, "Not trained" to none).filter { it.second.isNotEmpty() }
                .joinToString(" ") { (title, muscles) -> "$title: ${muscles.joinToString { it.name }}." }
        }
}
