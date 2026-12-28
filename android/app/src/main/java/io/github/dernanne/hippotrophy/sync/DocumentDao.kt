package io.github.dernanne.hippotrophy.sync

import androidx.room.Dao
import androidx.room.Delete
import androidx.room.Query
import io.github.dernanne.hippotrophy.model.GymMachine

/** What only the sync asks of the database. The rest is in `LibraryDao`. */
@Dao
interface DocumentDao {
    @Query("SELECT ownerId, x, y, zoom FROM Photo")
    suspend fun framings(): List<Framed>

    @Query("UPDATE Photo SET x = :x, y = :y, zoom = :zoom WHERE ownerId = :ownerId")
    suspend fun frame(ownerId: String, x: Double, y: Double, zoom: Double)

    @Query("DELETE FROM Gym WHERE id = :id")
    suspend fun deleteGym(id: String)

    @Query("DELETE FROM Machine WHERE id = :id")
    suspend fun deleteMachine(id: String)

    @Delete suspend fun deleteGymMachines(gymMachines: List<GymMachine>)

    class Framed(val ownerId: String, val x: Double, val y: Double, val zoom: Double)
}
