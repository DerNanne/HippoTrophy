package io.github.dernanne.hippotrophy

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.compose.ui.test.waitUntilDoesNotExist
import androidx.core.content.edit
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ExportSelection
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.TemplateShelf
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.plannedDay
import io.github.dernanne.hippotrophy.training.plannedFor
import io.github.dernanne.hippotrophy.training.typed
import io.github.dernanne.hippotrophy.training.withSet
import io.github.dernanne.hippotrophy.ui.ExportModel
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.time.Instant
import java.time.LocalDate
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
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** Templates, an exercise's history and the export, through the screens and the database. */
@OptIn(ExperimentalTestApi::class)
class TemplatesScreenTest {
    @get:Rule val rule = createComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private fun newLibrary() = Library(
        Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
        Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    )
    private val library = newLibrary()
    private val store = context.getSharedPreferences("test-templates", Context.MODE_PRIVATE)
    private var process = CoroutineScope(Job() + Dispatchers.Main)

    private fun launch(): Services {
        process = CoroutineScope(Job() + Dispatchers.Main)
        val settings = Settings(context.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
        val training = Training(library, settings, store, {}, process).also { it.open() }
        return Services(library, settings, training, syncing(emptyDatabase(), process)).also { runBlocking { training.isRestored.first { it } } }
    }

    @Before fun prepare() {
        store.edit(commit = true) { clear() }
        // Asked for when a workout starts, and the system's dialog would cover the app.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        runBlocking { library.syncCatalog() }
    }

    @After fun stop() = process.cancel()

    private fun shelf() = runBlocking { TemplateShelf(library.dao.templates()) }

    /** Of one set of squats. */
    private fun workout(name: String, kg: String, isTemplate: Boolean = false, day: LocalDate? = null) = runBlocking {
        val empty = WorkoutWithEntries(Workout(name = name, date = Instant.now(), notes = "", isTemplate = isTemplate), emptyList())
        val exercise = library.dao.exercises().first { it.name == "Back Squat" }
        val workout = empty.adding(exercise, EffortScale.Off, History(emptyList()), withSet = true)
        workout.withSet(workout.entries.single().sets.single().id) { set -> set.copy(done = !isTemplate, values = set.values.map { it.typed(if (it.key == "weight") kg else "5", WeightUnit.Kilograms) }) }
            .plannedFor(day)
    }

    private fun wait(text: String) = rule.waitUntilAtLeastOneExists(hasText(text), 5_000)

    @Test
    fun aWorkoutIsKeptAsTemplatePlannedAndTrained() {
        runBlocking { library.save(workout("Legs", "100")) }
        val services = launch()
        rule.setContent { HippoTrophyRoot(services) }
        wait("Legs")
        rule.onNodeWithText("Legs").performClick()
        wait("Train Again")
        rule.onNodeWithContentDescription("More").performClick()
        rule.onNodeWithText("Save as Template").performClick()
        wait("Saved as a template.")
        rule.onNodeWithContentDescription("Back").performClick()

        val menu = "Actions for Legs"
        rule.waitUntil(5_000) { shelf().kept.size == 1 }
        rule.waitUntil(5_000) { runCatching { rule.onNodeWithContentDescription(menu).assertIsDisplayed() }.isSuccess }
        rule.onNodeWithContentDescription(menu).performClick()
        rule.onNodeWithText("Plan Workout…").performClick()
        rule.onNodeWithText("Next").performClick()
        wait("New Planned Workout")
        rule.onNodeWithText("Day: Today").assertIsDisplayed()
        assertTrue(shelf().planned.isEmpty())
        rule.onNodeWithText("Legs").performTextReplacement("Legs Today")
        rule.onNodeWithText("Save").performClick()
        wait("Legs Today")
        assertEquals(LocalDate.now(), shelf().planned.single().plannedDay())

        rule.onNodeWithText("Legs Today").performClick()
        wait("Start Workout")
        rule.onNodeWithText("100 kg × 5").assertIsDisplayed()
        rule.onNodeWithText("Start Workout").performClick()
        wait("Finish")
        rule.onNodeWithContentDescription("Not Done, Set 1").performClick()
        assertEquals(1, shelf().planned.size)
        rule.onNodeWithText("Finish").performClick()
        rule.waitUntil(5_000) { shelf().planned.isEmpty() }
        assertEquals(listOf("Legs"), shelf().templates.map { it.name })
        assertTrue(shelf().deleted.isEmpty())
        assertEquals(2, runBlocking { library.dao.workoutIds(templates = false) }.size)
    }

    @Test
    fun aNewTemplateIsKeptOnlyWithSaveAndCanBeDeletedAndRestored() {
        val services = launch()
        rule.setContent { HippoTrophyRoot(services) }
        wait("New Template")
        rule.onNodeWithText("New Template").performClick()
        wait("Save")
        rule.onNodeWithText("Name").performTextInput("Pull")
        rule.onNodeWithContentDescription("Back").performClick()
        rule.onNodeWithText("Discard").performClick()
        wait("New Template")
        assertTrue(shelf().templates.isEmpty())

        rule.onNodeWithText("New Template").performClick()
        wait("Save")
        rule.onNodeWithText("Name").performTextInput("Pull")
        rule.onNodeWithText("Save").performClick()
        wait("Pull")
        rule.onNodeWithContentDescription("Actions for Pull").performClick()
        rule.onNodeWithText("Delete").performClick()
        rule.onNodeWithText("Delete").performClick()
        rule.waitUntilDoesNotExist(hasText("Pull"), 5_000)
        rule.onNodeWithContentDescription("Recently Deleted").performClick()
        wait("90 days left")
        rule.onNodeWithText("Restore").performClick()
        rule.waitUntilAtLeastOneExists(hasText("No Deleted Templates", substring = true), 5_000)
        assertEquals(listOf("Pull"), shelf().templates.map { it.name })
    }

    /** What is answered or typed is about what was there when it was asked: nothing comes under it from another device. */
    @Test
    fun theSyncRestsWhileSomethingIsAskedOrEdited() {
        val (legs, pull) = workout("Legs", "100", isTemplate = true) to workout("Pull", "60", isTemplate = true)
        runBlocking {
            library.save(workout("Morning", "100"))
            for (template in listOf(legs, pull)) library.addTemplate(template)
        }
        val services = launch()
        val edits = services.sync.edits
        rule.setContent { HippoTrophyRoot(services) }
        fun rests(where: String, ends: () -> Unit) {
            rule.waitUntil("$where holds", 5_000) { edits.areThere }
            ends()
            rule.waitUntil("$where lets go", 5_000) { !edits.areThere }
        }
        fun cancel() = rule.onNodeWithText("Cancel").performClick()
        fun back() = rule.onNodeWithContentDescription("Back").performClick()
        wait("Legs")
        for (action in listOf("Rename", "Plan Workout…", "Delete")) {
            rule.onNodeWithContentDescription("Actions for Legs").performClick()
            assertFalse("a menu changes at once", edits.areThere)
            rule.onNodeWithText(action).performClick()
            rests(action) { cancel() }
        }
        rule.onNodeWithContentDescription("Actions for Legs").performClick()
        rule.onNodeWithText("Edit").performClick()
        rests("the editor") { back() }

        wait("Morning")
        rule.onNodeWithText("Morning").performClick()
        wait("Train Again")
        assertFalse("only shown", edits.areThere)
        rule.onNodeWithContentDescription("More").performClick()
        rule.onNodeWithText("Delete Workout").performClick()
        rests("a workout's deletion") { cancel() }
        back()
        rule.onNodeWithText("Gyms").performClick()
        rule.onNodeWithContentDescription("Add Gym").performClick()
        rests("a name") { cancel() }
        rule.onNodeWithText("Workouts").performClick()

        // Restored by a sync that was under way when it was asked.
        runBlocking { for (template in listOf(legs, pull)) library.deleteTemplate(template.workout.id) }
        rule.waitUntil(5_000) { runCatching { rule.onNodeWithContentDescription("Recently Deleted").performClick() }.isSuccess }
        wait("Delete All")
        rule.onNodeWithText("Delete All").performClick()
        wait("Delete 2 templates for good?")
        rests("Delete All") {
            runBlocking { library.restoreTemplate(pull.workout.id) }
            wait("Delete “Legs” for good?")
            rule.onNodeWithText("Delete").performClick()
        }
        rule.waitUntil(5_000) { shelf().deleted.isEmpty() }
        assertEquals(listOf("Pull"), shelf().templates.map { it.name })
    }

    @Test
    fun aPlannedWorkoutIsUsedUpEvenAfterTheAppWasKilled() = runBlocking {
        val planned = workout("Today", "80", isTemplate = true, LocalDate.now())
        library.addTemplate(planned)
        val first = launch()
        val training = workout("Today", "80")
        withContext(Dispatchers.Main) { first.training.start(training, source = planned.workout) }
        rule.waitUntil(5_000) { store.contains("runningWorkout") && runBlocking { library.dao.workout(training.workout.id) } != null }
        process.cancel()
        val second = launch()
        assertEquals(planned.workout.id, second.training.running.value!!.usesUp)
        withContext(Dispatchers.Main) { second.training.finish(OpenSets.Keep) }
        assertNull(library.dao.workout(planned.workout.id))

        // One made a template for good in the meantime stays.
        val kept = workout("Kept", "80", isTemplate = true, LocalDate.now())
        library.addTemplate(kept)
        library.save(kept.plannedFor(null))
        library.finish(workout("Again", "80"), usesUp = kept.workout.id)
        assertEquals(listOf("Kept"), shelf().templates.map { it.name })
    }

    @Test
    fun anExerciseShowsItsHistoryAndRecord() {
        runBlocking {
            library.save(workout("Heavy", "120"))
            library.save(workout("Light", "60"))
            library.addTemplate(workout("Plan", "200", isTemplate = true))
        }
        val services = launch()
        rule.setContent { HippoTrophyRoot(services) }
        wait("Exercises")
        rule.onNodeWithText("Exercises").performClick()
        wait("Search")
        rule.onNodeWithText("Search").performTextInput("Back Squat")
        rule.waitUntilAtLeastOneExists(hasText("Quads", substring = true), 5_000)
        rule.onNodeWithContentDescription("History of Back Squat").performClick()
        wait("Personal Record")
        rule.onNodeWithText("Heavy", substring = true).assertIsDisplayed()
        rule.onNodeWithText("Light", substring = true).assertIsDisplayed()
        rule.onNodeWithContentDescription("Personal Record").assertIsDisplayed()
        rule.onNodeWithText("200 kg", substring = true).assertDoesNotExist()
    }

    @Test
    fun anExportIsWrittenAndReadsBackInAnotherApp() = runBlocking {
        val assets = instrumentation.context.assets
        val coverage = BackupPackage(
            BackupCoding.read(assets.open("coverage-backup.json").bufferedReader().readText()), assets.open("CoverageBackup.zip").use(BackupPackage::read).photos,
        )
        val at = coverage.file.exportedAt
        library.import(coverage, library.plan(coverage), ImportDecisions(), ImportSelection(), at)
        val contents = library.exportable()
        assertTrue(contents.measured > 0 && contents.exercisePhotos.isNotEmpty() && contents.exercisePhotos.all { it > 0 })

        val model = ExportModel(library)
        val written = ByteArrayOutputStream()
        withContext(Dispatchers.Main) { model.write(ExportSelection()) { written } }
        rule.waitUntil(10_000) { model.state.value is ExportModel.State.Done }
        assertTrue(!(model.state.value as ExportModel.State.Done).failed)

        val backup = BackupPackage.read(written.toByteArray().inputStream())
        assertEquals(contents.exercisePhotos.size + contents.machinePhotos.size, backup.photos.size)
        val other = newLibrary().also { it.syncCatalog() }
        other.import(backup, other.plan(backup), ImportDecisions(), ImportSelection(), at)
        val (here, there) = coverage.file.inOrder() to other.export(at = at).file.inOrder()
        assertEquals(here.workouts, there.workouts)
        assertEquals(here.templates, there.templates)

        withContext(Dispatchers.Main) { model.write(ExportSelection()) { throw IOException("Full") } }
        rule.waitUntil(10_000) { model.state.value is ExportModel.State.Done }
        assertTrue((model.state.value as ExportModel.State.Done).failed)
    }
}
