package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.core.text.util.LocalePreferences
import androidx.lifecycle.compose.LifecycleResumeEffect
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.statistics.QuartileLevel
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.WeekFields
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// What the graphs and the map have in common.

/** Worked out away from the main thread, anew when one of [from] changes. Null before the first time; after that the last result stands until the next is there. */
@Composable
fun <T : Any> calculated(vararg from: Any?, calculate: () -> T): State<T?> =
    produceState<T?>(null, *from) { value = withContext(Dispatchers.Default) { calculate() } }

/** What [calculated] made of what was read. Null in here is not read yet. */
class Read<T : Any>(val value: T?)

/** The day and the week as the phone has them now: looked up again whenever the app comes back. */
@Composable
fun rememberStatisticsClock(): StatisticsClock {
    var clock by remember { mutableStateOf(statisticsClock()) }
    LifecycleResumeEffect(Unit) {
        clock = statisticsClock()
        onPauseOrDispose {}
    }
    return clock
}

private fun statisticsClock(): StatisticsClock {
    // From Android 14 on it can be chosen in the system's settings.
    val chosen = LocalePreferences.getFirstDayOfWeek()
    val first = DayOfWeek.entries.find { it.name.take(3).equals(chosen, ignoreCase = true) } ?: WeekFields.of(Locale.getDefault()).firstDayOfWeek
    return StatisticsClock(LocalDate.now(), ZoneId.systemDefault(), first)
}

fun LocalDate.dayText(): String = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).format(this)

/** "3 Sep" */
fun LocalDate.shortText(): String = DateTimeFormatter.ofPattern("d MMM").format(this)

fun monthName(day: LocalDate): String = DateTimeFormatter.ofPattern("LLL").format(day)

/** The iOS app's colour of a category; none is grey. */
@Composable
fun CategoryFilter.tint(): Color {
    val isDark = isSystemInDarkTheme()
    return when (category) {
        ExerciseCategory.Strength -> Color(if (isDark) 0xFF30D158 else 0xFF34C759)
        ExerciseCategory.Cardio -> Color(if (isDark) 0xFF0A84FF else 0xFF007AFF)
        ExerciseCategory.Mobility -> Color(if (isDark) 0xFFFF9F0A else 0xFFFF9500)
        ExerciseCategory.Isometrics -> Color(if (isDark) 0xFFBF5AF2 else 0xFFAF52DE)
        null -> MaterialTheme.colorScheme.outline
    }
}

@Composable
fun CategoryDot(category: CategoryFilter) = Box(Modifier.size(10.dp).background(category.tint(), CircleShape))

/** What a cell grows with, so that the names beside it stay level with it and can be read. */
@Composable
fun textScale(): Float = LocalDensity.current.fontScale.coerceIn(1f, 2f)

/** The five shades of an activity graph, from nothing to the busiest day. */
class ActivityShades(val tint: Color, private val empty: Color) {
    fun of(level: Int): Color = when (level) {
        0 -> empty
        1 -> tint.copy(alpha = 0.25f)
        2 -> tint.copy(alpha = 0.45f)
        3 -> tint.copy(alpha = 0.7f)
        else -> tint
    }
}

@Composable
fun activityShades(category: CategoryFilter): ActivityShades = ActivityShades(category.tint(), MaterialTheme.colorScheme.surfaceContainerHighest)

@Composable
fun ActivityLegend(shades: ActivityShades, modifier: Modifier = Modifier) = Row(modifier, Arrangement.spacedBy(3.dp), Alignment.CenterVertically) {
    val scale = textScale()
    LegendText("Less")
    (0..QuartileLevel.HIGHEST).forEach { Box(Modifier.size(12.dp * scale).background(shades.of(it), RoundedCornerShape(3.dp))) }
    LegendText("More")
}

@Composable
fun LegendText(text: String) = Text(text, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** What a card says below what it shows. */
@Composable
fun Footnote(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

/**
 * Read out as one thing called [title], which says [state] and is stepped
 * through like a slider, up and down with one finger or the volume keys: a
 * graph is hundreds of points that nobody wants to swipe across.
 */
fun Modifier.steppedThrough(title: String, state: String, current: Int, count: Int, onStep: (Int) -> Unit): Modifier = semantics {
    contentDescription = title
    stateDescription = state
    if (count < 2) return@semantics
    progressBarRangeInfo = ProgressBarRangeInfo(current.toFloat(), 0f..(count - 1).toFloat(), count - 2)
    setProgress { asked ->
        // Of two places a step is less than a whole one.
        val to = asked.roundToInt().takeIf { it != current } ?: if (asked > current) current + 1 else if (asked < current) current - 1 else current
        if (to == current || to !in 0..<count) return@setProgress false
        onStep(to)
        true
    }
}
