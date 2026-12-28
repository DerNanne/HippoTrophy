package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.sync.SyncNews.Remark
import io.github.dernanne.hippotrophy.sync.SyncNotice.Change
import io.github.dernanne.hippotrophy.sync.SyncNotice.Item.Action
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// Documents by hand, as short as it goes.

internal val sled = id("e", 1)
internal val legsId = id("d", 1)
internal val pullId = id("d", 2)
internal val shelfId = id("a", 1)
internal val north = id("c", 1)
internal val south = id("c", 2)
internal fun at(minute: Int): Instant = moment("2026-12-14T08:00:00Z").plusSeconds(minute * 60L)
internal fun template(name: String, vararg entries: SyncDocument.Entry, deletedAt: Instant? = null, gym: SyncID? = null) =
    SyncDocument.Template(name, "", gym, deletedAt = deletedAt, exercises = entries.toList())

internal fun gym(name: String, machine: SyncID? = null) = SyncDocument.Gym(name, listOfNotNull(machine))
internal val weightAndReps = arrayOf(SyncDocument.Field("weight", "Weight", "weight"), SyncDocument.Field("reps", "Reps", "reps"))
internal fun energy(active: Int) = SyncDocument.Measurements(energy = SyncDocument.Energy(active))

/** An own exercise, a workout done with it, one without, and a template. */
internal val small = SyncDocument(
    exercises = mapOf(sled to exercise("Sled Push", *weightAndReps)),
    workouts = mapOf(legsId to workout("Legs", entry(id("b", 1), ExerciseRef.Own(sled), sets = listOf(set(id("f", 1), 60.0)))), pullId to workout("Pull")),
    templates = mapOf(id("9", 1) to template("Legs")), templateOrder = listOf(id("9", 1)),
)
internal val threeTemplates = SyncDocument(templates = (1..3).associate { id("9", it) to template("Legs $it") }, templateOrder = (1..3).map { id("9", it) })

/** A gym with a machine, and a workout and a template that know both. */
internal val linked = SyncDocument(
    exercises = mapOf(sled to exercise("Sled Push", *weightAndReps)), machines = mapOf(shelfId to SyncDocument.Machine("Sled")),
    gyms = mapOf(north to gym("North", shelfId)),
    workouts = mapOf(legsId to workout("Legs", entry(id("b", 1), ExerciseRef.Own(sled)).copy(machine = shelfId)).copy(gym = north)),
    templates = mapOf(id("9", 1) to template("Legs", entry(id("b", 2), ExerciseRef.Own(sled)).copy(machine = shelfId), gym = north)), templateOrder = listOf(id("9", 1)),
)

internal fun SyncDocument.workout(id: SyncID, change: (SyncDocument.Workout) -> SyncDocument.Workout) = copy(workouts = workouts + (id to change(workouts.getValue(id))))
internal fun SyncDocument.note(id: SyncID, notes: String) = workout(id) { it.copy(notes = notes) }
internal fun SyncDocument.with(id: SyncID, gym: SyncDocument.Gym) = copy(gyms = gyms + (id to gym))
internal fun SyncDocument.with(id: SyncID, workout: SyncDocument.Workout) = copy(workouts = workouts + (id to workout))

/** The record, and nothing else: what pointed at it still does. */
internal fun SyncDocument.without(id: SyncID) = copy(
    exercises = exercises - id, machines = machines - id, gyms = gyms - id, templates = templates - id, workouts = workouts - id, measurements = measurements - id,
    templateOrder = templateOrder - id,
)

/** What the user is told of what other devices did, and what taking it back makes of it. Without a store: that is [SyncRunNoticeTest]. After the iOS app's `SyncNoticeTests`. */
class SyncNoticeTest {
    /** One device between runs: what it holds, and the notice it shows. */
    private class Device(document: SyncDocument) {
        var anchor = SyncAnchor(datasetId = newSyncID(), etag = "1-a", base = document, own = document, reading = document)
        var notice: SyncNotice? = null
        private var revision = 1
        private var minute = 0
        val store get() = anchor.reading
        val items get() = notice!!.items
        val texts get() = notice?.items.orEmpty().map { it.text }
        fun notes(id: SyncID) = store.workouts[id]?.notes

        /** The user does something here. */
        fun change(change: (SyncDocument) -> SyncDocument) {
            minute += 1
            anchor = anchor.stamped(change(store), withHealthData = true, at(100 + minute))
        }

