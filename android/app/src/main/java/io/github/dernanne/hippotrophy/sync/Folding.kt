package io.github.dernanne.hippotrophy.sync

import io.github.dernanne.hippotrophy.model.exerciseKey

// Where ids went, and the records that go the same way because two of them
// have one name. `DocumentMerge+Redirects.swift`, function by function.

/**
 * Every redirect any of them has. Where two say different things about one id,
 * the one that sorts first stands — whichever side it came from, so both sides
 * choose the same.
 */
internal fun union(tables: List<SyncDocument.Redirects>): SyncDocument.Redirects {
    fun <V> union(tables: List<Map<SyncID, V>>, first: Comparator<V>): Map<SyncID, V> =
        tables.flatMap { it.entries }.groupBy({ it.key }, { it.value }).mapValues { (_, targets) -> targets.minWith(first) }
    return SyncDocument.Redirects(
        exercises = union(tables.map { it.exercises }, compareBy { it.text }),
        gyms = union(tables.map { it.gyms }, naturalOrder()),
        machines = union(tables.map { it.machines }, naturalOrder()),
    )
}

private val SyncDocument.ExerciseRedirect.text: String
    get() {
        val target = when (into) {
            is ExerciseRef.Own -> "own/${into.id}"
            is ExerciseRef.Catalog -> "catalog/${into.key}"
        }
        return target + "|" + fields.joinToString(",") { "${it.from}>${it.to.orEmpty()}" }
    }

/** Every redirect led to its end: `A → B` and `B → C` are `A → C`. */
internal fun SyncDocument.Redirects.resolved(): SyncDocument.Redirects = SyncDocument.Redirects(
    // In this order: of two that lead back, all apps name the same one.
    gyms = followed(gyms, "gyms"),
    machines = followed(machines, "machines"),
    exercises = exercises.keys.sorted().associateWith { id ->
        var redirect = exercises.getValue(id)
        val passed = mutableSetOf(id)
        while (true) {
            val target = (redirect.into as? ExerciseRef.Own)?.id ?: break
            val next = exercises[target] ?: break
            if (!passed.add(target)) throw DocumentMerge.Problem.RedirectCycle("exercises/$id")
            redirect = SyncDocument.ExerciseRedirect(next.into, redirect.fields.movedOn(next.fields))
        }
        redirect
    },
)

private fun followed(table: Map<SyncID, SyncID>, kind: String): Map<SyncID, SyncID> = table.keys.sorted().associateWith { id ->
    var target = table.getValue(id)
    val passed = mutableSetOf(id)
    while (true) {
        val next = table[target] ?: break
        if (!passed.add(target)) throw DocumentMerge.Problem.RedirectCycle("$kind/$id")
        target = next
    }
    target
}

/** The keys that went to another; of two moves of one field the first counts. */
internal val List<SyncDocument.FieldMove>.keys: Map<String, String>
    get() = asReversed().mapNotNull { move -> move.to?.let { move.from to it } }.toMap()

/** Where the fields of the first exercise end up after two moves. */
private fun List<SyncDocument.FieldMove>.movedOn(second: List<SyncDocument.FieldMove>): List<SyncDocument.FieldMove> {
    val onward = second.keys
    return map { move ->
        val between = move.to ?: move.from
        val end = onward[between] ?: between
        SyncDocument.FieldMove(move.from, end.takeIf { it != move.from })
    }
}

/** One name, one record. Of two the one with the greater id goes into the other. */
internal class Folding(redirects: SyncDocument.Redirects) {
    var redirects: SyncDocument.Redirects = redirects
        private set
    val folded = mutableListOf<DocumentMerge.Report.Fold>()
    val renamed = mutableListOf<DocumentMerge.Report.Rename>()

