package io.github.dernanne.hippotrophy.data

import android.content.SharedPreferences
import androidx.core.content.edit
import io.github.dernanne.hippotrophy.statistics.ActivityGraphs
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import io.github.dernanne.hippotrophy.statistics.CountedCategories
import io.github.dernanne.hippotrophy.statistics.HeatMapPeriod
import io.github.dernanne.hippotrophy.statistics.ProgressMetric
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** What the graphs show, as it was left the last time. */
data class StatisticsChoices(
    val showsActivity: Boolean = true, val showsWeekdays: Boolean = true, val showsLegend: Boolean = false,
    val graphs: ActivityGraphs = ActivityGraphs.standard, val figure: BodyFigure = BodyFigure.Male, val period: HeatMapPeriod = HeatMapPeriod.Month,
    val categories: CountedCategories = CountedCategories.standard, val metric: ProgressMetric = ProgressMetric.EstimatedMax,
)

/** The choices, under the names and in the spelling they have in the iOS app. */
class StatisticsSettings(private val store: SharedPreferences) {
    private val current = MutableStateFlow(read())
    val choices: StateFlow<StatisticsChoices> = current.asStateFlow()

    private fun read(): StatisticsChoices {
        val defaults = StatisticsChoices()
        return StatisticsChoices(
            store.getBoolean("showActivityGraph", defaults.showsActivity), store.getBoolean("showActivityWeekdays", defaults.showsWeekdays),
            store.getBoolean("showActivityLegend", defaults.showsLegend), ActivityGraphs.of(store.getString("activityGraphs", null)),
            BodyFigure.of(store.getString("bodyFigure", null)), HeatMapPeriod.entries.getOrElse(store.getInt("heatMapPeriod", -1)) { defaults.period },
            CountedCategories.of(store.getString("heatMapCategories", null)), ProgressMetric.of(store.getString("progressMetric", null)),
        )
    }

    fun change(change: (StatisticsChoices) -> StatisticsChoices) {
        val new = change(current.value)
        current.value = new
        store.edit {
            putBoolean("showActivityGraph", new.showsActivity)
            putBoolean("showActivityWeekdays", new.showsWeekdays)
            putBoolean("showActivityLegend", new.showsLegend)
            putString("activityGraphs", new.graphs.stored)
            putString("bodyFigure", new.figure.raw)
            putInt("heatMapPeriod", new.period.ordinal)
            putString("heatMapCategories", new.categories.stored)
            putString("progressMetric", new.metric.raw)
        }
    }
}
