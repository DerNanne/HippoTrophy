package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail

/** One clock for all devices, which moves only when told. */
class SyncTestClock {
    var now: Instant = moment("2026-12-15T08:00:00Z")
        private set

    fun advance(seconds: Long = 60) {
        now = now.plusSeconds(seconds)
    }
}

/** A store in memory. What goes wrong in a transaction leaves it as it was. */
class MemoryStore(var contents: StoreContents, private val pictures: MutableMap<String, ByteArray> = mutableMapOf()) : SyncStore {
    /** No room left on the device. */
    class Full : IOException("no room")

    var isFull = false

    /** More than the device has memory for. */
    @Volatile var isTooLarge = false

    /** What goes on while something is written, before it is saved. */
    var whileWriting: suspend () -> Unit = {}
    var build = EXPORT_BUILD
    private var isInside = false

    override suspend fun <T> inOneGo(block: suspend () -> T): T {
        if (isInside) return block()
        val before = contents
        isInside = true
        try {
            return block().also { if (isFull && contents != before) throw Full() }
        } catch (e: Throwable) {
            contents = before
            throw e
        } finally {
            isInside = false
        }
    }

    override suspend fun read(): SyncDocument {
        if (isTooLarge) throw OutOfMemoryError("too large")
        return DocumentReader(contents, build, java.time.ZoneOffset.UTC).read()
    }

    override suspend fun photosNeeded(target: SyncDocument, current: SyncDocument): Set<String> =
        DocumentApplier(target, current, contents, java.time.ZoneOffset.UTC, isAtHand = { false }).photosNeeded()

    override suspend fun apply(target: SyncDocument, current: SyncDocument, photo: (String) -> ByteArray?): DocumentApplier.Report = inOneGo {
        val result = DocumentApplier(target, current, contents, java.time.ZoneOffset.UTC, isAtHand = { photo(it) != null }).run()
        for (new in result.changes.photos) if (new.isNewPicture) pictures[new.photo.hash] = photo(new.photo.hash)!!
        contents = result.store
        whileWriting()
        // As Room has it: nothing more is written for somebody who gave up.
        currentCoroutineContext().ensureActive()
        result.report
    }

    override suspend fun photos(hashes: Set<String>, each: suspend (hash: String, data: ByteArray) -> Unit): Set<String> {
        val here = contents.photos.values.map { it.hash }.toSet() intersect hashes
        for (hash in here.sorted()) each(hash, pictures.getValue(hash))
        return hashes - here
    }

    fun picture(ownerId: String): ByteArray? = contents.photos[ownerId]?.let { pictures.getValue(it.hash) }

    fun setPicture(ownerId: String, data: ByteArray?) {
        data?.let { pictures[photoHash(it)] = it }
        contents = contents.copy(photos = if (data == null) contents.photos - ownerId else contents.photos + (ownerId to SyncDocument.Photo(photoHash(data))))
    }

    fun copy() = MemoryStore(contents, pictures.toMutableMap())
}

/** A phone as far as the sync sees one: a store and the sync's files, so that it can be switched off at any moment and on again. */
class SyncTestDevice private constructor(server: SyncServer, private val clock: SyncTestClock, val store: MemoryStore, val folder: File) {
    /** The app was quit, in the middle of something. */
    class Quit : Exception("quit")

    constructor(server: SyncServer, clock: SyncTestClock) : this(server, clock, MemoryStore(newStore), newFolder())

    val line = SyncLine(server)

    /** Not in a copy of its files. */
    private val id = newSyncID()
    val files = SyncFiles(folder)
    lateinit var run: SyncRun
        private set

    @Volatile var isTraining = false
    var withHealthData = true
    val told = mutableListOf<DocumentMerge.Report>()
    var pauses = 0
        private set
    var brought = 0
        private set

    /** Called with every step of a run; throwing [Quit] ends the app there. */
    var after: (SyncRun.Step) -> Unit = {}

    init {
        startRun()
    }

    private fun startRun() {
        run = SyncRun(
            store, line, files, id, isResting = { isTraining }, withHealthData = { withHealthData }, brings = { brought += 1 }, now = { clock.now },
            pause = { pauses += 1 }, tell = { told += it.report }, after = { after(it) },
        )
    }

    /** Switched off and on. [after] gets the steps of what the app does first, for it to be quit in that, too. */
    suspend fun restart(after: (SyncRun.Step) -> Unit = {}) {
        this.after = after
        store.isFull = false
        startRun()
        run.recover()
        this.after = {}
    }

