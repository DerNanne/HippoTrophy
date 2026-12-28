package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.sync.SyncDocument.CatalogSetting
import io.github.dernanne.hippotrophy.sync.SyncDocument.Field
import io.github.dernanne.hippotrophy.sync.SyncDocument.Framing
import io.github.dernanne.hippotrophy.sync.SyncDocument.Photo
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** A document, written into the store: what is read afterwards is the document, and nothing was touched that did not differ. */
class DocumentApplierTest {
    private val catalogHere = newStore.read().catalog

    /** The catalog is the app's own, and the stamps are kept beside the store, not in it. */
    private fun SyncDocument.asRead(catalog: SyncDocument.Catalog = catalogHere) = copy(catalog = catalog, stamps = SyncDocument.Stamps())

    private fun catalogSquat(id: String = "0C0FFEE0-0000-4000-8000-00000000000A") = Exercise(
        id = id, name = "Back Squat", orderIndex = 0, category = "Strength", muscles = emptyList(), secondaryMuscles = emptyList(), tracksSets = true,
        sides = ExerciseSides.Both, offersAssistance = false, fields = Exercise.standardFields, catalogKey = "back-squat",
    )

    // Reading after applying gives the document

    @Test
    fun aNewStoreReadsAsTheDocument() {
        val result = newStore.applying(coverageDocument)
        assertEquals(DocumentApplier.Report(), result.report)
        assertSame(coverageDocument.asRead(), result.store.read())
    }

    /** An app older than the catalog the document was written with keeps what it can, and says what it cannot. */
    @Test
    fun aStoreWithoutTheCatalogKeepsKeysAndNames() {
        val result = StoreContents().applying(coverageDocument)
        assertEquals(coverageDocument.catalogSettings.keys, result.report.unknownCatalogKeys)
        assertSame(coverageDocument.copy(catalogSettings = emptyMap()).asRead(SyncDocument.Catalog(EXPORT_BUILD)), result.store.read())
    }

    /** The same data under other ids, as another installation has them: everything of its own goes, everything of the document comes. */
    @Test
    fun aForeignStoreReadsAsTheDocument() {
        // Another first letter for all of them: no id is shared.
        val foreign = SyncDocument.read(
            Regex("\"[0-9a-f]([0-9a-f]{7}(-[0-9a-f]{4}){3}-[0-9a-f]{12})\"").replace(coverageDocument.encoded().decodeToString(), "\"c$1\"").encodeToByteArray(),
        )
        assertTrue((foreign.workouts.keys intersect coverageDocument.workouts.keys).isEmpty() && (foreign.exercises.keys intersect coverageDocument.exercises.keys).isEmpty())
        val store = newStore.applying(foreign).store
        val result = store.applying(coverageDocument)
        assertSame(coverageDocument.asRead(), result.store.read())
        assertEquals(foreign.workouts.size + foreign.templates.size, result.changes.workouts.deleted.size)
    }

    /**
     * What the web app makes of the sample with every edit it knows. If it did
     * not read as it was written, this app would take the difference for a
     * change of its own.
     */
    @Test
    fun aDocumentEditedInTheWebAppReadsAsItIs() {
        val edited = documentOf("web-edited-document.json")
        assertNotEquals(coverageDocument.asRead(), edited.asRead())
        for (store in listOf(coverageStore, newStore)) {
            val result = store.applying(edited)
            assertEquals(DocumentApplier.Report(), result.report)
            assertSame(edited.asRead(), result.store.read())
        }
    }

    // Only what differs

    /** Told to write all of it, the applier finds nothing to write. */
    @Test
    fun aDocumentTheStoreAlreadyHoldsTouchesNothing() {
        assertTrue(coverageStore.applying(coverageStore.read(), from = SyncDocument(), photos = emptySet()).changes.isEmpty)
        // Nor where the list has the sets in another order than they stand in.
        val turned = coverageStore.copy(sessions = coverageStore.sessions.map { it.copy(entries = it.entries.map { entry -> entry.copy(sets = entry.sets.reversed()) }) })
        assertTrue(turned.applying(turned.read(), from = SyncDocument(), photos = emptySet()).changes.isEmpty)
        // Nor for the part of a second the document does not carry.
        val between = coverageStore.copy(sessions = coverageStore.sessions.map { it.copy(workout = it.workout.copy(date = it.workout.date.plusMillis(400))) })
        assertTrue(between.applying(between.read(), from = SyncDocument(), photos = emptySet()).changes.isEmpty)
    }

