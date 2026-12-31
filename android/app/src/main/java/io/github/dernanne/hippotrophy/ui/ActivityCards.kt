package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.data.StatisticsSettings
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import io.github.dernanne.hippotrophy.statistics.Activity
import io.github.dernanne.hippotrophy.statistics.ActivityGraphs
import io.github.dernanne.hippotrophy.statistics.ActivityGrid
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import io.github.dernanne.hippotrophy.statistics.day
import io.github.dernanne.hippotrophy.statistics.stored
import java.time.LocalDate
import kotlinx.coroutines.launch

/** The last twelve months, a card a category, side by side. Nothing where the graphs are turned off. */
@Composable
fun ActivityCards(workouts: List<WorkoutWithEntries>, exercises: List<Exercise>, settings: StatisticsSettings, onExpand: (CategoryFilter) -> Unit) {
    val choices by settings.choices.collectAsStateWithLifecycle()
    if (!choices.showsActivity) return
    val clock = rememberStatisticsClock()
    // Of every category, so that another graph is there at once.
    val grids by calculated(workouts, exercises, clock) {
        val activity = Activity(workouts, exercises, clock)
        CategoryFilter.all.associateWith { activity.grid(it, ::monthName) }
    }
    val graphs = choices.graphs
    val pages = rememberPagerState { graphs.categories.size }
    val scope = rememberCoroutineScope()
    Column(Modifier.padding(top = 8.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
        HorizontalPager(
            // All of them, for the tallest says how high the row is.
            pages, contentPadding = PaddingValues(horizontal = 16.dp), pageSpacing = 8.dp, beyondViewportPageCount = CategoryFilter.all.size, verticalAlignment = Alignment.Top,
            key = { graphs.categories[it].stored },
        ) { page ->
            val category = graphs.categories.getOrNull(page) ?: return@HorizontalPager
            ActivityCard(category, grids?.get(category), clock, choices.showsWeekdays, choices.showsLegend, isShown = page == pages.settledPage) {
                IconButton({ onExpand(category) }) { Icon(painterResource(R.drawable.ic_expand), contentDescription = "Show All Years") }
                GraphMenu(graphs, page) { changed, turnTo ->
                    settings.change { it.copy(graphs = changed) }
                    scope.launch { pages.animateScrollToPage(turnTo) }
                }
            }
        }
        if (graphs.categories.size > 1) PageDots(graphs.categories.size, pages.currentPage)
    }
}

/** Where in the row the shown card is. The pager says so itself when it is read out. */
@Composable
fun PageDots(count: Int, shown: Int) = Row(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(6.dp)) {
    repeat(count) { Box(Modifier.size(6.dp).background(if (it == shown) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.outlineVariant, CircleShape)) }
}

@Composable
private fun ActivityCard(
    category: CategoryFilter, grid: ActivityGrid?, clock: StatisticsClock, showsWeekdays: Boolean, showsLegend: Boolean, isShown: Boolean, actions: @Composable () -> Unit,
) {
    // The date alone: what the day holds is looked up, so that a workout deleted shows here too.
    var picked by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    val day = picked?.let { grid?.day(it) }
    // From today on back. Out of sight it goes back there.
    val scroll = rememberScrollState(Int.MAX_VALUE)
    LaunchedEffect(isShown) {
        if (!isShown) {
            picked = null
            scroll.scrollTo(scroll.maxValue)
        }
    }
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)) {
        Column(Modifier.padding(start = 16.dp, end = 4.dp, bottom = 12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                CategoryDot(category)
                HeaderLine(day?.date?.dayText() ?: "${category.title} — last 12 months", day?.text ?: "by sets", Modifier.weight(1f).semantics { heading() })
                Row { actions() }
            }
            val pitch = 15.dp * textScale()
            Row(Modifier.padding(end = 12.dp), Arrangement.spacedBy(6.dp)) {
                if (showsWeekdays) WeekdayNames(clock, pitch)
                Box(Modifier.weight(1f).height(monthHeight() + pitch * 7).horizontalScroll(scroll)) {
                    // The name of a month that has just begun runs past its column.
                    val columns = ActivityGrid.WEEKS + 1
                    // As wide before it is worked out, or it would open at its beginning.
                    Box(Modifier.width(pitch * columns)) {
                        if (grid != null) ActivityCanvas("${category.title}, last 12 months", grid, pitch, activityShades(category), picked, { picked = it }, columns = columns)
                    }
                }
            }
            if (showsLegend) ActivityLegend(activityShades(category), Modifier.align(Alignment.End).padding(top = 4.dp, end = 12.dp))
        }
    }
}

/** With the second part a step fainter. */
@Composable
fun HeaderLine(title: String, detail: String, modifier: Modifier = Modifier) {
    val faint = MaterialTheme.colorScheme.onSurfaceVariant
    Text(
        buildAnnotatedString {
            append(title)
            withStyle(SpanStyle(color = faint)) { append(" · $detail") }
        },
        modifier, style = MaterialTheme.typography.labelLarge,
    )
}

/** Which categories have a graph and in which order. [onChange] says which one to turn to. */
@Composable
private fun GraphMenu(graphs: ActivityGraphs, index: Int, onChange: (ActivityGraphs, Int) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    var isAdding by remember { mutableStateOf(false) }
    fun change(to: ActivityGraphs, turnTo: Int = index) {
        isOpen = false
        isAdding = false
        onChange(to, turnTo)
    }
    @Composable fun Category(category: CategoryFilter, isPicked: Boolean = false, onClick: () -> Unit) = DropdownMenuItem(
        { Text(category.title) }, onClick, leadingIcon = { CategoryDot(category) },
        trailingIcon = if (isPicked) ({ Icon(painterResource(R.drawable.ic_done), contentDescription = "Picked") }) else null,
    )
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), contentDescription = "Activity Graphs") }
        DropdownMenu(isOpen, { isOpen = false }) {
            MenuTitle("This Graph Shows")
            graphs.choices(index).forEach { choice -> Category(choice, choice == graphs.categories[index]) { change(graphs.replacing(index, choice)) } }
            HorizontalDivider()
            if (graphs.unshown.isNotEmpty()) DropdownMenuItem({ Text("Add Graph…") }, {
                isOpen = false
                isAdding = true
            })
            if (graphs.categories.size > 1) {
                DropdownMenuItem({ Text("Move Left") }, { change(graphs.moving(index, -1), index - 1) }, enabled = index > 0)
                DropdownMenuItem({ Text("Move Right") }, { change(graphs.moving(index, 1), index + 1) }, enabled = index < graphs.categories.lastIndex)
                DropdownMenuItem({ Text("Remove Graph") }, { change(graphs.removing(index), minOf(index, graphs.categories.size - 2)) })
            }
            HorizontalDivider()
            DropdownMenuItem({ Text("Restore Defaults") }, { change(ActivityGraphs.standard, 0) }, enabled = !graphs.isStandard)
        }
        DropdownMenu(isAdding, { isAdding = false }) {
            MenuTitle("Add Graph")
            graphs.unshown.forEach { Category(it) { change(graphs.adding(it, after = index), index + 1) } }
        }
    }
}

@Composable
fun MenuTitle(text: String) =
    Text(text, Modifier.padding(12.dp, 8.dp).semantics { heading() }, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