        /** Another device did something to what the server has, and a run brings it here. */
        fun receive(stamp: Int = 500, change: (SyncDocument) -> SyncDocument): SyncNews? {
            val new = change(anchor.base)
            val server = new.changed { new.differingFrom(anchor.base).filter(new::holds).forEach { stamp(it, at(stamp)) } }
            revision += 1
            val plan = SyncPlan.of(anchor, server, "$revision-a", withHealthData = true)
            val next = plan.anchor(withHealthData = true)
            val news = plan.news(next)
            if (news != null) notice = SyncNotice.after(news, notice)
            revision += 1
            anchor = next.confirming(next.own, "$revision-a")
            return news
        }

        fun undo(item: SyncRecord? = null, evenIfChanged: Boolean = false): SyncNotice.Undo {
            val undo = notice!!.undoing(item, evenIfChanged, store.copy(redirects = anchor.own.redirects))
            minute += 1
            anchor = anchor.copy(own = anchor.own.copy(redirects = undo.target.redirects)).stamped(undo.target, withHealthData = true, at(600 + minute))
            notice = notice?.having(undo, store)
            return undo
        }
    }

    private val legs = SyncRecord(SyncRecord.Kind.Workouts, legsId)
    private val pull = SyncRecord(SyncRecord.Kind.Workouts, pullId)
    private val gym = SyncRecord(SyncRecord.Kind.Gyms, north)
    private val machine = SyncRecord(SyncRecord.Kind.Machines, shelfId)
    private val exercise = SyncRecord(SyncRecord.Kind.Exercises, sled)

    /** All but the stamps, which say when, and where ids went. */
    private fun assertStands(expected: SyncDocument, device: Device) = assertEquals(emptySet<SyncRecord>(), device.store.differingFrom(expected))

    // What it says

    @Test
    fun eachThingIsSaidByItsNameAndWhatIsDifferent() {
        val device = Device(small)
        device.receive { server ->
            server.workout(legsId) { it.copy(notes = "From the web", exercises = listOf(it.exercises[0].copy(sets = listOf(set(id("f", 1), 70.0))))) }.without(pullId).with(north, gym("North"))
        }
        assertEquals(listOf(Change.Deleted, Change.Changed, Change.Added), device.items.map { it.change })
        assertEquals(listOf("Pull of 14 Dec was deleted.", "Legs of 14 Dec was changed.", "Gym North was added."), device.texts)
        assertEquals(listOf(emptyList(), listOf("notes", "sets"), emptyList()), device.items.map { it.differences })
        assertTrue(device.items.all { it.cameHere && !it.isWarning && !it.isOvertaken })
    }

    @Test
    fun whatWasMeasuredIsSaidWithItsWorkout() {
        val device = Device(small)
        device.receive { it.copy(measurements = mapOf(legsId to energy(300))) }
        assertEquals(listOf("Legs of 14 Dec was changed."), device.texts)
        assertEquals(legs to listOf("heart rate and calories"), device.items[0].let { it.id to it.differences })
        device.undo(legs)
        assertTrue(device.store.measurements.isEmpty())
        assertNull(device.notice)
    }

    /** Nobody changed a hundred workouts: somebody deleted a gym. */
    @Test
    fun whatOnlyFollowsIsNotSaid() {
        val device = Device(small.with(north, gym("North")).workout(legsId) { it.copy(gym = north) }.workout(pullId) { it.copy(gym = north) })
        val before = device.store
        device.receive { server ->
            val sledPush = server.exercises.getValue(sled)
            server.without(north).without(id("9", 1)).workout(pullId) { it.copy(gym = null) }.workout(legsId) { workout ->
                val entry = workout.exercises[0]
                val sets = entry.sets.map { set -> set.copy(values = set.values.map { if (it.key == "weight") it.copy(label = "Load") else it }) }
                workout.copy(gym = null, exercises = listOf(entry.copy(sets = sets)))
            }.copy(exercises = mapOf(sled to sledPush.copy(fields = sledPush.fields.map { if (it.key == "weight") it.copy(label = "Load") else it })))
        }
        assertEquals(listOf("Template Legs was deleted.", "Gym North was deleted.", "Exercise Sled Push was changed."), device.texts)
        // Taken back, they go along.
        device.undo(gym)
        assertEquals(listOf(north, north), device.store.workouts.values.map { it.gym })
        device.undo()
        assertStands(before, device)
        assertNull(device.notice)
    }