    @Test
    fun oneChangedValueIsOneChangedEntry() {
        val reading = coverageStore.read()
        val changed = reading.changing(reading.firstLogged()) { set -> set.copy(values = set.values.map { if (it.number != null) it.copy(number = 123.5) else it }) }
        val result = coverageStore.applying(changed)
        val put = result.changes.entries.put.single()
        val before = coverageStore.sessions.flatMap { it.entries }.single { it.id == put.id }
        assertEquals(before.sets.map { it.id }, put.sets.map { it.id })
        assertEquals(before, put.copy(sets = before.sets))
        assertTrue(result.changes.workouts.isEmpty && result.changes.entries.deleted.isEmpty() && result.changes.exercises.isEmpty)
        assertSame(changed, result.store.read())
    }

    /** What the device changed since the reading is its own, and stays. */
    @Test
    fun aRecordThatDoesNotDifferIsLeftAsTheStoreHasIt() {
        val reading = coverageStore.read()
        val (typed, other) = reading.workouts.keys.sorted()
        val store = coverageStore.copy(
            sessions = coverageStore.sessions.map { if (SyncID.of(it.workout.id) == typed) it.copy(workout = it.workout.copy(notes = "Typed while the sync ran.")) else it },
        )
        val changed = reading.copy(workouts = reading.workouts + (other to reading.workouts.getValue(other).copy(notes = "From another device.")))
        val after = store.applying(changed, from = reading).store.read()
        assertEquals("Typed while the sync ran.", after.workouts.getValue(typed).notes)
        assertEquals("From another device.", after.workouts.getValue(other).notes)
    }

    // Every kind of change

    /** One store, one change after the other, each made on the last reading and each read back as it was made. */
    @Test
    fun everyChangeReadsBackAsItWasMade() {
        var store = coverageStore
        for ((name, change) in changes) {
            val reading = store.read()
            val changed = reading.change()
            assertNotEquals("$name changes nothing", reading, changed)
            val result = store.applying(changed, from = reading, photos = emptySet())
            assertEquals(name, DocumentApplier.Report(), result.report)
            assertSame(changed, result.store.read(), name)
            store = result.store
        }
    }

