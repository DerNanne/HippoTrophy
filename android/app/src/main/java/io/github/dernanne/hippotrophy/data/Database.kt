package io.github.dernanne.hippotrophy.data

import androidx.room.Dao
import androidx.room.Database
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.RoomDatabase
import androidx.room.Transaction
import androidx.room.TypeConverter
import androidx.room.TypeConverters
import androidx.room.Upsert
import io.github.dernanne.hippotrophy.model.BurnedEnergy
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.Gym
import io.github.dernanne.hippotrophy.model.GymMachine
import io.github.dernanne.hippotrophy.model.HealthImport
import io.github.dernanne.hippotrophy.model.HeartRate
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.Machine
import io.github.dernanne.hippotrophy.model.Photo
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.sync.DocumentDao
import java.io.ByteArrayOutputStream
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.json.Json

class Converters {
    // A key added later has a default, so that older rows still read.
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    @TypeConverter fun fromInstant(value: Instant?): Long? = value?.toEpochMilli()
    @TypeConverter fun toInstant(value: Long?): Instant? = value?.let(Instant::ofEpochMilli)
    @TypeConverter fun fromStrings(value: List<String>): String = json.encodeToString(value)
    @TypeConverter fun toStrings(value: String): List<String> = json.decodeFromString(value)
    @TypeConverter fun fromFields(value: List<Field>): String = json.encodeToString(value)
    @TypeConverter fun toFields(value: String): List<Field> = json.decodeFromString(value)
    @TypeConverter fun fromSets(value: List<LoggedSet>): String = json.encodeToString(value)
    @TypeConverter fun toSets(value: String): List<LoggedSet> = json.decodeFromString(value)
    @TypeConverter fun fromHeartRate(value: HeartRate?): String? = value?.let { json.encodeToString(it) }
    @TypeConverter fun toHeartRate(value: String?): HeartRate? = value?.let { json.decodeFromString(it) }
    @TypeConverter fun fromEnergy(value: BurnedEnergy?): String? = value?.let { json.encodeToString(it) }
    @TypeConverter fun toEnergy(value: String?): BurnedEnergy? = value?.let { json.decodeFromString(it) }
    @TypeConverter fun fromHealthImport(value: HealthImport?): String? = value?.let { json.encodeToString(it) }
    @TypeConverter fun toHealthImport(value: String?): HealthImport? = value?.let { json.decodeFromString(it) }
}

@Database(
    entities = [Exercise::class, Gym::class, Machine::class, GymMachine::class, Photo::class, Workout::class, Entry::class],
    version = 1,
)
@TypeConverters(Converters::class)
abstract class LibraryDatabase : RoomDatabase() {
    abstract fun library(): LibraryDao
    abstract fun documents(): DocumentDao
}

class PhotoSize(val ownerId: String, val bytes: Long)

@Dao
interface LibraryDao {
    @Query("SELECT * FROM Exercise ORDER BY orderIndex")
    fun watchExercises(): Flow<List<Exercise>>

    @Transaction
    @Query("SELECT * FROM Workout WHERE NOT isTemplate ORDER BY date DESC")
    fun watchWorkouts(): Flow<List<WorkoutWithEntries>>

    /** Those in Recently Deleted included. */
    @Transaction
    @Query("SELECT * FROM Workout WHERE isTemplate")
    fun watchTemplates(): Flow<List<WorkoutWithEntries>>

    @Transaction
    @Query("SELECT * FROM Workout WHERE id = :id")
    fun watchWorkout(id: String): Flow<WorkoutWithEntries?>

    @Query("SELECT * FROM Gym")
    fun watchGyms(): Flow<List<Gym>>

    @Query("SELECT * FROM Machine")
    fun watchMachines(): Flow<List<Machine>>

    @Query("SELECT * FROM GymMachine")
    fun watchGymMachines(): Flow<List<GymMachine>>

    @Query("SELECT ownerId FROM Photo")
    fun watchPhotoOwners(): Flow<List<String>>

    /** Whether there is a photo, said anew with every change to one. */
    @Query("SELECT count(*) FROM Photo WHERE ownerId = :ownerId")
    fun watchPhoto(ownerId: String): Flow<Int>

    @Query("SELECT count(*) FROM Workout WHERE gymId = :gymId AND NOT isTemplate")
    suspend fun workoutsAt(gymId: String): Int

