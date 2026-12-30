package io.github.dernanne.hippotrophy

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.RestTimer
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.addingSet
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

@OptIn(ExperimentalTestApi::class)
class TrainingTest {
    @get:Rule val rule = createComposeRule()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val library = Library(
        Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
        Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    )
    private val settings = Settings(context.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
    private val store = context.getSharedPreferences("test-training", Context.MODE_PRIVATE)
    private var shownRest: RestTimer? = null
    private var time: Instant = Instant.now()
    private var process = CoroutineScope(Job() + Dispatchers.Main)

    private fun launch(now: () -> Instant = Instant::now): Services {
        process = CoroutineScope(Job() + Dispatchers.Main)
        val training = Training(library, settings, store, { shownRest = it }, process, now).also { it.open() }
        return Services(library, settings, training, syncing(emptyDatabase(), process)).also { runBlocking { training.isRestored.first { it } } }
    }

    @Before fun prepare() {
        // Or the system's question would cover the screen with the first rest.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        store.edit().clear().commit()
        settings.change { EditorSettings() }
        runBlocking { library.syncCatalog() }
    }

    @After fun stop() = process.cancel()

    private fun stored(): WorkoutWithEntries = runBlocking { library.dao.workout(library.dao.workoutIds(templates = false).single())!! }

    private fun addExercise(name: String) {
        rule.onNodeWithText("Add Exercise").performClick()
        rule.onNodeWithText("Search").performTextInput(name)
        rule.waitUntilAtLeastOneExists(hasText(name) and !hasText("Search"), 5_000)
        rule.onNodeWithText("Add Exercise").assertIsDisplayed()
        rule.onNode(hasText(name) and hasClickAction() and !hasSetTextAction()).performClick()
    }

    @Test
    fun aWorkoutIsLoggedAndTheNextOneShowsIt() {
        val services = launch()
        rule.setContent { HippoTrophyRoot(services) }
        rule.waitUntilAtLeastOneExists(hasText("Start Workout"), 5_000)
        rule.onNodeWithText("Start Workout").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Add Exercise"), 5_000)
        addExercise("Back Squat")
        rule.onNodeWithText("Add Set").performClick()
        rule.onNodeWithContentDescription("Weight").performTextReplacement("82,5")
        rule.onNodeWithContentDescription("Weight").performImeAction()
        rule.onNodeWithContentDescription("Reps").performTextReplacement("8")
        // The last field's Next ticks the set off, and the rest begins.
        rule.onNodeWithContentDescription("Reps").performImeAction()
        rule.waitUntilAtLeastOneExists(hasText("Skip"), 5_000)
        rule.onNodeWithContentDescription("Done, Set 1").assertIsDisplayed()
        rule.runOnIdle { assertEquals(120_000L, shownRest?.durationMillis) }
        rule.onNodeWithText("Rate").performClick()
        rule.onNodeWithText("Hard").performClick()
        rule.onNodeWithText("Skip").performClick()
        rule.runOnIdle { assertNull(shownRest) }
        rule.onNodeWithText("Finish").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Start Workout"), 5_000)

        val set = stored().entries.single().sets.single()
        assertEquals(listOf(82.5, 8.0), set.values.map { it.number })
        assertEquals(2.0, set.effort)
        assertNotNull(set.doneAt)
        assertNotNull(stored().workout.durationSeconds)

        rule.onNodeWithText("Start Workout").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Add Exercise"), 5_000)
        addExercise("Back Squat")
        rule.onNodeWithText("82.5 kg × 8", substring = true).assertTextContains("today", substring = true)
    }

    @Test
    fun aWorkoutLeftRunningGoesOnAfterTheAppWasKilled() = runBlocking {
        val first = launch { time }
        val exercise = library.dao.exercises().first { it.name == "Back Squat" }
        lateinit var setId: String
        withContext(Dispatchers.Main) {
            first.training.startEmpty()
            first.training.update { it.addingBoth(exercise) }
            setId = first.training.running.value!!.workout.entries.single().sets.minBy { it.number }.id
            first.training.tick(setId)
        }
        // Written in the background: at first there may be nothing yet.
        rule.waitUntil(5_000) {
            val written = runBlocking { library.dao.workouts() }.singleOrNull()
            written?.entries?.singleOrNull()?.sets?.count { it.done } == 1 && store.contains("runningWorkout")
        }
        val rest = first.training.running.value!!.rest!!
        process.cancel()

        time = time.plusSeconds(60)
        val second = launch { time }
        val running = second.training.running.value!!
        assertEquals(rest, running.rest)
        assertEquals(60, running.rest!!.shownSeconds(time))
        assertEquals(first.training.running.value!!.workout.setsById(), running.workout.setsById())
        withContext(Dispatchers.Main) { second.training.finish(OpenSets.Remove) }
        assertEquals(60, stored().workout.durationSeconds)
        assertEquals(listOf(setId), stored().entries.single().sets.map { it.id })
        rule.waitUntil(5_000) { !store.contains("runningWorkout") }
        assertNull(launch().training.running.value)
    }

    @Test
    fun aFinishedWorkoutIsEditedAndKeptOnlyWithSave() {
        val services = launch()
        runBlocking {
            val exercise = library.dao.exercises().first { it.name == "Back Squat" }
            withContext(Dispatchers.Main) {
                services.training.startEmpty()
                services.training.update { it.addingBoth(exercise).copy(workout = it.workout.copy(name = "Legs")) }
                services.training.finish(OpenSets.MarkDone)
            }
        }
        val before = stored()
        rule.setContent { HippoTrophyRoot(services) }
        fun edit(reps: String) {
            rule.waitUntilAtLeastOneExists(hasText("Edit"), 5_000)
            rule.onNodeWithText("Edit").performClick()
            rule.waitUntilAtLeastOneExists(hasText("Save"), 5_000)
            rule.onAllNodesWithContentDescription("Reps")[0].performTextReplacement(reps)
        }
        rule.waitUntilAtLeastOneExists(hasText("Legs"), 5_000)
        rule.onNodeWithText("Legs").performClick()
        edit("5")
        rule.onNodeWithContentDescription("Back").performClick()
        rule.onNodeWithText("Discard Changes?").assertIsDisplayed()
        rule.onNodeWithText("Discard").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Edit"), 5_000)
        assertEquals(before, stored())
        edit("6")
        rule.onNodeWithText("Save").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Train Again"), 5_000)
        assertEquals(listOf(6.0, null), stored().entries.single().sortedSets.map { it.values.last().number })
        assertEquals(before.workout, stored().workout)
    }

    @Test
    fun aDiscardedWorkoutIsGoneForGood() = runBlocking {
        val training = launch().training
        withContext(Dispatchers.Main) {
            training.startEmpty()
            repeat(20) { training.update { it.copy(workout = it.workout.copy(name = it.workout.name + "x")) } }
            training.discard()
        }
        rule.waitUntil(5_000) { !store.contains("runningWorkout") }
        assertTrue(library.dao.workoutIds(templates = false).isEmpty())
    }
}

/** With an exercise and two sets of it. */
private fun WorkoutWithEntries.addingBoth(exercise: Exercise): WorkoutWithEntries {
    val added = adding(exercise, EffortScale.Levels, History(emptyList()), withSet = true)
    return added.addingSet(added.entries.single().id, SetSide.Both, exercise)
}

private fun WorkoutWithEntries.setsById() = entries.flatMap { it.sets }.associate { it.id to it.done }
