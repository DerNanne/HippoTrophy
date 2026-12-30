package io.github.dernanne.hippotrophy

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.compose.ui.test.waitUntilDoesNotExist
import androidx.core.content.edit
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.EditorOverrides
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.TemplateShelf
import io.github.dernanne.hippotrophy.training.TickOff
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.TrainingQuestion
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.addingSet
import io.github.dernanne.hippotrophy.training.seconds
import io.github.dernanne.hippotrophy.training.setsInOrder
import io.github.dernanne.hippotrophy.training.withSet
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.time.Instant
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** Clocks, workouts without ticks, one forgotten or taken up again, pounds and the order of things: through the screens, the database and an app that was killed. */
@OptIn(ExperimentalTestApi::class)
class SetClockScreenTest {
    @get:Rule val rule = createComposeRule()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val library = Library(
        Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
        Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    )
    private val settings = Settings(context.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
    private val store = context.getSharedPreferences("test-clock", Context.MODE_PRIVATE)

    /** How far ahead of the phone's clock the app's is. */
    @Volatile private var ahead = 0L
    private var process = CoroutineScope(Job() + Dispatchers.Main)

    private fun now(): Instant = Instant.now().plusSeconds(ahead)

    private fun launch(): Services {
        process = CoroutineScope(Job() + Dispatchers.Main)
        val training = Training(library, settings, store, {}, process, ::now).also { it.open() }
        return Services(library, settings, training, syncing(emptyDatabase(), process)).also { runBlocking { training.isRestored.first { it } } }
    }

    @Before fun prepare() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        store.edit(commit = true) { clear() }
        settings.change { EditorSettings() }
        settings.setWeightUnit(WeightUnit.Kilograms)
        runBlocking { library.syncCatalog() }
    }

    @After fun stop() {
        process.cancel()
        settings.setWeightUnit(WeightUnit.Kilograms)
        settings.change { EditorSettings() }
    }

    private fun <T> onMain(block: suspend () -> T): T = runBlocking { withContext(Dispatchers.Main) { block() } }

    private fun WorkoutWithEntries.with(name: String, sets: Int = 1): WorkoutWithEntries {
        val exercise = runBlocking { library.dao.exercises().first { it.name == name } }
        val added = adding(exercise, EffortScale.Off, History(emptyList()), withSet = true)
        val entry = added.sortedEntries.last()
        return (2..sets).fold(added) { workout, _ -> workout.addingSet(entry.id, SetSide.of(entry.sets.first().side), exercise) }
    }

    private fun Services.train(vararg exercises: String, sets: Int = 1): String = onMain {
        training.startEmpty().also { exercises.forEach { name -> training.update { it.with(name, sets) } } }
    }

    private fun Services.sets(): List<LoggedSet> = training.running.value!!.workout.setsInOrder.map { it.set }
    private fun stored(id: String): WorkoutWithEntries = runBlocking { library.dao.workout(id)!! }
    private fun LoggedSet.with(type: String, number: Double) = copy(values = values.map { if (it.type == type) it.copy(number = number) else it })
    private fun LoggedSet.number(type: String) = values.find { it.type == type }?.number

    private fun waitFor(text: String) = rule.waitUntilAtLeastOneExists(hasText(text), 5_000)

    private fun openEditor(services: Services) {
        rule.setContent { HippoTrophyRoot(services) }
        rule.waitUntilAtLeastOneExists(hasContentDescription("Back to Workout"), 5_000)
        rule.onNodeWithContentDescription("Back to Workout").performClick()
        waitFor("Finish")
    }

    @Test
    fun aClockGoesOnWhileTheAppIsGone() {
        val first = launch()
        first.train("Exercise Bike")
        openEditor(first)
        rule.onNodeWithContentDescription("Start Set 1").performClick()
        waitFor("Done")
        rule.onNodeWithContentDescription("Pause Clock").assertIsDisplayed()
        val clock = first.training.running.value!!.clock
        rule.waitUntil(5_000) { store.getString("runningWorkout", null)?.contains("\"clock\":{") == true }
        process.cancel()

        ahead = 600
        val second = launch()
        assertEquals("not a second is lost", clock, second.training.running.value!!.clock)
        val id = second.training.running.value!!.workout.workout.id
        onMain { second.training.finishClock() }
        val set = second.sets().single()
        assertTrue(set.done)
        assertTrue("${set.seconds}", set.seconds in 600..630)
        assertEquals(set.seconds, set.timing?.seconds)
        onMain { second.training.finish(OpenSets.Keep) }
        // To the second, as everything that is stored.
        assertEquals(set.copy(doneAt = set.doneAt?.truncatedTo(ChronoUnit.SECONDS)), stored(id).entries.single().sets.single())
    }