    @Query("SELECT count(*) FROM Entry JOIN Workout ON Workout.id = Entry.workoutId WHERE machineId = :machineId AND NOT isTemplate")
    suspend fun entriesAt(machineId: String): Int

    @Query("SELECT * FROM Exercise ORDER BY orderIndex")
    suspend fun exercises(): List<Exercise>

    @Transaction
    @Query("SELECT * FROM Workout")
    suspend fun workouts(): List<WorkoutWithEntries>

    @Transaction
    @Query("SELECT * FROM Workout WHERE id = :id")
    suspend fun workout(id: String): WorkoutWithEntries?

    @Query("SELECT * FROM Workout WHERE isTemplate")
    suspend fun templates(): List<Workout>

    @Query("SELECT id FROM Entry WHERE workoutId = :workoutId")
    suspend fun entryIds(workoutId: String): List<String>

    @Query("SELECT id FROM Workout WHERE isTemplate = :templates")
    suspend fun workoutIds(templates: Boolean): List<String>

    @Query("SELECT * FROM Entry")
    suspend fun entries(): List<Entry>

    @Query("SELECT * FROM Gym")
    suspend fun gyms(): List<Gym>

    @Query("SELECT * FROM Machine")
    suspend fun machines(): List<Machine>

    @Query("SELECT * FROM GymMachine")
    suspend fun gymMachines(): List<GymMachine>

    @Query("SELECT ownerId FROM Photo")
    suspend fun photoOwners(): List<String>

    @Query("SELECT ownerId, length(data) AS bytes FROM Photo")
    suspend fun photoSizes(): List<PhotoSize>

    @Query("SELECT ownerId, substr(data, 1, :bytes) AS data, x, y, zoom FROM Photo WHERE ownerId = :ownerId")
    suspend fun beginningOfPhoto(ownerId: String, bytes: Int): Photo?

    @Query("SELECT substr(data, :from, :bytes) FROM Photo WHERE ownerId = :ownerId")
    suspend fun partOfPhoto(ownerId: String, from: Int, bytes: Int): ByteArray?

    /**
     * In parts: a row has to fit a cursor window of 2 MB. A photo from another
     * device is stored as it came, whatever its size, for it goes by its bytes.
     */
    @Transaction
    suspend fun photo(ownerId: String): Photo? {
        val part = 1 shl 20
        val beginning = beginningOfPhoto(ownerId, part) ?: return null
        if (beginning.data.size < part) return beginning
        val bytes = ByteArrayOutputStream().apply { write(beginning.data) }
        do {
            val next = partOfPhoto(ownerId, bytes.size() + 1, part) ?: break
            bytes.write(next)
        } while (next.size == part)
        return Photo(ownerId, bytes.toByteArray(), beginning.x, beginning.y, beginning.zoom)
    }

    @Upsert suspend fun putExercises(exercises: List<Exercise>)
    @Upsert suspend fun putGyms(gyms: List<Gym>)
    @Upsert suspend fun putMachines(machines: List<Machine>)
    @Insert(onConflict = OnConflictStrategy.IGNORE) suspend fun putGymMachines(gymMachines: List<GymMachine>)
    @Upsert suspend fun putPhotos(photos: List<Photo>)
    @Insert suspend fun insertWorkouts(workouts: List<Workout>)
    @Upsert suspend fun putWorkout(workout: Workout)
    @Upsert suspend fun putWorkouts(workouts: List<Workout>)
    @Upsert suspend fun putEntries(entries: List<Entry>)

    @Query("UPDATE Workout SET templateOrder = templateOrder + :by WHERE isTemplate")
    suspend fun shiftTemplates(by: Int)

    // One by one: SQLite takes only so many parameters.
    @Query("DELETE FROM Exercise WHERE id = :id")
    suspend fun deleteExercise(id: String)

    @Query("UPDATE Exercise SET restSeconds = :seconds WHERE id = :id")
    suspend fun setRest(id: String, seconds: Int?)

    /** Its entries go with it. */
    @Query("DELETE FROM Workout WHERE id = :id")
    suspend fun deleteWorkout(id: String)

    @Query("DELETE FROM Entry WHERE id = :id")
    suspend fun deleteEntry(id: String)

    @Query("DELETE FROM Photo WHERE ownerId = :ownerId")
    suspend fun deletePhoto(ownerId: String)
}
