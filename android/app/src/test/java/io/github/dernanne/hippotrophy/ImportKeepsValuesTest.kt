package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupExporter
import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportQuestion
import io.github.dernanne.hippotrophy.backup.ImportQuestion.Answer
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.backup.ImportSummary
import io.github.dernanne.hippotrophy.backup.SetRecord
import io.github.dernanne.hippotrophy.backup.TemplateRecord
import io.github.dernanne.hippotrophy.backup.WorkoutRecord
import io.github.dernanne.hippotrophy.catalog.CatalogSync
import io.github.dernanne.hippotrophy.exercises.ExtraValues
import io.github.dernanne.hippotrophy.exercises.LoggedId
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.newId
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Whatever a backup logs comes out of an import as it went in, and out of the next one on another device. */
class ImportKeepsValuesTest {
    private val date = Instant.parse("2026-12-20T08:00:00Z")

    /** What the app does with a backup file, without a database. */
    private inner class Device {
        var store = Store(catalogExercises)

        fun plan(file: BackupFile) = ImportPlan.of(file, store.exercises, store.ids(templates = false), store.ids(templates = true), catalog.byKey.keys)

        fun bring(file: BackupFile, decisions: ImportDecisions = ImportDecisions(), selection: ImportSelection = ImportSelection()): ImportSummary {
            val result = BackupImporter(store.forImport, catalog.byKey.keys, plan(file), decisions, selection).run()
            store = Store(result.exercises, result.gyms, result.machines, result.gymMachines, workouts = store.workouts + result.workouts)
            val changes = CatalogSync(catalog, store.exercises, store.workouts.flatMap { it.entries }).run()
            assertTrue(changes.deletedEntryIds.isEmpty())
            write(changes.exercises, changes.entries, changes.deletedExerciseIds)
            assertFalse("An import leaves nothing to settle.", settle())
            expectEveryValueHasItsField()
            return result.summary
        }

        fun settle(): Boolean = ExtraValues(store.exercises, store.workouts, catalog.byKey.keys).settle().let {
            write(it.exercises, it.entries)
            !it.isEmpty
        }

        private fun write(exercises: List<Exercise>, entries: List<Entry>, deleted: Set<String> = emptySet()) {
            val changed = entries.associateBy { it.id }
            store = Store(
                (store.exercises.associateBy { it.id } + exercises.associateBy { it.id } - deleted).values.toList(), store.gyms, store.machines, store.gymMachines,
                workouts = store.workouts.map { WorkoutWithEntries(it.workout, it.entries.map { entry -> changed[entry.id] ?: entry }) },
            )
        }

        /** An entry as imports once left it: on an exercise, with the values just as the file had them. */
        fun leave(on: Exercise, vararg sets: List<LoggedValue>, isTemplate: Boolean = false): String {
            val workout = Workout(name = "Outside", date = date, notes = "", isTemplate = isTemplate)
            val entry = Entry(
                workoutId = workout.id, orderIndex = 0, exerciseId = on.id, name = on.name, catalogKey = on.catalogKey,
                sets = sets.mapIndexed { index, values -> LoggedSet(number = index + 1, values = values) },
            )
            store = Store(store.exercises, workouts = store.workouts + WorkoutWithEntries(workout, listOf(entry)))
            return entry.id
        }

        fun export() = store.run { BackupExporter(exercises, workouts, gyms, machines, gymMachines, emptyList()).run(date).file }
        fun catalogs(key: String) = store.exercises.first { it.catalogKey == key }
        fun entry(id: String) = store.workouts.flatMap { it.entries }.first { it.id == id }
        val entries get() = store.workouts.flatMap { it.entries }

        fun expectEveryValueHasItsField() {
            val fields = store.exercises.associate { exercise -> exercise.id to exercise.fields.map { LoggedId.of(it) }.toSet() }
            for (entry in entries) for (set in entry.sets) {
                assertEquals(entry.name, set.values.size, set.values.map { it.key }.toSet().size)
                assertTrue("${entry.name}: ${set.values}", set.values.filter { !it.isEmpty }.all { LoggedId.of(it) in fields.getValue(entry.exerciseId) })
            }
        }
    }

