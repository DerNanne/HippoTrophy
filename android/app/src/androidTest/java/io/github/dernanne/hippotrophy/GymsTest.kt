package io.github.dernanne.hippotrophy

import android.Manifest
import android.content.Context
import android.net.Uri
import android.os.Build
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pinch
import androidx.compose.ui.test.waitUntilAtLeastOneExists
import androidx.core.app.ActivityOptionsCompat
import androidx.core.content.edit
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.training.EditorSettings
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.data.PhotoFile
import io.github.dernanne.hippotrophy.data.Settings
import io.github.dernanne.hippotrophy.data.addGym
import io.github.dernanne.hippotrophy.data.addMachine
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.data.delete
import io.github.dernanne.hippotrophy.data.rename
import io.github.dernanne.hippotrophy.data.setMachinePhoto
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.photos.PhotoDraft
import io.github.dernanne.hippotrophy.photos.PhotoFraming
import io.github.dernanne.hippotrophy.photos.draft
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.Training
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import java.io.File
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/** Gyms, machines and photos through the screens, down to the workouts and into a backup. */
@OptIn(ExperimentalTestApi::class)
class GymsTest {
    @get:Rule val rule = createComposeRule()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private fun emptyLibrary() = Library(
        Room.inMemoryDatabaseBuilder(context, LibraryDatabase::class.java).build(),
        Catalog.read(context.assets.open("Catalog.json").bufferedReader().readText()), PhotoFile::arriving,
    ).also { runBlocking { it.syncCatalog() } }

    private val library = emptyLibrary()
    private val settings = Settings(context.getSharedPreferences("test-gyms-settings", Context.MODE_PRIVATE))
    private val store = context.getSharedPreferences("test-gyms", Context.MODE_PRIVATE)
    private val process = CoroutineScope(Job() + Dispatchers.Main)
    private lateinit var services: Services

    /** What the camera sees, and what is picked in the photo library. */
    private var seen = picture(2000, 1500)

