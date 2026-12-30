package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.sync.SyncAnchor.Choice
import io.github.dernanne.hippotrophy.sync.SyncFiles
import io.github.dernanne.hippotrophy.sync.SyncRecord
import io.github.dernanne.hippotrophy.sync.SyncRun
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the app knows of its server, between the runs: signed in and out, asked and answered, and when a run waits. The runs themselves are `SyncRunTest`. */
class ServerCenterTest {
    private fun cutAll(server: FakeSyncHTTP) { server.instead = { throw FakeSyncHTTP.Cut() } }
    private fun heal(server: FakeSyncHTTP) { server.instead = { null } }

    // Connecting

    @Test fun `a first phone puts up what it has and a second gets it`() = withPhones {
        val (one, other) = phone() to phone()
        one.data.addWorkout("Morning")
        one.connect(server)
        assertTrue(one.state.isOn && !one.state.waitsForUser && !one.state.isSyncing)
        assertEquals(clock.now, one.state.lastSync)
        assertNull(one.state.lastError)
        other.connect(server)
        assertEquals(listOf("Morning"), other.workouts)
        assertEquals(1, server.server.revision)
    }

    @Test fun `the password is kept nowhere`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        val token = phone.token.text!!
        assertEquals(setOf(token), server.tokens.toSet())
        val kept = "${phone.preferences.all}" + phone.folder.walk().filter { it.isFile }.joinToString { it.readText() }
        assertFalse(server.password in kept || token in kept)
    }

    @Test fun `a wrong password leaves nothing behind`() = withPhones {
        val phone = phone()
        assertEquals(ServerProblem.WrongLogin, phone.center.connect(server.address, "alex", "guess"))
        assertFalse(phone.state.isOn)
        assertNull(phone.token.text)
        phone.launch()
        assertFalse(phone.state.isOn)
    }

    @Test fun `the password goes to no server that is not one`() = withPhones {
        val phone = phone()
        server.instead = { FakeSyncHTTP.Answer(200, body = "<html>".encodeToByteArray()) }
        assertEquals(ServerProblem.NotAServer, phone.center.connect(server.address, "alex", server.password))
        assertEquals(listOf("GET /api/version"), server.asked)
        assertEquals(ServerProblem.Address(ServerAddress.Problem.NotHTTPS), phone.center.connect("http://example.test", "alex", "x"))
    }

    @Test fun `it is still connected in the next life`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.launch()
        assertEquals("alex", phone.state.connection?.user)
        assertEquals(clock.now, phone.state.lastSync)
        phone.data.addWorkout("Morning")
        phone.center.sync()
        assertEquals(1, content().workouts.size)
    }

    @Test fun `disconnecting forgets the server and keeps the data`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        phone.center.disconnect()
        assertEquals(ServerState(), phone.state)
        assertNull(phone.token.text)
        assertFalse(phone.folder.exists())
        assertEquals(listOf("Morning"), phone.workouts)
        phone.until { server.tokens.isEmpty() }
        phone.launch()
        assertEquals(ServerState(), phone.state)

        // Connected again, it is asked like any other that has data.
        phone.data.addWorkout("Evening")
        phone.connect(server)
        assertTrue(phone.state.waitsForUser)
    }

    /** Gone on from there, what was deleted here since would go there too. */
    @Test fun `connecting begins anew whatever an earlier connection left`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.data.addWorkout("Evening")
        phone.connect(server)
        phone.preferences.edit().remove("address").apply()
        phone.launch()
        assertTrue(!phone.state.isOn && phone.folder.exists())
        phone.delete("Morning")
        phone.connect(server)
        assertNotNull(phone.state.question)
        assertEquals(2, content().workouts.size)
    }

    @Test fun `disconnecting ends a run that is going on`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        assertNull(phone.center.connect(server.address, "alex", server.password))
        server.instead = { if (it.path == "/api/data") Thread.sleep(3_000); null }
        coroutineScope {
            val run = launch { phone.center.sync() }
            phone.until { phone.state.isSyncing }
            phone.center.syncAfterChanges()
            phone.center.disconnect()
            run.join()
        }
        assertEquals(ServerState(), phone.state)
        assertFalse(phone.folder.exists())
    }

    /** What is being written is written to its end, and only then is the server forgotten. */
    @Test fun `disconnecting waits for what is being written`() = withPhones {
        val (one, other) = pair("Morning", "Evening")
        for (name in one.workouts) one.data.note(one.data.workout(name), "From there")
        sync(one)
        var disconnecting: Job? = null
        coroutineScope {
            other.data.store.whileWriting = {
                other.data.store.whileWriting = {}
                // As far as to where it waits for the run it gave up.
                disconnecting = launch(Dispatchers.Unconfined) { other.center.disconnect() }
                assertTrue(other.folder.exists())
            }
            other.center.sync()
        }
        assertTrue(disconnecting!!.isCompleted)
        assertEquals(ServerState(), other.state)
        assertFalse(other.folder.exists())
        assertEquals(listOf("From there", "From there"), other.data.workouts.map { it.workout.notes })
    }

    // Signed out

    @Test fun `a new password asks for it and goes on where it was`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        server.change("another")
        phone.data.addWorkout("Evening")
        phone.center.sync()
        assertTrue(phone.state.isSignedOut && phone.state.waitsForUser)

        // Nobody asks the server again and again.
        server.requests.clear()
        phone.center.sync()
        assertEquals(emptyList<String>(), server.asked)

        assertEquals(ServerProblem.WrongLogin, phone.center.signInAgain("change-me"))
        assertNull(phone.center.signInAgain("another"))
        phone.center.sync()
        assertTrue(!phone.state.waitsForUser && phone.state.lastError == null)
        assertEquals(2, content().workouts.size)
    }

    /** The settings and the sync's files come along to a new phone, the token and the name of this one do not. */
    @Test fun `a phone set up from another one signs in for itself`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        val old = phone.device.text!!
        phone.token.text = null
        phone.device.text = null
        phone.launch()
        phone.center.sync()
        assertTrue(phone.state.isSignedOut)
        assertNull(phone.center.signInAgain(server.password))
        phone.data.addWorkout("Evening")
        phone.center.sync()
        assertNotEquals(old, phone.device.text)
        assertEquals(2, content().writes.size)
        assertEquals(listOf("Evening", "Morning"), phone.workouts)
    }

    /** Where the key store does not answer, that is no reason to make a new device, or to call the old one signed out. */
    @Test fun `a key store that does not answer is not an empty one`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.connect(server)
        val device = phone.device.text
        phone.isLocked = true
        for (isNewLife in listOf(false, true)) {
            if (isNewLife) phone.launch()
            phone.center.sync()
            assertFalse(phone.state.isSignedOut)
            assertEquals(ServerProblem.KeyStore, phone.state.lastProblem)
        }
        phone.isLocked = false
        phone.center.sync()
        assertNull(phone.state.lastError)
        assertEquals(device, phone.device.text)
    }

    // Asked

    @Test fun `where both have data it says what each has`() = withPhones {
        val (_, other) = twoWithData()
        val question = other.state.question as SyncRun.Question.WhoseData
        assertEquals(2 to 1, question.here.workouts to question.onServer.workouts)
        assertEquals(clock.now, question.onServer.lastWorkout)
        assertNull(other.state.lastSync)
        assertEquals(listOf("Evening", "Noon"), other.workouts)
    }

    @Test fun `the choice stands`() {
        for (choice in Choice.entries) withPhones {
            val (one, other) = twoWithData()
            other.center.sync(choice)
            assertFalse(other.state.waitsForUser)
            val kept = if (choice == Choice.Server) listOf("Morning") else listOf("Evening", "Noon")
            assertEquals(kept, other.workouts)
            one.center.sync()
            assertEquals(kept, one.workouts)
        }
    }

    /** The first answer stands although the run did not get to its end. Asked again, the user would believe that another one still counts. */
    @Test fun `a choice once taken is not offered again`() {
        for (choice in Choice.entries) withPhones {
            val (one, other) = phone() to phone()
            one.data.addWorkout("Morning")
            one.data.addExercise("Sled", photo = 1)
            one.connect(server)
            other.data.addWorkout("Evening")
            other.connect(server)
            assertNotNull(other.state.question)
            server.instead = { if (it.path.startsWith("/api/photos/") || it.method == "PUT") throw FakeSyncHTTP.Cut() else null }
            other.center.sync(choice)
            assertNotNull(other.state.lastError)
            assertEquals("nothing is done yet", listOf("Evening") to listOf("Morning"), other.workouts to content().workouts.values.map { it.name })
            assertNull(other.state.question)

            heal(server)
            other.center.sync()
            val kept = if (choice == Choice.Server) listOf("Morning") else listOf("Evening")
            assertEquals(kept to kept, other.workouts to content().workouts.values.map { it.name })
        }
    }

    /** Where the run did not even get to the question, it is still open. */
    @Test fun `a question stays where the next run does not get to it`() = withPhones {
        val (_, other) = twoWithData()
        cutAll(server)
        other.center.sync()
        assertTrue(other.state.waitsForUser && other.state.lastError != null)
        heal(server)
        other.center.sync(Choice.Device)
        assertFalse(other.state.waitsForUser)
    }

    @Test fun `a lot of deletions wait for the answer`() {
        for (deletes in listOf(true, false)) withPhones {
            val phone = phone()
            val names = (1..6).map { "Workout $it" }
            names.forEach { phone.data.addWorkout(it) }
            phone.connect(server)
            phone.delete(*names.toTypedArray())
            phone.center.sync()
            val question = phone.state.question as SyncRun.Question.Deletions
            assertEquals(0, question.here.count)
            assertEquals(listOf(SyncRecord.Kind.Workouts), question.onServer.groups.map { it.kind })
            assertEquals(names, question.onServer.groups.single().labels.map { it.name })
            assertEquals(6, content().workouts.size)

            phone.center.answer(question.deletions, deletes)
            assertNull(phone.state.question)
            val left = if (deletes) 0 else 6
            assertEquals(left to left, phone.workouts.size to content().workouts.size)
        }
    }

    // When

    @Test fun `while something is edited it waits and then runs`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.data.addWorkout("Morning")
        val editor = phone.edits.hold()
        server.requests.clear()
        phone.center.syncAfterChanges()
        phone.center.sync()
        phone.center.sync()
        assertEquals(emptyList<String>(), server.asked)
        editor.close()
        phone.until { server.server.content?.workouts?.size == 1 && !phone.state.isSyncing }
        assertNull(phone.state.lastError)
    }

    /**
     * The run rested, and by the time that is said there is nothing left to
     * wait for: on the main thread the wait is over before it is noted.
     */
    @Test fun `what is not waited for does not stand in the way of the next wait`() = onMain { main ->
        val phones = Phones(this)
        val phone = phones.phone()
        phone.connect(phones.server)
        var restsOnce = true
        phone.training = { (restsOnce && !main.isCurrent).also { if (it) restsOnce = false } }
        phone.center.sync()
        assertFalse(restsOnce)
        phone.until { !phone.state.isSyncing }
        phone.data.addWorkout("Morning")
        val page = phone.edits.hold()
        phone.center.sync()
        assertEquals(0, phones.content().workouts.size)
        page.close()
        phone.until { phones.content().workouts.size == 1 }
        phones.server.close()
    }

    /** The end of the workout asks for a run. Until then nobody has to look. */
    @Test fun `during a workout it rests`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.data.addWorkout("Morning")
        phone.isTraining = true
        server.requests.clear()
        phone.center.sync()
        assertEquals(emptyList<String>(), server.asked)
        phone.isTraining = false
        phone.center.sync()
        assertEquals(1, content().workouts.size)
    }

    @Test fun `what is asked for during a run is done after it`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.data.addWorkout("Morning")
        coroutineScope {
            var isFirst = true
            server.instead = {
                if (it.method == "PUT" && isFirst) {
                    isFirst = false
                    phone.data.addWorkout("Evening")
                    launch { phone.center.sync() }
                }
                null
            }
            phone.center.sync()
        }
        assertEquals(2, content().workouts.size)
        assertFalse(phone.state.isSyncing)
    }

    @Test fun `whoever asks during a run waits for its end`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        assertNull(phone.center.connect(server.address, "alex", server.password))
        coroutineScope {
            val first = async { phone.center.sync() }
            phone.until { phone.state.isSyncing }
            phone.center.sync()
            assertTrue(!phone.state.isSyncing && phone.state.lastSync != null)
            first.await()
        }
    }

    /** A page that was left, or a list that was drawn anew. */
    @Test fun `who stops waiting does not end the run`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        assertNull(phone.center.connect(server.address, "alex", server.password))
        coroutineScope {
            val page = launch { phone.center.sync() }
            phone.until { phone.state.isSyncing }
            page.cancel()
        }
        phone.until { !phone.state.isSyncing }
        assertNotNull(phone.state.lastSync)
        assertEquals(1, content().workouts.size)
    }

    @Test fun `offline it says so and tries again`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.data.addWorkout("Morning")
        cutAll(server)
        phone.center.sync()
        assertEquals(ServerProblem.Unreachable, phone.state.lastProblem)
        assertFalse(phone.state.waitsForUser)
        phone.launch()
        assertEquals("known in the next life too", ServerProblem.Unreachable.text, phone.state.lastError)
        heal(server)
        phone.center.sync()
        assertNull(phone.state.lastError)
        assertEquals(1, content().workouts.size)
    }

    /** An app that ends over it would end at every start. */
    @Test fun `what does not fit into the memory is said and does not end the app`() = withPhones {
        val phone = phone()
        phone.connect(server)
        phone.data.addWorkout("Morning")
        phone.data.store.isTooLarge = true
        phone.center.sync()
        assertEquals(ServerProblem.Unreadable, phone.state.lastProblem)
        phone.center.syncAfterChanges()
        phone.until { !phone.state.isSyncing }
        // A run was broken off, so the start has to look at all of it.
        val files = SyncFiles(phone.folder)
        files.keepNext(files.anchor()!!)
        phone.launch()
        assertTrue(files.hasOpenEnds)
        phone.data.store.isTooLarge = false
        phone.center.sync()
        assertNull(phone.state.lastError)
        assertEquals(1, content().workouts.size)
    }

    /** What an earlier life left open is seen to before anything asks for a run, and what came is told. */
    @Test fun `the start brings a broken run to its end without the server`() = withPhones {
        val (one, other) = pair("Morning")
        one.data.note(one.data.workout("Morning"), "From there")
        val asItWas = File(other.folder.parentFile, "${other.folder.name}-as-it-was")
        other.data.store.whileWriting = { other.folder.copyRecursively(asItWas) }
        sync(one, other)
        val files = SyncFiles(other.folder)
        val (reached, notice) = files.anchor() to files.notice()!!
        // As after the end of the app between the store and the anchor.
        files.dropAll()
        asItWas.copyRecursively(other.folder)
        asItWas.deleteRecursively()
        assertTrue(files.hasOpenEnds)
        server.requests.clear()
        other.launch()
        assertFalse(files.hasOpenEnds)
        assertEquals(reached, files.anchor())
        assertEquals(notice.items, other.state.notice?.items)
        assertEquals(emptyList<String>(), server.asked)
    }

    @Test fun `without a server nothing is done`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Morning")
        phone.center.syncAfterChanges()
        phone.center.syncWhatCame()
        phone.center.sync()
        assertEquals(ServerState(), phone.state)
        assertNull(phone.device.text)
        assertTrue(phone.dueValues.areDue)
    }

    /** Each device says for itself whether it has health data. */
    @Test fun `health data follow the setting of this phone`() = withPhones {
        val phone = phone()
        val id = phone.data.addWorkout("Morning")
        phone.data.change(id) { it.copy(energy = BurnedEnergy(300, 40)) }
        phone.center.syncsHealthData = false
        phone.connect(server)
        assertEquals(1 to 0, content().workouts.size to content().measurements.size)
        phone.center.syncsHealthData = true
        phone.center.sync()
        assertEquals(1, content().measurements.size)
    }

    // Values without a field

    private fun Phone.ownExercises() = data.ownExercises.map { it.name }

    /** Only after a sync got through, and with it to the other phone. */
    @Test fun `values without a field are settled once it is synced`() = withPhones {
        val (first, second) = phone() to phone()
        first.data.addWorkout("Run")
        assertNull(first.center.connect(server.address, "alex", server.password))
        cutAll(server)
        first.center.sync()
        assertEquals(emptyList<String>(), first.ownExercises())
        heal(server)
        first.center.sync()
        assertEquals(listOf("Running"), first.ownExercises())
        assertEquals("sent along at once", listOf("Running"), content().exercises.values.map { it.name })
        second.connect(server)
        assertEquals(listOf("Running"), second.ownExercises())
        assertFalse(second.dueValues.areDue)
    }

    @Test fun `with a server what an import leaves waits for the next sync`() = withPhones {
        val phone = phone()
        phone.dueValues.areDue = false
        assertFalse(phone.center.settlesDueValues())
        assertFalse("the import does it", phone.dueValues.areDue)
        phone.connect(server)
        phone.data.addWorkout("Run")
        assertTrue(phone.center.settlesDueValues())
        phone.center.sync()
        assertEquals(listOf("Running"), phone.ownExercises())
    }

    /** What an older app on another device still leaves behind. */
    @Test fun `what a sync brings is looked at again`() = withPhones {
        val (first, second) = phone() to phone()
        for (phone in listOf(first, second)) phone.connect(server)
        assertFalse(second.dueValues.areDue)
        first.data.addWorkout("Run")
        first.center.sync()
        assertEquals("nothing came to it", emptyList<String>(), first.ownExercises())
        second.center.sync()
        assertEquals(listOf("Running"), second.ownExercises())
        first.center.sync()
        assertEquals(listOf("Running"), first.ownExercises())
    }

    /** An editor opened meanwhile reads what is there after it. */
    @Test fun `who opens a page while they are settled reads after it`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Run")
        var read: List<String>? = null
        coroutineScope {
            phone.whileSettling = {
                launch(Dispatchers.Unconfined) {
                    phone.edits.hold().use {
                        phone.edits.afterTheSync()
                        read = phone.ownExercises()
                    }
                }
            }
            phone.connect(server)
        }
        assertEquals(listOf("Running"), read)
    }

    /** Not while something is open that rests on what the store says. */
    @Test fun `what is being edited is not settled under it`() = withPhones {
        val phone = phone()
        phone.data.addWorkout("Run")
        var editor: AutoCloseable? = null
        // Opened while the run was on its way.
        server.instead = { if (it.method == "PUT" && editor == null) editor = phone.edits.hold(); null }
        // The answer to the document is still taken in.
        phone.connect(server)
        assertEquals(emptyList<String>(), phone.ownExercises())
        assertTrue(phone.dueValues.areDue)
        editor!!.close()
        phone.until { phone.ownExercises().isNotEmpty() && !phone.state.isSyncing }
        assertEquals(listOf("Running"), content().exercises.values.map { it.name })
    }
}

class OpenEditsTest {
    @Test fun `a page holds the sync until it is left, and once`() {
        val edits = OpenEdits(kotlinx.coroutines.sync.Mutex())
        val (one, other) = edits.hold() to edits.hold()
        one.close()
        one.close()
        assertTrue(edits.areThere)
        other.close()
        assertFalse(edits.areThere)
    }

    /** What it reads is from after the run, and no run begins under it. */
    @Test fun `a page opened during a run reads after it`() = withPhones {
        val (one, other) = pair("Morning")
        one.data.note(one.data.workout("Morning"), "From there")
        sync(one)
        server.after = { _, answer -> Thread.sleep(50); answer }
        coroutineScope {
            val run = launch { other.center.sync() }
            other.until { other.state.isSyncing }
            other.edits.hold().use {
                other.edits.afterTheSync()
                val read = other.data.store.contents
                run.join()
                assertEquals("nothing came under it", read, other.data.store.contents)
            }
        }
        other.until { other.data.workouts.single().workout.notes == "From there" }
    }
}
