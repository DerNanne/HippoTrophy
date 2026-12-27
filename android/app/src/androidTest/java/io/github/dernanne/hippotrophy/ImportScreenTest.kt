package io.github.dernanne.hippotrophy

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.ui.ImportModel
import io.github.dernanne.hippotrophy.ui.ImportScreen
import kotlinx.coroutines.runBlocking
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

    @Test
    fun aFileIsReadShownAndImported() {
        val model = ImportModel(library)
        var isClosed = false
        rule.setContent { ImportScreen(library, onClose = { isClosed = true }, model) }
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

    @Test
    fun anOldFileSaysWhatToDo() {
        val model = ImportModel(library)
        rule.setContent { ImportScreen(library, onClose = {}, model) }
        rule.runOnUiThread { model.read { instrumentation.context.assets.open("CoverageBackup-v30.json") } }
        rule.waitUntilAtLeastOneExists(hasText("export the backup again", substring = true), 10_000)
        rule.onNodeWithText("Choose Another File").assertIsDisplayed()
    }
}