    /**
     * Goes through the records by id. [into] says what a record becomes with
     * another of its name in it, or null where the two cannot be one.
     */
    private fun <V : Any> fold(
        kind: String, merged: Merged<SyncID, V>, name: (V) -> String, into: (kept: V, going: V) -> V?, another: (SyncID, V) -> String? = { _, _ -> null },
    ): Map<SyncID, SyncID> {
        val went = mutableMapOf<SyncID, SyncID>()
        val byName = mutableMapOf<String, SyncID>()
        for (id in merged.records.keys.sorted()) {
            val record = merged.records.getValue(id)
            val keeper = byName.getOrPut(name(record).exerciseKey) { id }
            if (keeper == id) continue
            val both = into(merged.records.getValue(keeper), record)
            if (both == null) {
                another(id, record)?.let { byName[it.exerciseKey] = id }
                continue
            }
            merged.records[keeper] = both
            merged.records -= id
            merged.stamps -= id
            went[id] = keeper
            folded += DocumentMerge.Report.Fold("$kind/$id", "$keeper")
        }
        return went
    }

    /** The one that stays takes the other's photo if it has none. */
    fun foldMachines(machines: Merged<SyncID, SyncDocument.Machine>) {
        val went = fold("machines", machines, { it.name }, into = { kept, going -> kept.copy(photo = kept.photo ?: going.photo) })
        redirects = redirects.copy(machines = redirects.machines + went).resolved()
    }

    /** The machines of every gym as they are now: those that went into another under that one, none that is gone, each once. */
    fun stand(gyms: Merged<SyncID, SyncDocument.Gym>, machines: Map<SyncID, SyncDocument.Machine>) {
        gyms.records.replaceAll { _, gym ->
            gym.copy(machines = gym.machines.map { redirects.machines[it] ?: it }.filter { it in machines }.distinct().sorted())
        }
    }

    /** With the machines of both. */
    fun foldGyms(gyms: Merged<SyncID, SyncDocument.Gym>) {
        val went = fold("gyms", gyms, { it.name }, into = { kept, going -> kept.copy(machines = (kept.machines + going.machines).distinct().sorted()) })
        redirects = redirects.copy(gyms = redirects.gyms + went).resolved()
    }

    /**
     * One exercise if they log the same things: then what was logged with the
     * one is the other's, field by field. If they do not, both stay, and the
     * second one says so in its name — nobody can tell here which values would
     * mean what.
     */
    fun foldExercises(exercises: Merged<SyncID, SyncDocument.Exercise>) {
        val before = exercises.records.toMap()
        val taken = before.values.map { it.name.exerciseKey }.toMutableSet()
        val went = fold(
            "exercises", exercises, { it.name },
            into = { kept, going -> if (moves(going, kept) == null) null else kept.copy(photo = kept.photo ?: going.photo) },
            another = { id, exercise ->
                val name = generateSequence(2) { it + 1 }.map { "${exercise.name.trim()} $it" }.first { taken.add(it.exerciseKey) }
                exercises.records[id] = exercise.copy(name = name)
                renamed += DocumentMerge.Report.Rename("exercises/$id", name)
                name
            },
        )
        redirects = redirects.copy(
            exercises = redirects.exercises + went.mapValues { (id, keeper) ->
                SyncDocument.ExerciseRedirect(ExerciseRef.Own(keeper), moves(before.getValue(id), before.getValue(keeper)).orEmpty())
            },
        ).resolved()
    }

    /**
     * Where each field of one exercise goes on another that logs the same: to
     * the first field of its title and type that no other field went to.
     * Nothing where the two differ — in whether they have sets, or in a field
     * one has and the other lacks.
     */
    private fun moves(source: SyncDocument.Exercise, target: SyncDocument.Exercise): List<SyncDocument.FieldMove>? {
        if (source.tracksSets != target.tracksSets || source.fields.size != target.fields.size) return null
        val used = mutableSetOf<String>()
        return source.fields.map { field ->
            val match = target.fields.find { it.key !in used && it.label.exerciseKey == field.label.exerciseKey && it.type == field.type } ?: return null
            used += match.key
            SyncDocument.FieldMove(field.key, match.key)
        }
    }
}