    private val changes: List<Pair<String, SyncDocument.() -> SyncDocument>> = listOf(
        "a set added" to {
            changing(firstLogged().first) { it.copy(sets = it.sets + it.sets.last().copy(id = id("f", 100), done = false, doneAt = null, timing = null)) }
        },
        "a set removed" to { changing(firstLogged().first) { it.copy(sets = it.sets.drop(1)) } },
        "the sets of an entry logged left and right" to {
            changing(firstLogged().first) { entry ->
                val sets = listOf("left", "right", "left", "right", "left").mapIndexed { index, side ->
                    entry.sets.first().copy(id = id("f", 200 + index), side = side, effort = 8.0, sideOrder = if (side == "right") 0 else 1, doneAt = moment("2026-09-28T16:10:00Z").plusSeconds(index * 60L))
                }
                entry.copy(mode = "perSide", startSide = "right", sets = sets)
            }
        },
        "the entries of a workout in another order" to { changingWorkout({ it.exercises.size > 1 }) { it.copy(exercises = it.exercises.reversed()) } },
        "an entry removed" to { changingWorkout({ it.exercises.size > 1 }) { it.copy(exercises = it.exercises.dropLast(1)) } },
        "an entry of an own exercise and one of a catalog exercise added" to {
            val key = catalog.exercises.keys.min()
            val first = entry(id("f", 300), ExerciseRef.Own(exercises.keys.min()), sets = listOf(set(id("f", 301), 20.0), set(id("f", 302), 22.5)))
            val last = entry(id("f", 303), ExerciseRef.Catalog(key), catalog.exercises.getValue(key).name, listOf(set(id("f", 304), 40.0)))
            changingWorkout({ it.exercises.isNotEmpty() }) { it.copy(exercises = listOf(first) + it.exercises + last) }
        },
        "two entries made a superset, with notes and instructions" to {
            changingWorkout({ it.exercises.size > 1 }) {
                it.copy(
                    exercises = it.exercises.mapIndexed { index, entry ->
                        if (index > 1) entry else entry.copy(
                            superset = id("6", 1), notes = "Felt heavy.", instructions = "Slow on the way down.", effortScale = "rir", assistance = "machine",
                            sets = entry.sets.mapIndexed { number, set -> set.copy(supersetPosition = number * 2 + index) },
                        )
                    },
                )
            }
        },
        "a workout's name, date, notes and duration changed" to {
            changingWorkout({ true }) { it.copy(name = "Legs, late", date = moment("2026-09-30T19:30:00Z"), notes = "Short on time.", durationSeconds = 1830) }
        },
        "a workout deleted, with what was measured" to { copy(workouts = workouts - workouts.keys.min(), measurements = measurements - workouts.keys.min()) },
        "a workout added, in a gym and measured" to {
            val key = catalog.exercises.keys.max()
            val added = workout("Pull", entry(id("f", 400), ExerciseRef.Catalog(key), catalog.exercises.getValue(key).name, listOf(set(id("f", 401), 50.0))))
            copy(
                workouts = workouts + (id("d", 1) to added.copy(gym = gyms.keys.min(), durationSeconds = 3000)),
                measurements = measurements + (id("d", 1) to SyncDocument.Measurements(energy = SyncDocument.Energy(280, 70))),
            )
        },
        "what was measured changed, and for another workout taken away" to {
            val (first, second) = measurements.keys.sorted()
            val rate = SyncDocument.HeartRate(131, 158, listOf(SyncDocument.HeartRatePart(moment("2026-09-24T18:00:00Z"), 10, listOf(120, 131, 142))))
            copy(measurements = measurements - second + (first to SyncDocument.Measurements(heartRate = rate)))
        },
        "a workout no longer from Apple Health" to { changingWorkout({ it.healthImport != null }) { it.copy(healthImport = null) } },
        "an own exercise renamed" to { changingExercise(usedExercise()) { it.copy(name = "Renamed Elsewhere") } },
        "an own exercise with other fields, muscles and rest" to {
            changingExercise(exercises.keys.min()) {
                it.copy(
                    fields = (listOf(it.fields[0].copy(label = "Load")) + it.fields.drop(1) + Field("f_0a1b2c3d", "Incline", "number")).reversed(),
                    muscleGroupNames = listOf("back", "biceps"), secondaryMuscleGroupNames = listOf("forearms"), restSeconds = 75, sides = "either",
                    offersAssistance = true, category = "Isometrics", tracksSets = false,
                )
            }
        },
        "an own exercise deleted, its entries saying their name now" to {
            val gone = usedExercise()
            val name = exercises.getValue(gone).name
            copy(exercises = exercises - gone).changingEntries { if (it.exercise == ExerciseRef.Own(gone)) it.copy(name = name) else it }
        },
        "an own exercise added" to {
            copy(exercises = exercises + (id("e", 1) to exercise("Sled Push", Field("weight", "Weight", "weight"), Field("f_9f8e7d6c", "Metres", "number"))))
        },
        "a rest set on one catalog exercise and taken off another" to {
            val free = catalog.exercises.keys.sorted().first { it !in catalogSettings }
            copy(catalogSettings = catalogSettings - catalogSettings.keys.min() + (free to CatalogSetting(restSeconds = 45)))
        },
        "a machine added, standing in a gym and used in a workout" to {
            val (machine, gym) = id("a", 1) to gyms.keys.min()
            copy(machines = machines + (machine to SyncDocument.Machine("Cable Tower")), gyms = gyms + (gym to gyms.getValue(gym).let { it.copy(machines = (it.machines + machine).sorted()) }))
                .changingWorkout({ it.exercises.isNotEmpty() }) { it.copy(gym = gym, exercises = listOf(it.exercises.first().copy(machine = machine)) + it.exercises.drop(1)) }
        },
        "a gym renamed, with other machines" to {
            copy(gyms = gyms + (gyms.keys.min() to gyms.getValue(gyms.keys.min()).let { SyncDocument.Gym("Harbour Gym", it.machines.drop(1)) }))
        },
        "a machine deleted, wherever it stood and was used" to {
            val gone = machines.keys.sorted().first { id -> gyms.values.any { id in it.machines } }
            copy(machines = machines - gone, gyms = gyms.mapValues { it.value.copy(machines = it.value.machines - gone) })
                .changingEntries { if (it.machine == gone) it.copy(machine = null) else it }
        },
        "a gym deleted, wherever was trained there" to {
            val gone = workouts.toSortedMap().values.firstNotNullOf { it.gym }
            copy(
                gyms = gyms - gone, workouts = workouts.mapValues { (_, it) -> if (it.gym == gone) it.copy(gym = null) else it },
                templates = templates.mapValues { (_, it) -> if (it.gym == gone) it.copy(gym = null) else it },
            )
        },
        "a photo framed anew, and one taken away" to {
            val machine = machines.keys.first { machines.getValue(it).photo != null }
            val exercise = exercises.keys.first { exercises.getValue(it).photo != null }
            copy(machines = machines + (machine to machines.getValue(machine).let { it.copy(photo = it.photo!!.copy(framing = Framing(0.3, 0.6, 2.0))) }))
                .changingExercise(exercise) { it.copy(photo = null) }
        },
        "a template renamed, with a gym and other entries" to {
            val key = catalog.exercises.keys.min()
            changingTemplate(templateOrder.first { templates.getValue(it).exercises.isNotEmpty() }) {
                val added = entry(id("f", 500), ExerciseRef.Catalog(key), catalog.exercises.getValue(key).name, listOf(set(id("f", 501), 30.0, done = false)))
                it.copy(name = "Push, short", notes = "When there is no time.", gym = gyms.keys.min(), exercises = it.exercises.dropLast(1) + added)
            }
        },
        "the shelf in another order" to { copy(templateOrder = templateOrder.reversed()) },
        "a template deleted and one brought back" to {
            val (leaving, back) = templateOrder.last() to templates.keys.sorted().first { templates.getValue(it).deletedAt != null }
            changingTemplate(leaving) { it.copy(deletedAt = moment("2026-10-03T09:00:00Z")) }.changingTemplate(back) { it.copy(deletedAt = null) }
                .copy(templateOrder = listOf(back) + templateOrder.dropLast(1))
        },
        "two templates planned, each for a day" to {
            changingTemplate(templateOrder[0]) { it.copy(plannedFor = LocalDate.of(2026, 10, 9)) }.changingTemplate(templateOrder[1]) { it.copy(plannedFor = LocalDate.of(2026, 10, 6)) }
        },
        "a planned workout moved to another day" to { changingTemplate(templateOrder[0]) { it.copy(plannedFor = LocalDate.of(2026, 11, 2)) } },
        "a planned workout kept for good" to { changingTemplate(templateOrder[0]) { it.copy(plannedFor = null) } },
        "a template added, first on the shelf, and one deleted for good" to {
            val gone = templates.keys.sorted().first { templates.getValue(it).deletedAt != null }
            val added = SyncDocument.Template("Core", "", exercises = listOf(entry(id("f", 600), ExerciseRef.Own(exercises.keys.min()))))
            copy(templates = templates - gone + (id("7", 1) to added), templateOrder = listOf(id("7", 1)) + templateOrder)
        },
        "a set timed, and others no longer" to {
            val timing = SyncDocument.Timing(moment("2026-09-28T16:20:00Z"), listOf(SyncDocument.Pause(moment("2026-09-28T16:20:30Z"), moment("2026-09-28T16:20:45Z"))), 90)
            changingEntries { it.copy(sets = it.sets.map { set -> set.copy(timing = null) }) }
                .let { without -> without.changing(without.firstLogged()) { it.copy(timing = timing) } }
        },
    )