    private fun value(key: String, label: String, type: String, value: Any?) = LoggedValue(key, label, type, value as? String, value as? Double)
    private fun run(vararg keys: String = arrayOf("f1", "f2", "f3", "f4")) = listOf(
        value(keys[0], "Distance (km)", "number", 5.2), value(keys[1], "Duration", "time", 1745.0), value(keys[2], "Route", "text", "Old Mill"),
        value(keys[3], "Avg. Pulse", "heartRate", 151.0),
    )
    private val laps = listOf(value("f1", "Laps", "number", 12.0), value("f2", "Duration", "time", 900.0))
    private val climb = listOf(value("f1", "Duration", "time", 1745.0), value("f2", "Elevation (m)", "number", 500.0))
    private val ride = listOf(value("f1", "Duration", "time", 1800.0), value("f2", "Resistance", "number", 8.0))
    private val backSquat = listOf(value("weight", "Weight", "weight", 100.0), value("reps", "Reps", "reps", 5.0), value("f1", "Tempo", "text", "3-1-1"))

    private fun exercise(name: String, values: List<LoggedValue>, category: String = "Cardio", tracksSets: Boolean = false) = ExerciseRecord(
        name, category, emptyList(), emptyList(), tracksSets, "both", false, values.map { Field(it.key, it.label, it.type) },
    )

    private fun entry(name: String, vararg sets: List<LoggedValue>, key: String? = null) =
        EntryRecord(name, key, "", "", "bilateral", "unassisted", "off", sets = sets.map { SetRecord("both", done = true, values = it) })

    private fun file(exercises: List<ExerciseRecord>?, vararg entries: EntryRecord, templates: List<TemplateRecord>? = null) =
        BackupFile(BackupFile.FORMAT, date, exercises, listOf(WorkoutRecord(newId(), "Outside", date, "", exercises = entries.toList())), templates)

    private fun file(name: String, values: List<LoggedValue>) = file(
        listOf(exercise(name, values)), entry(name, values), templates = listOf(TemplateRecord(newId(), "Loop", "", exercises = listOf(entry(name, values)))),
    )

    /** Every value that is filled, by where it stands: what an import must not lose, move to another title or turn into another kind. */
    private fun logged(vararg files: BackupFile): List<String> = files.flatMap { file ->
        (file.workouts.orEmpty().map { it.id to it.exercises } + file.templates.orEmpty().map { it.id to it.exercises }).flatMap { (id, entries) ->
            entries.flatMapIndexed { index, entry ->
                entry.sets.flatMapIndexed { number, set ->
                    set.values.filter { !it.isEmpty }.map { "${id.uppercase()} $index.$number ${it.label.lowercase()} ${it.type} ${it.text ?: it.number}" }
                }
            }
        }
    }.sorted()

    /** Brought in, exported and brought in on a second device. */
    private fun expectRoundTrip(file: BackupFile, selection: ImportSelection = ImportSelection()): Device {
        val (first, second) = Device() to Device()
        first.bring(file, selection = selection)
        assertEquals(logged(file), logged(first.export()))
        second.bring(BackupCoding.read(BackupCoding.json.encodeToString(first.export())), selection = selection)
        assertEquals(logged(file), logged(second.export()))
        return first
    }

    @Test
    fun aRunWithARouteStaysWhatItIs() {
        for (keys in listOf(arrayOf("f1", "f2", "f3", "f4"), arrayOf("f1", "f3", "f4", "f5"), arrayOf("f_00000001", "f_00000002", "f_00000003", "f_00000004"))) {
            assertEquals(listOf("Running"), expectRoundTrip(file("Running", run(*keys))).store.own.map { it.name })
        }
    }

    @Test
    fun theCatalogsFieldsInAnotherOrderAreTheCatalogs() {
        val values = listOf(value("f1", "Heart Rate", "heartRate", 151.0), value("f2", "Duration", "time", 1745.0), value("f3", "Distance (km)", "number", 5.2))
        assertTrue(expectRoundTrip(file("Running", values)).store.own.isEmpty())
    }

    @Test
    fun anElevationIsNoDistance() {
        expectRoundTrip(file("Running", climb))
    }

    @Test
    fun twoOwnExercisesOfOneNameKeepTheirValues() {
        val (first, second) = Device() to Device()
        val (here, coming) = file("Lauf", laps) to file("Lauf", run())
        first.bring(here)
        first.bring(coming)
        second.bring(first.export())
        for (device in listOf(first, second)) {
            assertEquals(logged(here, coming), logged(device.export()))
            assertEquals(listOf("Laps", "Duration", "Distance (km)", "Route", "Avg. Pulse"), device.store.own.single().fields.map { it.label })
        }
    }

    @Test
    fun aBackSquatWithATempoKeepsIt() {
        val sets = file(listOf(exercise("Back Squat", backSquat, "Strength", tracksSets = true)), entry("Back Squat", backSquat, backSquat.take(2)))
        assertEquals(1, expectRoundTrip(sets).store.own.size)
    }