    /** Stands in for the camera app and the photo picker. */
    private val outside = object : ActivityResultRegistry() {
        override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
            if (contract is ActivityResultContracts.TakePicture) {
                context.contentResolver.openOutputStream(input as Uri)!!.use { it.write(seen) }
                dispatchResult(requestCode, true)
            } else {
                dispatchResult(requestCode, Uri.fromFile(File(context.cacheDir, "picked.jpg").also { it.writeBytes(seen) }))
            }
        }
    }

    @Before fun prepare() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        store.edit(commit = true) { clear() }
        settings.gymsTabShowsMachines = false
        settings.change { EditorSettings() }
        val training = Training(library, settings, store, {}, process).also { it.open() }
        services = Services(library, settings, training, syncing(emptyDatabase(), process))
        runBlocking { training.isRestored.first { it } }
    }

    @After fun stop() = process.cancel()

    private fun open(vararg path: String) {
        rule.setContent {
            CompositionLocalProvider(LocalActivityResultRegistryOwner provides object : ActivityResultRegistryOwner { override val activityResultRegistry = outside }) {
                HippoTrophyRoot(services)
            }
        }
        path.forEach(::click)
    }

    private fun wait(text: String) = rule.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun click(text: String) {
        rule.waitUntilAtLeastOneExists(hasText(text), 10_000)
        rule.onNodeWithText(text).performClick()
    }
    private fun scrollAndClick(text: String) = rule.onNodeWithText(text).performScrollTo().performClick()
    private fun described(text: String): SemanticsNodeInteraction {
        rule.waitUntilAtLeastOneExists(hasContentDescription(text), 10_000)
        return rule.onNodeWithContentDescription(text)
    }
    private fun inDialog(text: String) = rule.onNode(hasText(text) and hasAnyAncestor(isDialog()))
    private fun name() = rule.onNode(hasText("Name") and hasSetTextAction())
    private fun ticked(text: String) = rule.onNode(hasText(text) and isToggleable())

    private fun gyms() = runBlocking { library.dao.gyms() }
    private fun machines() = runBlocking { library.dao.machines() }
    private fun standing() = runBlocking { library.dao.gymMachines() }.toSet()
    private fun photo(id: String) = runBlocking { library.dao.photo(id) }
    private fun exercise(name: String) = runBlocking { library.dao.exercises().first { it.name == name } }

    @Test
    fun gymsAndMachinesAreMadeNamedAndTicked() {
        open("Gyms")
        wait("Add the gyms you train at")
        described("Add Gym").performClick()
        inDialog("Add").assertIsNotEnabled()
        name().performTextInput(" Otter Gym ")
        inDialog("Add").performClick()
        wait("0 machines")
        described("Add Gym").performClick()
        name().performTextInput("otter gym")
        inDialog("There is a gym of this name already.").assertIsDisplayed()
        inDialog("Add").assertIsNotEnabled()
        name().performTextReplacement("Fox Hall")
        inDialog("Add").performClick()
        click("Otter Gym")

        // A machine made from a gym's page stands there.
        click("New Machine…")
        wait("Optional.")
        name().performTextInput("Heron Press")
        ticked("Otter Gym").performScrollTo().assertIsOn()
        ticked("Fox Hall").performScrollTo().assertIsOff().performClick()
        click("Add")
        rule.waitUntilAtLeastOneExists(hasText("Heron Press") and isToggleable(), 10_000)
        val (fox, otter) = gyms().sortedBy { it.name }
        val press = machines().single()
        assertEquals(setOf(GymMachine(fox.id, press.id), GymMachine(otter.id, press.id)), standing())
        ticked("Heron Press").assertIsOn().performClick()
        rule.waitUntil(5_000) { standing() == setOf(GymMachine(fox.id, press.id)) }

        // A name that is taken is not stored, and the page says so.
        name().performTextReplacement("fox hall")
        wait("There is a gym of this name already. Left like this, it stays \"Otter Gym\".")
        described("Back").performClick()
        wait("1 machine")
        assertEquals(setOf("Otter Gym", "Fox Hall"), gyms().map { it.name }.toSet())
        click("Otter Gym")
        wait("Delete Gym")
        name().performTextReplacement("Otter House ")
        described("Back").performClick()
        wait("Otter House")
        assertEquals("Otter House", gyms().first { it.id == otter.id }.name)
    }

    /** Left running at a gym, with an exercise at a machine, and a template there too. */
    private fun trainAt(gymId: String, machineId: String, exercise: Exercise): String {
        fun WorkoutWithEntries.there() = copy(workout = workout.copy(gymId = gymId), entries = entries.map { it.copy(machineId = machineId) })
        val template = WorkoutWithEntries(Workout(name = "Plan", date = Instant.EPOCH, notes = "", isTemplate = true), emptyList())
        runBlocking { library.addTemplate(template.adding(exercise, EditorSettings().effortScale, History(emptyList()), withSet = true).there()) }
        return runBlocking(Dispatchers.Main) {
            services.training.startEmpty().also {
                services.training.update { it.adding(exercise, EditorSettings().effortScale, History(emptyList()), withSet = true).there() }
            }
        }
    }

    @Test
    fun aDeletedGymAndMachineLeaveTheWorkoutsAndTheRunningOne() {
        val (gym, machine) = runBlocking {
            val gym = library.addGym("Otter Gym")!!
            gym to library.addMachine("Heron Press", setOf(gym.id), PhotoDraft(PhotoFile.arriving(seen)!!))!!
        }
        val id = trainAt(gym.id, machine.id, exercise("Back Squat"))
        open("Gyms", "Otter Gym")
        wait("Delete Gym")
        scrollAndClick("Delete Gym")
        wait("1 workout was trained here; they keep everything but the gym. Its machines stay, in the other gyms they stand in.")
        inDialog("Cancel").performClick()
        assertEquals(1, gyms().size)
        scrollAndClick("Delete Gym")
        rule.waitUntilAtLeastOneExists(hasText("Delete \"Otter Gym\"?"), 5_000)
        inDialog("Delete Gym").performClick()
        wait("No Gyms")
        assertTrue(gyms().isEmpty() && standing().isEmpty())
        assertNull(services.training.running.value!!.workout.workout.gymId)
        assertEquals(machine.id, services.training.running.value!!.workout.entries.single().machineId)

        click("Machines")
        click("Heron Press")
        wait("Delete Machine")
        scrollAndClick("Delete Machine")
        wait("1 exercise in a workout was done at it; they keep everything but the machine.")
        inDialog("Delete Machine").performClick()
        wait("No Machines")
        assertTrue(runBlocking { library.dao.photoOwners() }.isEmpty())
        // The workout goes on, and is stored without either.
        rule.runOnUiThread { services.training.update { it.copy(workout = it.workout.copy(name = "Morning")) } }
        rule.waitUntil(5_000) { runBlocking { library.dao.workout(id) }!!.workout.name == "Morning" }
        runBlocking { library.dao.workouts() }.forEach { workout ->
            assertNull(workout.workout.gymId)
            assertNull(workout.entries.single().machineId)
            assertEquals(1, workout.entries.single().sets.size)
        }
    }

    @Test
    fun aGymAndAMachineAreNamedInTheWorkout() {
        val elsewhere = runBlocking { library.addMachine("Fox Rack", emptySet())!! }
        runBlocking { library.addGym("Fox Hall") }
        val squat = exercise("Back Squat")
        runBlocking(Dispatchers.Main) {
            services.training.startEmpty()
            services.training.update { it.adding(squat, EditorSettings().effortScale, History(emptyList()), withSet = true) }
        }
        open("In progress")
        fun running() = services.training.running.value!!.workout
        click("Gym: None")
        click("New Gym…")
        name().performTextInput("Otter Gym")
        inDialog("Add").performClick()
        wait("Gym: Otter Gym")
        val otter = gyms().first { it.name == "Otter Gym" }
        assertEquals(otter.id, running().workout.gymId)
        // A taken name is the one there is.
        click("Gym: Otter Gym")
        click("New Gym…")
        name().performTextInput("fox hall")
        inDialog("Add").performClick()
        wait("Gym: Fox Hall")
        assertEquals(2, gyms().size)
        click("Gym: Fox Hall")
        click("Otter Gym")
        wait("Gym: Otter Gym")

        described("Options for Back Squat").performClick()
        wait("Machine: None")
        rule.onNodeWithText("Machine: None").performScrollTo().performClick()
        wait("Other Machines")
        click("Fox Rack")
        wait("Machine: Fox Rack")
        rule.waitUntil(5_000) { standing() == setOf(GymMachine(otter.id, elsewhere.id)) }
        rule.onNodeWithText("Machine: Fox Rack").performScrollTo().performClick()
        wait("At Otter Gym")
        click("New Machine…")
        name().performTextInput("Heron Press")
        inDialog("Add").performClick()
        wait("Machine: Heron Press")
        val press = machines().first { it.name == "Heron Press" }
        assertEquals(press.id, running().entries.single().machineId)
        assertEquals(setOf(GymMachine(otter.id, elsewhere.id), GymMachine(otter.id, press.id)), standing())
    }

    /** What is typed on a page is not to be mixed with what comes from another device. */
    @Test
    fun theSyncRestsWhileAPageIsOpen() {
        val gym = runBlocking { library.addGym("Otter Gym")!! }
        val edits = services.sync.edits
        fun waitFor(areThere: Boolean) = rule.waitUntil(5_000) { edits.areThere == areThere }
        open("Gyms")
        wait("Otter Gym")
        assertFalse(edits.areThere)
        click("Otter Gym")
        wait("Delete Gym")
        waitFor(true)
        described("Back").performClick()
        waitFor(false)
        click("Machines")
        described("Add Machine").performClick()
        wait("New Machine")
        waitFor(true)
        described("Back").performClick()
        waitFor(false)

        // Gone by a sync that was under way when the page was opened.
        rule.onNode(hasText("Gyms") and !isSelected() and isSelectable()).performClick()
        click("Otter Gym")
        wait("Delete Gym")
        runBlocking { library.delete(PlaceKind.Gym, gym.id) }
        wait("Add the gyms you train at")
    }

    @Test
    fun aMachinesPhotoIsTakenFramedReplacedAndRemoved() {
        val machine = runBlocking { library.addMachine("Heron Press", emptySet())!! }
        settings.gymsTabShowsMachines = true
        open("Gyms", "Heron Press")
        click("Add Photo")
        click("Take Photo")
        described("Show Photo").assertIsDisplayed()
        val taken = photo(machine.id)!!
        assertEquals(1600 to 1200, taken.data.decoded().let { it.width to it.height })
        assertEquals(PhotoFraming.centered, taken.draft().framing)
        assertTrue("Nothing is left of the camera's file.", File(context.cacheDir, "camera").listFiles().isNullOrEmpty())

        click("Change Photo")
        click("Adjust Framing")
        described("Framing").performTouchInput { pinch(center - Offset(50f, 0f), center - Offset(150f, 0f), center + Offset(50f, 0f), center + Offset(150f, 0f)) }
        described("Framing").performTouchInput {
            down(center)
            moveBy(Offset(300f, 0f))
            up()
        }
        click("Cancel")
        assertEquals(PhotoFraming.centered, photo(machine.id)!!.draft().framing)
        click("Change Photo")
        click("Adjust Framing")
        described("Framing").performTouchInput { pinch(center - Offset(50f, 0f), center - Offset(150f, 0f), center + Offset(50f, 0f), center + Offset(150f, 0f)) }
        described("Framing").performTouchInput {
            down(center)
            repeat(10) { moveBy(Offset(30f, 0f)) }
            up()
        }
        click("Done")
        rule.waitUntil(5_000) { photo(machine.id)!!.zoom > 1.5 }
        val framed = photo(machine.id)!!
        assertTrue("Dragged to the right, more of the left shows: ${framed.x}", framed.x < 0.5 && framed.zoom <= 4)
        assertArrayEquals(taken.data, framed.data)

        described("Show Photo").performClick()
        click("Done")
        seen = picture(300, 600)
        click("Change Photo")
        click("Photo Library")
        rule.waitUntil(5_000) { photo(machine.id)!!.data.decoded().height == 600 }
        assertEquals("A new picture starts in the middle.", PhotoFraming.centered, photo(machine.id)!!.draft().framing)
        seen = "no picture".toByteArray()
        click("Change Photo")
        click("Files")
        wait("This file is not a picture the app can read.")
        click("OK")
        click("Change Photo")
        click("Remove Photo")
        wait("Add Photo")
        rule.waitUntil(5_000) { photo(machine.id) == null }
    }

    @Test
    fun anExercisesPhotoWaitsForSaveAndGoesThroughABackup() {
        open("Exercises")
        described("New Exercise").performClick()
        wait("What do you log?")
        name().performTextInput("Otter Swim")
        scrollAndClick("Add Photo")
        click("Photo Library")
        described("Show Photo").performScrollTo().assertIsDisplayed()
        assertTrue(runBlocking { library.dao.photoOwners() }.isEmpty())
        scrollAndClick("Change Photo")
        click("Adjust Framing")
        described("Framing").performTouchInput { pinch(center - Offset(50f, 0f), center - Offset(130f, 0f), center + Offset(50f, 0f), center + Offset(130f, 0f)) }
        described("Framing").performTouchInput {
            down(center)
            repeat(10) { moveBy(Offset(-30f, 10f)) }
            up()
        }
        click("Done")
        click("Save")
        click("Save Anyway")
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)
        val swim = exercise("Otter Swim")
        val stored = photo(swim.id)!!.draft()
        assertTrue(stored.framing.zoom > 1.5 && stored.framing.x > 0.5)

        // What leaves here arrives as it was.
        runBlocking { library.addMachine("Heron Press", emptySet(), PhotoDraft(PhotoFile.arriving(picture(900, 700))!!, PhotoFraming(0.31, 0.62, 2.5))) }
        val (sent, there) = runBlocking { BackupPackage.read(library.export().encoded().inputStream()) to emptyLibrary() }
        assertEquals(2, sent.photos.size)
        runBlocking {
            there.import(sent, there.plan(sent), ImportDecisions(), ImportSelection())
            assertEquals(stored, there.dao.photo(there.dao.exercises().first { it.name == "Otter Swim" }.id)!!.draft())
            assertEquals(library.dao.photo(machines().single().id)!!.draft(), there.dao.photo(there.dao.machines().single().id)!!.draft())
        }

        // Back out of the editor leaves the photo alone.
        click("My Exercises")
        rule.waitUntilAtLeastOneExists(hasText("Otter Swim"), 5_000)
        rule.onNodeWithText("Otter Swim").performClick()
        wait("Edit Exercise")
        scrollAndClick("Change Photo")
        click("Remove Photo")
        described("Back").performClick()
        wait("Discard Changes?")
        inDialog("Discard").performClick()
        rule.waitUntilAtLeastOneExists(hasContentDescription("New Exercise"), 5_000)
        assertEquals(stored, photo(swim.id)!!.draft())
    }

    @Test
    fun whatIsRefusedOrGoneChangesNothing() = runBlocking {
        val gym = library.addGym("Otter Gym")!!
        assertNull(library.addGym(" otter gym"))
        assertNull(library.addMachine("  ", setOf(gym.id)))
        val press = library.addMachine("Heron Press", setOf(gym.id, "GONE"))!!
        assertEquals(setOf(GymMachine(gym.id, press.id)), standing())
        val rack = library.addMachine("Fox Rack", emptySet())!!
        library.rename(PlaceKind.Machine, rack.id, "heron press")
        assertEquals("Fox Rack", machines().first { it.id == rack.id }.name)
        library.rename(PlaceKind.Machine, rack.id, "FOX RACK")
        assertEquals("FOX RACK", machines().first { it.id == rack.id }.name)
        library.setMachinePhoto("GONE", PhotoDraft(byteArrayOf(1)))
        assertFalse("GONE" in library.dao.photoOwners())
    }
}