    /** A new phone set up from the backup of this one: all of its files, and not what it goes by. */
    suspend fun setUpAnother(): SyncTestDevice {
        val copy = newFolder()
        folder.copyRecursively(copy, overwrite = true)
        return SyncTestDevice(line.server, clock, store.copy(), copy).also { it.run.recover() }
    }

    /** Whether the sync's files can be written: a device that is full. */
    fun lockFiles(isLocked: Boolean) = check(folder.setWritable(!isLocked))

    suspend fun read(): SyncDocument = store.read()
    suspend fun sync() = assertEquals(SyncRun.Outcome.Synced, run.run())

    /** A run whose write gets to the server, and whose answer gets lost. */
    suspend fun runLosingTheAnswer() {
        line.after = { if (it == SyncLine.Request.Write) throw IOException("lost") }
        assertFails<IOException> { run.run() }
        line.after = {}
    }

    // What a user does

    val workouts get() = store.contents.sessions.filter { !it.workout.isTemplate }.sortedBy { it.workout.id }
    val templates get() = store.contents.sessions.filter { it.workout.isTemplate }.sortedBy { it.workout.id }
    val ownExercises get() = store.contents.exercises.filter { it.catalogKey == null }.sortedBy { it.id }
    val catalogExercises get() = store.contents.exercises.filter { it.catalogKey != null }.sortedBy { it.name }
    val gyms get() = store.contents.gyms.sortedBy { it.id }
    val machines get() = store.contents.machines.sortedBy { it.id }
    fun workout(name: String) = workouts.first { it.workout.name == name }.workout.id
    fun edit(change: (StoreContents) -> StoreContents) {
        store.contents = change(store.contents)
    }

    fun change(id: String, change: (Workout) -> Workout) = edit { it.copy(sessions = it.sessions.map { one -> if (one.workout.id == id) one.copy(workout = change(one.workout)) else one }) }
    fun changeEntries(id: String, change: (List<Entry>) -> List<Entry>) =
        edit { it.copy(sessions = it.sessions.map { one -> if (one.workout.id == id) one.copy(entries = change(one.sortedEntries)) else one }) }

    fun changeExercise(id: String, change: (Exercise) -> Exercise) = edit { it.copy(exercises = it.exercises.map { one -> if (one.id == id) change(one) else one }) }
    fun note(id: String, notes: String) = change(id) { it.copy(notes = notes) }

    /** Whatever goes by this id, and what the store lets go with it. */
    fun delete(id: String) = edit { store ->
        store.copy(
            exercises = store.exercises.filter { it.id != id }, gyms = store.gyms.filter { it.id != id }, machines = store.machines.filter { it.id != id },
            gymMachines = store.gymMachines.filter { it.gymId != id && it.machineId != id }.toSet(), photos = store.photos - id,
            sessions = store.sessions.filter { it.workout.id != id }.map { one ->
                one.copy(
                    workout = if (one.workout.gymId == id) one.workout.copy(gymId = null) else one.workout,
                    entries = one.entries.map { if (it.machineId == id) it.copy(machineId = null) else it },
                )
            },
        )
    }

    fun addWorkout(name: String, id: String = newRecordId(), reps: List<Double> = listOf(8.0, 8.0, 6.0), of: Exercise? = catalogExercises.first()): String {
        edit { it.copy(sessions = it.sessions + WorkoutWithEntries(Workout(id, name, clock.now, notes = ""), emptyList())) }
        of?.let { addEntry(it, id, reps) }
        return id
    }

    fun addTemplate(name: String, id: String = newRecordId()): String {
        val order = (templates.minOfOrNull { it.workout.templateOrder } ?: 1) - 1
        edit { it.copy(sessions = it.sessions + WorkoutWithEntries(Workout(id, name, clock.now, notes = "", isTemplate = true, templateOrder = order), emptyList())) }
        addEntry(catalogExercises.last(), id, listOf(10.0))
        return id
    }

    /** With ids made from the workout's own: two devices told to do the same do the same. */
    fun addEntry(exercise: Exercise, to: String, reps: List<Double>, id: String? = null) = changeEntries(to) { entries ->
        val index = entries.size
        entries + Entry(
            id ?: derived(to, index + 1, 0), to, index, exercise.id, exercise.name, exercise.catalogKey,
            sets = reps.mapIndexed { number, count ->
                LoggedSet(derived(to, index + 1, number + 1), number + 1, values = listOf(LoggedValue("reps", "Reps", "reps", number = count)))
            },
        )
    }