    @Test
    fun aTemplateThrownAwayIsDeletedAndWhatBecomesOfItInTheTrashIsNoNews() {
        val device = Device(threeTemplates)
        val (id, before) = id("9", 1) to device.store
        fun thrownAway(server: SyncDocument) = server.copy(templates = server.templates + (id to template("Legs 1", deletedAt = at(1))), templateOrder = server.templateOrder - id)
        device.receive(change = ::thrownAway)
        assertEquals(listOf(Change.Deleted), device.items.map { it.change })
        device.undo()
        assertStands(before, device)
        device.receive(change = ::thrownAway)
        device.receive { it.without(id) }
        assertEquals(listOf(Change.Deleted), device.items.map { it.change })
        // Gone for good, it comes back all the same.
        assertTrue(device.undo().overtaken.isEmpty())
        assertStands(before, device)
    }

    @Test
    fun whatHappensToATemplateInTheTrashIsNoNews() {
        val old = Device(threeTemplates.copy(templates = threeTemplates.templates + (id("9", 9) to template("Old", deletedAt = at(-60)))))
        old.receive { it.without(id("9", 9)) }
        assertNull(old.notice)
        // Made and thrown away on the other device: nobody saw it here.
        val device = Device(threeTemplates)
        device.receive { server ->
            server.copy(
                templates = server.templates + (id("9", 9) to template("Legs B", deletedAt = at(1))) + (id("9", 8) to template("Legs C")),
                templateOrder = server.templateOrder + id("9", 8),
            )
        }
        assertEquals(listOf("Template Legs C was added."), device.texts)
    }

    @Test
    fun theFirstTimeIsNoNews() {
        val anchor = SyncAnchor.begin(null, newSyncID(), "1-a", small, isKnown = false, SyncDocument(), withHealthData = true, choice = null, at(1))!!
        val plan = SyncPlan.of(anchor, small, "1-a", withHealthData = true)
        val news = plan.news(plan.anchor(withHealthData = true))!!
        assertTrue(news.report.serverCreated.isNotEmpty() && news.stands.records.isEmpty())
        assertNull(SyncNotice.after(news, null))
    }

    // Both sides

    @Test
    fun ofTwoVersionsTheOtherOneCanBeHad() {
        for (thisOneIsLater in listOf(true, false)) {
            val device = Device(small)
            device.change { it.note(legsId, "From here") }
            device.receive(if (thisOneIsLater) 5 else 500) { it.note(legsId, "From there") }
            val (here, there) = listOf("This phone's version stands.", "The other device's version stands.")
                .map { listOf("Legs of 14 Dec was changed here and on another device. $it") }
            val states = listOf("From here" to here, "From there" to there).let { if (thisOneIsLater) it else it.reversed() }
            assertEquals(states[0], device.notes(legsId) to device.texts)
            assertTrue(device.items[0].isWarning)
            assertEquals(listOf("notes"), device.items[0].differences)
            // To and fro, as often as the user likes.
            for (turn in listOf(1, 0)) {
                device.undo(legs)
                assertEquals(states[turn], device.notes(legsId) to device.texts)
            }
        }
    }

    /** What stood here against the other side did not come from there. */
    @Test
    fun takingBackAllLeavesWhatStoodHere() {
        val device = Device(small)
        device.change { it.note(legsId, "From here") }
        device.receive(5) { it.note(legsId, "From there").note(pullId, "From there") }
        device.undo()
        assertEquals("From here" to "", device.notes(legsId) to device.notes(pullId))
        assertTrue("to be looked up", device.notice!!.isClosed)
        assertEquals(listOf(legs), device.items.map { it.id })
    }

    @Test
    fun whatOneSideDeletedAndTheOtherChangedSaysSo() {
        val device = Device(small)
        device.change { it.without(legsId).note(pullId, "From here") }
        device.receive { it.note(legsId, "From there").without(pullId) }
        assertEquals(
            setOf("Legs of 14 Dec was deleted here and changed on another device, so it is back.", "Pull of 14 Dec was deleted on another device and changed here, so it stays."),
            device.texts.toSet(),
        )
        val stays = device.items.first { it.id == pull }
        assertTrue(stays.action == null && !stays.cameHere && stays.isWarning)
        device.undo()
        assertEquals(setOf(pullId), device.store.workouts.keys)
    }

