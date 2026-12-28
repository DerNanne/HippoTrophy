package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.catalogExercises
import io.github.dernanne.hippotrophy.repository
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals

/** The build `export/` says its catalog was written by. */
const val EXPORT_BUILD = 1

fun documentOf(name: String): SyncDocument = SyncDocument.read(repository.resolve("export/$name").readBytes())

val coverageDocument: SyncDocument by lazy { documentOf("coverage-document.json") }

/** The photos of the coverage backup, by their hash. */
val coveragePhotos: Map<String, ByteArray> by lazy {
    repository.resolve("HippoTrophyTests/Backup/CoverageBackup.zip").inputStream().use(BackupPackage::read).photos.values.associateBy(::photoHash)
}

/** A store as a new installation has it. */
val newStore = StoreContents(exercises = catalogExercises)

/** The store the coverage document was read from, but that the catalog is this app's. */
val coverageStore: StoreContents by lazy { newStore.applying(coverageDocument).store }

fun StoreContents.read(zone: ZoneId = ZoneOffset.UTC): SyncDocument = DocumentReader(this, EXPORT_BUILD, zone).read()

fun StoreContents.applying(
    target: SyncDocument, from: SyncDocument = read(), zone: ZoneId = ZoneOffset.UTC, photos: Set<String> = coveragePhotos.keys,
): DocumentApplier.Result = DocumentApplier(target, from, this, zone, isAtHand = { it in photos }).run()

/** Part by part, so a difference says where it is. */
fun assertSame(expected: SyncDocument, actual: SyncDocument, what: String = "") {
    fun <K, V> assertTable(kind: String, expected: Map<K, V>, actual: Map<K, V>) {
        assertEquals("$what: $kind", expected.keys, actual.keys)
        expected.forEach { (key, record) -> assertEquals("$what: $kind/$key", record, actual[key]) }
    }
    assertTable("exercises", expected.exercises, actual.exercises)
    assertTable("machines", expected.machines, actual.machines)
    assertTable("gyms", expected.gyms, actual.gyms)
    assertTable("templates", expected.templates, actual.templates)
    assertTable("workouts", expected.workouts, actual.workouts)
    assertTable("measurements", expected.measurements, actual.measurements)
    assertTable("catalog", expected.catalog.exercises, actual.catalog.exercises)
    assertEquals(what, expected, actual)
}

fun id(kind: String, number: Int): SyncID = SyncID.of("$kind%07d-0000-4000-8000-000000000000".format(number))

fun moment(text: String): Instant = Instant.parse(text)

fun entry(id: SyncID, exercise: ExerciseRef, name: String? = null, sets: List<SyncDocument.LoggedSet> = emptyList()) = SyncDocument.Entry(
    id = id, exercise = exercise, name = name, notes = "", instructions = "", mode = "bilateral", assistance = "unassisted", effortScale = "off", sets = sets,
)

fun set(id: SyncID, weight: Double, done: Boolean = true) = SyncDocument.LoggedSet(
    id = id, side = "both", done = done, doneAt = if (done) moment("2026-12-14T08:10:00Z") else null,
    values = listOf(SyncDocument.Value("weight", "Weight", "weight", number = weight), SyncDocument.Value("reps", "Reps", "reps", number = 8.0)),
)

fun workout(name: String = "Legs", vararg entries: SyncDocument.Entry) =
    SyncDocument.Workout(name = name, date = moment("2026-12-14T08:00:00Z"), notes = "", exercises = entries.toList())

fun exercise(name: String, vararg fields: SyncDocument.Field, photo: SyncDocument.Photo? = null) = SyncDocument.Exercise(
    name = name, category = "Strength", muscleGroupNames = emptyList(), secondaryMuscleGroupNames = emptyList(), tracksSets = true, sides = "both",
    offersAssistance = false, fields = fields.toList(), photo = photo,
)