    @Test
    fun aClockIsPausedCancelledAndAskedAbout() {
        val services = launch()
        services.train("Exercise Bike")
        onMain { services.training.update { workout -> workout.withSet(workout.setsInOrder.single().set.id) { it.with("time", 600.0) } } }
        val before = services.sets().single()
        openEditor(services)
        rule.onNodeWithContentDescription("Start Set 1").performClick()
        rule.waitUntilAtLeastOneExists(hasText("of 10:00", substring = true), 5_000)
        rule.onNodeWithContentDescription("Pause Clock").performClick()
        waitFor("Paused")
        rule.onNodeWithContentDescription("Resume Clock").performClick()
        rule.onNodeWithText("Cancel").performClick()
        rule.waitUntilDoesNotExist(hasContentDescription("Pause Clock"), 5_000)
        assertEquals(before, services.sets().single())

        rule.onNodeWithContentDescription("Start Set 1").performClick()
        // As if it had been left alone.
        ahead = 16 * 60
        onMain { services.training.refresh() }
        waitFor("Exercise Bike: Still Going?")
        rule.onNodeWithText("Set Time…").performClick()
        waitFor("How Long Was It?")
        val field = rule.onNode(hasSetTextAction() and hasAnyAncestor(isDialog()))
        field.performTextReplacement("2000")
        rule.onNode(hasText("Done") and hasAnyAncestor(isDialog())).assertIsNotEnabled()
        field.performTextReplacement("0")
        rule.onNode(hasText("Done") and hasAnyAncestor(isDialog())).assertIsEnabled()
        rule.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        waitFor("Exercise Bike: Still Going?")
        rule.onNodeWithText("Done Now").performClick()
        rule.waitForIdle()
        assertTrue("${services.sets().single().seconds}", services.sets().single().seconds in 960..990)
        assertNull(services.training.question.value)
    }

    @Test
    fun aTickElsewhereAsksWhetherTheClockGoesOn() {
        val services = launch()
        services.train("Exercise Bike", "Back Squat")
        val (bike, squat) = services.sets().map { it.id }
        onMain {
            services.training.startClock(bike)
            services.training.tick(squat)
        }
        assertEquals(TrainingQuestion.StillGoing, runBlocking { services.training.question.first { it != null } })
        assertNull("the rest waits for the answer", services.training.running.value!!.rest)
        onMain { services.training.finishClock() }
        assertEquals(squat, services.training.running.value!!.rest?.setId)
        assertTrue(services.sets().all { it.done })
    }

    @Test
    fun withoutTicksEverySetWithAValueCounts() {
        settings.change { it.copy(tickOff = TickOff.Never) }
        val services = launch()
        val id = services.train("Back Squat", sets = 2)
        openEditor(services)
        assertFalse(rule.onAllNodes(hasContentDescription("Not Done", substring = true)).fetchSemanticsNodes().isNotEmpty())
        rule.onAllNodes(hasContentDescription("Reps"))[0].performTextReplacement("8")
        rule.onNodeWithText("Finish").performClick()
        waitFor("Start Workout")
        assertEquals("nothing is asked", listOf(true to 8.0), stored(id).entries.single().sets.map { it.done to it.number("reps") })
    }

    @Test
    fun aWorkoutHasSettingsOfItsOwnForAsLongAsItIsTrained() {
        val first = launch()
        first.train("Back Squat")
        onMain { first.training.update { workout -> workout.copy(entries = workout.entries.map { it.copy(notes = "Belt on") }) } }
        openEditor(first)
        rule.onNodeWithText("Belt on").assertIsDisplayed()
        rule.onNodeWithContentDescription("More").performClick()
        rule.onNodeWithText("Editor Settings").performClick()
        waitFor("Show Instructions and Notes")
        rule.onNodeWithText("Show Instructions and Notes").performClick()
        rule.onNodeWithText("Reset to Defaults").performScrollTo().assertIsDisplayed()
        rule.waitUntilDoesNotExist(hasText("Belt on"), 5_000)
        assertTrue("the settings stay", settings.editor.value.showTexts)
        rule.waitUntil(5_000) { store.getString("runningWorkout", null)?.contains("\"showTexts\":false") == true }
        process.cancel()

        val second = launch()
        assertEquals(EditorOverrides(showTexts = false), second.training.running.value!!.overrides)
        onMain {
            second.training.finish(OpenSets.Keep)
            second.training.startEmpty()
        }
        assertTrue("the next one starts with the settings", second.training.running.value!!.overrides.isEmpty)
    }

    @Test
    fun aForgottenWorkoutEndsWithItsLastSetAndIsTakenUpAgain() {
        val first = launch()
        val id = first.train("Back Squat", sets = 2)
        onMain { first.training.tick(first.sets().first().id) }
        rule.waitUntil(5_000) { store.contains("runningWorkout") && stored(id).entries.single().sets.any { it.done } }
        process.cancel()

        ahead = 2 * 3600 + 60
        val second = launch()
        rule.waitUntil(5_000) { second.training.running.value == null }
        val workout = stored(id)
        assertEquals(listOf(true, false), workout.entries.single().sortedSets.map { it.done })
        assertEquals(workout.entries.single().sets.firstNotNullOf { it.doneAt }, second.training.lastFinished.value!!.endedAt)
        assertTrue(workout.workout.durationSeconds!! < 60)

        rule.setContent { HippoTrophyRoot(second) }
        waitFor("Workout Finished")
        rule.onNodeWithText("Resume").performClick()
        waitFor("Finish")
        assertEquals(id, second.training.running.value!!.workout.workout.id)
        assertNull(second.training.lastFinished.value)
        onMain { second.training.finish(OpenSets.Keep) }
        assertTrue("the time between is no training", stored(id).workout.durationSeconds!! < 90)
        assertNotNull(second.training.lastFinished.value)
        waitFor("Start Workout")
        rule.waitUntilDoesNotExist(hasText("Workout Finished"), 5_000)
    }