    /** What an import once made of it: the catalog's exercise, and values under keys that mean something else there. */
    @Test
    fun aBackupThatHasThemMixedUpUnderTheCatalogsComesOutRight() {
        expectRoundTrip(
            Device().export().copy(
                workouts = file(
                    null, entry("Running", run(), key = "running"), entry("Back Squat", backSquat, key = "back-squat"), entry("Running", climb, key = "running"),
                ).workouts,
            ),
        )
    }

    @Test
    fun theWorkoutsAloneKeepTheirValues() {
        val file = file("Running", run()).let { it.copy(exercises = it.exercises!! + exercise("Rudern", laps)) }
        // What nothing was logged with stays behind.
        assertEquals(listOf("Running"), expectRoundTrip(file, ImportSelection(exercises = false)).store.own.map { it.name })
        expectRoundTrip(file(null, entry("Running", run()), entry("Rudern", laps, laps)))
    }

    /** Not by the app, but by hand. */
    @Test
    fun aFileWithOneKeyForTwoFieldsComesIn() {
        expectRoundTrip(file("Rudern", listOf(value("f1", "Laps", "number", 12.0), value("f1", "Duration", "time", 900.0), value("f1", "Shoes", "text", "Red"))))
        expectRoundTrip(file("Running", climb.map { it.copy(key = "f1") }))
    }

    @Test
    fun theCoverageBackupKeepsEveryValue() {
        expectRoundTrip(BackupCoding.read(repository.resolve("HippoTrophyTests/Backup/CoverageBackup.json").readText()))
    }

    // What the user is asked

    private val ImportPlan.question: ImportQuestion get() = questions().single()

    @Test
    fun aQuestionStaysOpenUntilEveryFieldHasOneOfItsOwn() {
        val question = Device().plan(file("Exercise Bike", listOf(value("f1", "Resistance", "number", 8.0), value("f2", "Strecke", "number", 12.0)))).question
        val (first, second) = question.fields.map { it.id }
        assertFalse(question.isSettledBy(null))
        assertEquals(Answer.Catalog(emptyMap()), question.catalogsAnswer)
        assertFalse(question.isSettledBy(question.catalogsAnswer))
        assertFalse(question.isSettledBy(Answer.Catalog(mapOf(first to "f3"))))
        assertEquals(listOf("f2"), question.candidates(question.fields[1], mapOf(first to "f3")).map { it.key })
        assertFalse("Two cannot be one.", question.isSettledBy(Answer.Catalog(mapOf(first to "f3", second to "f3"))))
        assertFalse("A duration is no resistance.", question.isSettledBy(Answer.Catalog(mapOf(first to "f1", second to "f2"))))
        assertTrue(question.isSettledBy(Answer.Catalog(mapOf(first to "f3", second to "f2"))))
        assertTrue(question.isSettledBy(Answer.Own))
    }

    @Test
    fun anAnswerPutsTheValueUnderTheCatalogsField() {
        val file = file("Running", listOf(value("f1", "Distance (km)", "number", 5.2), value("f2", "Duration", "time", 1745.0), value("f3", "Avg. Pulse", "heartRate", 151.0)))
        val (first, second) = Device() to Device()
        val question = first.plan(file).question
        val summary = first.bring(file, ImportDecisions(answers = mapOf(question.id to question.catalogsAnswer)))
        assertEquals(1 to 0, summary.exercisesMatchedToCatalog to summary.exercisesAdded)
        second.bring(first.export())
        for (device in listOf(first, second)) {
            assertTrue(device.store.own.isEmpty())
            assertEquals(listOf("Duration" to 1745.0, "Distance (km)" to 5.2, "Heart Rate" to 151.0), device.entries.first().sets.single().values.map { it.label to it.number })
        }
    }

    @Test
    fun whatIsKeptAsTheUsersOwnIsRemembered() {
        val described = file("Running", listOf(value("f2", "Duration", "time", 1745.0), value("f3", "Avg. Pulse", "heartRate", 151.0)))
        for (file in listOf(described, described.copy(exercises = null, workouts = listOf(described.workouts!!.single().let { it.copy(exercises = it.exercises.map { entry -> entry.copy(catalogKey = "running") }) })))) {
            val device = Device()
            val question = device.plan(file).question
            val summary = device.bring(file, ImportDecisions(answers = mapOf(question.id to Answer.Own)))
            assertEquals(setOf(device.store.own.single().id), summary.keptAsOwn)
            val other = Device()
            assertTrue(other.bring(file, ImportDecisions(answers = mapOf(question.id to question.catalogsAnswer))).keptAsOwn.isEmpty())
            // Nobody said so.
            assertTrue(Device().bring(file).keptAsOwn.isEmpty())
        }
        // Neither where only the fields did.
        assertTrue(Device().bring(file("Running", climb)).keptAsOwn.isEmpty())
    }

