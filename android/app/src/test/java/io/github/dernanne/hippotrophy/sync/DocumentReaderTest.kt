package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.BuildConfig
import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportState
import io.github.dernanne.hippotrophy.catalog
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import io.github.dernanne.hippotrophy.repository
import io.github.dernanne.hippotrophy.training.TemplateShelf
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The store, read into a document. */
class DocumentReaderTest {
    private fun own(name: String, id: String = newId()) = Exercise(
        id = id, name = name, orderIndex = 0, category = "Strength", muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = true,
        sides = ExerciseSides.Both, offersAssistance = false, fields = Exercise.standardFields,
    )

    private fun session(vararg entries: Entry, workout: Workout = Workout(name = "Legs", date = moment("2026-12-14T08:00:00Z"), notes = "")) =
        WorkoutWithEntries(workout, entries.map { it.copy(workoutId = workout.id) })

    private fun entryOf(exercise: Exercise, name: String = exercise.name, index: Int = 0, sets: List<LoggedSet> = emptyList()) =
        Entry(workoutId = "", orderIndex = index, exerciseId = exercise.id, name = name, catalogKey = exercise.catalogKey, sets = sets)

    // The whole store

    /**
     * The same backup, imported here and on the iPhone, reads as the same
     * document. An import draws ids, so records are found by their names, and
     * entries and sets by their places.
     */
    @Test
    fun anImportedBackupReadsAsOnTheIPhone() {
        val text = repository.resolve("HippoTrophyTests/Backup/CoverageBackup.json").readText()
        val photos = repository.resolve("HippoTrophyTests/Backup/CoverageBackup.zip").inputStream().use(BackupPackage::read).photos
        val file = BackupCoding.read(text)
        val state = ImportState(emptyList(), emptyList(), emptyList(), emptySet(), emptySet())
        val plan = ImportPlan.of(file, emptyList(), emptySet(), emptySet(), catalog.byKey.keys)
        val result = BackupImporter(state, catalog.byKey.keys, plan, photos = photos).run()
        val changes = CatalogSync(catalog, result.exercises, result.workouts.flatMap { it.entries }).run()
        val entries = changes.entries.associateBy { it.id }
        val store = StoreContents(
            exercises = (result.exercises.associateBy { it.id } + changes.exercises.associateBy { it.id } - changes.deletedExerciseIds).values.toList(),
            gyms = result.gyms, machines = result.machines, gymMachines = result.gymMachines.toSet(),
            photos = result.photos.associate { it.ownerId to SyncDocument.Photo(photoHash(it.data), SyncDocument.Framing(it.x, it.y, it.zoom).takeIf { framing -> framing != SyncDocument.Framing(0.5, 0.5, 1.0) }) },
            sessions = result.workouts.map { WorkoutWithEntries(it.workout, it.entries.map { entry -> entries[entry.id] ?: entry }) },
        )
        assertSame(coverageDocument.withCountedIds(), store.read().withCountedIds())
    }

