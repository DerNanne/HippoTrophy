package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.data.StatisticsSettings
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.UnilateralMode
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.statistics.DayAxis
import io.github.dernanne.hippotrophy.statistics.ExerciseProgress
import io.github.dernanne.hippotrophy.statistics.ProgressMetric
import io.github.dernanne.hippotrophy.statistics.StatisticsClock
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter

/** One point a workout, in the number picked last. Nothing for an exercise without a set of weight or reps. */
@Composable
fun ProgressCard(progress: ExerciseProgress, settings: StatisticsSettings) {
    val choices by settings.choices.collectAsStateWithLifecycle()
    val metric = progress.metric(choices.metric) ?: return
    val points = remember(progress, metric) { progress.points(metric) }
    val unit = LocalWeightUnit.current
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)) {
        Column(Modifier.padding(16.dp, 8.dp, 16.dp, 16.dp), Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                Text("Progress", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                if (progress.metrics.size == 1) Text(metric.title, style = MaterialTheme.typography.labelLarge)
                // Kept for every exercise; one that cannot show it leaves the choice alone.
                else PickFrom(progress.metrics, ProgressMetric::title, { picked -> settings.change { it.copy(metric = picked) } }) { open -> OutlinedButton(open) { Text(metric.title) } }
            }
            ProgressChart(points, metric, unit)
            Footnote(metric.explanation(progress.countsAssistance, unit))
        }
    }
}

private val SetSide.title: String get() = name

/** Purple and orange are the iOS app's, the orange darker on white, where it would be too faint for a line. */
@Composable
private fun SetSide.color(): Color {
    val isDark = isSystemInDarkTheme()
    return when (this) {
        SetSide.Both -> MaterialTheme.colorScheme.primary
        SetSide.Left -> Color(if (isDark) 0xFFBF5AF2 else 0xFFAF52DE)
        SetSide.Right -> Color(if (isDark) 0xFFFF9F0A else 0xFFC96A00)
    }
}

/** Whether the weight is one side's. A change from one to the other is a change of the marker, not converted. */
private val ExerciseProgress.Point.isOneSides: Boolean get() = mode != UnilateralMode.Bilateral

/** Below a line on the workout touched, or the latest one while none is. A touch stays: under the finger it could not be read. */
@Composable
private fun ProgressChart(points: List<ExerciseProgress.Point>, metric: ProgressMetric, unit: WeightUnit) {
    val clock = rememberStatisticsClock()
    var touched by rememberSaveable { mutableStateOf<Instant?>(null) }
    val dates = remember(points) { points.map { it.date }.distinct() }
    val shown = remember(points, touched) { ExerciseProgress.nearest(touched ?: dates.last(), points) }
    val lines = remember(points) { points.groupBy { it.line }.toSortedMap() }
    val hasShapes = remember(points) { points.map { it.isOneSides }.distinct().size > 1 }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // Room for both sides at all times, so that a touch moves nothing.
        Column(Modifier.heightIn(min = (if (lines.size > 1) 60.dp else 40.dp) * textScale())) { ShownWorkout(shown, metric, unit) }
        ProgressLines(
            points, lines, metric, unit, clock, hasShapes, shown.first().date.takeIf { touched != null }, { touched = it },
            Modifier.steppedThrough("Progress, ${metric.title}", workoutText(shown, metric, unit), dates.indexOf(shown.first().date), dates.size) { touched = dates[it] },
        )
        if (lines.size > 1 || hasShapes) FlowRow(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(16.dp)) {
            if (lines.size > 1) lines.keys.forEach { Key(it.title, it.color(), isLine = true, isDashed = it == SetSide.Right) }
            if (hasShapes) {
                val color = if (lines.size > 1) MaterialTheme.colorScheme.onSurfaceVariant else lines.firstKey().color()
                Key("Bilateral", color)
                Key("Unilateral", color, isDiamond = true)
            }
        }
    }
}

private fun pointText(point: ExerciseProgress.Point, metric: ProgressMetric, unit: WeightUnit): Triple<String, String, String> =
    Triple(if (point.line == SetSide.Both) "" else "${point.line.title}: ", metric.text(point.value, unit), point.source(unit)?.let { " · $it" }.orEmpty())

private fun workoutText(points: List<ExerciseProgress.Point>, metric: ProgressMetric, unit: WeightUnit): String =
    (listOf(points.first().date.dayText()) + points.map { pointText(it, metric, unit).toList().joinToString("") }).joinToString()

@Composable
private fun ShownWorkout(points: List<ExerciseProgress.Point>, metric: ProgressMetric, unit: WeightUnit) {
    val faint = MaterialTheme.colorScheme.onSurfaceVariant
    Text(points.first().date.dayText(), style = MaterialTheme.typography.labelMedium, color = faint)
    points.forEach { point ->
        val (side, value, source) = pointText(point, metric, unit)
        Text(
            buildAnnotatedString {
                append(side)
                withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(value) }
                withStyle(SpanStyle(color = faint)) { append(source) }
            },
            style = MaterialTheme.typography.bodyMedium,
        )
    }
}

