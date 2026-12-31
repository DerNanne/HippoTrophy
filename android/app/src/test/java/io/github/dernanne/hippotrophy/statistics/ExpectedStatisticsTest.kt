package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.catalog
import io.github.dernanne.hippotrophy.catalogExercises
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.repository
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.identity
import io.github.dernanne.hippotrophy.training.personalRecords
import java.time.DayOfWeek
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The statistics of the iOS app's coverage backup, against all of
 * `export/coverage-expected.json`. A part of the file, or a key in one, that
 * nothing here reads makes a test red.
 */
class ExpectedStatisticsTest {
    @Serializable private data class Day(val day: String, val sets: Int)
    @Serializable private data class Trained(val id: String, val name: String, val day: String, val setCount: Int)
    @Serializable private data class Heat(val period: String, val categories: String, val start: String? = null, val muscles: List<Count>)
    @Serializable private data class Count(val group: String, val main: Int, val secondary: Int, val share: Double)
    @Serializable private data class Progress(val identity: String, val metrics: List<String>, val points: List<Series>, val records: List<Record>)
    @Serializable private data class Series(val metric: String, val points: List<Point>)
    @Serializable private data class Point(val date: String, val line: String, val mode: String, val value: Double, val setCount: Int)
    @Serializable private data class Record(val date: String, val mode: String, val side: String, val weightKg: Double, val reps: Int)

    private val file: JsonObject = Json.parseToJsonElement(repository.resolve("export/coverage-expected.json").readText()).jsonObject

    private fun text(part: String): String = file.getValue(part).jsonPrimitive.content

    private val clock = ZoneId.of(text("timeZone")).let { zone ->
        StatisticsClock(Instant.parse(text("now")).atZone(zone).toLocalDate(), zone, DayOfWeek.valueOf(text("firstWeekday").uppercase()))
    }

    private val backup = BackupCoding.read(repository.resolve("export/${text("source")}").readText())
    private val imported = BackupImporter(
        ImportState(catalogExercises, emptyList(), emptyList(), emptySet(), emptySet()), catalog.byKey.keys,
        ImportPlan.of(backup, catalogExercises, emptySet(), emptySet(), catalog.byKey.keys),
    ).run()
    private val exercises = (catalogExercises + imported.exercises).associateBy { it.id }.values.toList()
    private val workouts = imported.workouts.filter { !it.workout.isTemplate }.sortedBy { it.workout.date }

    /** What each part is compared with. The first four say how to count, and are read above. */
    private val parts: Map<String, (JsonElement) -> Unit> = mapOf(
        "source" to {}, "now" to {}, "timeZone" to {}, "firstWeekday" to {},
        "workouts" to ::checkWorkouts, "activity" to ::checkActivity, "heat" to ::checkHeat, "progress" to ::checkProgress,
    )

    @Test
    fun everyPartOfTheFileIsWhatTheAppCounts() {
        assertEquals(parts.keys, file.keys)
        parts.forEach { (part, check) -> check(file.getValue(part)) }
    }

    private fun checkWorkouts(expected: JsonElement) = assertEquals(
        Json.decodeFromJsonElement<List<Trained>>(expected).toSet(),
        workouts.map { Trained(it.workout.id, it.workout.name, "${clock.day(it.workout.date)}", it.setCount) }.toSet(),
    )

    private fun checkActivity(expected: JsonElement) {
        val days = Json.decodeFromJsonElement<List<Day>>(expected)
        val tally = ActivityTally(workouts.map { clock.day(it.workout.date) to it.setCount }, clock.today)
        // In the small graph and in the years: the same days, and no others.
        val years = ActivityYears(tally, clock.day(workouts.first().workout.date), clock) { "" }.years
        assertEquals(days, years.reversed().flatMap { it.trainedDays }.map { Day("${it.date}", it.sets) })
        val grid = ActivityGrid(tally, ActivityGrid.WEEKS, clock) { "" }
        val shown = days.filter { it.day >= "${grid.weeks.first().start}" }
        assertTrue(shown.size in 5..<days.size)
        assertEquals(shown, grid.trainedDays.map { Day("${it.date}", it.sets) })
        // The graphs of the categories share the same sets among them.
        val activity = Activity(workouts, exercises, clock)
        val byDay = io.github.dernanne.hippotrophy.exercises.CategoryFilter.all.flatMap(activity::of).groupBy { it.day }.mapValues { (_, counted) -> counted.sumOf { it.sets } }
        assertEquals(days.filter { it.sets > 0 }.associate { it.day to it.sets }, byDay.filterValues { it > 0 }.mapKeys { "${it.key}" })
    }

    private fun checkHeat(expected: JsonElement) {
        val maps = Json.decodeFromJsonElement<List<Heat>>(expected)
        assertEquals(HeatMapPeriod.entries.size * 2, maps.size)
        val histories = mapOf("all" to null, "standard" to CountedCategories.standard).mapValues { MuscleHistory(workouts, exercises, clock, it.value) }
        for (map in maps) {
            val period = HeatMapPeriod.entries.single { it.name.equals(map.period, ignoreCase = true) }
            val heat = histories.getValue(map.categories).heat(period)
            assertEquals("${map.categories} ${map.period}", map.start, heat.start?.atStartOfDay(clock.zone)?.toInstant()?.toString())
            assertEquals(
                "${map.categories} ${map.period}", map.muscles,
                MuscleGroup.entries.map { Count(it.raw, heat.sets(it).main, heat.sets(it).secondary, heat.share(it)) },
            )
        }
    }

    private fun checkProgress(expected: JsonElement) {
        val exercises = Json.decodeFromJsonElement<List<Progress>>(expected)
        val history = History(workouts)
        val withHistory = workouts.flatMap { it.entries }.filter { it.belongsInHistory }.map { it.identity }.toSet()
        assertEquals(withHistory.map { it.text }.sorted(), exercises.map { it.identity }.sorted())
        for (identity in withHistory) {
            val logged = history.of(identity)
            val progress = ExerciseProgress(logged)
            val points = progress.metrics.map { metric ->
                Series(metric.raw, progress.points(metric).map { Point("${it.date}", it.line.raw, it.mode.raw, it.value, it.setCount) })
            }
            val records = logged.personalRecords().map { Record("${it.date}", it.mode.raw, it.side.raw, it.weightKg, it.reps) }
            assertEquals(exercises.single { it.identity == identity.text }, Progress(identity.text, progress.metrics.map { it.raw }, points, records))
        }
    }

    private val ExerciseIdentity.text: String
        get() = when (this) {
            is ExerciseIdentity.Catalog -> "catalog:$key"
            is ExerciseIdentity.Own -> "own:$nameKey"
        }
}
