package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.exerciseKey
import java.util.UUID
import kotlin.random.Random

/** Numbers that look random and are the same every time: a test that fails for one seed fails for it again. */
class SyncTestRandom(seed: Int) : Random() {
    private var state = seed.toLong()

    init {
        // Seeds next to each other would give the same numbers one step apart:
        // two users would make things under the same ids.
        state = next() xor (next() shl 1)
    }

    private fun next(): Long {
        state += -0x61c8864680b583ebL
        var value = state
        value = (value xor (value ushr 30)) * -0x40a7b892e31b1a47L
        value = (value xor (value ushr 27)) * -0x6b2fb644ecceee15L
        return value xor (value ushr 31)
    }

    override fun nextBits(bitCount: Int): Int = if (bitCount == 0) 0 else (next() ushr (64 - bitCount)).toInt()
    fun chance(percent: Int): Boolean = nextInt(100) < percent
    fun id(): String = UUID(next(), next()).toString().uppercase()

    companion object {
        /** The worlds to be tried. Others, or more, with `SYNC_SEEDS=101-200 ./gradlew :app:testDebugUnitTest`. */
        val seeds: IntRange = System.getenv("SYNC_SEEDS")?.split("-")?.map { it.toInt() }?.let { (from, to) -> from..to } ?: 1..20
    }
}

/** Somebody who uses a device without a plan: makes, changes and deletes whatever there is, one thing at a time, as the app would let them. */
class SyncTestUser(private val device: SyncTestDevice, seed: Int, private val share: Share? = null) {
    /** What each of two users keeps to, so that they never touch the same record: every id belongs to one of them. */
    class Share(val number: Int) {
        fun holds(id: String): Boolean = id.take(2).toInt(16) % 2 == number
        fun holdsKey(key: String): Boolean = key.encodeToByteArray().sum() % 2 == number
    }

    val random = SyncTestRandom(seed)

    /** What was done, to be read where a test fails. */
    val diary = mutableListOf<String>()

    private fun mine(id: String) = share?.holds(id) ?: true
    private fun newId() = generateSequence { random.id() }.first(::mine)
    private fun <T> pick(from: List<T>, id: (T) -> String): T? = from.filter { mine(id(it)) }.randomOrNull(random)

    private fun workout() = pick(device.workouts) { it.workout.id }
    private fun template() = pick(device.templates) { it.workout.id }
    private fun gym() = pick(device.gyms) { it.id }?.id
    private fun machine() = pick(device.machines) { it.id }?.id
    private fun own() = pick(device.ownExercises) { it.id }
    private fun exercise(): Exercise? = if (random.chance(50)) own() else device.catalogExercises.take(8).random(random)
    private fun photo() = if (random.chance(70)) random.nextInt(1, 7) else null

    /** One of few names, so that two devices come up with the same one — but no device has a name twice, which the app does not allow. */
    private fun name(kind: String, besides: List<String>): String? {
        val mark = share?.let { if (it.number == 0) " of one" else " of the other" }.orEmpty()
        val name = "$kind ${random.nextInt(1, 10)}$mark"
        return name.takeIf { new -> besides.none { it.exerciseKey == new.exerciseKey } }
    }

    fun doSomething() {
        repeat(20) { attempt()?.let { diary += it; return } }
    }

    /** Workouts of many weeks, for [clearOut] to have something to do. */
    fun makeALot() {
        repeat(8) { makeWorkout() }
        diary += "made eight workouts"
    }

    private fun attempt(): String? = when (random.nextInt(31)) {
        in 0..2 -> makeWorkout()
        in 3..8 -> workout()?.let { change(it, "workout") }
        9 -> workout()?.let { device.delete(it.workout.id); "deleted workout" }
        10 -> workout()?.let { device.measure(it.workout.id, random.nextInt(90, 151)); "measured ${it.workout.id}" }
        11, 12 -> "made template ${device.addTemplate("Template ${random.nextInt(1, 100)}", newId())}"
        in 13..15 -> changeTemplate()
        16 -> sortTemplates()
        17, 18 -> makeExercise()
        in 19..21 -> changeExercise()
        22 -> makeMachine()
        23, 24 -> changeMachine()
        25 -> makeGym()
        26, 27 -> changeGym()
        30 -> clearOut()
        else -> setCatalogExercise()
    }

    // Workouts

    private fun makeWorkout(): String {
        val id = device.addWorkout("Workout ${random.nextInt(1, 100)}", newId(), listOf(8.0, 8.0), exercise() ?: device.catalogExercises.first())
        if (random.chance(60)) exercise()?.let { device.addEntry(it, id, listOf(5.0)) }
        return "made workout $id"
    }

