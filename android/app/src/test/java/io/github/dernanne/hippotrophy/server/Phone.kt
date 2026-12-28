package io.github.dernanne.hippotrophy.server

import android.content.SharedPreferences
import io.github.dernanne.hippotrophy.sync.MemorySyncServer
import io.github.dernanne.hippotrophy.sync.SyncDocument
import io.github.dernanne.hippotrophy.sync.SyncTestClock
import io.github.dernanne.hippotrophy.sync.SyncTestDevice
import java.io.IOException
import java.util.concurrent.Executors
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.Assert.assertNull
import kotlin.time.Duration.Companion.seconds

class MemoryPreferences : SharedPreferences {
    private val values = java.util.concurrent.ConcurrentHashMap<String, Any>()

    @Suppress("UNCHECKED_CAST") private fun <T> get(key: String, orElse: T): T = values[key] as T? ?: orElse
    override fun getAll(): Map<String, *> = values.toMap()
    override fun getString(key: String, orElse: String?) = get(key, orElse)
    override fun getStringSet(key: String, orElse: Set<String>?) = get(key, orElse)
    override fun getInt(key: String, orElse: Int) = get(key, orElse)
    override fun getLong(key: String, orElse: Long) = get(key, orElse)
    override fun getFloat(key: String, orElse: Float) = get(key, orElse)
    override fun getBoolean(key: String, orElse: Boolean) = get(key, orElse)
    override fun contains(key: String) = values.containsKey(key)
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener) = error("not needed")
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener) = error("not needed")

    override fun edit() = object : SharedPreferences.Editor {
        private val changes = mutableListOf<() -> Unit>()
        private fun put(key: String, value: Any?) = apply { changes += { if (value == null) values.remove(key) else values[key] = value } }
        override fun putString(key: String, value: String?) = put(key, value)
        override fun putStringSet(key: String, value: Set<String>?) = put(key, value)
        override fun putInt(key: String, value: Int) = put(key, value)
        override fun putLong(key: String, value: Long) = put(key, value)
        override fun putFloat(key: String, value: Float) = put(key, value)
        override fun putBoolean(key: String, value: Boolean) = put(key, value)
        override fun remove(key: String) = put(key, null)
        override fun clear() = apply { changes += { values.clear() } }
        override fun commit() = true.also { apply() }
        override fun apply() = changes.forEach { it() }
    }
}

class MemorySecret(private val isLocked: () -> Boolean) : Secret {
    @Volatile var text: String? = null

    override fun read(): String? = if (isLocked()) throw Secret.Unavailable(IOException()) else text
    override fun write(text: String?) = if (isLocked()) throw Secret.Unavailable(IOException()) else this.text = text
}

/** One phone with the app on it, and what outlives the app. */
class Phone(private val scope: CoroutineScope, private val clock: SyncTestClock) {
    /** What a user does goes there; its own run has nothing to do. */
    val data = SyncTestDevice(MemorySyncServer(), clock)
    val folder get() = data.folder
    val preferences = MemoryPreferences()
    @Volatile var isLocked = false
    val token = MemorySecret { isLocked }
    val device = MemorySecret { isLocked }
    @Volatile var isTraining = false

    /** What the app says to that, whenever it is asked. */
    @Volatile var training: () -> Boolean = { isTraining }

    /** What goes on while [dueValues] are settled. */
    var whileSettling: () -> Unit = {}

    /** Exercises a workout named "Run" leaves something to settle for: it gets one of the user's own. */
    val dueValues = object : DueValues {
        @Volatile override var areDue = true
        override suspend fun settle(): Boolean {
            areDue = false
            if (data.workouts.none { it.workout.name == "Run" } || data.ownExercises.any { it.name == "Running" }) return false
            whileSettling()
            data.addExercise("Running")
            return true
        }
    }
    lateinit var edits: OpenEdits
        private set
    lateinit var center: ServerCenter
        private set
    private var life: CoroutineScope? = null

    /** The app is opened, or opened again. */
    suspend fun launch() {
        life?.cancel()
        val life = CoroutineScope(scope.coroutineContext + SupervisorJob(scope.coroutineContext.job)).also { life = it }
        val lock = Mutex()
        edits = OpenEdits(lock)
        center = ServerCenter(data.store, preferences, token, device, folder, life, lock, edits, { training() }, dueValues, now = { clock.now })
        center.recover()
        center.open()
    }

    val state get() = center.state.value
    val workouts get() = data.workouts.map { it.workout.name }.sorted()
    fun delete(vararg names: String) = names.forEach { data.delete(data.workout(it)) }

    suspend fun connect(to: FakeSyncHTTP) {
        assertNull(center.connect(to.address, "alex", to.password))
        center.sync()
    }

    /** Lets everything else go on until it is so. */
    suspend fun until(condition: () -> Boolean) = withTimeout(20.seconds) { while (!condition()) yield() }
}

/** Phones and a server, for as long as a test runs. */
class Phones(private val scope: CoroutineScope) {
    val clock = SyncTestClock()
    val server = FakeSyncHTTP()

    suspend fun phone() = Phone(scope, clock).also { it.launch() }

    /** Two with the same data: what the first one had. */
    suspend fun pair(vararg names: String): Pair<Phone, Phone> {
        val (one, other) = phone() to phone()
        names.forEach { one.data.addWorkout(it) }
        for (phone in listOf(one, other)) phone.connect(server)
        assertNull("connecting is no news", one.state.notice)
        assertNull("connecting is no news", other.state.notice)
        return one to other
    }

    suspend fun twoWithData(): Pair<Phone, Phone> {
        val (one, other) = phone() to phone()
        one.data.addWorkout("Morning")
        one.connect(server)
        other.data.addWorkout("Evening")
        other.data.addWorkout("Noon")
        other.connect(server)
        return one to other
    }

    suspend fun sync(vararg phones: Phone) = phones.forEach { it.center.sync() }
    fun content(): SyncDocument = server.server.content!!
}

/** A thread for all that is the main thread's, which goes on at once with what is begun on it: as `Dispatchers.Main.immediate`, which the app runs on. */
class MainThread : CoroutineDispatcher() {
    private lateinit var thread: Thread
    private val queue = Executors.newSingleThreadExecutor { Thread(it).also { made -> made.isDaemon = true; thread = made } }.also { it.submit {}.get() }
    val isCurrent get() = Thread.currentThread() === thread

    override fun isDispatchNeeded(context: CoroutineContext) = !isCurrent
    override fun dispatch(context: CoroutineContext, block: Runnable) = queue.execute(block)
}

fun onMain(test: suspend CoroutineScope.(MainThread) -> Unit) = runBlocking {
    val main = MainThread()
    val scope = CoroutineScope(main + SupervisorJob())
    try {
        withContext(main) { scope.test(main) }
    } finally {
        scope.cancel()
    }
}

fun withPhones(test: suspend Phones.() -> Unit) = runBlocking {
    val scope = CoroutineScope(coroutineContext + SupervisorJob(coroutineContext.job))
    val phones = Phones(scope)
    try {
        phones.test()
    } finally {
        scope.cancel()
        phones.server.close()
    }
}
