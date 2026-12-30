package io.github.dernanne.hippotrophy.sync

import androidx.room.withTransaction
import io.github.dernanne.hippotrophy.BuildConfig
import io.github.dernanne.hippotrophy.data.LibraryDatabase
import io.github.dernanne.hippotrophy.model.Photo
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The database as a document: [DocumentReader] and [DocumentApplier] on what
 * is stored. Whatever fails leaves the store as it was.
 */
class DocumentStore(
    private val database: LibraryDatabase,
    private val catalogBuild: Int = BuildConfig.CATALOG_BUILD,
    private val zone: () -> ZoneId = ZoneId::systemDefault,
) : SyncStore {
    private val library = database.library()
    private val documents = database.documents()

    /**
     * One transaction around several of the calls below, so that nothing typed
     * comes between reading, merging and applying.
     */
    override suspend fun <T> inOneGo(block: suspend () -> T): T = withContext(Dispatchers.Default) { database.withTransaction { block() } }

    override suspend fun read(): SyncDocument = inOneGo { DocumentReader(contents(), catalogBuild, zone()).read() }

    /** The hashes of the photos an [apply] will ask for — see [DocumentApplier.photosNeeded]. */
    override suspend fun photosNeeded(target: SyncDocument, current: SyncDocument): Set<String> =
        inOneGo { DocumentApplier(target, current, contents(), zone(), isAtHand = { false }).photosNeeded() }

    /** Makes the store hold [target], where that differs from [current]. [photo] has the bytes of a photo by its hash, or null. */
    override suspend fun apply(target: SyncDocument, current: SyncDocument, photo: (String) -> ByteArray?): DocumentApplier.Report = inOneGo {
        // Only bytes that are the photo named: a wrong picture under an
        // exercise would go on to every device.
        fun picture(hash: String) = photo(hash)?.takeIf { photoHash(it) == hash }
        val result = DocumentApplier(target, current, contents(), zone(), isAtHand = { picture(it) != null }).run()
        write(result.changes) { picture(it) ?: throw StoreProblem.PhotoGone(it) }
        result.report
    }

    override suspend fun photos(hashes: Set<String>, each: suspend (hash: String, data: ByteArray) -> Unit): Set<String> {
        val missing = hashes.toMutableSet()
        if (missing.isEmpty()) return missing
        // One at a time: all of them together are too much to hold.
        for (framed in documents.framings()) {
            val data = library.photo(framed.ownerId)?.data ?: continue
            val hash = photoHash(data)
            if (missing.remove(hash)) each(hash, data)
            if (missing.isEmpty()) break
        }
        return missing
    }

    private suspend fun contents(): StoreContents = StoreContents(
        library.exercises(), library.gyms(), library.machines(), library.gymMachines().toSet(),
        documents.framings().associate { framed ->
            val isCentered = framed.x == 0.5 && framed.y == 0.5 && framed.zoom == 1.0
            // One at a time: all of them together are too much to hold.
            val hash = photoHash(library.photo(framed.ownerId)!!.data)
            framed.ownerId to SyncDocument.Photo(hash, if (isCentered) null else SyncDocument.Framing(framed.x, framed.y, framed.zoom))
        },
        library.workouts(),
    )

    private suspend fun write(changes: StoreChanges, picture: (String) -> ByteArray) {
        // What goes makes room first; a gym and a machine go last, when
        // nothing stands or was trained there any more.
        changes.workouts.deleted.forEach { library.deleteWorkout(it) }
        changes.entries.deleted.forEach { library.deleteEntry(it) }
        changes.exercises.deleted.forEach { library.deleteExercise(it) }
        changes.deletedPhotos.forEach { library.deletePhoto(it) }
        library.putExercises(changes.exercises.put)
        library.putGyms(changes.gyms.put)
        library.putMachines(changes.machines.put)
        documents.deleteGymMachines(changes.goneFromGyms.toList())
        library.putGymMachines(changes.newInGyms.toList())
        for ((ownerId, photo, isNewPicture) in changes.photos) {
            val (x, y, zoom) = photo.framing ?: SyncDocument.Framing(0.5, 0.5, 1.0)
            if (isNewPicture) library.putPhotos(listOf(Photo(ownerId, picture(photo.hash), x, y, zoom))) else documents.frame(ownerId, x, y, zoom)
        }
        library.putWorkouts(changes.workouts.put)
        library.putEntries(changes.entries.put)
        changes.gyms.deleted.forEach { documents.deleteGym(it) }
        changes.machines.deleted.forEach { documents.deleteMachine(it) }
    }
}
