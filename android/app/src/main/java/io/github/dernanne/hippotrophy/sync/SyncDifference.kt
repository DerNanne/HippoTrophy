package io.github.dernanne.hippotrophy.sync

/**
 * What is different between two versions of one record, in a few words: what
 * somebody has to know to say which of the two they want.
 */
object SyncDifference {
    /** In the order the app shows these things; empty where one of the two does not have the record. */
    fun words(record: SyncRecord, old: SyncDocument, new: SyncDocument): List<String> {
        fun <V : Any> both(records: (SyncDocument) -> Map<SyncID, V>): Pair<V, V>? = (records(old)[record.syncId] ?: return null) to (records(new)[record.syncId] ?: return null)
        return when (record.kind) {
            SyncRecord.Kind.Workouts -> both { it.workouts }?.let { (one, other) ->
                words(
                    "name" to (one.name != other.name), "date" to (one.date != other.date), "duration" to (one.durationSeconds != other.durationSeconds),
                    "gym" to (one.gym != other.gym), "notes" to (one.notes != other.notes),
                ) + words(one.exercises, other.exercises) + words("Apple Health" to (one.healthImport != other.healthImport))
            }
            SyncRecord.Kind.Templates -> both { it.templates }?.let { (one, other) ->
                words(
                    "name" to (one.name != other.name), "day" to (one.plannedFor != other.plannedFor), "gym" to (one.gym != other.gym),
                    "notes" to (one.notes != other.notes),
                ) + words(one.exercises, other.exercises)
            }
            SyncRecord.Kind.Exercises -> both { it.exercises }?.let { (one, other) ->
                words(
                    "name" to (one.name != other.name), "category" to (one.category != other.category),
                    "muscles" to (one.muscleGroupNames != other.muscleGroupNames || one.secondaryMuscleGroupNames != other.secondaryMuscleGroupNames),
                    "what is logged" to (
                        one.fields != other.fields || one.tracksSets != other.tracksSets || one.sides != other.sides || one.offersAssistance != other.offersAssistance
                    ),
                    "rest" to (one.restSeconds != other.restSeconds), "photo" to (one.photo != other.photo),
                )
            }
            SyncRecord.Kind.Machines -> both { it.machines }?.let { (one, other) -> words("name" to (one.name != other.name), "photo" to (one.photo != other.photo)) }
            SyncRecord.Kind.Gyms -> both { it.gyms }?.let { (one, other) -> words("name" to (one.name != other.name), "machines" to (one.machines != other.machines)) }
            SyncRecord.Kind.CatalogSettings -> {
                val (one, other) = old.catalogSettings[record.id] to new.catalogSettings[record.id]
                words("rest" to (one?.restSeconds != other?.restSeconds), "photo" to (one?.photo != other?.photo))
            }
            SyncRecord.Kind.Measurements, SyncRecord.Kind.TemplateOrder -> null
        }.orEmpty()
    }

    private fun words(old: List<SyncDocument.Entry>, new: List<SyncDocument.Entry>): List<String> {
        val before = old.associateBy { it.id }
        val pairs = new.mapNotNull { entry -> before[entry.id]?.let { it to entry } }
        return words(
            "exercises" to (old.map { it.id to it.exercise } != new.map { it.id to it.exercise }),
            "sets" to pairs.any { (one, other) -> one.sets != other.sets },
            // All that is not its sets, nor which exercise it is.
            "how an exercise is done" to pairs.any { (one, other) -> one.copy(sets = other.sets, exercise = other.exercise, name = other.name) != other },
        )
    }

    private fun words(vararg differences: Pair<String, Boolean>): List<String> = differences.filter { it.second }.map { it.first }
}
