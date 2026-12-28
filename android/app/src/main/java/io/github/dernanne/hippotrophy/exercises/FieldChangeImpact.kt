package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.backup.listText
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.Workout
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.model.converted

/**
 * What saving an edited exercise does to what is already logged with it, said
 * under each field and once more before it is saved. A field that is retitled
 * or stands elsewhere costs nothing, and nothing is said of it.
 *
 * It goes by the [EntryFit] that [following] goes by, so what is said is what
 * happens. The words are those of `FieldChangeImpact.swift`.
 *
 * [logged] are the workouts and templates with the exercise in them.
 */
class FieldChangeImpact(before: Exercise, draft: ExerciseDraft, logged: List<WorkoutWithEntries>) {
    /** [key] is the field's, or null for what is about none of them. [lost] is how many logged values are gone afterwards. */
    data class Line(val key: String?, val label: String, val text: String, val lost: Int = 0)

    private class Hit(val value: LoggedValue, val type: String, val workout: Workout)

    val lines: List<Line>

    init {
        val after = draft.applied(before)
        val types = after.fields.associate { it.key to it.type }
        val gone = mutableMapOf<String, MutableList<Hit>>()
        val kept = mutableMapOf<String, MutableList<Hit>>()
        for (workout in logged) for (entry in workout.entries.filter { it.exerciseId == before.id }) {
            val fit = entry.fit(before, after)
            val moves = fit.sureMoves
            for (value in entry.sets.flatMap { it.values }) {
                if (value.isEmpty) continue
                val id = LoggedId.of(value)
                fit.dropped[id]?.let { gone.getOrPut(it, ::mutableListOf) += Hit(value, value.type, workout.workout) }
                moves[id]?.let { kept.getOrPut(it, ::mutableListOf) += Hit(value, entry.assistance.loggedType(types.getValue(it)), workout.workout) }
            }
        }
        val trained = logged.map { it.workout }.filter { !it.isTemplate }

        fun line(field: FieldDraft): Pair<String, Int>? {
            val arriving = kept[field.key].orEmpty()
            return when {
                field.isRemoved -> gone[field.key]?.let { "Will be deleted, and with it ${countText(it.size, "logged value")} in ${places(it.map { hit -> hit.workout })}." to it.size }
                    ?: ("Will be deleted. Nothing logged it yet." to 0)
                field.original == null -> {
                    if (trained.isEmpty() && arriving.isEmpty()) return "New field." to 0
                    val without = trained.size - arriving.map { it.workout.id }.toSet().intersect(trained.map { it.id }.toSet()).size
                    listOfNotNull(
                        "New.", if (arriving.isEmpty()) null else "Takes in ${countText(arriving.size, "value")} logged under this title.",
                        if (without == 0) null else "Added empty to ${countText(without, "logged workout")} — nothing was measured there.",
                    ).joinToString(" ") to 0
                }
                field.original != field.type -> {
                    val change = "${name(field.original)} → ${name(field.type)}."
                    val lost = arriving.count { it.value.converted(it.type).isEmpty }
                    when {
                        arriving.isEmpty() -> change to 0
                        lost == 0 -> "$change ${countText(arriving.size, "logged value")} converted." to 0
                        else -> "$change ${countText(arriving.size, "logged value")} converted, $lost of them cannot be read and will be cleared." to lost
                    }
                }
                else -> null
            }
        }
        lines = draft.fields.inSetOrder.mapNotNull { field ->
            line(field)?.let { (text, lost) -> Line(field.key, field.label.trim().ifEmpty { "Untitled field" }, text, lost) }
        } + listOfNotNull(split(before, after, logged)?.let { Line(null, "No sets", it) })
    }

    /** Whether something logged is gone afterwards. */
    val losesData: Boolean get() = lines.any { it.lost > 0 }

    val message: String get() = lines.joinToString("\n\n") { "${it.label}: ${it.text}" }

    operator fun get(key: String?): Line? = lines.find { it.key == key }

    private fun name(type: String) = FieldType.of(type)?.displayName ?: type

    private fun split(before: Exercise, after: Exercise, logged: List<WorkoutWithEntries>): String? {
        if (!before.tracksSets || after.tracksSets) return null
        val held = logged.filter { workout -> workout.entries.any { it.exerciseId == before.id && it.sets.size > 1 } }.map { it.workout }
        if (held.isEmpty()) return null
        return "${places(held)} ${if (held.size == 1) "holds" else "hold"} several sets of this exercise. Each set becomes an entry of its own, in the same order."
    }

    /** "2 workouts and 1 template". */
    private fun places(workouts: List<Workout>): String {
        val (templates, trained) = workouts.distinctBy { it.id }.partition { it.isTemplate }
        return listText(listOf(trained to "workout", templates to "template").filter { it.first.isNotEmpty() }.map { countText(it.first.size, it.second) })
    }
}
