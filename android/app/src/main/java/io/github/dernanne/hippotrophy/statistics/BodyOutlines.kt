package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.model.MuscleGroup
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

enum class BodyFigure(val raw: String, val title: String) {
    Male("male", "Male"), Female("female", "Female");

    companion object {
        fun of(raw: String?): BodyFigure = entries.find { it.raw == raw } ?: Male
    }
}

enum class BodySide(val raw: String, val title: String) { Front("front", "Front"), Back("back", "Back") }

/** An outline as the lines and curves it is made of, in absolute points. */
class Outline private constructor(val parts: List<Part>) {
    sealed interface Part {
        data class Move(val x: Float, val y: Float) : Part
        data class Line(val x: Float, val y: Float) : Part
        data class Quad(val x1: Float, val y1: Float, val x: Float, val y: Float) : Part
        data class Cubic(val x1: Float, val y1: Float, val x2: Float, val y2: Float, val x: Float, val y: Float) : Part
        data object Close : Part
    }

    /** With its curves in short straight pieces; every piece from one point to the next. */
    private val edges: List<FloatArray> by lazy {
        val edges = mutableListOf<FloatArray>()
        var (x, y) = 0f to 0f
        var start = 0f to 0f
        fun line(toX: Float, toY: Float) {
            edges += floatArrayOf(x, y, toX, toY)
            x = toX
            y = toY
        }
        fun curve(at: (t: Float, u: Float) -> Pair<Float, Float>) = (1..PIECES).map { at(it / PIECES.toFloat(), 1 - it / PIECES.toFloat()) }.forEach { line(it.first, it.second) }
        for (part in parts) {
            val (fromX, fromY) = x to y
            when (part) {
                is Part.Move -> {
                    x = part.x
                    y = part.y
                    start = x to y
                }
                is Part.Line -> line(part.x, part.y)
                is Part.Quad -> curve { t, u ->
                    fun mix(a: Float, b: Float, c: Float) = u * u * a + 2 * u * t * b + t * t * c
                    mix(fromX, part.x1, part.x) to mix(fromY, part.y1, part.y)
                }
                is Part.Cubic -> curve { t, u ->
                    fun mix(a: Float, b: Float, c: Float, d: Float) = u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d
                    mix(fromX, part.x1, part.x2, part.x) to mix(fromY, part.y1, part.y2, part.y)
                }
                Part.Close -> line(start.first, start.second)
            }
        }
        edges
    }

    /** By how often the outline winds around the point, as it is filled. */
    fun contains(x: Float, y: Float): Boolean = edges.sumOf { (x1, y1, x2, y2) ->
        val side = (x2 - x1) * (y - y1) - (x - x1) * (y2 - y1)
        if (y1 <= y && y2 > y && side > 0) 1L else if (y1 > y && y2 <= y && side < 0) -1L else 0L
    } != 0L

    companion object {
        private const val PIECES = 12
        private val token = Regex("[A-Za-z]|-?\\d*\\.?\\d+")

        /** SVG path data of the commands M, L, C, Q and Z, which is what the export writes. */
        fun of(data: String): Outline {
            val tokens = token.findAll(data).map { it.value }.toList()
            var at = 0
            fun number() = tokens[at++].toFloat()
            val parts = mutableListOf<Part>()
            while (at < tokens.size) {
                parts += when (val command = tokens[at++]) {
                    "M" -> Part.Move(number(), number())
                    "L" -> Part.Line(number(), number())
                    "Q" -> Part.Quad(number(), number(), number(), number())
                    "C" -> Part.Cubic(number(), number(), number(), number(), number(), number())
                    "Z" -> Part.Close
                    else -> error("Not a command of the outlines: $command")
                }
            }
            return Outline(parts)
        }
    }
}

/** A figure from one side. Drawn in this order: the hair behind, the body, the muscles, the hair. */
class BodyOutline(val hairBehind: Outline?, val body: List<Outline>, val muscles: List<Pair<MuscleGroup, Outline>>, val hair: Outline) {
    /**
     * The muscle at a point, or null on bare body and beside the figure. What
     * is drawn later lies above. A finger is wider than the cuts between the
     * pieces, so a point in a cut takes the muscle right beside it.
     */
    fun muscle(x: Float, y: Float): MuscleGroup? {
        val around = (0 until 8).map { it * Math.PI.toFloat() / 4 }.map { cos(it) * REACH to sin(it) * REACH }
        return (listOf(0f to 0f) + around).firstNotNullOfOrNull { (dx, dy) -> muscles.lastOrNull { it.second.contains(x + dx, y + dy) }?.first }
    }

    private companion object {
        const val REACH = 4f
    }
}

/** The iOS app's figures, from its `export/outlines.json`. */
class BodyOutlines private constructor(val width: Float, val height: Float, private val figures: Map<Pair<String, String>, BodyOutline>) {
    fun of(figure: BodyFigure, side: BodySide): BodyOutline = figures.getValue(figure.raw to side.raw)

    @Serializable private class File(val width: Float, val height: Float, val figures: List<Figure>)
    @Serializable private class Figure(val figure: String, val side: String, val hairBehind: String? = null, val body: List<String>, val muscles: List<Muscle>, val hair: String)
    @Serializable private class Muscle(val group: String, val d: String)

    companion object {
        fun read(text: String): BodyOutlines {
            val file = Json.decodeFromString<File>(text)
            return BodyOutlines(file.width, file.height, file.figures.associate { figure ->
                (figure.figure to figure.side) to BodyOutline(
                    figure.hairBehind?.let(Outline::of), figure.body.map(Outline::of),
                    figure.muscles.map { (MuscleGroup.of(it.group) ?: error("Not a muscle: ${it.group}")) to Outline.of(it.d) }, Outline.of(figure.hair),
                )
            })
        }
    }
}