    /** What was measured came from there, and the notes from here stood. */
    @Test
    fun aWorkoutAndWhatWasMeasuredGoEachTheirWay() {
        val device = Device(small)
        device.change { it.note(legsId, "From here") }
        device.receive(5) { it.note(legsId, "From there").copy(measurements = mapOf(legsId to energy(300))) }
        device.undo(legs)
        assertEquals("From there" to energy(300), device.notes(legsId) to device.store.measurements[legsId])

        val other = Device(small)
        other.change { it.copy(measurements = mapOf(legsId to energy(300))) }
        other.receive(5) { it.copy(measurements = mapOf(legsId to energy(200))).note(legsId, "From there") }
        other.undo()
        assertEquals("what won here stays", "" to energy(300), other.notes(legsId) to other.store.measurements[legsId])
    }

    // Two become one

    @Test
    fun whatWentIntoAnotherIsSaidAndStays() {
        val sledge = id("e", 2)
        val device = Device(small.copy(exercises = small.exercises + (sledge to exercise("Sledge", *weightAndReps))))
        device.change { it.with(south, gym("North")) }
        device.receive { server ->
            server.with(north, gym("north")).copy(
                exercises = server.exercises - sled,
                redirects = server.redirects.copy(exercises = mapOf(sled to SyncDocument.ExerciseRedirect(ExerciseRef.Own(sledge), weightAndReps.map { SyncDocument.FieldMove(it.key, it.key) }))),
            ).workout(legsId) { it.copy(exercises = it.exercises.map { entry -> entry.copy(exercise = ExerciseRef.Own(sledge)) }) }
        }
        assertEquals(listOf("Exercise Sled Push was merged into Sledge.", "Gym North was there twice and is one now."), device.texts)
        assertTrue(device.items.all { !it.cameHere && it.action == null && !it.isWarning })
        assertNull(device.notice!!.undoQuestion)
        val after = device.store
        device.undo()
        assertStands(after, device)
    }

    @Test
    fun anExerciseThatGotANumberSaysWhy() {
        val device = Device(small)
        device.change { it.copy(exercises = it.exercises + (id("e", 3) to exercise("Hop", *weightAndReps))) }
        device.receive { it.copy(exercises = it.exercises + (id("e", 2) to exercise("Hop", SyncDocument.Field("time", "Time", "duration")))) }
        assertTrue(device.texts.toString(), "Exercise Hop 2 got its number because another exercise of that name logs something else." in device.texts)
        val numbered = device.store.exercises.entries.first { it.value.name == "Hop 2" }.key
        device.receive { it.without(numbered) }
        val item = device.items.first { it.id == SyncRecord(SyncRecord.Kind.Exercises, numbered) }
        assertEquals(Triple(Change.Deleted, Action.BringBack, null), Triple(item.change, item.action, item.remark))
        device.undo(item.id)
        assertTrue(numbered in device.store.exercises)
    }

    // One run after another

    @Test
    fun severalRunsAreOneNoticeThatGoesBackToBeforeTheFirst() {
        val device = Device(small)
        val before = device.store
        device.receive { it.note(legsId, "Once") }
        device.receive { it.note(legsId, "Twice").with(north, gym("North")) }
        assertEquals(listOf("Legs of 14 Dec was changed.", "Gym North was added."), device.texts)
        device.undo()
        assertStands(before, device)
        assertNull(device.notice)
    }

    @Test
    fun whatCameAndWentAgainIsNoNews() {
        val device = Device(small)
        device.receive { it.with(north, gym("North")).note(legsId, "Once") }
        device.receive { it.without(north).note(legsId, "") }
        assertNull(device.notice)
    }

    /** What the user made of it in between is what they want back. */
    @Test
    fun aChangeOfTheUsersInBetweenIsWhatComesBack() {
        val device = Device(small)
        device.receive { it.note(legsId, "Once") }
        device.change { it.note(legsId, "From here") }
        device.anchor = device.anchor.confirming(device.anchor.own, "50-a")
        device.receive { it.note(legsId, "Twice") }
        device.undo()
        assertEquals("From here", device.notes(legsId))
    }