    // Names

    @Test
    fun aRenameReachesEveryEntryButThoseNamedOtherwise() {
        val exercise = ExerciseRef.Own(id("e", 1))
        val document = SyncDocument(
            catalog = SyncDocument.Catalog(EXPORT_BUILD), exercises = mapOf(exercise.id to exercise("Sled Push")),
            workouts = mapOf(
                id("d", 1) to workout("Legs", entry(id("f", 1), exercise)), id("d", 2) to workout("Legs", entry(id("f", 2), exercise, "Sled Drive")),
            ),
        )
        val store = StoreContents().applying(document).store
        assertSame(document, store.read())
        val renamed = document.changingExercise(exercise.id) { it.copy(name = "Sled Push, Heavy") }
        val after = store.applying(renamed).store
        assertEquals(listOf("Sled Push, Heavy", "Sled Drive"), after.sessions.flatMap { it.entries }.map { it.name })
        assertSame(renamed, after.read())
    }

    /** The entries stay, with what was logged and under their name; no exercise is made up for them. */
    @Test
    fun theEntriesOfADeletedExerciseStandWithoutIt() {
        val document = SyncDocument(
            catalog = SyncDocument.Catalog(EXPORT_BUILD),
            workouts = mapOf(id("d", 1) to workout("Legs", entry(id("f", 1), ExerciseRef.Own(id("e", 1)), "Sled Push", listOf(set(id("f", 2), 80.0))))),
        )
        val store = StoreContents().applying(document).store
        assertTrue(store.exercises.isEmpty())
        assertEquals(id("e", 1).stored to "Sled Push", store.sessions.single().entries.single().let { it.exerciseId to it.name })
        assertSame(document, store.read())
    }

