package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.statistics.ActivityCells
import io.github.dernanne.hippotrophy.statistics.ActivityWeeks
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import io.github.dernanne.hippotrophy.statistics.day
import io.github.dernanne.hippotrophy.statistics.summary
import io.github.dernanne.hippotrophy.statistics.trainedDays
import java.time.LocalDate
import java.time.format.TextStyle as NameStyle

/** Room for the names of the months above the cells. */
@Composable
fun monthHeight(): Dp = 16.dp * textScale()

/** As large as the cells allow: they grow with the text themselves. */
@Composable
private fun cellText(size: Dp): TextStyle = with(LocalDensity.current) { TextStyle(color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = size.toSp(), lineHeight = size.toSp()) }

/**
 * The weeks of a graph under the names of their months, [columns] wide, drawn
 * in one go: ten years are close to four thousand cells. A tap picks a day, a
 * second one lets go of it. Read out are the days trained, one after the other.
 */
@Composable
fun ActivityCanvas(
    title: String, graph: ActivityWeeks, pitch: Dp, shades: ActivityShades, picked: LocalDate?, onPick: (LocalDate?) -> Unit, modifier: Modifier = Modifier, columns: Int = graph.weeks.size,
) {
    val density = LocalDensity.current
    val cells = remember(pitch, density) { ActivityCells(with(density) { pitch.toPx() }) }
    val above = monthHeight()
    val measurer = rememberTextMeasurer()
    val monthStyle = cellText(11.dp * textScale())
    val names = remember(graph, monthStyle, measurer) { graph.weeks.withIndex().mapNotNull { (index, week) -> week.month?.let { index to measurer.measure(it, monthStyle) } } }
    val frame = MaterialTheme.colorScheme.onSurface
    val current by rememberUpdatedState(picked)
    val pick by rememberUpdatedState(onPick)
    val trained = remember(graph) { graph.trainedDays }
    val pickedDay = picked?.let(graph::day)
    // Behind the last day trained stands the whole of it.
    val place = trained.indexOfFirst { it.date == picked }.takeIf { it >= 0 } ?: trained.size
    Canvas(
        // As high as the names beside it, the gap below the last row included.
        modifier.size(pitch * columns, above + pitch * 7)
            .steppedThrough(title, pickedDay?.let { "${it.date.dayText()}, ${it.text}" } ?: graph.summary, place, trained.size + 1) { pick(trained.getOrNull(it)?.date) }
            .pointerInput(graph, cells, above) {
                detectTapGestures { at ->
                    val day = cells.day(at.x, at.y - above.toPx(), graph.weeks)?.takeIf { !it.isFuture } ?: return@detectTapGestures
                    pick(day.date.takeIf { it != current })
                }
            },
    ) {
        names.forEach { (index, name) -> drawText(name, topLeft = Offset(index * cells.pitch, 0f)) }
        val corner = CornerRadius(cells.size / 4)
        graph.weeks.forEachIndexed { column, week ->
            week.days.forEachIndexed { row, day ->
                if (day == null) return@forEachIndexed
                val at = Offset(column * cells.pitch, above.toPx() + row * cells.pitch)
                val alpha = if (day.isFuture) 0.35f else 1f
                drawRoundRect(shades.of(day.level(graph.highest)), at, Size(cells.size, cells.size), corner, alpha = alpha)
                val line = if (day.date == picked) 2.dp.toPx() else if (day.isToday) 1.5.dp.toPx() else return@forEachIndexed
                drawRoundRect(
                    if (day.date == picked) frame else shades.tint, at + Offset(line / 2, line / 2), Size(cells.size - line, cells.size - line), corner, Stroke(line),
                )
            }
        }
    }
}

/** The weekdays, each beside its row of cells. */
@Composable
fun WeekdayNames(clock: StatisticsClock, pitch: Dp, modifier: Modifier = Modifier) = Column(modifier.padding(top = monthHeight()).clearAndSetSemantics {}) {
    val style = cellText(minOf(pitch * 0.68f, 11.dp * textScale()))
    val locale = LocalLocale.current.platformLocale
    clock.weekdays.forEach { day ->
        Box(Modifier.height(pitch), Alignment.TopStart) {
            // Level with the cell, not with the gap behind it.
            Text(day.getDisplayName(NameStyle.SHORT, locale), Modifier.height(pitch * 0.82f).wrapContentHeight(unbounded = true), style = style, maxLines = 1)
        }
    }
}
