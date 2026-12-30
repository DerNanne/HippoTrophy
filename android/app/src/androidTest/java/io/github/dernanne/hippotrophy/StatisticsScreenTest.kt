package io.github.dernanne.hippotrophy

import android.content.Context
import android.os.Bundle
import android.util.Log
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.compose.ui.test.waitUntilDoesNotExist
import androidx.core.content.edit
import androidx.room.withTransaction
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.LibraryStore
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.data.Trained
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.statistics.Activity
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import io.github.dernanne.hippotrophy.statistics.ExerciseProgress
import io.github.dernanne.hippotrophy.statistics.HeatMapPeriod
import io.github.dernanne.hippotrophy.statistics.MuscleHistory
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import io.github.dernanne.hippotrophy.statistics.manyWorkouts
import io.github.dernanne.hippotrophy.statistics.workout
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** The graphs and the heat map, through the screens and the database. What they count is `ExpectedStatisticsTest`'s to check. */
@OptIn(ExperimentalTestApi::class)
class StatisticsScreenTest {
    @get:Rule val rule = createComposeRule()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val database: LibraryDatabase = emptyDatabase()
    private val library = Library(database, Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving)
    private val process = CoroutineScope(Job() + Dispatchers.Main)
    private val store = context.getSharedPreferences("test-statistics", Context.MODE_PRIVATE)
    private val today: LocalDate = LocalDate.now()
    private val zone: ZoneId = ZoneId.systemDefault()

    @Before fun prepare() {
        store.edit(commit = true) { clear() }
        runBlocking { library.syncCatalog() }
    }

    @After fun stop() = process.cancel()

    private fun launch(): Services {
        val settings = Settings(store)
        val training = Training(library, settings, context.getSharedPreferences("test-statistics-training", Context.MODE_PRIVATE).apply { edit(commit = true) { clear() } }, {}, process).also { it.open() }
        val services = Services(library, settings, training, syncing(emptyDatabase(), process))
        runBlocking { training.isRestored.first { it } }
        rule.setContent { HippoTrophyRoot(services) }
        return services
    }

    /** [sets] of squats, [ago] days ago. */
    private fun squats(ago: Long, sets: Int, kg: Double) = runBlocking {
        val exercise = library.dao.exercises().first { it.name == "Back Squat" }
        library.save(workout(today.minusDays(ago).atTime(LocalTime.NOON).atZone(zone).toInstant(), exercise to sets, kg = kg))
    }

    private fun wait(text: String) = rule.waitUntilAtLeastOneExists(hasText(text), 5_000)
    private fun waitFor(what: SemanticsMatcher) = rule.waitUntilAtLeastOneExists(what, 5_000)