    private fun change(session: WorkoutWithEntries, kind: String): String? {
        val (id, entries) = session.workout.id to session.sortedEntries
        fun changeASet(change: (LoggedSet) -> LoggedSet): Unit? {
            val entry = entries.randomOrNull(random) ?: return null
            val set = entry.sortedSets.randomOrNull(random) ?: return null
            return device.changeEntries(id) { all -> all.map { one -> if (one.id == entry.id) one.copy(sets = one.sets.map { if (it.id == set.id) change(it) else it }) else one } }
        }
        when (random.nextInt(9)) {
            0 -> device.change(id) { it.copy(name = "Renamed ${random.nextInt(1, 100)}") }
            1 -> device.note(id, "Note ${random.nextInt(1, 100)}")
            2 -> (if (random.chance(70)) gym() else null).let { gym -> device.change(id) { it.copy(gymId = gym) } }
            3 -> random.nextInt(1, 31).toDouble().let { count -> changeASet { it.copy(values = it.values.take(1).map { value -> value.copy(number = count) } + it.values.drop(1)) } } ?: return null
            4 -> changeASet { it.copy(done = !it.done) } ?: return null
            5 -> {
                val exercise = exercise()
                if (exercise == null || entries.size >= 5) return null
                device.addEntry(exercise, id, listOf(12.0), id = newId())
                // Its sets, too: the app never has an id twice.
                device.changeEntries(id) { all -> all.dropLast(1) + all.last().let { it.copy(sets = it.sets.map { set -> set.copy(id = newId()) }) } }
            }
            6 -> {
                if (entries.size < 2) return null
                val gone = entries.random(random)
                device.changeEntries(id) { all -> all.filter { it.id != gone.id }.mapIndexed { index, entry -> entry.copy(orderIndex = index) } }
            }
            7 -> {
                if (entries.size < 2) return null
                device.changeEntries(id) { all -> all.reversed().mapIndexed { index, entry -> entry.copy(orderIndex = index) } }
            }
            else -> {
                val entry = entries.randomOrNull(random) ?: return null
                val machine = if (random.chance(70)) machine() else null
                device.changeEntries(id) { all -> all.map { if (it.id == entry.id) it.copy(machineId = machine) else it } }
            }
        }
        return "changed $kind $id"
    }

    /** Enough at once for the sync to ask about it. */
    private fun clearOut(): String? {
        val workouts = device.workouts.map { it.workout.id }.filter(::mine)
        if (workouts.size < 5) return null
        workouts.dropLast(1).forEach(device::delete)
        return "deleted ${workouts.size - 1} workouts"
    }

    // Templates

    private fun changeTemplate(): String? {
        val template = template() ?: return null
        val id = template.workout.id
        return when (random.nextInt(5)) {
            0 -> {
                device.change(id) { it.copy(deletedAt = if (it.deletedAt == null) moment("2026-05-09T06:13:20Z") else null) }
                "moved template $id to or from Recently Deleted"
            }
            1 -> if (template.workout.deletedAt == null) null else "deleted template".also { device.delete(id) }
            else -> change(template, "template")
        }
    }

    private fun sortTemplates(): String? {
        // The order is one record, which both would touch.
        if (share != null) return null
        val templates = device.templates.filter { it.workout.deletedAt == null }
        if (templates.size < 2) return null
        templates.shuffled(random).forEachIndexed { index, template -> device.change(template.workout.id) { it.copy(templateOrder = index) } }
        return "sorted templates"
    }

    // Exercises

    private fun makeExercise(): String? {
        val name = name("Exercise", device.ownExercises.map { it.name }) ?: return null
        val exercise = device.addExercise(name, newId(), listOf(Field(if (random.chance(50)) "reps" else "count", "Reps", "reps")))
        return "made exercise ${exercise.id} $name"
    }

    private fun changeExercise(): String? {
        val exercise = own() ?: return null
        when (random.nextInt(6)) {
            0, 1 -> {
                val name = name("Exercise", device.ownExercises.map { it.name }) ?: return null
                device.rename(exercise.id, name)
                return "renamed exercise ${exercise.id} $name"
            }
            2 -> rest().let { rest -> device.changeExercise(exercise.id) { it.copy(restSeconds = rest) } }
            3 -> device.setPhoto(exercise.id, photo())
            4 -> {
                if (exercise.fields.size > 1) return null
                device.changeExercise(exercise.id) { it.copy(fields = it.fields + Field("note", "Note", "text")) }
            }
            else -> {
                device.delete(exercise.id)
                return "deleted exercise"
            }
        }
        return "changed exercise ${exercise.id}"
    }

    private fun rest() = if (random.chance(70)) random.nextInt(1, 10) * 15 else null

    private fun setCatalogExercise(): String? {
        val exercise = device.catalogExercises.take(8).filter { share?.holdsKey(it.catalogKey!!) ?: true }.randomOrNull(random) ?: return null
        if (random.chance(60)) rest().let { rest -> device.changeExercise(exercise.id) { it.copy(restSeconds = rest) } } else device.setPhoto(exercise.id, photo())
        return "set ${exercise.catalogKey}"
    }

    // Machines and gyms

    private fun makeMachine(): String? {
        val name = name("Machine", device.machines.map { it.name }) ?: return null
        return "made machine ${device.addMachine(name, newId(), if (random.chance(40)) random.nextInt(1, 7) else null)} $name"
    }

    private fun changeMachine(): String? {
        val id = machine() ?: return null
        when (random.nextInt(4)) {
            0, 1 -> {
                val name = name("Machine", device.machines.map { it.name }) ?: return null
                device.edit { it.copy(machines = it.machines.map { one -> if (one.id == id) one.copy(name = name) else one }) }
            }
            2 -> device.setPhoto(id, photo())
            else -> {
                device.delete(id)
                return "deleted machine"
            }
        }
        return "changed machine $id"
    }

    private fun someMachines() = device.machines.map { it.id }.filter(::mine).filter { random.chance(50) }

    private fun makeGym(): String? {
        val name = name("Gym", device.gyms.map { it.name }) ?: return null
        val id = device.addGym(name, newId())
        device.setMachines(id, someMachines())
        return "made gym $id $name"
    }

    private fun changeGym(): String? {
        val id = gym() ?: return null
        when (random.nextInt(4)) {
            0 -> device.renameGym(id, name("Gym", device.gyms.map { it.name }) ?: return null)
            1, 2 -> device.setMachines(id, someMachines())
            else -> {
                device.delete(id)
                return "deleted gym"
            }
        }
        return "changed gym $id"
    }
}