    @Test
    fun onceClosedTheNextNewsBeginsAnew() {
        val device = Device(small)
        device.receive { it.note(legsId, "Once") }
        device.notice = device.notice!!.copy(isClosed = true)
        val closed = device.notice
        device.receive { it.copy(catalog = it.catalog.copy(writtenByBuild = 7)) }
        assertEquals("nothing to say", closed, device.notice)
        device.receive { it.note(pullId, "Twice") }
        assertFalse(device.notice!!.isClosed)
        assertEquals(listOf(pull), device.items.map { it.id })
    }

    @Test
    fun aClashStaysSaidWhenItChangesOnceMoreThereAndNotWhenItIsDeleted() {
        val device = Device(small)
        device.change { it.note(legsId, "From here") }
        device.receive(500) { it.note(legsId, "From there") }
        device.receive(600) { it.note(legsId, "Later there") }
        val item = device.items.single()
        assertEquals(Remark.Clashed(DocumentMerge.Side.Server) to Action.UseOther, item.remark to item.action)
        device.receive(700) { it.without(legsId) }
        assertEquals(listOf("Legs of 14 Dec was deleted."), device.texts)
        device.undo(legs)
        assertEquals("the way back leads to this phone's version", "From here", device.notes(legsId))
    }

    // Taking it back

    @Test
    fun whatWasChangedHereSinceStaysUnlessTheUserSaysSo() {
        val device = Device(small)
        device.receive { it.note(legsId, "From there").note(pullId, "From there") }
        device.change { it.note(legsId, "Since") }
        assertTrue("nobody has looked yet", device.notice!!.undoQuestion!!.startsWith("2 changed items go back to how they were."))
        device.undo()
        assertEquals("Since" to "", device.notes(legsId) to device.notes(pullId))
        assertEquals(listOf(legs to true), device.items.map { it.id to it.isOvertaken })
        assertFalse(device.notice!!.isClosed)
        assertNull(device.notice!!.undoQuestion)
        device.undo(legs)
        assertEquals("Since", device.notes(legsId))
        device.undo(legs, evenIfChanged = true)
        assertEquals("", device.notes(legsId))
        assertNull(device.notice)
    }

    /** Going to and fro, it is the user's latest that is kept. */
    @Test
    fun ofTwoVersionsTheOneChangedSinceIsTheOther() {
        val device = Device(small)
        device.change { it.note(legsId, "From here") }
        device.receive { it.note(legsId, "From there") }
        device.change { it.note(legsId, "Since") }
        device.undo(legs, evenIfChanged = true)
        assertEquals("From here", device.notes(legsId))
        device.undo(legs)
        assertEquals("Since", device.notes(legsId))
    }

    /** The workout comes back with the exercise's name on it, and without the gym: neither is there any more. */
    @Test
    fun whatItPointedAtMayBeGone() {
        val device = Device(small.with(north, gym("North")).workout(legsId) { it.copy(gym = north) })
        device.receive { it.without(legsId) }
        device.change { it.without(north).without(sled) }
        device.undo()
        val legs = device.store.workouts.getValue(legsId)
        assertNull(legs.gym)
        assertEquals("Sled Push" to 1, legs.exercises[0].let { it.name to it.sets.size })
    }

    /** Two gyms of one name are one, here as everywhere. */
    @Test
    fun aNameTakenSinceIsSharedNotDoubled() {
        val device = Device(SyncDocument().with(south, gym("North")).with(legsId, workout().copy(gym = south)))
        device.receive { server -> server.without(south).workout(legsId) { it.copy(gym = null) } }
        device.change { it.with(north, gym("North")) }
        device.undo()
        assertEquals(setOf(north) to north, device.store.gyms.keys to device.store.workouts[legsId]?.gym)
        assertEquals(mapOf(south to north), device.anchor.own.redirects.gyms)
    }

    // Piece by piece

    private fun SyncDocument.templateOf(change: (SyncDocument.Template) -> SyncDocument.Template) = copy(templates = templates.mapValues { change(it.value) })
    private fun List<SyncDocument.Entry>.each(change: (SyncDocument.Entry) -> SyncDocument.Entry) = map(change)
    private fun gymGone(server: SyncDocument) = server.without(north).copy(workouts = server.workouts.mapValues { it.value.copy(gym = null) }).templateOf { it.copy(gym = null) }
    private fun machineGone(server: SyncDocument) = server.without(shelfId).copy(
        gyms = server.gyms.mapValues { it.value.copy(machines = emptyList()) },
        workouts = server.workouts.mapValues { (_, it) -> it.copy(exercises = it.exercises.each { entry -> entry.copy(machine = null) }) },
    ).templateOf { it.copy(exercises = it.exercises.each { entry -> entry.copy(machine = null) }) }