    @Test
    fun anExerciseThatIsTheCatalogsHereIsLeftToTheCatalog() {
        val store = StoreContents(exercises = listOf(catalogSquat()))
        val reading = store.read()
        val document = reading.copy(exercises = mapOf(SyncID.of(catalogSquat().id) to exercise("My Squat").copy(restSeconds = 30)))
        assertTrue(store.applying(document).changes.isEmpty)
    }

    // What cannot be written

    @Test
    fun anEntryNobodyCanNameEndsTheApply() {
        val reading = coverageStore.read()
        val nameless = entry(id("f", 1), ExerciseRef.Own(id("e", 9)))
        val broken = reading.changingWorkout({ true }) { it.copy(exercises = it.exercises + nameless) }.copy(machines = emptyMap())
        assertEquals(nameless.id, assertThrows(StoreProblem.UnnamedEntry::class.java) { coverageStore.applying(broken) }.id)
    }

    /** The database keeps an entry's id once: the second workout with it would take the entry out of the first. */
    @Test
    fun anEntryInTwoWorkoutsEndsTheApply() {
        val twin = entry(id("f", 1), ExerciseRef.Catalog("back-squat"), "Back Squat")
        val document = SyncDocument(workouts = mapOf(id("d", 1) to workout("Legs", twin), id("d", 2) to workout("Legs", twin)))
        assertEquals("entries", assertThrows(StoreProblem.Twice::class.java) { newStore.applying(document) }.kind)
        // Nor may it be in one the device made since, and the sync has not seen.
        val since = WorkoutWithEntries(Workout(name = "Since", date = Instant.EPOCH, notes = ""), emptyList())
        val store = StoreContents(sessions = listOf(since.copy(entries = listOf(Entry(id = twin.id.stored, workoutId = since.workout.id, orderIndex = 0, exerciseId = id("e", 1).stored, name = "Squat")))))
        assertThrows(StoreProblem.Twice::class.java) { store.applying(SyncDocument(workouts = document.workouts - id("d", 2)), from = SyncDocument()) }
    }

    @Test
    fun oneIdForATemplateAndAWorkoutEndsTheApply() {
        val document = SyncDocument(workouts = mapOf(id("d", 1) to workout()), templates = mapOf(id("d", 1) to SyncDocument.Template("Legs", "", exercises = emptyList())))
        assertThrows(StoreProblem.Twice::class.java) { newStore.applying(document) }
    }

