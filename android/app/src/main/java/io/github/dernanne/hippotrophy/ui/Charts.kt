package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.statistics.MuscleHistory
import io.github.dernanne.hippotrophy.statistics.ValueAxis
import java.text.NumberFormat

/** The lines of a value axis with its numbers on the right, where the newest is, and what is left between them. */
class ValueLines(val axis: ValueAxis, measurer: TextMeasurer, private val style: TextStyle, private val line: Color) {
    private val numbers = NumberFormat.getInstance().apply {
        minimumFractionDigits = axis.decimals
        maximumFractionDigits = axis.decimals
    }
    private val labels: List<Pair<Double, TextLayoutResult>> = axis.ticks.map { it to measurer.measure(numbers.format(it), style) }
    private val labelHeight: Float = labels.maxOf { it.second.size.height }.toFloat()

    /** What the numbers take of the width. */
    val width: Float = labels.maxOf { it.second.size.width }.toFloat()

    /** From the half number above the highest line. */
    val top: Float = labelHeight / 2

    fun y(value: Double, bottom: Float): Float = bottom - (bottom - top) * axis.share(value)

    fun DrawScope.draw(bottom: Float) = labels.forEach { (value, label) ->
        val y = y(value, bottom)
        drawLine(line, Offset(0f, y), Offset(size.width - this@ValueLines.width - 6.dp.toPx(), y), 1.dp.toPx())
        drawText(label, topLeft = Offset(size.width - label.size.width, y - labelHeight / 2))
    }
}

@Composable
fun rememberValueLines(axis: ValueAxis): ValueLines {
    val measurer = rememberTextMeasurer()
    val style = axisStyle()
    val line = gridColor()
    return remember(axis, measurer, style, line) { ValueLines(axis, measurer, style, line) }
}

/** There to be read along, not to be looked at. */
@Composable
fun gridColor(): Color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f)

@Composable
fun axisStyle(): TextStyle = MaterialTheme.typography.labelSmall.copy(color = MaterialTheme.colorScheme.onSurfaceVariant)

/** Main sets at the bottom of a bar, secondary ones on top of them, lighter: the two counts the list shows. This week is the last. */
@Composable
fun WeeklySetsChart(weeks: List<MuscleHistory.Week>, modifier: Modifier = Modifier) {
    val main = MaterialTheme.colorScheme.primary
    // Without the lines behind it showing through.
    val secondary = main.copy(alpha = 0.35f).compositeOver(MaterialTheme.colorScheme.surfaceContainerLow)
    val hasSecondary = weeks.any { it.sets.secondary > 0 }
    val lines = rememberValueLines(remember(weeks) { ValueAxis.counts(weeks.maxOf { it.sets.main + it.sets.secondary }) })
    val measurer = rememberTextMeasurer()
    val style = axisStyle()
    // Each below its own bar: every third, counted back from this week.
    val names = remember(weeks, style, measurer) { weeks.withIndex().filter { (index, _) -> (weeks.lastIndex - index) % 3 == 0 }.map { (index, week) -> index to measurer.measure(week.start.shortText(), style) } }
    var step by remember { mutableIntStateOf(weeks.lastIndex) }
    val read = weeks[step.coerceAtMost(weeks.lastIndex)]
    Column(modifier, Arrangement.spacedBy(8.dp)) {
        Canvas(Modifier.fillMaxWidth().height(150.dp * textScale()).steppedThrough("Sets per week", "Week of ${read.start.shortText()}: ${read.sets.text}", step, weeks.size) { step = it }) {
            val bottom = size.height - names.maxOf { it.second.size.height } - 4.dp.toPx()
            with(lines) { draw(bottom) }
            val plot = size.width - lines.width - 12.dp.toPx()
            val slot = plot / weeks.size
            val bar = minOf(slot * 0.7f, 24.dp.toPx())
            weeks.forEachIndexed { index, week ->
                val left = slot * index + (slot - bar) / 2
                val (mainTop, top) = lines.y(week.sets.main.toDouble(), bottom) to lines.y((week.sets.main + week.sets.secondary).toDouble(), bottom)
                if (week.sets.main > 0) bar(main, left, mainTop, bar, bottom, isTop = week.sets.secondary == 0)
                // Two shades that touch need a gap to be two.
                if (week.sets.secondary > 0) bar(secondary, left, top, bar, if (week.sets.main > 0) mainTop - 2.dp.toPx() else bottom, isTop = true)
            }
            // This week's first; of the others those that large text leaves room for.
            var free = Float.MAX_VALUE
            names.asReversed().forEach { (index, name) ->
                val x = (slot * index + (slot - name.size.width) / 2).coerceIn(0f, size.width - name.size.width)
                if (x + name.size.width > free) return@forEach
                drawText(name, topLeft = Offset(x, size.height - name.size.height))
                free = x - 8.dp.toPx()
            }
        }
        if (hasSecondary) Row(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(16.dp)) {
            Swatch(main, "Main")
            Swatch(secondary, "Secondary")
        }
    }
}

private fun DrawScope.bar(color: Color, left: Float, top: Float, width: Float, bottom: Float, isTop: Boolean) {
    if (bottom <= top) return
    val round = if (isTop) CornerRadius(minOf(4.dp.toPx(), bottom - top)) else CornerRadius.Zero
    drawPath(Path().apply { addRoundRect(RoundRect(Rect(Offset(left, top), Size(width, bottom - top)), topLeft = round, topRight = round)) }, color)
}

@Composable
private fun Swatch(color: Color, name: String) = Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(12.dp).background(color, RoundedCornerShape(3.dp)))
    LegendText(name)
}