    private fun exerciseGone(server: SyncDocument) =
        server.without(sled).copy(workouts = server.workouts.mapValues { (_, it) -> it.copy(exercises = it.exercises.each { entry -> entry.copy(name = "Sled Push") }) })
            .templateOf { it.copy(exercises = it.exercises.each { entry -> entry.copy(name = "Sled Push") }) }

    /** A gym that lost a machine was not changed: the machine is gone. */
    @Test
    fun aGymOnlyFollowsItsMachine() {
        val device = Device(linked)
        device.receive(change = ::machineGone)
        assertEquals(listOf("Machine Sled was deleted."), device.texts)
        device.undo(machine)
        assertStands(linked, device)
        assertNull(device.notice)
    }

    /** In whatever order: at the end all of it is there. */
    @Test
    fun oneByOneAllComesBack() {
        for (order in listOf(listOf(0, 1, 2, 3), listOf(3, 2, 1, 0), listOf(2, 0, 3, 1), listOf(1, 3, 0, 2), listOf(3, 0, 1, 2))) {
            val device = Device(linked)
            device.receive { exerciseGone(machineGone(gymGone(it))).without(legsId) }
            for (index in order) device.undo(listOf(gym, machine, exercise, legs)[index])
            assertStands(linked, device)
            assertNull(device.notice)
        }
    }

    /** What was changed there is a thing of its own, and its gym another. */
    @Test
    fun aWorkoutChangedThereHasItsGymAgain() {
        val device = Device(linked)
        device.receive { machineGone(gymGone(it)).note(legsId, "From there") }
        device.undo(gym)
        device.undo(machine)
        val workout = device.store.workouts.getValue(legsId)
        assertEquals(Triple(north, shelfId, "From there"), Triple(workout.gym, workout.exercises[0].machine, workout.notes))
        assertEquals(listOf(legs to listOf("notes")), device.items.map { it.id to it.differences })
        device.undo(legs)
        assertStands(linked, device)
        assertNull(device.notice)
    }

    @Test
    fun whatWasChangedHereSinceHasItsGymAndMachineAgain() {
        val device = Device(linked)
        device.receive { machineGone(gymGone(it)) }
        device.change { it.note(legsId, "Since").templateOf { template -> template.copy(notes = "Since") } }
        device.undo()
        val (workout, template) = device.store.workouts.getValue(legsId) to device.store.templates.values.single()
        assertEquals(Triple(north, shelfId, "Since"), Triple(workout.gym, workout.exercises[0].machine, workout.notes))
        assertEquals(Triple(north, shelfId, "Since"), Triple(template.gym, template.exercises[0].machine, template.notes))
        assertEquals(listOf(shelfId), device.store.gyms.getValue(north).machines)
    }

    /** Moved to another gym over there, it did not lose the one that comes back; that it has none here now is the user's doing. */
    @Test
    fun aGymBroughtBackLeavesAWorkoutMovedAway() {
        val device = Device(linked.with(south, gym("South")))
        device.receive { server -> gymGone(server).workout(legsId) { it.copy(gym = south) } }
        device.change { store -> store.workout(legsId) { it.copy(gym = null) } }
        device.undo(gym)
        assertTrue(north in device.store.gyms)
        assertNull(device.store.workouts[legsId]?.gym)
        assertEquals(north, device.store.templates.values.single().gym)
    }

    /** And a gym it was given since stays. */
    @Test
    fun aWorkoutGivenAnotherGymSinceKeepsThat() {
        val device = Device(linked)
        device.receive(change = ::gymGone)
        device.change { store -> store.with(south, gym("South")).workout(legsId) { it.copy(gym = south) } }
        device.undo()
        assertEquals(south to 2, device.store.workouts[legsId]?.gym to device.store.gyms.size)
    }