    /** An entry that moved is the same row in another workout, also where its old one goes. */
    @Test
    fun anEntryMayMoveToAnotherWorkout() {
        val moving = entry(id("f", 1), ExerciseRef.Catalog("back-squat"), "Back Squat", listOf(set(id("f", 2), 80.0)))
        val before = SyncDocument(workouts = mapOf(id("d", 1) to workout("Legs", moving), id("d", 2) to workout("Push")))
        val store = newStore.applying(before).store
        val after = store.read().copy(workouts = mapOf(id("d", 2) to workout("Push", moving)))
        val result = store.applying(after)
        assertEquals(id("d", 2).stored, result.changes.entries.put.single().workoutId)
        assertSame(after, result.store.read())
    }

    /** What this app does not know becomes what the iPhone makes of it. */
    @Test
    fun unknownKindsBecomeThePlainOnes() {
        val odd = entry(id("f", 1), ExerciseRef.Own(id("e", 1))).copy(mode = "threeSided", assistance = "drone", effortScale = "stars")
        val store = StoreContents().applying(SyncDocument(exercises = mapOf(id("e", 1) to exercise("Sled Push").copy(sides = "three")), workouts = mapOf(id("d", 1) to workout("Legs", odd)))).store
        val read = store.read()
        assertEquals("both", read.exercises.values.single().sides)
        assertEquals(listOf("bilateral", "unassisted", "off"), read.workouts.values.single().exercises.single().let { listOf(it.mode, it.assistance, it.effortScale) })
    }

    // Days and the shelf

    /** Its day is the same, so the moment stays. Another day begins where the device is at home. */
    @Test
    fun aPlannedDayKeepsItsMomentUntilTheDayIsAnother() {
        val berlin = ZoneId.of("Europe/Berlin")
        val planned = Workout(name = "Legs", date = Instant.EPOCH, notes = "", isTemplate = true, plannedFor = moment("2026-12-16T05:00:00.500Z"))
        val store = StoreContents(sessions = listOf(WorkoutWithEntries(planned, emptyList())))
        val id = SyncID.of(planned.id)
        val renamed = store.applying(store.read(berlin).changingTemplate(id) { it.copy(name = "Legs, heavy") }, store.read(berlin), berlin).store
        assertEquals("Legs, heavy" to planned.plannedFor, renamed.sessions.single().workout.let { it.name to it.plannedFor })
        val moved = renamed.applying(renamed.read(berlin).changingTemplate(id) { it.copy(plannedFor = LocalDate.of(2026, 12, 18)) }, renamed.read(berlin), berlin).store
        assertEquals(moment("2026-12-17T23:00:00Z"), moved.sessions.single().workout.plannedFor)
    }

    /** One device made it while the other sorted: it stands behind the listed ones, never among them. */
    @Test
    fun aTemplateTheOrderDoesNotKnowStandsBehindTheOthers() {
        val ids = (0..2).map { id("7", it) }
        val document = SyncDocument(templates = ids.associateWith { SyncDocument.Template("Template $it", "", exercises = emptyList()) }, templateOrder = listOf(ids[2], ids[0]))
        assertEquals(listOf(ids[2], ids[0], ids[1]), StoreContents().applying(document).store.read(ZoneOffset.UTC).templateOrder)
    }

    // Photos

    private fun photo(text: String, framing: Framing? = null) = Photo(photoHash(text.encodeToByteArray()), framing)

    @Test
    fun aPhotoNotAtHandWaitsWithThePictureThatWasThere() {
        val machine = Machine(name = "Cable Tower")
        val store = StoreContents(machines = listOf(machine), photos = mapOf(machine.id to photo("old")))
        val reading = store.read()
        val new = photo("new", Framing(0.2, 0.4, 3.0))
        val changed = reading.copy(machines = mapOf(SyncID.of(machine.id) to SyncDocument.Machine("Cable Tower", new)))
        val waiting = store.applying(changed, photos = emptySet())
        assertEquals(setOf(new.hash), waiting.report.awaitedPhotos)
        assertEquals(reading, waiting.store.read())
        val done = store.applying(changed, photos = setOf(new.hash))
        assertEquals(listOf(StoreChanges.NewPhoto(machine.id, new, isNewPicture = true)), done.changes.photos)
        assertEquals(changed, done.store.read())
    }

