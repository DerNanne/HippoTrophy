package io.github.dernanne.hippotrophy

import android.content.Context
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.SetRecord
import io.github.dernanne.hippotrophy.backup.WorkoutRecord
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.newId
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.ui.ImportModel
import io.github.dernanne.hippotrophy.ui.ImportScreen
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

@OptIn(ExperimentalTestApi::class)
class ImportScreenTest {
    @get:Rule val rule = createComposeRule()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val library = Library(
        Room.inMemoryDatabaseBuilder(instrumentation.targetContext, LibraryDatabase::class.java).build(),
        Catalog.read(instrumentation.targetContext.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    )

    private val process = CoroutineScope(Job() + Dispatchers.Main)
    private val settings = Settings(testContext.getSharedPreferences("test-settings", Context.MODE_PRIVATE))
    private val services = Services(
        library, settings, Training(library, settings, testContext.getSharedPreferences("test-import", Context.MODE_PRIVATE), {}, process), syncing(emptyDatabase(), process),
    )

    @After fun stop() = process.cancel()

    @Test
    fun aFileIsReadShownAndImported() {
        val model = ImportModel(library, services.sync)
        var isClosed = false
        rule.setContent { ImportScreen(services, onClose = { isClosed = true }, model) }
        rule.runOnUiThread { model.read { instrumentation.context.assets.open("CoverageBackup.zip") } }
        rule.waitUntilAtLeastOneExists(hasText("Import"), 10_000)
        rule.onNodeWithText("Import").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Done"), 10_000)
        rule.onNodeWithText("Added", substring = true).assertIsDisplayed()
        rule.onNodeWithText("Done").performClick()
        rule.runOnIdle { assertEquals(true, isClosed) }
        val expected = instrumentation.context.assets.open("CoverageBackup.zip").use { BackupPackage.read(it) }
        assertEquals(expected.file.workouts!!.size, runBlocking { library.dao.workoutIds(templates = false) }.size)
    }

    private fun value(key: String, label: String, type: String, number: Double) = LoggedValue(key, label, type, number = number)

    /** Two own exercises with a catalog exercise's name, each with a field that may be one of the catalog's. */
    private val fileWithQuestions: BackupFile = run {
        val run = listOf(value("f1", "Distance (km)", "number", 5.2), value("f2", "Duration", "time", 1745.0), value("f3", "Avg. Pulse", "heartRate", 151.0))
        val ride = listOf(value("f1", "Duration", "time", 1800.0), value("f2", "Resistance", "number", 8.0))
        val logged = listOf("Running" to run, "Exercise Bike" to ride)
        BackupFile(
            BackupFile.FORMAT, Instant.parse("2026-12-20T08:00:00Z"),
            exercises = logged.map { (name, values) ->
                ExerciseRecord(name, "Cardio", emptyList(), emptyList(), tracksSets = false, sides = "both", offersAssistance = false, values.map { Field(it.key, it.label, it.type) })
            },
            workouts = listOf(
                WorkoutRecord(
                    newId(), "Outside", Instant.parse("2026-12-20T07:00:00Z"), "",
                    exercises = logged.map { (name, values) ->
                        EntryRecord(name, null, "", "", "bilateral", "unassisted", "off", sets = listOf(SetRecord("both", done = true, values = values)))
                    },
                ),
            ),
        )
    }

    private fun choice(text: String) = rule.onNode(hasText(text, substring = true) and isSelectable())
    private fun scrollTo(text: String) = rule.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text, substring = true))

    @Test
    fun nothingIsImportedBeforeEveryQuestionIsAnswered() {
        runBlocking { library.syncCatalog() }
        val model = ImportModel(library, services.sync)
        rule.setContent { ImportScreen(services, onClose = {}, model) }
        rule.runOnUiThread { model.read { BackupCoding.json.encodeToString(fileWithQuestions).byteInputStream() } }
        rule.waitUntilAtLeastOneExists(hasText("2 exercises to decide"), 10_000)
        rule.onNodeWithText("Import").assertIsNotEnabled()
        // Nothing is picked beforehand.
        rule.onAllNodes(isSelectable() and isSelected()).assertCountEquals(0)

        val (running, bike) = (model.state.value as ImportModel.State.Ready).questions
        assertEquals(listOf("Running", "Exercise Bike"), listOf(running.name, bike.name))
        scrollTo(running.catalogText)
        choice(running.catalogText).performClick()
        rule.onNodeWithText("1 exercise to decide").assertIsDisplayed()
        rule.onNodeWithText("Import").assertIsNotEnabled()

        // The resistance may be the distance or the level, so the catalog's exercise alone is no answer.
        scrollTo(bike.catalogText)
        choice(bike.catalogText).performClick()
        rule.onNodeWithText("1 exercise to decide").assertIsDisplayed()
        scrollTo("Level")
        choice("Level").performClick()
        rule.onNodeWithText("Import").assertIsEnabled()
        // Another answer takes its place.
        scrollTo(bike.ownText)
        choice(bike.ownText).performClick()
        rule.onNodeWithText("Import").assertIsEnabled()
        runBlocking { assertEquals(0, library.dao.workouts().size) }

        rule.onNodeWithText("Import").performClick()
        rule.waitUntilAtLeastOneExists(hasText("Done"), 10_000)
        runBlocking {
            assertEquals(listOf("Exercise Bike"), library.dao.exercises().filter { it.catalogKey == null }.map { it.name })
            assertEquals(listOf("running", null), library.dao.workouts().single().sortedEntries.map { it.catalogKey })
        }
    }

    @Test
    fun anOldFileSaysWhatToDo() {
        val model = ImportModel(library, services.sync)
        rule.setContent { ImportScreen(services, onClose = {}, model) }
        rule.runOnUiThread { model.read { instrumentation.context.assets.open("CoverageBackup-v30.json") } }
        rule.waitUntilAtLeastOneExists(hasText("export the backup again", substring = true), 10_000)
        rule.onNodeWithText("Choose Another File").assertIsDisplayed()
    }
}