    @Test
    fun aFieldIsOfferedOnlyWhatItMayBeInEveryWorkout() {
        val file = file(
            null, entry("Exercise Bike", ride, key = "exercise-bike"),
            entry("Exercise Bike", listOf(value("f2", "Distance (km)", "number", 11.0), value("f3", "Resistance", "number", 9.0)), key = "exercise-bike"),
            // Leaves nothing to answer, so it is not asked about.
            entry("Exercise Bike", listOf(value("f2", "Level", "number", 4.0), value("f3", "Resistance", "number", 9.0)), key = "exercise-bike"),
        )
        val question = Device().plan(file).question
        assertEquals(listOf(listOf("Level")), question.fields.map { field -> field.candidates.map { it.label } })
        val device = Device()
        device.bring(file, ImportDecisions(answers = mapOf(question.id to question.catalogsAnswer)))
        assertEquals(listOf("exercise-bike", "exercise-bike", null), device.entries.map { it.catalogKey })
        // A workout that is here already asks nothing.
        assertTrue(device.plan(file).questions().isEmpty())
        assertTrue(Device().plan(file).questions(ImportSelection(workouts = false)).isEmpty())
    }

    // Values left without a field before

    @Test
    fun whatOnlyMayFitOrFindsItsPlaceTakenTakesTheWholeEntryAlong() {
        for (values in listOf(climb, listOf(value("f1", "Duration", "time", 5.0), value("f3", "Duration", "time", 1745.0)))) {
            val device = Device()
            val id = device.leave(device.catalogs("running"), values)
            val before = logged(device.export())
            assertTrue(device.settle())
            assertEquals(before, logged(device.export()))
            assertEquals(device.store.own.single().id, device.entry(id).exerciseId)
            assertFalse(device.settle())
        }
    }

    @Test
    fun anEmptyOneGoes() {
        val device = Device()
        val id = device.leave(device.catalogs("running"), listOf(value("f1", "Duration", "time", 600.0), value("f4", "Route", "text", null)))
        assertTrue(device.settle())
        assertTrue(device.store.own.isEmpty())
        assertEquals(listOf("Duration", "Distance (km)", "Heart Rate"), device.entry(id).sets.single().values.map { it.label })
    }

    /** More than an exercise can hold: nothing is left out for that. */
    @Test
    fun anEntryWithSevenValuesKeepsThem() {
        val device = Device()
        val seven = (1..7).map { value("g$it", "Lap $it", "time", it * 60.0) }
        repeat(2) { device.leave(device.catalogs("running"), seven) }
        assertTrue(device.settle())
        device.expectEveryValueHasItsField()
        assertEquals(listOf(7), device.store.own.map { it.fields.size })
        assertFalse(device.settle())
    }

    /** Logged before a field of the user's own exercise got another title: the key, drawn at random, says it is that one still. */
    @Test
    fun aRetitledFieldIsNoSecondOne() {
        val device = Device()
        device.bring(file(listOf(exercise("Dead Hang", listOf(value("f_1a2b3c4d", "Time", "time", null))), exercise("Lauf", laps))))
        val (hang, lauf) = device.store.own
        val id = device.leave(hang, listOf(value("f_1a2b3c4d", "Hold", "time", 45.0)))
        // A counted key says nothing.
        device.leave(lauf, listOf(value("f1", "Distance (km)", "number", 5.2)))
        assertTrue(device.settle())
        device.expectEveryValueHasItsField()
        assertEquals(listOf(listOf("Time"), listOf("Laps", "Duration", "Distance (km)")), device.store.own.map { own -> own.fields.map { it.label } })
        assertEquals(listOf(LoggedValue("f_1a2b3c4d", "Time", "time", number = 45.0)), device.entry(id).sets.single().values)
        assertFalse(device.settle())
    }

    @Test
    fun helpIsNoValueWithoutAField() {
        val device = Device()
        device.leave(device.catalogs("pull-up"), listOf(value("weight", "Assist", "assistance", 25.0), value("reps", "Reps", "reps", 8.0)))
        assertFalse(device.settle())
    }
}