    @Test
    fun anUntouchedWorkoutIsNeverEndedByItself() {
        val first = launch()
        val id = first.train("Back Squat")
        rule.waitUntil(5_000) { store.contains("runningWorkout") }
        process.cancel()
        ahead = 9 * 3600
        val second = launch()
        rule.waitForIdle()
        assertEquals(id, second.training.running.value!!.workout.workout.id)
    }

    @Test
    fun aWorkoutInPoundsIsStoredInKilogramsAndComesBackAsItWas() {
        settings.setWeightUnit(WeightUnit.Pounds)
        val services = launch()
        val id = services.train("Back Squat")
        openEditor(services)
        rule.onNodeWithContentDescription("Weight").performTextReplacement("225")
        rule.onNodeWithContentDescription("Reps").performTextReplacement("5")
        rule.onNodeWithContentDescription("Not Done, Set 1").performClick()
        waitFor("Skip")
        rule.onNodeWithText("Finish").performClick()
        waitFor("Start Workout")
        val weight = stored(id).entries.single().sets.single().number("weight")!!
        assertEquals(102.058, weight, 0.001)
        runBlocking {
            val backup = library.export()
            val there = Library(
                Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
                Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
            ).also { it.syncCatalog() }
            there.import(backup, there.plan(backup), ImportDecisions(), ImportSelection(), Instant.now())
            assertEquals(stored(id).entries.single().sets.map { it.values }, there.dao.workouts().single().entries.single().sets.map { it.values })
        }
        rule.waitUntilAtLeastOneExists(hasText("225 lb") or hasText("Workout"), 5_000)
        rule.onNodeWithText("Workout").performClick()
        waitFor("225 lb × 5")
    }

    @Test
    fun setsAndExercisesAreDraggedIntoAnotherOrderAndMovedWithoutDragging() {
        val services = launch()
        services.train("Back Squat", "Exercise Bike", sets = 1)
        onMain { services.training.update { it.addingSet(it.sortedEntries.first().id, SetSide.Both, null) } }
        val sets = services.sets().take(2).map { it.id }
        fun names() = services.training.running.value!!.workout.sortedEntries.map { it.name }
        openEditor(services)
        rule.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Reorder"))
        rule.onNodeWithText("Reorder").performClick()
        waitFor("Reorder Exercises")
        rule.onNodeWithContentDescription("Drag Back Squat", useUnmergedTree = true).performTouchInput {
            down(center)
            repeat(10) { moveBy(Offset(0f, 70f * density / 10)) }
            up()
        }
        rule.waitUntil(5_000) { names() == listOf("Exercise Bike", "Back Squat") }
        val actions = rule.onNode(hasText("Back Squat")).fetchSemanticsNode().config[SemanticsActions.CustomActions]
        assertEquals("the last one only goes up", listOf("Move Up"), actions.map { it.label })
        rule.runOnUiThread { actions.single().action() }
        rule.waitForIdle()
        assertEquals(listOf("Back Squat", "Exercise Bike"), names())
        rule.onNodeWithText("Done").performClick()

        rule.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("Back Squat"))
        rule.onNodeWithText("Back Squat").performClick()
        rule.onNodeWithText("Reorder Sets…").performScrollTo().performClick()
        waitFor("Set 2")
        rule.runOnUiThread { rule.onNode(hasText("Set 2")).fetchSemanticsNode().config[SemanticsActions.CustomActions].single().action() }
        rule.waitForIdle()
        assertEquals(sets.reversed(), services.sets().take(2).map { it.id })
        assertEquals(listOf(1, 2), services.sets().take(2).map { it.number })
    }

    @Test
    fun aTemplateIsHeldAndDragged() {
        fun template(name: String) = WorkoutWithEntries(Workout(name = name, date = Instant.now(), notes = "", isTemplate = true), emptyList())
        runBlocking { for (name in listOf("Pull", "Legs")) library.addTemplate(template(name)) }
        fun shelf() = runBlocking { TemplateShelf(library.dao.templates()).templates.map { it.name } }
        assertEquals(listOf("Legs", "Pull"), shelf())
        val services = launch()
        rule.setContent { HippoTrophyRoot(services) }
        waitFor("Legs")
        rule.onNodeWithText("Legs").performTouchInput {
            down(center)
            advanceEventTime(1_000)
            repeat(10) { moveBy(Offset(140f * density / 10, 0f)) }
            up()
        }
        rule.waitUntil(5_000) { shelf() == listOf("Pull", "Legs") }
        assertFalse("a drag opens nothing", rule.onAllNodes(hasText("Edit")).fetchSemanticsNodes().isNotEmpty())
    }
}