    fun addExercise(name: String, id: String = newRecordId(), fields: List<Field> = listOf(Field("reps", "Reps", "reps")), photo: Int? = null): Exercise {
        val exercise = Exercise(
            id, name, store.contents.exercises.maxOf { it.orderIndex } + 1, "", emptyList(), emptyList(), tracksSets = true, ExerciseSides.of("both"),
            offersAssistance = false, fields,
        )
        edit { it.copy(exercises = it.exercises + exercise) }
        photo?.let { setPhoto(id, it) }
        return exercise
    }

    /** The entries go along, as the app has it. */
    fun rename(exerciseId: String, name: String) {
        changeExercise(exerciseId) { it.copy(name = name) }
        edit { store -> store.copy(sessions = store.sessions.map { one -> one.copy(entries = one.entries.map { if (it.exerciseId == exerciseId) it.copy(name = name) else it }) }) }
    }

    fun addGym(name: String, id: String = newRecordId()): String {
        edit { it.copy(gyms = it.gyms + Gym(id, name)) }
        return id
    }

    fun renameGym(id: String, name: String) = edit { it.copy(gyms = it.gyms.map { gym -> if (gym.id == id) gym.copy(name = name) else gym }) }
    fun setMachines(gymId: String, machines: List<String>) =
        edit { store -> store.copy(gymMachines = store.gymMachines.filter { it.gymId != gymId }.toSet() + machines.map { GymMachine(gymId, it) }) }

    fun addMachine(name: String, id: String = newRecordId(), photo: Int? = null): String {
        edit { it.copy(machines = it.machines + Machine(id, name)) }
        photo?.let { setPhoto(id, it) }
        return id
    }

    fun setPhoto(ownerId: String, number: Int?) = store.setPicture(ownerId, number?.let(::photo))

    /** The number of the photo it has. */
    fun photoOf(ownerId: String): Int? = store.picture(ownerId)?.decodeToString()?.removePrefix("photo ")?.toInt()

    fun measure(id: String, average: Int) =
        change(id) { it.copy(heartRate = HeartRate(average, average + 20, listOf(HeartRate.Part(it.date, 10, listOf(average - 5, average, average + 5))))) }

    companion object {
        private fun newFolder() = Files.createTempDirectory("sync").toFile().also { folder -> Runtime.getRuntime().addShutdownHook(Thread { folder.setWritable(true); folder.deleteRecursively() }) }
        fun newRecordId() = UUID.randomUUID().toString().uppercase()

        /** Photos anybody may have. */
        fun photo(number: Int): ByteArray = "photo $number".encodeToByteArray()
        fun hash(photo: Int): String = photoHash(photo(photo))

        private fun derived(id: String, entry: Int, set: Int): String {
            val uuid = UUID.fromString(id)
            return UUID(uuid.mostSignificantBits, uuid.leastSignificantBits xor (entry.toLong() shl 8) xor set.toLong()).toString().uppercase()
        }

        /** Two devices that hold the same: what the first one had. */
        suspend fun pair(server: MemorySyncServer, clock: SyncTestClock, prepare: (SyncTestDevice) -> Unit = {}): Pair<SyncTestDevice, SyncTestDevice> {
            val (one, other) = SyncTestDevice(server, clock) to SyncTestDevice(server, clock)
            prepare(one)
            for (device in listOf(one, other)) device.sync()
            for (device in listOf(one, other)) {
                device.line.requests.clear()
                device.told.clear()
            }
            clock.advance()
            return one to other
        }

        suspend fun assertSame(one: SyncTestDevice, other: SyncTestDevice, what: String = "") = assertSame(one.read(), other.read(), what)
    }
}

/** The tests of a run: a server, a clock and what most of them begin with. */
abstract class SyncRunTestCase {
    val server = MemorySyncServer()
    val clock = SyncTestClock()

    fun test(block: suspend () -> Unit) = runBlocking { block() }

    suspend fun pair(prepare: (SyncTestDevice) -> Unit = {}) = SyncTestDevice.pair(server, clock, prepare)
    fun device() = SyncTestDevice(server, clock)
    suspend fun sync(vararg devices: SyncTestDevice) = devices.forEach { it.sync() }
    fun assertSame(one: SyncTestDevice, other: SyncTestDevice, what: String = "") = runBlocking { SyncTestDevice.assertSame(one, other, what) }
}

suspend inline fun <reified E : Throwable> assertFails(block: suspend () -> Unit): E {
    try {
        block()
    } catch (e: Throwable) {
        // Coroutines hand on a copy of what was thrown on another thread, with the first as its cause.
        assertTrue("$e is no ${E::class.simpleName}: ${e.stackTraceToString()}", e is E)
        return e as E
    }
    fail("nothing thrown, not ${E::class.simpleName}")
    error("")
}