    /** With the ids an import draws at random counted instead. */
    private fun SyncDocument.withCountedIds(): SyncDocument {
        val counted = LinkedHashMap<SyncID, SyncID>()
        fun count(id: SyncID) = counted.getOrPut(id) { id("b", counted.size) }
        exercises.entries.sortedBy { it.value.name }.forEach { count(it.key) }
        machines.entries.sortedBy { it.value.name }.forEach { count(it.key) }
        gyms.entries.sortedBy { it.value.name }.forEach { count(it.key) }
        for (entry in (templates.toSortedMap().values.map { it.exercises } + workouts.toSortedMap().values.map { it.exercises }).flatten()) {
            count(entry.id)
            entry.superset?.let(::count)
            entry.sets.forEach { count(it.id) }
        }
        val text = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}").replace(encoded().decodeToString()) { found -> counted[SyncID.of(found.value)]?.text ?: found.value }
        return SyncDocument.read(text.encodeToByteArray()).let { read -> read.copy(gyms = read.gyms.mapValues { it.value.copy(machines = it.value.machines.sorted()) }) }
    }

    @Test
    fun aStoreHoldingTheDocumentReadsAsTheDocument() {
        assertSame(coverageDocument.copy(catalog = newStore.read().catalog), coverageStore.read())
    }

    /**
     * In the document the catalog is everybody's: written under the iPhone's
     * build it has to be what the iPhone writes. The iPhone's store adopted
     * Pull-Up from a backup, with the fields in the order they had there.
     */
    @Test
    fun theCatalogIsTheOneTheIPhoneWrites() {
        val (expected, actual) = coverageDocument.catalog to newStore.read().catalog
        fun SyncDocument.Catalog.lined() = copy(exercises = exercises.mapValues { (key, it) -> if (key == "pull-up") it.copy(fields = it.fields.sortedBy { field -> field.key }) else it })
        assertNotEquals(expected, actual)
        assertEquals(expected.lined(), actual.lined())
    }

    /** Read out of the Xcode project by the build — nobody keeps it by hand. */
    @Test
    fun theCatalogsBuildIsTheIPhoneApps() {
        val project = repository.resolve("HippoTrophy.xcodeproj/project.pbxproj").readText()
        val builds = Regex("CURRENT_PROJECT_VERSION = (\\d+);").findAll(project).map { it.groupValues[1].toInt() }.toList()
        // The test targets stay at 1.
        assertEquals(builds.max(), BuildConfig.CATALOG_BUILD)
        assertTrue(BuildConfig.CATALOG_BUILD >= 38)
    }

    @Test
    fun anEmptyStoreIsAnEmptyDocument() =
        assertEquals(SyncDocument(catalog = SyncDocument.Catalog(EXPORT_BUILD, emptyMap())), StoreContents().read())

    // Entries

    @Test
    fun anEntrySaysItsNameOnlyWhereNobodyElseDoes() {
        val exercise = own("Sled Push")
        val squat = own("Back Squat").copy(catalogKey = "back-squat")
        val session = session(
            entryOf(exercise), entryOf(squat, index = 1), entryOf(own("Gone"), index = 2),
            // Should not happen, a rename reaches the entries.
            entryOf(exercise, name = "Sled Drive", index = 3),
        )
        val read = StoreContents(exercises = listOf(exercise, squat), sessions = listOf(session)).read().workouts.values.single().exercises
        assertEquals(listOf(null, "Back Squat", "Gone", "Sled Drive"), read.map { it.name })
        assertEquals(listOf(ExerciseRef.Own(SyncID.of(exercise.id)), ExerciseRef.Catalog("back-squat")), read.take(2).map { it.exercise })
        assertEquals(session.entries.map { it.id.lowercase() }, read.map { it.id.text })
    }

    /** Two sets under one number should not be. Where they are, they are read in one order every time. */
    @Test
    fun setsStandByNumberThenSideThenId() {
        val sets = listOf("right" to 1, "left" to 2, "left" to 1, "left" to 1).map { (side, number) ->
            LoggedSet(number = number, side = side, values = listOf(LoggedValue("weight", "Weight", "weight", number = -0.0)))
        }
        fun read(sets: List<LoggedSet>) = StoreContents(sessions = listOf(session(entryOf(own("Sled Push"), sets = sets)))).read().workouts.values.single().exercises.single().sets
        val expected = sets.drop(2).sortedBy { it.id } + sets[0] + sets[1]
        assertEquals(expected.map { it.id.lowercase() }, read(sets).map { it.id.text })
        assertEquals(read(sets), read(sets.reversed()))
        assertEquals(0.0, read(sets).first().values.single().number!!, 0.0)
        assertEquals(SyncDocument.Value("weight", "Weight", "weight", number = 0.0), read(sets).first().values.single())
    }

    // Templates

    @Test
    fun aPlannedDayIsTheDayWhereItWasPlanned() {
        val planned = Workout(name = "Legs", date = Instant.EPOCH, notes = "", isTemplate = true, plannedFor = moment("2026-12-15T23:00:00Z"))
        val store = StoreContents(sessions = listOf(WorkoutWithEntries(planned, emptyList())))
        assertEquals(LocalDate.of(2026, 12, 16), store.read(ZoneId.of("Europe/Berlin")).templates.values.single().plannedFor)
        assertEquals(LocalDate.of(2026, 12, 15), store.read(ZoneOffset.UTC).templates.values.single().plannedFor)
    }

    @Test
    fun theShelfIsInItsOrderWithoutWhatWasDeleted() {
        fun template(name: String, order: Int, date: String = "2026-12-01T08:00:00Z") = Workout(name = name, date = moment(date), notes = "", isTemplate = true, templateOrder = order)
        val (third, first) = template("Pull", 2) to template("Push", 0)
        val deleted = template("Old", 1).copy(deletedAt = moment("2026-12-10T08:00:00Z"))
        val tied = template("Legs", 2, "2026-12-02T08:00:00Z") // newer than "Pull": it goes first
        val all = listOf(third, first, deleted, tied)
        val document = StoreContents(sessions = all.map { WorkoutWithEntries(it, emptyList()) }).read()
        assertEquals(listOf(first, tied, third).map { SyncID.of(it.id) }, document.templateOrder)
        assertEquals(TemplateShelf(all).kept.map { SyncID.of(it.id) }, document.templateOrder)
        assertEquals(4 to 0, document.templates.size to document.workouts.size)
    }

    // Master data

    @Test
    fun aGymNamesItsMachinesInOneOrder() {
        val machines = List(3) { Machine(name = "Machine $it") }
        val gym = Gym(name = "Harbour Gym")
        val store = StoreContents(gyms = listOf(gym), machines = machines, gymMachines = machines.sortedByDescending { it.id }.map { GymMachine(gym.id, it.id) }.toSet())
        assertEquals(machines.map { SyncID.of(it.id) }.sorted(), store.read().gyms.values.single().machines)
    }

    /** As the server names the file: the same picture is the same photo on every device. */
    @Test
    fun aPhotoIsNamedByItsBytes() =
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", photoHash("abc".encodeToByteArray()))

    /** The store keeps it for the day the catalog lets the exercise go again; a second device should then have it too. */
    @Test
    fun whatIsSetOnACatalogExerciseIsASetting() {
        val adopted = own("Back Squat").copy(catalogKey = "back-squat")
        val rested = own("Lat Pulldown").copy(catalogKey = "lat-pulldown", restSeconds = 0)
        val photo = SyncDocument.Photo(photoHash("abc".encodeToByteArray()))
        val document = StoreContents(exercises = listOf(adopted, rested, own("Pull-Up").copy(catalogKey = "pull-up")), photos = mapOf(adopted.id to photo)).read()
        assertEquals(mapOf("back-squat" to SyncDocument.CatalogSetting(photo = photo), "lat-pulldown" to SyncDocument.CatalogSetting(restSeconds = 0)), document.catalogSettings)
        assertTrue(document.exercises.isEmpty())
    }

    // What must not pass quietly

    @Test
    fun twoRecordsUnderOneIdEndTheReading() {
        val exercise = own("Sled Push")
        // The database tells the two spellings of an id apart, the document does not.
        val twins = listOf(exercise, own("Sled Drive", id = exercise.id.lowercase()))
        assertEquals("exercises", assertThrows(StoreProblem.Twice::class.java) { StoreContents(exercises = twins).read() }.kind)
        val catalogs = List(2) { own("Back Squat").copy(catalogKey = "back-squat") }
        assertEquals("catalog", assertThrows(StoreProblem.Twice::class.java) { StoreContents(exercises = catalogs).read() }.kind)
    }

    @Test
    fun whatHasNoIdEndsTheReading() {
        assertThrows(IllegalArgumentException::class.java) { StoreContents(machines = listOf(Machine("smith", "Smith Machine"))).read() }
    }
}
