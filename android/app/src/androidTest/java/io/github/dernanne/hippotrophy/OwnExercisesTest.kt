package io.github.dernanne.hippotrophy

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.compose.ui.test.waitUntilDoesNotExist
import androidx.core.content.edit
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.withSet
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** The user's own exercises: made, changed, merged and reviewed through the screens, down to the workouts. */
@OptIn(ExperimentalTestApi::class)
class OwnExercisesTest {
    @get:Rule val rule = createComposeRule()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val library = Library(
        Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
        Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    )
    private val settings = Settings(context.getSharedPreferences("test-own-settings", Context.MODE_PRIVATE))
    private val store = context.getSharedPreferences("test-own", Context.MODE_PRIVATE)
    private var process = CoroutineScope(Job() + Dispatchers.Main)
    private lateinit var services: Services

    private val laps = Field("f_00000001", "Laps", "number")
    private val shoes = Field("f_00000002", "Shoes", "text")

    @Before fun prepare() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        store.edit(commit = true) { clear() }
        settings.keptOwnExercises.value.forEach(settings::askAgain)
        settings.pickerMuscle = null
        settings.change { EditorSettings() }
        runBlocking { library.syncCatalog() }
        val training = Training(library, settings, store, {}, process).also { it.open() }
        services = Services(library, settings, training, syncing(emptyDatabase(), process))
        runBlocking { training.isRestored.first { it } }
    }

    @After fun stop() = process.cancel()

    private fun own(name: String, vararg fields: Field, tracksSets: Boolean = false) = Exercise(
        name = name, orderIndex = 500, category = "Cardio", muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = tracksSets, sides = ExerciseSides.Both,
        offersAssistance = false, fields = fields.toList(),
    ).also { runBlocking { library.dao.putExercises(listOf(it)) } }

    /** Left running, with one set of [exercise]. */
    private fun train(exercise: Exercise, values: List<LoggedValue>): String {
        val training = services.training
        return runBlocking(Dispatchers.Main) {
            training.startEmpty().also {
                training.update { workout ->
                    val added = workout.adding(exercise, EditorSettings().effortScale, History(emptyList()), withSet = true)
                    added.withSet(added.entries.last().sets.single().id) { it.copy(done = true, values = values) }
                }
            }
        }
    }

    private fun stored(id: String): WorkoutWithEntries = runBlocking { library.dao.workout(id)!! }
    private fun exercises() = runBlocking { library.dao.exercises() }
    private fun wait(text: String) = rule.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun click(text: String) = rule.onNodeWithText(text).performScrollTo().performClick()
    private fun inDialog(text: String) = rule.onNode(hasText(text) and hasAnyAncestor(isDialog()))

    private fun openExercises() {
        rule.setContent { HippoTrophyRoot(services) }
        wait("Exercises")
        rule.onNodeWithText("Exercises").performClick()
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)
    }

    private fun openMenu() {
        rule.waitUntilAtLeastOneExists(hasContentDescription("More", substring = true), 10_000)
        rule.onNodeWithContentDescription("More", substring = true).performClick()
    }

    @Test
    fun anExerciseIsMadeInTheWorkoutThatNeedsIt() {
        rule.setContent { HippoTrophyRoot(services) }
        wait("Start Workout")
        rule.onNodeWithText("Start Workout").performClick()
        wait("Add Exercise")
        rule.onNodeWithText("Add Exercise").performClick()
        wait("New Exercise")
        rule.onNodeWithText("New Exercise").performClick()
        wait("What do you log?")
        rule.onNodeWithText("Save").assertIsNotEnabled()
        rule.onNode(hasText("Name") and hasSetTextAction()).performTextInput("Otter Swim")
        click("Custom")
        click("Add Field")
        rule.onNodeWithText("Number").performClick()
        rule.onNodeWithText("Save").assertIsNotEnabled()
        rule.onNode(hasText("Field Title") and hasSetTextAction()).performScrollTo().performTextInput("Laps")
        click("No sets")
        rule.onNodeWithText("Save").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Otter Swim"), 5_000)

        val made = exercises().single { it.catalogKey == null }
        assertEquals("Otter Swim" to listOf("Laps" to "number"), made.name to made.fields.map { it.label to it.type })
        assertTrue(!made.tracksSets && made.category == "" && made.fields.single().key.startsWith("f_"))
        assertEquals(made.id, services.training.running.value!!.workout.entries.single().exerciseId)
    }

    @Test
    fun aRemovedFieldSaysWhatGoesAndReachesTheRunningWorkout() {
        val swim = own("Otter Swim", laps, shoes)
        val id = train(swim, listOf(LoggedValue(laps.key, "Laps", "number", number = 12.0), LoggedValue(shoes.key, "Shoes", "text", text = "red")))
        openExercises()
        rule.onNodeWithText("My Exercises").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Otter Swim"), 5_000)
        rule.onNodeWithText("Otter Swim").performClick()
        wait("Edit Exercise")
        rule.onNodeWithContentDescription("Remove Shoes").performScrollTo().performClick()
        rule.onNodeWithText("Will be deleted, and with it 1 logged value in 1 workout.").assertIsDisplayed()
        rule.onNode(hasText("Laps") and hasSetTextAction()).performScrollTo().performTextReplacement("Lengths")
        rule.onNodeWithText("Save").performClick()
        inDialog("Shoes: Will be deleted, and with it 1 logged value in 1 workout.").assertIsDisplayed()
        inDialog("Cancel").performClick()
        assertEquals(swim, exercises().single { it.catalogKey == null })
        rule.onNodeWithText("Save").performClick()
        inDialog("Apply").performClick()
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)

        val expected = listOf(LoggedValue(laps.key, "Lengths", "number", number = 12.0))
        assertEquals(expected, services.training.running.value!!.workout.entries.single().sets.single().values)
        // And the workout goes on from there.
        rule.runOnUiThread { services.training.update { it.copy(workout = it.workout.copy(name = "Pool")) } }
        rule.waitUntil(5_000) { stored(id).workout.name == "Pool" }
        assertEquals(expected, stored(id).entries.single().sets.single().values)
    }

    @Test
    fun twoExercisesAreMergedFieldByField() {
        val swim = own("Otter Swim", laps, shoes)
        val dive = own("Heron Dive", Field("f_00000003", "Rounds", "number"))
        val id = train(swim, listOf(LoggedValue(laps.key, "Laps", "number", number = 12.0), LoggedValue(shoes.key, "Shoes", "text", text = "red")))
        openExercises()
        openMenu()
        rule.onNodeWithText("Merge Two Exercises…").performClick()
        rule.onNodeWithText("Choose an Exercise of Your Own").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Otter Swim"), 5_000)
        rule.onNodeWithText("Otter Swim").performClick()
        rule.onNodeWithText("Choose an Exercise").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Search"), 5_000)
        rule.onNodeWithText("Search").performTextInput("Heron")
        rule.waitUntilAtLeastOneExists(hasText("Heron Dive"), 5_000)
        rule.onNodeWithText("Heron Dive").performClick()
        wait("Laps · Number")
        // Both come along as new ones, until the user says that two are the same.
        rule.onAllNodes(hasText("New field on \"Heron Dive\""))[0].performScrollTo().performClick()
        rule.onNodeWithText("Same as \"Rounds\"").performClick()
        rule.onNode(hasText("Merge") and hasClickAction()).performClick()
        wait("Merge \"Otter Swim\" into \"Heron Dive\"?")
        rule.onNodeWithText("The 1 workout logged with it moves over", substring = true).assertIsDisplayed()
        inDialog("Merge").performClick()
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)

        val merged = exercises().single { it.catalogKey == null }
        assertEquals(dive.id to listOf("Rounds", "Shoes"), merged.id to merged.fields.map { it.label })
        val entry = services.training.running.value!!.workout.entries.single()
        assertEquals(dive.id to listOf(12.0, null), entry.exerciseId to entry.sets.single().values.map { it.number })
        assertEquals("red", entry.sets.single().values.last().text)
        assertEquals(entry, stored(id).entries.single())
    }

    @Test
    fun theReviewMovesOneToTheCatalogAndKeepsAnother() {
        val squat = own("Fox Squat", *Exercise.standardFields.toTypedArray(), tracksSets = true)
        val press = own("Heron Press", *Exercise.standardFields.toTypedArray(), tracksSets = true)
        val id = train(squat, listOf(LoggedValue("weight", "Weight", "weight", number = 80.0), LoggedValue("reps", "Reps", "reps", number = 5.0)))
        openExercises()
        rule.waitUntilAtLeastOneExists(hasContentDescription("More, exercises to review"), 10_000)
        openMenu()
        rule.onNodeWithText("2 of your exercises may be in the catalog.").assertIsDisplayed()
        rule.onNodeWithText("Review My Exercises…").performClick()
        wait("Might Be in the Catalog")
        rule.onNodeWithText("Heron Press").performClick()
        wait("Keep as Mine")
        click("Keep as Mine")
        wait("Kept as Mine")
        assertEquals(setOf(press.id), settings.keptOwnExercises.value)

        rule.onNodeWithText("Fox Squat").performClick()
        wait("Another Catalog Exercise…")
        click("Another Catalog Exercise…")
        rule.waitUntilAtLeastOneExists(hasText("Search"), 5_000)
        rule.onNodeWithText("Search").performTextInput("Back Squat")
        rule.waitUntilAtLeastOneExists(hasText("Back Squat") and !hasSetTextAction(), 5_000)
        rule.onNode(hasText("Back Squat") and !hasSetTextAction()).performClick()
        wait("Move \"Fox Squat\" to \"Back Squat\"?")
        inDialog("Move").performClick()
        // Its page closes with it.
        wait("Review My Exercises")
        rule.waitUntilDoesNotExist(hasText("Might Be in the Catalog"), 5_000)
        assertEquals(listOf("Heron Press"), exercises().filter { it.catalogKey == null }.map { it.name })
        rule.waitUntil(5_000) { services.training.running.value!!.workout.entries.single().name == "Back Squat" }
        assertEquals(listOf(80.0, 5.0), stored(id).entries.single().sets.single().values.map { it.number })
        assertEquals("back-squat", stored(id).entries.single().catalogKey)
    }

    @Test
    fun aCatalogExerciseIsCopiedAndAnOwnOneDeleted() {
        openExercises()
        rule.onNodeWithText("Search").performTextInput("Back Squat")
        rule.waitUntilAtLeastOneExists(hasText("Quads", substring = true), 5_000)
        rule.onNode(hasText("Back Squat") and hasText("Quads", substring = true)).performClick()
        wait("Copy to My Exercises")
        click("Copy to My Exercises")
        wait("A catalog exercise has this name.")
        rule.onNodeWithText("Save").performClick()
        rule.waitUntilAtLeastOneExists(hasText("User defined", substring = true), 5_000)
        assertEquals(listOf("Back Squat"), exercises().filter { it.catalogKey == null }.map { it.name })

        rule.onNode(hasText("User defined", substring = true)).performClick()
        wait("Edit Exercise")
        click("Delete Exercise")
        rule.onNodeWithText("It leaves your list. It was never logged.").assertIsDisplayed()
        inDialog("Delete").performClick()
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)
        assertNull(exercises().find { it.catalogKey == null })
    }
}
