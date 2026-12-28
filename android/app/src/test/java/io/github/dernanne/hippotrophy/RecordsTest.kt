package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupExporter
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.ExportSelection
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.personalRecords
import java.io.File
import java.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the app makes of the iOS app's coverage backup, once it is imported. */
class RecordsTest {
    @Serializable
    private data class Expected(val date: String, val mode: String, val reps: Int, val side: String, val weightKg: Double)

    private val export = File(System.getProperty("repository")!!, "export")
    private val file = BackupCoding.read(export.resolve("coverage-backup.json").readText())
    private val imported = BackupImporter(
        ImportState(emptyList(), emptyList(), emptyList(), emptySet(), emptySet()), catalog.byKey.keys,
        ImportPlan.of(file, emptyList(), emptySet(), emptySet(), catalog.byKey.keys),
    ).run()

    @Test
    fun theRecordsAreTheOnesTheIosAppFinds() {
        val history = History(imported.workouts)
        val progress = Json.parseToJsonElement(export.resolve("coverage-expected.json").readText()).jsonObject.getValue("progress").jsonArray
        assertTrue(progress.size > 10)
        progress.map { it.jsonObject }.forEach { exercise ->
            val (kind, name) = exercise.getValue("identity").jsonPrimitive.content.split(":", limit = 2)
            val logged = history.of(if (kind == "catalog") ExerciseIdentity.Catalog(name) else ExerciseIdentity.Own(name))
            assertTrue(name, logged.isNotEmpty())
            assertEquals(logged.sortedByDescending { it.date }, logged)
            val records = logged.personalRecords().map { Expected(it.date.toString(), it.mode.raw, it.reps, it.side.raw, it.weightKg) }
            assertEquals(name, Json.decodeFromJsonElement<List<Expected>>(exercise.getValue("records")), records)
        }
    }

    private fun export(selection: ExportSelection) =
        BackupExporter(imported.exercises, imported.workouts, imported.gyms, imported.machines, imported.gymMachines, imported.photos, selection).run(Instant.EPOCH).file

    @Test
    fun anExportHoldsWhatWasPicked() {
        assertTrue(file.workouts!!.any { it.heartRate != null } && file.workouts.any { it.healthImport != null })
        val all = export(ExportSelection())
        val without = export(ExportSelection(healthData = false))
        assertEquals(all.workouts!!.map { it.copy(heartRate = null, energy = null) }, without.workouts)
        assertEquals(all.templates, without.templates)

        val templates = export(ExportSelection(exercises = false, workouts = false))
        assertNull(templates.exercises)
        assertNull(templates.workouts)
        assertNotNull(templates.templates)
        // Without them a file would not say which machine stands in which gym.
        assertEquals(all.gyms, templates.gyms)
    }
}