    /** What taking one thing back does to another is not the user's change. */
    @Test
    fun whatAnUndoDidIsNotCalledAChangeHere() {
        val device = Device(small)
        device.receive { server -> server.with(north, gym("North")).workout(legsId) { it.copy(gym = north, notes = "From there") } }
        device.undo(gym)
        assertNull(device.store.workouts[legsId]?.gym)
        assertTrue(device.undo().overtaken.isEmpty())
        assertStands(small, device)
        assertNull(device.notice)
    }

    @Test
    fun aTemplateGoesBackToItsPlace() {
        val device = Device(threeTemplates)
        val (second, last) = id("9", 2) to id("9", 3)
        device.receive { it.without(second).without(last) }
        device.undo(SyncRecord(SyncRecord.Kind.Templates, last))
        assertEquals(listOf(id("9", 1), last), device.store.templateOrder)
        device.undo(SyncRecord(SyncRecord.Kind.Templates, second))
        assertStands(threeTemplates, device)
        assertNull(device.notice)
    }

    // What it offers

    @Test
    fun whatCannotBeHadBackIsAskedAboutFirst() {
        val device = Device(small)
        device.change { it.note(pullId, "From here") }
        device.receive { it.note(legsId, "From there").note(pullId, "From there").without(id("9", 1)).with(north, gym("North")) }
        assertEquals(listOf(Action.UseOther, Action.BringBack, Action.Undo, Action.Delete), device.items.map { it.action })
        assertEquals(listOf("Use the Other Version", "Bring Back", "Undo", "Delete"), device.items.map { it.action!!.title })
        assertEquals(listOf(false, false, false, true), device.items.map { it.asksFirst })
        // Deleted here since, and the other version taken all the same: the
        // next time the other one is none, and it would go everywhere.
        device.change { it.without(pullId) }
        device.undo(pull)
        assertTrue(device.items.first { it.id == pull }.asksFirst)
        device.undo(pull, evenIfChanged = true)
        device.items.first { it.id == pull }.let { assertTrue(it.action == Action.Delete && it.asksFirst) }
    }

    // In a few lines

    @Test
    fun aFewAreNamedAndManyCounted() {
        fun workoutId(number: Int) = id("d", number)
        val device = Device(SyncDocument(workouts = (1..9).associate { workoutId(it) to workout("W$it") }))
        device.change { it.note(workoutId(9), "From here") }
        device.receive { it.note(workoutId(1), "From there").note(workoutId(9), "From there") }
        assertEquals(listOf("W1 of 14 Dec was changed."), device.notice!!.summary().lines)
        assertEquals(1, device.notice!!.summary().warnings.size)
        device.receive { server ->
            (2..4).fold(server) { document, number -> document.note(workoutId(number), "From there") }.without(workoutId(5)).with(north, gym("North")).with(south, gym("South"))
        }
        assertEquals(listOf("Deleted: 1 workout", "Changed: 4 workouts", "Added: 2 gyms"), device.notice!!.summary().lines)
        assertEquals(
            "1 deleted item comes back, 5 changed items go back to how they were and 2 added items are deleted. This goes to your other devices too.",
            device.notice!!.undoQuestion,
        )
    }

    @Test
    fun manyChangedOnBothSidesAreCountedAfterAFew() {
        val ids = (1..9).map { id("d", it) }
        val device = Device(SyncDocument(workouts = ids.associateWith { workout() }))
        device.change { ids.fold(it) { document, id -> document.note(id, "From here") } }
        device.receive { ids.fold(it) { document, id -> document.note(id, "From there") } }
        val warnings = device.notice!!.summary().warnings
        assertEquals(4 to "6 more were changed on both sides.", warnings.size to warnings.last())
        assertEquals(listOf("9 things were changed on both sides."), device.notice!!.summary(most = 1).warnings)
    }

    @Test
    fun aNoticeIsTheSameInItsFile() {
        val device = Device(small)
        device.change { it.note(legsId, "From here") }
        val news = device.receive { it.note(legsId, "From there").without(pullId).without(id("9", 1)) }
        val json = SyncCoding.json
        assertNotNull(news)
        assertEquals(news, json.decodeFromString(SyncNews.serializer(), json.encodeToString(SyncNews.serializer(), news!!)))
        assertEquals(device.notice, json.decodeFromString(SyncNotice.serializer(), json.encodeToString(SyncNotice.serializer(), device.notice!!)))
        assertEquals("told twice is in it once", device.notice, SyncNotice.after(news, device.notice))
    }
}
