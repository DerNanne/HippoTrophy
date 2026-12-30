package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.gyms.GymChoices
import io.github.dernanne.hippotrophy.gyms.NameOrder
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.Machine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `GymChoicesTests.swift`, and what is said and counted beside them. */
class GymChoicesTest {
    @Test
    fun aNewNameIsTrimmedAndNeitherEmptyNorTaken() {
        assertEquals("Forge Fitness", GymChoices.newName("  Forge Fitness ", listOf("Home")))
        assertNull(GymChoices.newName("   ", emptyList()))
        assertNull(GymChoices.newName("home", listOf("Home")))
    }

    @Test
    fun aRefusedNameSaysWhy() {
        assertEquals("A gym needs a name.", GymChoices.refusal("  ", listOf("Home"), PlaceKind.Gym))
        assertEquals("There is a gym of this name already.", GymChoices.refusal("home ", listOf("Home"), PlaceKind.Gym))
        assertEquals("There is a machine of this name already.", GymChoices.refusal("Chest Press", listOf("chest press"), PlaceKind.Machine))
        assertNull(GymChoices.refusal("Forge Fitness", listOf("Home"), PlaceKind.Gym))
    }

    @Test
    fun aNameIsTakenWhateverItsSpelling() {
        assertTrue(GymChoices.isTaken("  chest press ", listOf("Chest Press")))
        assertTrue("One letter or two characters.", GymChoices.isTaken("Mu\u0308hle", listOf("M\u00FChle")))
        assertFalse(GymChoices.isTaken("Chest Press 2", listOf("Chest Press")))
        assertFalse(GymChoices.isTaken("   ", listOf("Chest Press")))
    }

    private val downtown = Gym("G1", "Downtown Gym")
    private val home = Gym("G2", "Home")
    private val press = Machine("M1", "Chest Press")
    private val extension = Machine("M2", "Leg Extension")
    private val hack = Machine("M3", "Hack Squat")
    private val standing = listOf(GymMachine("G1", "M2"), GymMachine("G1", "M1"), GymMachine("G2", "M1"))

    @Test
    fun theMachinesStandingInTheGymComeFirst() {
        val all = listOf(hack, extension, press)
        assertEquals(GymChoices.Machines(listOf(press, extension), listOf(hack)), GymChoices.machines("G1", all, standing))
        assertEquals("Without a gym every machine is offered.", GymChoices.Machines(listOf(press, hack, extension), emptyList()), GymChoices.machines(null, all, standing))
    }

    @Test
    fun aListSaysWhatStandsWhere() {
        assertEquals("2 machines", GymChoices.machineCount(downtown, standing))
        assertEquals("1 machine", GymChoices.machineCount(home, standing))
        assertEquals("Downtown Gym · Home", GymChoices.gymNames(press, listOf(home, downtown), standing))
        assertEquals("", GymChoices.gymNames(hack, listOf(home, downtown), standing))
    }

    @Test
    fun aDeletionSaysWhatItLeaves() {
        val machines = "Its machines stay, in the other gyms they stand in."
        assertEquals(machines, GymChoices.deletionNote(PlaceKind.Gym, 0))
        assertEquals("1 workout was trained here; they keep everything but the gym. $machines", GymChoices.deletionNote(PlaceKind.Gym, 1))
        assertEquals("2 workouts were trained here; they keep everything but the gym. $machines", GymChoices.deletionNote(PlaceKind.Gym, 2))
        assertEquals("It was not used in a workout.", GymChoices.deletionNote(PlaceKind.Machine, 0))
        assertEquals("1 exercise in a workout was done at it; they keep everything but the machine.", GymChoices.deletionNote(PlaceKind.Machine, 1))
        assertEquals("3 exercises in workouts were done at it; they keep everything but the machine.", GymChoices.deletionNote(PlaceKind.Machine, 3))
    }

    @Test
    fun namesStandAsPeopleReadThem() {
        val names = listOf("Press", "press 02", "Press 2", "Press 2 b", "Press 10", "Rower", "Übung", "Zug")
        assertEquals(names, names.shuffled(java.util.Random(4)).sortedWith(NameOrder()))
        assertEquals("Only the same name is the same.", 0, NameOrder().compare("Press 2", "Press 2"))
    }
}