    private val SemanticsNodeInteraction.state: String? get() = fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription)

    /** As TalkBack does it. */
    private fun SemanticsNodeInteraction.step(by: Int) {
        val at = fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current
        performSemanticsAction(SemanticsActions.SetProgress) { it(at + by) }
        rule.waitForIdle()
    }

    @Test
    fun theActivityGraphIsThereWithoutWorkoutsAndTurnedOffInTheSettings() {
        val services = launch()
        waitFor(hasStateDescription("nothing logged"))
        services.settings.statistics.change { it.copy(showsActivity = false) }
        rule.waitUntilDoesNotExist(hasContentDescription("Show All Years"), 5_000)
    }

    @Test
    fun theActivityGraphIsReadOutDayByDayAndLeadsToItsWorkout() {
        squats(ago = 2, sets = 3, kg = 60.0)
        launch()
        val name = "Strength, last 12 months"
        waitFor(hasContentDescription(name) and hasStateDescription("3 sets on 1 day"))
        rule.onNodeWithContentDescription(name).step(-1)
        assertTrue(rule.onNodeWithContentDescription(name).state!!.endsWith(", 3 sets"))
        rule.onNodeWithContentDescription(name).step(1)
        assertEquals("3 sets on 1 day", rule.onNodeWithContentDescription(name).state)

        rule.onAllNodesWithContentDescription("Show All Years").onFirst().performClick()
        val day = today.minusDays(2)
        waitFor(hasContentDescription("Strength, ${day.year}"))
        rule.onNodeWithContentDescription("Strength, ${day.year}").step(-1)
        waitFor(hasText("1 exercise • 3 sets", substring = true))
        rule.onNodeWithText("1 exercise • 3 sets", substring = true).performClick()
        wait("Train Again")
    }

    @Test
    fun graphsAreAddedMovedAndRemoved() {
        val services = launch()
        fun menu(item: String) {
            // The card turned to; its neighbours are there too.
            val menus = rule.onAllNodesWithContentDescription("Activity Graphs")
            menus[menus.fetchSemanticsNodes().indices.first { menus[it].isDisplayed() }].performClick()
            wait(item)
            rule.onNodeWithText(item).performClick()
            rule.waitForIdle()
        }
        fun shown() = services.settings.statistics.choices.value.graphs.categories.map { it.title }
        waitFor(hasContentDescription("Activity Graphs"))
        menu("Move Right")
        assertEquals(listOf("Cardio", "Strength"), shown())
        menu("Add Graph…")
        rule.onNodeWithText("Mobility").performClick()
        rule.waitUntil(5_000) { shown().size == 3 }
        assertEquals("Mobility", shown()[2])
    }

    @Test
    fun theHeatMapCountsAPeriodAndLeadsToAMusclesWeeks() {
        squats(ago = 1, sets = 3, kg = 60.0)
        squats(ago = 100, sets = 4, kg = 50.0)
        launch()
        waitFor(hasText("Statistics"))
        rule.onNodeWithText("Statistics").performClick()
        val map = hasContentDescription("Muscle heat map")
        waitFor(map)
        wait("Last Month · Strength")
        assertTrue(rule.onNode(map).state!!.startsWith("Most trained: "))
        val list = rule.onNode(hasScrollToNodeAction())
        list.performScrollToNode(hasText("Quads"))
        rule.onNode(hasText("Quads") and hasContentDescription("3 sets")).assertExists()
        list.performScrollToNode(hasContentDescription("All Time"))
        rule.onNodeWithContentDescription("All Time").performClick()
        wait("All Time · Strength")
        list.performScrollToNode(hasText("Quads"))
        rule.onNode(hasText("Quads") and hasContentDescription("7 sets")).performClick()

        waitFor(hasContentDescription("Sets per week"))
        rule.onAllNodesWithText("Back Squat").assertCountEquals(2)
        rule.onAllNodesWithText("Back Squat")[0].performClick()
        val graph = hasContentDescription("Progress, Est. 1RM")
        waitFor(graph)
        assertTrue(rule.onNode(graph).state!!.contains("60 kg × "))
        rule.onNode(graph).step(-1)
        assertTrue(rule.onNode(graph).state!!.contains("50 kg × "))
        rule.onNodeWithText("Est. 1RM", substring = true).performClick()
        rule.onNodeWithText("Most Reps").performClick()
        waitFor(hasContentDescription("Progress, Most Reps"))
    }

    @Test
    fun aMuscleNeverTrainedSaysSo() {
        launch()
        waitFor(hasText("Statistics"))
        rule.onNodeWithText("Statistics").performClick()
        waitFor(hasStateDescription("Nothing trained in this period."))
        rule.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Calves"))
        rule.onNodeWithText("Calves").performClick()
        waitFor(hasText("No History Yet", substring = true))
    }

    @Test
    fun theChoicesOutliveTheApp() {
        Settings(store).statistics.change { it.copy(showsLegend = true, figure = BodyFigure.Female, period = HeatMapPeriod.SixMonths) }
        val again = Settings(store).statistics.choices.value
        assertEquals(Triple(true, BodyFigure.Female, HeatMapPeriod.SixMonths), Triple(again.showsLegend, again.figure, again.period))
    }

    /** Fills the app itself, to see how it starts and scrolls; `android/README.md` has the commands. Run by hand: it replaces nothing, but adds a thousand workouts. */
    @Test
    fun fillTheApp() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("fillApp") != null)
        val app = LibraryStore.open(context)
        val catalog = Library(app, Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving)
        runBlocking {
            catalog.syncCatalog()
            app.putAll(manyWorkouts(1_000, catalog.dao.exercises(), today, zone))
        }
        app.close()
    }

    /** What a thousand workouts take to read and to count, away from the main thread. The limits are far above it: they are for something that grows with the square. */
    @Test
    fun aThousandWorkoutsAreCountedInTime() {
        runBlocking { database.putAll(manyWorkouts(1_000, library.dao.exercises(), today, zone)) }
        val clock = StatisticsClock(today, zone, DayOfWeek.MONDAY)
        val times = linkedMapOf<String, List<Long>>()
        fun <T> timed(name: String, work: () -> T): T {
            var result: T? = null
            times[name] = (1..5).map { System.nanoTime().let { start -> result = work(); (System.nanoTime() - start) / 1_000_000 } }
            return result!!
        }
        val all = timed("read") { runBlocking { Trained(library.dao.workouts(), library.dao.exercises()) } }
        assertEquals(1_000, all.workouts.size)
        timed("activity") { Activity(all.workouts, all.exercises, clock).let { activity -> CategoryFilter.all.map { activity.grid(it) { "" } } } }
        timed("years") { Activity(all.workouts, all.exercises, clock).years(CategoryFilter.all.first()) { "" }.years }
        timed("heat") { MuscleHistory(all.workouts, all.exercises, clock).let { history -> HeatMapPeriod.entries.map(history::heat) to MuscleGroup.entries.map(history::lastTrained) } }
        val exercise = all.workouts.first().entries.first()
        timed("progress") { ExerciseProgress(runBlocking { library.history(null) }.of(ExerciseIdentity.of(exercise.name, exercise.catalogKey))).metrics }
        val text = times.entries.joinToString("\n") { (name, each) -> "$name: ${each.joinToString()} ms" }
        Log.i("Statistics", text)
        InstrumentationRegistry.getInstrumentation().sendStatus(0, Bundle().apply { putString("times", text) })
        (times - "read").forEach { (name, each) -> assertTrue("$name took ${each.min()} ms", each.min() < 3_000) }
    }
}

suspend fun LibraryDatabase.putAll(workouts: List<WorkoutWithEntries>) = withTransaction {
    library().putWorkouts(workouts.map { it.workout })
    library().putEntries(workouts.flatMap { it.entries })
}