@Composable
private fun ProgressLines(
    points: List<ExerciseProgress.Point>, lines: Map<SetSide, List<ExerciseProgress.Point>>, metric: ProgressMetric, unit: WeightUnit, clock: StatisticsClock, hasShapes: Boolean,
    touched: Instant?, onTouch: (Instant) -> Unit, modifier: Modifier,
) {
    val scale = textScale()
    val values = rememberValueLines(remember(points, metric, unit) { metric.axis(points, unit) })
    val days = remember(points, clock, scale) { DayAxis.around(points.map { clock.day(it.date) }, if (scale > 1.3f) 3 else 4, clock) }
    val measurer = rememberTextMeasurer()
    val style = axisStyle()
    val names = remember(days, style, measurer) { days.ticks.map { it to measurer.measure(it.tickText(days.unit), style) } }
    val symbol = remember(metric, unit, style, measurer) { measurer.measure(if (metric.isWeight) unit.symbol else "reps", style) }
    val colors = lines.keys.associateWith { it.color() }
    val surface = MaterialTheme.colorScheme.surfaceContainerLow
    val rule = MaterialTheme.colorScheme.outline
    val grid = gridColor()
    val touch by rememberUpdatedState(onTouch)
    Canvas(
        modifier.fillMaxWidth().height(200.dp * scale).pointerInput(points, days, values) {
            detectTapGestures { at ->
                val plot = Plot(this.size.width - values.width, density)
                val noon = days.day((at.x - plot.start) / plot.width).atTime(LocalTime.NOON).atZone(clock.zone).toInstant()
                ExerciseProgress.nearest(noon, points).firstOrNull()?.let { touch(it.date) }
            }
        },
    ) {
        val plot = Plot(size.width - values.width, density)
        val above = symbol.size.height.toFloat()
        val bottom = size.height - above - names.maxOf { it.second.size.height } - 6.dp.toPx()
        fun x(day: LocalDate) = plot.start + plot.width * days.share(day)
        drawText(symbol, topLeft = Offset(size.width - symbol.size.width, 0f))
        translate(top = above) {
            with(values) { draw(bottom) }
            names.forEach { (day, name) ->
                drawLine(grid, Offset(x(day), values.top), Offset(x(day), bottom), 1.dp.toPx())
                drawText(name, topLeft = Offset((x(day) - name.size.width / 2).coerceIn(0f, size.width - name.size.width), bottom + 6.dp.toPx()))
            }
            touched?.let { date -> x(clock.day(date)).let { drawLine(rule, Offset(it, values.top), Offset(it, bottom), 1.5.dp.toPx()) } }
            lines.forEach { (line, itsPoints) ->
                val color = colors.getValue(line)
                val at = itsPoints.map { Offset(x(clock.day(it.date)), values.y(metric.shown(it.value, unit), bottom)) }
                val path = Path().apply { at.forEachIndexed { index, point -> if (index == 0) moveTo(point.x, point.y) else lineTo(point.x, point.y) } }
                drawPath(path, color, style = lineStroke(isDashed = line == SetSide.Right && lines.size > 1))
                // With more workouts than there is room for, markers would be one thick smear.
                val isDense = itsPoints.size * 10.dp.toPx() > plot.width
                itsPoints.forEachIndexed { index, point ->
                    val isTouched = point.date == touched
                    if (isDense && !hasShapes && !isTouched && index != itsPoints.lastIndex) return@forEachIndexed
                    val radius = if (isTouched) 6.dp else if (isDense && index != itsPoints.lastIndex) 2.5.dp else 4.dp
                    // Around the right side's, which is drawn on top and often the same.
                    marker(at[index], if (line == SetSide.Left) radius + 2.dp else radius, color, surface, isDiamond = hasShapes && point.isOneSides)
                }
            }
        }
    }
}

/** The stretch the days are on. After the newest there is room before the numbers. */
private class Plot(width: Float, density: Float) {
    val start: Float = 8 * density
    val width: Float = width - start - 16 * density
}

private fun LocalDate.tickText(unit: DayAxis.Unit): String = when (unit) {
    DayAxis.Unit.Day -> shortText()
    // Where a year begins, it is what matters.
    DayAxis.Unit.Month -> if (monthValue == 1) "$year" else DateTimeFormatter.ofPattern("LLL").format(this)
    DayAxis.Unit.Year -> "$year"
}

private fun DrawScope.lineStroke(isDashed: Boolean) =
    Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round, pathEffect = if (isDashed) PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 5.dp.toPx())) else null)

/** With a ring of what it lies on, so that two that meet stay two. */
private fun DrawScope.marker(at: Offset, radius: Dp, color: Color, ring: Color, isDiamond: Boolean) {
    fun draw(size: Float, color: Color) = if (!isDiamond) drawCircle(color, size, at) else drawPath(
        Path().apply {
            // As much area as the circle.
            val reach = size * 1.25f
            moveTo(at.x, at.y - reach)
            lineTo(at.x + reach, at.y)
            lineTo(at.x, at.y + reach)
            lineTo(at.x - reach, at.y)
            close()
        },
        color,
    )
    draw((radius + 1.dp).toPx(), ring)
    draw(radius.toPx(), color)
}

@Composable
private fun Key(name: String, color: Color, isLine: Boolean = false, isDashed: Boolean = false, isDiamond: Boolean = false) =
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        val surface = MaterialTheme.colorScheme.surfaceContainerLow
        Canvas(Modifier.size(if (isLine) 24.dp else 12.dp, 12.dp)) {
            if (isLine) drawPath(Path().apply { moveTo(0f, center.y); lineTo(size.width, center.y) }, color, style = lineStroke(isDashed))
            else marker(center, 4.dp, color, surface, isDiamond)
        }
        LegendText(name)
    }
