package io.github.dernanne.hippotrophy.data

import android.content.SharedPreferences
import androidx.core.content.edit
import io.github.dernanne.hippotrophy.exercises.KeptOwnExercises
import io.github.dernanne.hippotrophy.exercises.MuscleFilter
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.training.RestSettings
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** What every workout goes by. */
data class EditorSettings(
    val rest: RestSettings = RestSettings(),
    /** How exercises added from now on are rated. */
    val effortScale: EffortScale = EffortScale.Levels,
    /** Whether a new exercise comes with its first set. */
    val startWithOneSet: Boolean = false,
    val showLastTime: Boolean = true,
)

/** The settings, under the names they have in the iOS app. */
class Settings(private val store: SharedPreferences) {
    private val current = MutableStateFlow(read())
    val editor: StateFlow<EditorSettings> = current.asStateFlow()

    private fun read(): EditorSettings {
        val defaults = EditorSettings()
        return EditorSettings(
            RestSettings(
                store.getBoolean("usesRestTimer", defaults.rest.isOn), store.getInt("defaultRestSeconds", defaults.rest.afterSet),
                store.getInt("betweenSidesRestSeconds", defaults.rest.betweenSides),
            ),
            store.getString("effortScale", null)?.let(EffortScale::of) ?: defaults.effortScale,
            store.getBoolean("startWithOneSet", defaults.startWithOneSet), store.getBoolean("showLastPerformance", defaults.showLastTime),
        )
    }

    /** What the graphs show. */
    val statistics = StatisticsSettings(store)

    private val kept = MutableStateFlow(KeptOwnExercises.read(store.getString(KEPT, null)))

    /** The exercises of the user's own that the review does not ask about any more. */
    val keptOwnExercises: StateFlow<Set<String>> = kept.asStateFlow()

    fun keepOwn(ids: Set<String>) = setKept(kept.value + ids)

    fun askAgain(id: String) = setKept(kept.value - id)

    private fun setKept(ids: Set<String>) {
        if (ids == kept.value) return
        kept.value = ids
        store.edit { putString(KEPT, KeptOwnExercises.text(ids)) }
    }

    /** The muscle the exercises to add are narrowed to, from one workout to the next. */
    var pickerMuscle: MuscleFilter?
        get() = MuscleFilter.of(store.getString(PICKER_MUSCLE, null))
        set(value) = store.edit { if (value == null) remove(PICKER_MUSCLE) else putString(PICKER_MUSCLE, value.stored) }

    /** Whether the Gyms tab shows the machines rather than the gyms. */
    var gymsTabShowsMachines: Boolean
        get() = store.getString(GYMS_TAB_PART, null) == "Machines"
        set(value) = store.edit { putString(GYMS_TAB_PART, if (value) "Machines" else "Gyms") }

    fun change(change: (EditorSettings) -> EditorSettings) {
        val new = change(current.value)
        current.value = new
        store.edit {
            putBoolean("usesRestTimer", new.rest.isOn)
            putInt("defaultRestSeconds", new.rest.afterSet)
            putInt("betweenSidesRestSeconds", new.rest.betweenSides)
            putString("effortScale", new.effortScale.raw)
            putBoolean("startWithOneSet", new.startWithOneSet)
            putBoolean("showLastPerformance", new.showLastTime)
        }
    }

    /** Whether a workout may have values its exercise has no field for: at first, as imports once left them, and with everything that comes in. */
    var extraValuesAreDue: Boolean
        get() = !store.getBoolean(EXTRA_VALUES, false)
        set(value) = store.edit { putBoolean(EXTRA_VALUES, !value) }

    private companion object {
        const val KEPT = "keptOwnExercises"
        const val EXTRA_VALUES = "extraValuesSettled"
        const val PICKER_MUSCLE = "pickerMuscleFilter"
        const val GYMS_TAB_PART = "gymsTabPart"
    }
}
