package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.training.Guide
import io.github.dernanne.hippotrophy.training.History
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.RestKind
import io.github.dernanne.hippotrophy.training.RestSettings
import io.github.dernanne.hippotrophy.training.accepted
import io.github.dernanne.hippotrophy.training.adding
import io.github.dernanne.hippotrophy.training.addingSet
import io.github.dernanne.hippotrophy.training.copyingSet
import io.github.dernanne.hippotrophy.training.dayAge
import io.github.dernanne.hippotrophy.training.deletingEntry
import io.github.dernanne.hippotrophy.training.deletingSet
import io.github.dernanne.hippotrophy.training.identity
import io.github.dernanne.hippotrophy.training.lastTimeText
import io.github.dernanne.hippotrophy.training.marked
import io.github.dernanne.hippotrophy.training.openSets
import io.github.dernanne.hippotrophy.training.orderingGroups
import io.github.dernanne.hippotrophy.training.orderingSets
import io.github.dernanne.hippotrophy.training.pairing
import io.github.dernanne.hippotrophy.training.performance
import io.github.dernanne.hippotrophy.training.restAfter
import io.github.dernanne.hippotrophy.training.restBetweenSides
import io.github.dernanne.hippotrophy.training.setsInOrder
import io.github.dernanne.hippotrophy.training.settled
import io.github.dernanne.hippotrophy.training.settling
import io.github.dernanne.hippotrophy.training.startingWith
import io.github.dernanne.hippotrophy.training.trainingCopy
import io.github.dernanne.hippotrophy.training.typed
import io.github.dernanne.hippotrophy.training.withAssistance
import io.github.dernanne.hippotrophy.training.withEffortScale
import io.github.dernanne.hippotrophy.training.withMode
import io.github.dernanne.hippotrophy.training.withSet
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TrainingLogicTest {
    private fun exercise(name: String, sides: ExerciseSides = ExerciseSides.Both, helped: Boolean = false, tracksSets: Boolean = true) = Exercise(
        id = name, name = name, orderIndex = 0, category = "Strength", muscles = emptyList(), secondaryMuscles = emptyList(),
        tracksSets = tracksSets, sides = sides, offersAssistance = helped, fields = Exercise.standardFields,
    )

    private fun set(id: String, number: Int, side: SetSide = SetSide.Both, kg: Double? = null, reps: Int? = null, done: Boolean = false, position: Int? = null) = LoggedSet(
        id = id, number = number, side = side.raw, done = done, supersetPosition = position,
        values = listOf(LoggedValue("weight", "Weight", "weight", number = kg), LoggedValue("reps", "Reps", "reps", number = reps?.toDouble())),
    )

    private fun entry(name: String, vararg sets: LoggedSet, mode: UnilateralMode = UnilateralMode.Bilateral, order: Int = 0) =
        Entry(id = name, workoutId = "w", orderIndex = order, exerciseId = name, name = name, mode = mode, sets = sets.toList())

    private fun workout(vararg entries: Entry, id: String = "w", date: Instant = Instant.EPOCH, isTemplate: Boolean = false) = WorkoutWithEntries(
        Workout(id = id, name = "Day", date = date, notes = "", isTemplate = isTemplate), entries.mapIndexed { index, entry -> entry.copy(orderIndex = index) },
    )

    /** "a1 b1 a2": the sets in the order they are trained, with their own numbers. */
    private fun WorkoutWithEntries.sequence() = setsInOrder.joinToString(" ") { (entry, set) -> "${entry.name}${set.number}${SetSide.of(set.side).short}" }

    private fun ids(workout: WorkoutWithEntries) = workout.setsInOrder.map { it.set.id }

    private val sides = entry(
        "x", set("l1", 1, SetSide.Left), set("l2", 2, SetSide.Left), set("l3", 3, SetSide.Left), set("r1", 1, SetSide.Right), set("r2", 2, SetSide.Right),
        mode = UnilateralMode.PerSide,
    )

    // Sets of one exercise

    @Test
    fun aNewSetGetsTheNextNumberOnItsSideAndIsNotDone() {
        val changed = sides.addingSet(SetSide.Right, exercise("x"))
        val new = changed.sets.last()
        assertEquals(3, new.number)
        assertEquals(false, new.done)
        assertEquals(listOf("weight", "reps"), new.values.map { it.key })
        assertTrue(new.values.all { it.isEmpty })
    }

    @Test
    fun aHelpedSetLogsTheHelpInPlaceOfTheWeight() {
        val value = entry("x").copy(assistance = Assistance.Machine).addingSet(SetSide.Both, exercise("x")).sets.single().values.first()
        assertEquals("assistance" to "Assist", value.type to value.label)
    }

    @Test
    fun aCopyLandsBehindItsSourceAndDeletingClosesTheGap() {
        val three = entry("x", set("1", 1, reps = 8, done = true), set("2", 2, reps = 7), set("3", 3, reps = 6))
        val copied = three.copyingSet("1", "copy").sortedSets
        assertEquals(listOf("1", "copy", "2", "3"), copied.map { it.id })
        assertEquals(listOf(1, 2, 3, 4), copied.map { it.number })
        assertEquals(8.0 to false, copied[1].values[1].number to copied[1].done)
        assertEquals(listOf("2" to 1, "3" to 2), three.deletingSet("1").sortedSets.map { it.id to it.number })
    }

    @Test
    fun theSidesTakeTurnsAndTheLongerOneRunsOn() {
        assertEquals("x1L x1R x2L x2R x3L", workout(sides).sequence())
        assertEquals("x1R x1L x2R x2L x3L", workout(sides.startingWith(SetSide.Right)).sequence())
    }

    @Test
    fun aChosenOrderStartsWithTheChosenSide() {
        val order = listOf("l1", "l2", "r1", "r2", "l3")
        val chosen = sides.copy(sets = sides.sets.map { it.copy(sideOrder = order.indexOf(it.id) + 1) })
        assertEquals(order, ids(workout(chosen)))
        assertEquals(listOf("r1", "l1", "l2", "r2", "l3"), ids(workout(chosen.startingWith(SetSide.Right))))
        val left = chosen.deletingSet("l1").deletingSet("l2")
        assertEquals("right", left.startSide)
        assertEquals("l1", ids(workout(chosen.copyingSet("l1", "new")))[0])
        assertEquals("new", ids(workout(chosen.copyingSet("l1", "new")))[1])
    }

    @Test
    fun leavingLeftAndRightMergesLeftFirst() {
        val merged = sides.withMode(UnilateralMode.OneSided)
        assertEquals(listOf("l1", "l2", "l3", "r1", "r2"), merged.sortedSets.map { it.id })
        assertTrue(merged.sets.all { it.side == "both" })
        assertTrue(merged.withMode(UnilateralMode.PerSide).sets.all { it.side == "left" })
    }

    @Test
    fun switchingTheHelpKeepsTheNumberAndCanBeTakenBack() {
        val before = entry("x", set("1", 1, kg = 20.0, reps = 8))
        val helped = before.withAssistance(Assistance.Machine)
        assertEquals("assistance" to 20.0, helped.sets[0].values[0].let { it.type to it.number })
        assertEquals(before, helped.withAssistance(Assistance.Unassisted))
    }

    @Test
    fun anotherScaleDropsTheRatings() {
        val rated = entry("x", set("1", 1).copy(effort = 2.0)).copy(effortScale = EffortScale.Levels)
        assertEquals(rated, rated.withEffortScale(EffortScale.Levels))
        assertNull(rated.withEffortScale(EffortScale.Rir).sets[0].effort)
    }

    // Supersets

    private fun pair(): WorkoutWithEntries =
        workout(entry("a", set("a1", 1), set("a2", 2), set("a3", 3)), entry("c", set("c1", 1)), entry("b", set("b1", 1), set("b2", 2))).pairing("b", "a", emptyMap())

    @Test
    fun pairingInterleavesAndPutsBothInTheFirstOnesPlace() {
        assertEquals("a1 b1 a2 b2 a3 c1", pair().sequence())
        assertEquals(listOf("a", "b", "c"), pair().sortedEntries.map { it.name })
        assertEquals(listOf(0, 1, 2), pair().sortedEntries.map { it.orderIndex })
    }

    @Test
    fun aSupersetKeepsItsOrderThroughChanges() {
        assertEquals("a1 b1 a2 b2 a3 b3 c1", pair().addingSet("b", SetSide.Both, null).sequence())
        assertEquals("a1 a2 b1 a3 b2 a4 c1", pair().copyingSet("a", "a1").sequence())
        assertEquals("a1 a2 b1 a3 c1", pair().deletingSet("b1").sequence())
    }

    @Test
    fun whoIsLeftOfASupersetIsOnItsOwn() {
        val left = pair().deletingEntry("a").entries.find { it.name == "b" }!!
        assertNull(left.supersetId)
        assertTrue(left.sets.all { it.supersetPosition == null })
        assertEquals(0, left.orderIndex)
    }

    @Test
    fun aSupersetMovesAsOne() {
        assertEquals(listOf("c", "a", "b"), pair().orderingGroups(listOf("c", "a")).sortedEntries.map { it.name })
        assertEquals(pair().sequence(), pair().orderingGroups(listOf("c", "a")).orderingGroups(listOf("a", "c")).sequence())
        val pair = pair()
        assertEquals("one that is gone is of another list", pair, pair.orderingGroups(listOf("c", "a", "d")))
        assertEquals(pair, pair.orderingGroups(listOf("c")))
    }

    @Test
    fun setsAreNumberedInTheirNewOrder() {
        val three = workout(entry("x", set("1", 1), set("2", 2), set("3", 3)))
        val ordered = three.orderingSets("x", listOf("3", "1", "2"))
        assertEquals(listOf("3" to 1, "1" to 2, "2" to 3), ordered.setsInOrder.map { it.set.id to it.set.number })
        assertTrue("one list has no order beside its numbers", ordered.setsInOrder.all { it.set.sideOrder == null })
        assertEquals(three, three.orderingSets("x", listOf("3", "1")))
        assertEquals(three, three.orderingSets("gone", listOf("3", "1", "2")))
    }

    /** As `moveSetsInList` of the iOS app. */
    @Test
    fun leftAndRightApartASetStaysOnItsSide() {
        assertEquals("x1L x1R x2L x2R x3L", workout(sides).sequence())
        val ordered = workout(sides).orderingSets("x", listOf("r2", "l1", "l3", "r1", "l2"))
        assertEquals(listOf("r2", "l1", "l3", "r1", "l2"), ids(ordered))
        assertEquals("x1R x1L x2L x2R x3L", ordered.sequence())
        assertEquals("the first one says which side starts", SetSide.Right.raw, ordered.entries.single().startSide)
    }

    @Test
    fun theSetsOfASupersetMoveAcrossBoth() {
        val order = listOf("a3", "a1", "b2", "a2", "b1")
        val ordered = pair().orderingSets("b", order)
        assertEquals(order + "c1", ids(ordered))
        assertEquals("a1 a2 b1 a3 b2 c1", ordered.sequence())
        assertEquals("the same from the other's menu", ordered, ordered.orderingSets("a", order))
    }

    // The guide and the rests

    private val rests = RestSettings()

    private fun WorkoutWithEntries.done(vararg ids: String) = ids.fold(this) { workout, id -> workout.withSet(id) { it.marked(true, null) } }

    private fun WorkoutWithEntries.rest(id: String) = done(id).restAfter(id, rests) { null }

    @Test
    fun theGuideGoesOnFromTheLastSetDone() {
        val workout = workout(entry("a", set("1", 1), set("2", 2), set("3", 3)))
        assertEquals("1", Guide.current(workout.setsInOrder)?.set?.id)
        assertEquals("3", Guide.current(workout.done("2").setsInOrder)?.set?.id)
        assertEquals("1", Guide.current(workout.done("2", "3").setsInOrder)?.set?.id)
        assertNull(Guide.current(workout.done("1", "2", "3").setsInOrder))
        assertEquals("1", Guide.next("3", workout.done("3").setsInOrder)?.set?.id)
    }

    @Test
    fun aSupersetRestsAfterEachRoundOnTheSecondsRest() {
        assertNull(pair().rest("a1"))
        val rest = pair().done("a1", "b1").restAfter("b1", rests) { if (it == "b") 90 else 60 }!!
        assertEquals(90 to RestKind.AfterSet, rest.seconds to rest.kind)
        assertEquals("a", rest.next)
        assertEquals(RestKind.NextExercise, pair().done("a1", "b1", "a2", "b2").rest("a3")?.kind)
    }

    @Test
    fun theOtherSideOfASetHasItsOwnRest() {
        assertEquals(RestKind.BetweenSides to 30, workout(sides).rest("l1")?.let { it.kind to it.seconds })
        assertEquals(RestKind.AfterSet to 120, workout(sides).done("l1").rest("r1")?.let { it.kind to it.seconds })
        assertEquals(RestKind.AfterSet, workout(sides).done("r1").rest("l1")?.kind)
        assertNull(workout(sides).restBetweenSides("l1", rests.copy(betweenSides = 0)))
    }

    @Test
    fun noRestWhereItIsOff() {
        val workout = workout(entry("a", set("1", 1), set("2", 2)))
        assertNull(workout.restAfter("1", rests.copy(isOn = false)) { 60 })
        assertNull(workout.restAfter("1", rests) { 0 })
        assertEquals(60, workout.restAfter("1", rests.copy(afterSet = 0)) { 60 }?.seconds)
    }

    // Starting and ending

    private val day = Instant.parse("2026-12-20T18:00:00Z")

    @Test
    fun aCopyIsAPlanWithoutNotesTimesOrMeasurements() {
        val original = pair().let { it.copy(entries = it.entries.map { entry -> entry.copy(notes = "hurt", instructions = "slow") }) }.done("a1")
        val copy = original.trainingCopy(day, History(emptyList()))
        assertEquals(original.sequence(), copy.sequence())
        assertEquals(6, copy.openSets.size)
        assertTrue(copy.entries.all { it.notes.isEmpty() && it.instructions == "slow" && it.workoutId == copy.workout.id })
        assertEquals(1, copy.entries.mapNotNull { it.supersetId }.toSet().size)
        assertNotEquals(original.entries.firstNotNullOf { it.supersetId }, copy.entries.firstNotNullOf { it.supersetId })
        assertTrue((ids(original) intersect ids(copy).toSet()).isEmpty())
    }

    @Test
    fun aCopyStartsWithTheSideOfTheLastTimeATemplateWithItsOwn() {
        val left = sides.startingWith(SetSide.Left)
        val right = sides.startingWith(SetSide.Right).copy(sets = listOf(set("d", 1, SetSide.Right, 10.0, 5, done = true)))
        val history = History(listOf(workout(right, id = "last", date = day)))
        assertEquals("right", workout(left).trainingCopy(day, history).entries[0].startSide)
        assertEquals("left", workout(left, isTemplate = true).trainingCopy(day, history).entries[0].startSide)
        assertEquals("right", workout(left.copy(startSide = null), isTemplate = true).trainingCopy(day, history).entries[0].startSide)
    }

    @Test
    fun anAddedExerciseIsLoggedAsTheLastTime() {
        val exercise = exercise("x", ExerciseSides.One, helped = true)
        val last = sides.copy(assistance = Assistance.Machine, startSide = "right", machineId = "m", sets = listOf(set("d", 1, SetSide.Right, 10.0, 5, done = true)))
        val before = workout(last, id = "last", date = day).let { it.copy(workout = it.workout.copy(gymId = "g")) }
        val here = workout().let { it.copy(workout = it.workout.copy(gymId = "g")) }
        val added = here.adding(exercise, EffortScale.Rir, History(listOf(before)), withSet = true).entries.single()
        assertEquals(listOf(UnilateralMode.PerSide, Assistance.Machine, "right", "m", EffortScale.Rir), listOf(added.mode, added.assistance, added.startSide, added.machineId, added.effortScale))
        assertEquals("right", added.sets.single().side)
        val elsewhere = workout().adding(exercise, EffortScale.Off, History(listOf(before)), withSet = false).entries.single()
        assertNull(elsewhere.machineId)
        assertTrue(elsewhere.sets.isEmpty())
        // Logged once per workout, it comes with its one row.
        assertEquals(1, workout().adding(exercise("bike", tracksSets = false), EffortScale.Off, History(emptyList()), withSet = false).entries.single().sets.size)
    }

    @Test
    fun finishSettlesTheOpenSets() {
        val workout = pair().done("a1", "b1")
        assertEquals(workout, workout.settling(OpenSets.Keep))
        assertTrue(workout.settling(OpenSets.MarkDone).let { it.openSets.isEmpty() && it.setsInOrder.all { set -> set.set.doneAt == null } })
        assertEquals("a1 b1", workout.settling(OpenSets.Remove).sequence())
    }

    // The last time

    private fun done(id: String, number: Int, kg: Double?, reps: Int?, side: SetSide = SetSide.Both) = set(id, number, side, kg, reps, done = true)

    @Test
    fun theLastTimeReadsAsOneLine() {
        assertEquals(
            "60 kg × 8, 8 · 62.5 kg × 6",
            entry("x", done("1", 1, 60.0, 8), done("2", 2, 60.0, 8), done("3", 3, 62.5, 6), set("4", 4, kg = 70.0, reps = 1)).performance(WeightUnit.Kilograms),
        )
        assertEquals("12 reps", entry("x", done("1", 1, 0.0, 12)).performance(WeightUnit.Kilograms))
        assertEquals("20 kg × 10 per side", entry("x", done("1", 1, 20.0, 10), mode = UnilateralMode.OneSided).performance(WeightUnit.Kilograms))
        assertEquals(
            "L\u00A020 kg × 10 — R\u00A018 kg × 9",
            entry("x", done("1", 1, 20.0, 10, SetSide.Left), done("2", 1, 18.0, 9, SetSide.Right), mode = UnilateralMode.PerSide).performance(WeightUnit.Kilograms),
        )
        assertEquals("20 kg assist × 8", entry("x", done("1", 1, 20.0, 8)).withAssistance(Assistance.Machine).performance(WeightUnit.Kilograms))
        val run = LoggedSet(number = 1, values = listOf(LoggedValue("d", "Duration", "time", number = 600.0), LoggedValue("k", "Distance", "number", number = 5.0)))
        assertEquals("Duration 10:00 · Distance 5", entry("x", run).performance(WeightUnit.Kilograms))
        assertNull(entry("x", set("1", 1, kg = 60.0, reps = 8)).performance(WeightUnit.Kilograms))
    }

    @Test
    fun theLastTimeIsTheNewestMeasuredOneOfAnotherWorkout() {
        val history = History(
            listOf(
                workout(entry("x", done("1", 1, 50.0, 8)), id = "old", date = day.minusSeconds(86_400 * 10)),
                workout(entry("X ", done("2", 1, 60.0, 8)), id = "new", date = day.minusSeconds(86_400 * 3)),
                workout(entry("x").copy(notes = "skipped"), id = "note", date = day.minusSeconds(86_400)),
                workout(entry("x", done("3", 1, 99.0, 1)), id = "template", date = day, isTemplate = true),
                workout(entry("x", done("4", 1, 98.0, 1)), id = "here", date = day),
            ),
            excluding = "here",
        )
        val today = LocalDate.of(2026, 12, 20)
        assertEquals("3 days ago: 60 kg × 8", history.last(entry("x").identity)?.lastTimeText(today, WeightUnit.Kilograms, ZoneOffset.UTC))
        assertEquals(listOf("today", "yesterday", "13 days ago", "2 weeks ago", "8 weeks ago"), listOf(0L, 1, 13, 14, 62).map { dayAge(today.minusDays(it), today) })
    }

    // Typing

    @Test
    fun onlyNumbersAreAcceptedAndDigitsNeverJoin() {
        assertEquals("12,5", FieldType.Weight.accepted("12,5", "12,"))
        assertEquals("12-", FieldType.Reps.accepted("12-", "12"))
        assertEquals("12-", FieldType.Reps.accepted("12-1", "12-"))
        assertEquals("12", FieldType.Reps.settled("12-"))
        assertEquals("", FieldType.Reps.accepted("abc", ""))
        val weight = LoggedValue("weight", "Weight", "weight", number = 60.0)
        assertEquals(12.5, weight.typed("12,5", WeightUnit.Kilograms).number!!, 0.0)
        assertNull(weight.typed("", WeightUnit.Kilograms).number)
        assertEquals("3-1-1", LoggedValue("t", "Tempo", "text").typed("3-1-1", WeightUnit.Kilograms).text)
    }
}
