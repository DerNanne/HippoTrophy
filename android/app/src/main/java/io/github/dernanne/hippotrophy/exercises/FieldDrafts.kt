package io.github.dernanne.hippotrophy.exercises

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.FieldType
import kotlinx.serialization.Serializable

// The rules are those of `ExerciseFieldDrafts.swift`.

/** The two that volume, records and progress look for. */
private val standardTypes = listOf(FieldType.Weight, FieldType.Reps)

/** The kinds a field of the user's own can be. */
val customTypes = listOf(FieldType.Text, FieldType.Number, FieldType.Time, FieldType.HeartRate)

/** The one question the editor asks about what gets logged. */
enum class ExerciseLogKind(val title: String, val detail: String, val startingCategory: ExerciseCategory?) {
    /** Sets of weight and reps, which stay, and fields of its own beside them. */
    WeightAndReps("Weight & Reps + Additional Fields", "Records and progress need these two. Add more if you like.", ExerciseCategory.Strength),

    /** The fields picked, and whether it has sets at all. */
    Custom("Custom", "Only the fields you pick", null);

    companion object {
        /** An exercise opens as what it already is. */
        fun of(types: List<String>, tracksSets: Boolean) = if (tracksSets && standardTypes.all { it.raw in types }) WeightAndReps else Custom
    }
}

/** A field in the editor, known by its key. It only becomes one of the exercise when that is saved. */
@Serializable
data class FieldDraft(
    val key: String,
    val label: String,
    /** A [FieldType] raw value. */
    val type: String,
    /** The kind it is stored as, which is what a logged value would be converted from; null for one added in the editor. */
    val original: String? = null,
    /** Goes when the exercise is saved, and is still on screen until then. */
    val isRemoved: Boolean = false,
) {
    val isStored: Boolean get() = original != null

    /** Title and kind are fixed; only whether it is there is chosen. */
    val isStandard: Boolean get() = standardTypes.any { it.raw == type }
}

/**
 * The fields as the editor holds them. One that was only added here goes when
 * removed. One that is stored is marked instead: what is about to be thrown
 * away stays on screen, and can be put back.
 */
@Serializable
data class FieldDrafts(val all: List<FieldDraft> = emptyList()) {
    /** Those that will be there. */
    val active: List<FieldDraft> get() = all.filter { !it.isRemoved }

    val hasUntitled: Boolean get() = active.any { it.label.isBlank() }

    val isFull: Boolean get() = active.size >= Exercise.MAX_FIELDS

    /** Weight and reps lead, whenever they were added; the others follow in their order. A set shows them like that. */
    val inSetOrder: List<FieldDraft>
        get() = all.sortedBy { draft -> standardTypes.indexOfFirst { it.raw == draft.type }.let { if (it < 0) standardTypes.size else it } }

    private val missingStandard get() = standardTypes.filter { type -> active.none { it.type == type.raw } }

    /** What can be added. Weight and reps are had once, and under Weight & Reps they are there already. */
    fun addable(kind: ExerciseLogKind): List<FieldType> = (if (kind == ExerciseLogKind.Custom) missingStandard else emptyList()) + customTypes

    /** With one of [type] more, unless there is no room. A stored standard one that was removed comes back instead. */
    fun adding(type: FieldType, drawKey: () -> String = ::drawKey): FieldDrafts = when {
        isFull -> this
        type in standardTypes -> addingStandard(type, drawKey)
        else -> copy(all = all + FieldDraft(freshKey(drawKey), "", type.raw))
    }

    /** Never one a field here has, removed or not: what was logged under that would hang on the new field. */
    private fun freshKey(drawKey: () -> String) = generateSequence(drawKey).first { key -> all.none { it.key == key } }

    private fun addingStandard(type: FieldType, drawKey: () -> String): FieldDrafts {
        all.find { it.type == type.raw && it.isRemoved }?.let { return updating(it.copy(isRemoved = false)) }
        if (active.any { it.type == type.raw }) return this
        val key = type.standardKey!!.takeIf { key -> all.none { it.key == key } } ?: freshKey(drawKey)
        return copy(all = all + FieldDraft(key, type.displayName, type.raw))
    }

    fun updating(draft: FieldDraft) = copy(all = all.map { if (it.key == draft.key) draft else it })

    /** Takes a field out, or puts back one that was marked, if there is room. */
    fun removing(key: String): FieldDrafts {
        val draft = all.find { it.key == key } ?: return this
        return when {
            !draft.isStored -> copy(all = all - draft)
            draft.isRemoved && isFull -> this
            else -> updating(draft.copy(isRemoved = !draft.isRemoved))
        }
    }

    /** Whether there is room for whichever of weight and reps are missing. */
    val canBecomeWeightAndReps: Boolean get() = active.size + missingStandard.size <= Exercise.MAX_FIELDS

    /** Brings in weight and reps beside the fields that are there. */
    fun asWeightAndReps(drawKey: () -> String = ::drawKey): FieldDrafts =
        if (!canBecomeWeightAndReps) this else standardTypes.fold(this) { drafts, type -> drafts.addingStandard(type, drawKey) }

    /** Without the weight and reps nobody has logged yet. Stored ones stay until taken out on purpose, as that reaches into what is logged. */
    fun asCustom() = copy(all = all.filter { !it.isStandard || it.isStored })

    /** As they would be saved. */
    val fields: List<Field> get() = inSetOrder.filter { !it.isRemoved }.map { Field(it.key, it.label.trim(), it.type) }

    companion object {
        val standard = FieldDrafts().asWeightAndReps()

        fun of(fields: List<Field>) = FieldDrafts(fields.map { FieldDraft(it.key, it.label, it.type, original = it.type) })

        /** The same fields for another exercise: nothing is logged under them yet. */
        fun copying(fields: List<Field>, drawKey: () -> String = ::drawKey) = fields.fold(FieldDrafts()) { drafts, field ->
            val standard = standardTypes.find { it.raw == field.type }
            if (standard != null) drafts.addingStandard(standard, drawKey)
            else drafts.copy(all = drafts.all + FieldDraft(drafts.freshKey(drawKey), field.label, field.type))
        }
    }
}
