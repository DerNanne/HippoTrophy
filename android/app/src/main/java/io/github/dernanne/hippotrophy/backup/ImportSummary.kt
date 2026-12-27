package io.github.dernanne.hippotrophy.backup

/** What an import did, for the one message that reports it. */
class ImportSummary {
    var exercisesAdded = 0
    var exercisesUpdated = 0
    var exercisesMerged = 0
    var exercisesRenamed = 0
    var exercisesSkipped = 0

    /** Left to the catalog: not left out, their workouts are logged under it. */
    var exercisesMatchedToCatalog = 0
    var exercisesUnchanged = 0
    var workoutsAdded = 0
    var workoutsSkipped = 0
    var templatesAdded = 0
    var templatesSkipped = 0
    var gymsAdded = 0
    var machinesAdded = 0
    var photosAdded = 0

    /** Photos the file names that were not there or were no pictures. */
    var photosMissing = 0
    val unknownMuscles = LinkedHashSet<String>()

    val message: String
        get() = buildList {
            val added = listOfNotNull(
                counted(exercisesAdded, "exercise"), counted(workoutsAdded, "workout"), counted(templatesAdded, "template"),
                counted(gymsAdded, "gym"), counted(machinesAdded, "machine"), counted(photosAdded, "photo"),
            )
            add(if (added.isEmpty()) "Nothing was added." else "Added ${listed(added)}.")

            val changed = listOfNotNull(
                counted(exercisesUpdated, "exercise")?.let { "$it took the file's details" },
                counted(exercisesMerged, "exercise")?.let { "$it merged into yours" },
                counted(exercisesRenamed, "exercise")?.let { "$it imported under another name" },
            )
            if (changed.isNotEmpty()) add(changed.joinToString() + ".")
            counted(exercisesMatchedToCatalog, "exercise")?.let { add("$it of the file matched to the catalog; the workouts use those.") }
            counted(exercisesSkipped, "exercise")?.let { add("Left out $it of the file; the workouts use yours.") }

            val skipped = listOfNotNull(
                counted(exercisesUnchanged, "exercise"), counted(workoutsSkipped, "workout"), counted(templatesSkipped, "template"),
            )
            if (skipped.isNotEmpty()) add("Already here: ${listed(skipped)}.")
            if (unknownMuscles.isNotEmpty()) add("⚠️ Dropped muscle groups the app does not know: ${unknownMuscles.joinToString()}.")
            counted(photosMissing, "photo")?.let { add("⚠️ $it named in the file could not be read.") }
        }.joinToString("\n\n")

    private fun counted(count: Int, noun: String): String? = if (count > 0) countText(count, noun) else null

    private fun listed(items: List<String>): String =
        if (items.size < 2) items.joinToString() else items.dropLast(1).joinToString() + " and " + items.last()
}

fun countText(count: Int, noun: String): String = "$count $noun${if (count == 1) "" else "s"}"
