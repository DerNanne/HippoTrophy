package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupReadException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What has an id in a backup has one the sync can go by, or nothing is imported. */
class BackupIdsTest {
    private val id = "5B0C1F0E-3C5E-4B1D-9F43-1A2B3C4D5E6F"

    private fun backup(workout: String = id, health: String = id, template: String = id, name: String = "Push") = """
        {"formatVersion": ${BackupFile.FORMAT}, "exportedAt": "2026-12-14T08:00:00Z",
         "workouts": [{"id": "$workout", "name": "$name", "date": "2026-12-14T12:00:00Z", "notes": "", "exercises": [],
           "healthImport": {"createdWorkout": false, "entries": [{"id": "$health", "activity": 20, "source": "Watch",
             "startedAt": "2026-12-14T12:00:00Z", "seconds": 60, "gaveHeartRate": true, "gaveEnergy": false}]}}],
         "templates": [{"id": "$template", "name": "Pull", "notes": "", "exercises": []}]}
    """

    private fun refusal(text: String) = assertThrows(BackupReadException::class.java) { BackupCoding.read(text) }.message!!

    @Test fun `an id in either case is one`() {
        assertEquals(id, BackupCoding.read(backup()).workouts!!.single().id)
        BackupCoding.read(backup(workout = id.lowercase()))
    }

    @Test fun `what is no id is refused with the name of what has it`() {
        for (other in listOf("", "7", "1-1-1-1-1", "$id ")) {
            assertTrue(other, "the workout Push of 14 Dec has no valid ID" in refusal(backup(workout = other)))
            assertTrue(other, "the template Pull has no valid ID" in refusal(backup(template = other)))
            assertTrue(other, "what the workout Push of 14 Dec has from Apple Health has no valid ID" in refusal(backup(health = other)))
        }
        assertTrue("the workout without a name of 14 Dec" in refusal(backup(workout = "7", name = "")))
    }
}
