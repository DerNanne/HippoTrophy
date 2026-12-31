package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import io.github.dernanne.hippotrophy.statistics.BodyOutline
import io.github.dernanne.hippotrophy.statistics.BodyOutlines
import io.github.dernanne.hippotrophy.statistics.BodySide
import io.github.dernanne.hippotrophy.statistics.HeatScale
import io.github.dernanne.hippotrophy.statistics.MuscleHeat
import io.github.dernanne.hippotrophy.statistics.Outline

/** The hue says how much, not the lightness, so both modes have the very same colours; only what is not trained differs. */
object HeatColors {
    @Composable
    fun of(share: Double): Color = HeatScale.color(share)?.color ?: untrained()

    @Composable
    fun untrained(): Color = Color(if (isSystemInDarkTheme()) 0xFF48484A else 0xFFD1D1D6)

    @Composable
    fun hair(): Color = Color(if (isSystemInDarkTheme()) 0xFF8E8E93 else 0xFF3A3A3C)

    val scale: Brush = Brush.horizontalGradient(*HeatScale.stops.map { (at, color) -> at.toFloat() to color.color }.toTypedArray())

    private val HeatScale.Rgb.color: Color get() = Color(red.toFloat(), green.toFloat(), blue.toFloat())
}

/** The figure from the front and from the back, each muscle in the colour of what it got. [gap] is the colour of what the map lies on. */
@Composable
fun BodyMap(heat: MuscleHeat, outlines: BodyOutlines, figure: BodyFigure, gap: Color, modifier: Modifier = Modifier, onPick: (MuscleGroup) -> Unit) = Row(
    // One thing to be read out: the list below has every muscle and the way to its history.
    modifier.widthIn(max = 420.dp).fillMaxWidth().clearAndSetSemantics {
        contentDescription = "Muscle heat map"
        stateDescription = heat.summary
    },
    Arrangement.spacedBy(16.dp),
) {
    BodySide.entries.forEach { side ->
        Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
            BodyCanvas(outlines.of(figure, side), Modifier.fillMaxWidth().aspectRatio(outlines.width / outlines.height), outlines.width, heat, gap, onPick)
            LegendText(side.title)
        }
    }
}

@Composable
private fun BodyCanvas(outline: BodyOutline, modifier: Modifier, width: Float, heat: MuscleHeat, gap: Color, onPick: (MuscleGroup) -> Unit) {
    val hairBehind = remember(outline) { outline.hairBehind?.path() }
    val body = remember(outline) { outline.body.map { it.path() } }
    val muscles = remember(outline) { outline.muscles.map { (muscle, outline) -> muscle to outline.path() } }
    val hair = remember(outline) { outline.hair.path() }
    val hairColor = HeatColors.hair()
    val bodyColor = HeatColors.untrained()
    val colors = MuscleGroup.entries.associateWith { HeatColors.of(heat.share(it)) }
    val pick by rememberUpdatedState(onPick)
    Canvas(modifier.pointerInput(outline) {
        detectTapGestures { at -> (this.size.width / width).let { scale -> outline.muscle(at.x / scale, at.y / scale)?.let { pick(it) } } }
    }) {
        scale(size.width / width, pivot = Offset.Zero) {
            hairBehind?.let { drawPath(it, hairColor) }
            body.forEach { drawPath(it, bodyColor) }
            muscles.forEach { (muscle, path) ->
                drawPath(path, colors.getValue(muscle))
                // A cut between the pieces rather than a line around them.
                drawPath(path, gap, style = Stroke(1.6f, join = StrokeJoin.Round))
            }
            drawPath(hair, hairColor)
        }
    }
}

private fun Outline.path() = Path().also { path ->
    parts.forEach { part ->
        when (part) {
            is Outline.Part.Move -> path.moveTo(part.x, part.y)
            is Outline.Part.Line -> path.lineTo(part.x, part.y)
            is Outline.Part.Quad -> path.quadraticTo(part.x1, part.y1, part.x, part.y)
            is Outline.Part.Cubic -> path.cubicTo(part.x1, part.y1, part.x2, part.y2, part.x, part.y)
            Outline.Part.Close -> path.close()
        }
    }
}

/** From less to more, and the grey of a muscle not trained at all. */
@Composable
fun HeatLegend(modifier: Modifier = Modifier) = Row(
    modifier.fillMaxWidth().clearAndSetSemantics {
        contentDescription = "Colours run from grey for not trained, then gradually through green, yellow, orange and red, to purple for the most trained muscle group."
    },
    Arrangement.spacedBy(6.dp), Alignment.CenterVertically,
) {
    Box(Modifier.size(14.dp).background(HeatColors.untrained(), RoundedCornerShape(3.dp)))
    LegendText("None")
    Spacer(Modifier.weight(1f))
    LegendText("Less")
    Box(Modifier.size(74.dp, 14.dp).background(HeatColors.scale, RoundedCornerShape(3.dp)))
    LegendText("More")
}
