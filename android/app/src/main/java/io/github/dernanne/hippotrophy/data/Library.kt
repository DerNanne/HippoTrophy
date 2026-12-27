package io.github.dernanne.hippotrophy.data

import androidx.room.withTransaction
import io.github.dernanne.hippotrophy.backup.BackupExporter
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.backup.ImportSummary
import io.github.dernanne.hippotrophy.catalog.Catalog
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The one way to change what is stored. Each change is one transaction. */
class Library(
    private val database: LibraryDatabase,
    private val catalog: Catalog,
    private val arrivingPhoto: (ByteArray) -> ByteArray?,
) {
    val dao: LibraryDao = database.library()

    suspend fun syncCatalog() = change { applyCatalog() }

    suspend fun plan(backup: BackupPackage): ImportPlan = withContext(Dispatchers.Default) {
        ImportPlan.of(
            backup.file, dao.exercises(), dao.workoutIds(templates = false).toSet(), dao.workoutIds(templates = true).toSet(),
            catalog.byKey.keys,
        )
    }

    suspend fun import(backup: BackupPackage, plan: ImportPlan, decisions: ImportDecisions, selection: ImportSelection): ImportSummary = change {
        val state = ImportState(dao.exercises(), dao.gyms(), dao.machines(), dao.gymMachines().toSet(), dao.photoOwners().toSet())
        val result = BackupImporter(state, plan, decisions, selection, backup.photos, arrivingPhoto).run()
        dao.putExercises(result.exercises)
        dao.putGyms(result.gyms)
        dao.putMachines(result.machines)
        dao.putGymMachines(result.gymMachines)
        dao.putPhotos(result.photos)
        if (result.templateShift > 0) dao.shiftTemplates(result.templateShift)
        dao.insertWorkouts(result.workouts.map { it.workout })
        dao.putEntries(result.workouts.flatMap { it.entries })
        applyCatalog()
        result.summary
    }

    suspend fun export(at: Instant = Instant.now()): BackupPackage = change {
        BackupExporter(
            dao.exercises(), dao.workouts(), dao.gyms(), dao.machines(), dao.gymMachines(),
            dao.photoOwners().mapNotNull { dao.photo(it) },
        ).run(at)
    }

    private suspend fun applyCatalog() {
        val changes = CatalogSync(catalog, dao.exercises(), dao.entries()).run()
        if (changes.isEmpty) return
        dao.putExercises(changes.exercises)
        dao.putEntries(changes.entries)
        changes.deletedEntryIds.forEach { dao.deleteEntry(it) }
        changes.deletedExerciseIds.forEach {
            dao.deleteExercise(it)
            dao.deletePhoto(it)
        }
    }

    private suspend fun <T> change(block: suspend () -> T): T = withContext(Dispatchers.Default) { database.withTransaction { block() } }
}
