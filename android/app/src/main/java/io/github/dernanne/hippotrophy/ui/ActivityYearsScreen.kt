package io.github.dernanne.hippotrophy.ui

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.statistics.Activity
import io.github.dernanne.hippotrophy.statistics.ActivityCells
import io.github.dernanne.hippotrophy.statistics.ActivityDay
import io.github.dernanne.hippotrophy.statistics.ActivityYears
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import io.github.dernanne.hippotrophy.statistics.stored
import io.github.dernanne.hippotrophy.statistics.summary
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/**
 * Every calendar year since the first workout, the newest on top. Lying down a
 * year fits across the screen; upright the cells are larger, and all years
 * scroll sideways together. The categories are those of the small graphs.
 */
@Composable
fun ActivityYearsScreen(services: Services, opensOn: CategoryFilter, onOpen: (String) -> Unit, onClose: () -> Unit) {
    val trained by services.trained.collectAsStateWithLifecycle()
    val running by services.training.running.collectAsStateWithLifecycle()
    val choices by services.settings.statistics.choices.collectAsStateWithLifecycle()
    val clock = rememberStatisticsClock()
    val categories = choices.graphs.categories
    val pages = rememberPagerState(categories.indexOf(opensOn).coerceAtLeast(0)) { categories.size }
    val category = categories[pages.currentPage.coerceAtMost(categories.lastIndex)]
    var picked by rememberSaveable { mutableStateOf<LocalDate?>(null) }

    val runningId = running?.workout?.workout?.id
    val activity by calculated(trained, runningId, clock) { Read(trained?.let { all -> Activity(all.workouts.filter { it.workout.id != runningId }, all.exercises, clock) }) }
    val years by calculated(activity, categories) { activity?.value?.let { counted -> categories.associateWith { counted.years(it, ::monthName) } }.orEmpty() }
    val shown = years?.get(category)

    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        YearsHeader(categories, pages, onClose)
        Box(Modifier.weight(1f)) { if (shown != null) YearsGrid(shown, category, clock, choices.showsWeekdays, choices.showsLegend, picked) { picked = it } }
        val day = picked?.let { shown?.day(it) }
        AnimatedVisibility(day != null) {
            if (day != null) DayBar(day, remember(activity, category, day) { activity?.value?.of(category).orEmpty().filter { it.day == day.date }.map { it.workout } }, onOpen)
        }
    }
}

/** Close, the category, turned like the cards, and the button that turns the screen. */
@Composable
private fun YearsHeader(categories: List<CategoryFilter>, pages: PagerState, onClose: () -> Unit) = Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
    IconButton(onClose) { Icon(painterResource(R.drawable.ic_close), contentDescription = "Close") }
    Column(Modifier.weight(1f).padding(vertical = 6.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
        HorizontalPager(pages) { page ->
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                CategoryDot(categories[page])
                HeaderLine(categories[page].title, "by sets", Modifier.semantics { heading() })
            }
        }
        if (categories.size > 1) PageDots(categories.size, pages.currentPage)
    }
    // Larger screens do not let an app turn them, and have room for a year either way.
    if (LocalConfiguration.current.smallestScreenWidthDp < 600) RotateButton() else Box(Modifier.width(48.dp))
}

/** Turns the screen for this page alone, also where the phone is told not to. */
@Composable
private fun RotateButton() {
    val activity = LocalActivity.current ?: return
    val isLandscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    DisposableEffect(activity) {
        // Turning makes the activity anew, which is not leaving.
        onDispose { if (!activity.isChangingConfigurations) activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED }
    }
    IconButton({ activity.requestedOrientation = if (isLandscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT else ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE }) {
        Icon(painterResource(R.drawable.ic_rotate), contentDescription = "Rotate")
    }
}

private val yearSpacing = 14.dp

/** The weekdays and each year's own line stay where they are while the cells scroll beneath them. */
@Composable
private fun YearsGrid(
    years: ActivityYears, category: CategoryFilter, clock: StatisticsClock, showsWeekdays: Boolean, showsLegend: Boolean, picked: LocalDate?, onPick: (LocalDate?) -> Unit,
) = BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
    val density = LocalDensity.current
    val fitsAcross = maxWidth > maxHeight
    val measurer = rememberTextMeasurer()
    val titleStyle = MaterialTheme.typography.titleMedium
    val titleHeight = with(density) { measurer.measure("2026", titleStyle).size.height.toDp() } + 4.dp
    // The names beside the cells are as wide as they are high, which goes by the cells.
    val names = if (showsWeekdays) (if (fitsAcross) 26.dp else 30.dp * textScale()) else 0.dp
    val gridWidth = maxWidth - names
    val pitch = if (fitsAcross) gridWidth / years.columns else 19.dp * textScale()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Box {
            Row {
                if (showsWeekdays) Column(Modifier.width(names), Arrangement.spacedBy(yearSpacing)) { years.years.forEach { _ -> WeekdayNames(clock, pitch, Modifier.padding(top = titleHeight)) } }
                key(fitsAcross) {
                    val opensAt = remember {
                        years.years.first().currentWeek?.let { ActivityCells(with(density) { pitch.toPx() }).offset(it, years.columns, with(density) { gridWidth.toPx() }).toInt() } ?: 0
                    }
                    Column(Modifier.width(gridWidth).horizontalScroll(rememberScrollState(opensAt), enabled = !fitsAcross), Arrangement.spacedBy(yearSpacing)) {
                        years.years.forEach { year ->
                            ActivityCanvas("${category.title}, ${year.year}", year, pitch, activityShades(category), picked, onPick, Modifier.padding(top = titleHeight), years.columns)
                        }
                    }
                }
            }
            // Over the cells, which begin below. The graph of each year says the same.
            Column(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(yearSpacing)) {
                val height = titleHeight + monthHeight() + pitch * 7
                years.years.forEach { year ->
                    Row(Modifier.height(height), Arrangement.spacedBy(6.dp)) {
                        Text("${year.year}", Modifier.alignByBaseline(), style = titleStyle, maxLines = 1)
                        Text("· ${year.summary}", Modifier.alignByBaseline(), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        if (showsLegend) ActivityLegend(activityShades(category), Modifier.align(Alignment.End).padding(vertical = 12.dp))
    }
}

/** The picked day, and its workouts of the category. */
@Composable
private fun DayBar(day: ActivityDay, workouts: List<WorkoutWithEntries>, onOpen: (String) -> Unit) = Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
    Column(Modifier.heightIn(max = barHeight()).verticalScroll(rememberScrollState()).padding(vertical = 10.dp)) {
        HeaderLine(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL).format(day.date), day.text, Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite })
        workouts.forEach { workout ->
            Column(Modifier.fillMaxWidth().clickable { onOpen(workout.workout.id) }.padding(16.dp, 8.dp)) {
                Text(workout.workout.name.ifBlank { "Workout" }, fontWeight = FontWeight.SemiBold)
                val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).format(workout.workout.date.atZone(ZoneId.systemDefault()))
                Detail("$time • ${workout.summary()}")
            }
        }
    }
}

/** Never more than half of what there is. */
@Composable
private fun barHeight(): Dp = with(LocalDensity.current) { (LocalWindowInfo.current.containerSize.height / 2).toDp() }