    /** Those of records that differ, without the pictures those records already have. */
    @Test
    fun thePhotosAnApplyNeedsAreKnownBeforehand() {
        val (kept, replaced, untouched) = List(3) { Machine(name = "Machine $it") }
        val store = StoreContents(
            exercises = listOf(catalogSquat()), machines = listOf(kept, replaced, untouched),
            photos = listOf(kept, replaced, untouched).associate { it.id to photo(it.name) },
        )
        val reading = store.read()
        val changed = reading.copy(
            machines = reading.machines + mapOf(
                SyncID.of(kept.id) to SyncDocument.Machine(kept.name, photo(kept.name, Framing(0.1, 0.9, 2.0))),
                SyncID.of(replaced.id) to SyncDocument.Machine(replaced.name, photo("another picture")),
                id("a", 1) to SyncDocument.Machine("Sled", photo("the sled")),
            ),
            exercises = mapOf(id("e", 1) to exercise("Sled Push", photo = photo("the push"))),
            catalogSettings = mapOf("back-squat" to CatalogSetting(photo = photo("the squat")), "unheard-of" to CatalogSetting(photo = photo("nothing here"))),
        )
        val needed = DocumentApplier(changed, reading, store, ZoneOffset.UTC, isAtHand = { false }).photosNeeded()
        assertEquals(listOf("another picture", "the sled", "the push", "the squat").map { photo(it).hash }.toSet(), needed)
        assertEquals(changed.copy(catalogSettings = changed.catalogSettings - "unheard-of"), store.applying(changed, photos = needed).store.read())
    }

    @Test
    fun aPhotoGoesWithItsOwner() {
        val machine = Machine(name = "Cable Tower")
        val store = StoreContents(machines = listOf(machine), photos = mapOf(machine.id to photo("old")))
        assertEquals(setOf(machine.id), store.applying(store.read().copy(machines = emptyMap())).changes.deletedPhotos)
    }

    // Changing a document

    private fun SyncDocument.changingEntries(change: (SyncDocument.Entry) -> SyncDocument.Entry) = copy(
        workouts = workouts.mapValues { (_, it) -> it.copy(exercises = it.exercises.map(change)) },
        templates = templates.mapValues { (_, it) -> it.copy(exercises = it.exercises.map(change)) },
    )

    private fun SyncDocument.changing(entry: SyncID, change: (SyncDocument.Entry) -> SyncDocument.Entry) = changingEntries { if (it.id == entry) change(it) else it }

    private fun SyncDocument.changing(place: Pair<SyncID, SyncID>, change: (SyncDocument.LoggedSet) -> SyncDocument.LoggedSet) =
        changing(place.first) { it.copy(sets = it.sets.map { set -> if (set.id == place.second) change(set) else set }) }

    private fun SyncDocument.changingWorkout(which: (SyncDocument.Workout) -> Boolean, change: (SyncDocument.Workout) -> SyncDocument.Workout): SyncDocument {
        val (id, workout) = workouts.toSortedMap().entries.first { which(it.value) }
        return copy(workouts = workouts + (id to change(workout)))
    }

    private fun SyncDocument.changingTemplate(id: SyncID, change: (SyncDocument.Template) -> SyncDocument.Template) = copy(templates = templates + (id to change(templates.getValue(id))))

    private fun SyncDocument.changingExercise(id: SyncID, change: (SyncDocument.Exercise) -> SyncDocument.Exercise) = copy(exercises = exercises + (id to change(exercises.getValue(id))))

    /** The first set with a number in the first workout that has one: its entry and itself. */
    private fun SyncDocument.firstLogged(): Pair<SyncID, SyncID> = workouts.toSortedMap().values.flatMap { it.exercises }
        .firstNotNullOf { entry -> entry.sets.find { set -> set.values.any { it.number != null } }?.let { entry.id to it.id } }

    /** An own exercise that entries leave their name to. */
    private fun SyncDocument.usedExercise(): SyncID {
        val used = workouts.values.flatMap { it.exercises }.filter { it.name == null }.map { it.exercise }
        return exercises.keys.sorted().first { ExerciseRef.Own(it) in used }
    }
}
