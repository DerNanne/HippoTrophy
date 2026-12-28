package io.github.dernanne.hippotrophy.data

import android.content.SharedPreferences
import androidx.core.content.edit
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

    /** Does [work] once and never again, unless it failed. */
    suspend fun once(key: String, work: suspend () -> Unit) {
        if (store.getBoolean(key, false)) return
        work()
        store.edit { putBoolean(key, true) }
    }
}
