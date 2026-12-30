package io.github.dernanne.hippotrophy.statistics

/** Shades a count against the highest beside it: nothing stays empty, everything else lands in one of four quarters. */
object QuartileLevel {
    const val HIGHEST = 4

    fun of(count: Double, highest: Double): Int {
        if (count <= 0) return 0
        if (highest <= 1) return HIGHEST
        val share = count / highest
        return when {
            share < 0.25 -> 1
            share < 0.5 -> 2
            share < 0.75 -> 3
            else -> HIGHEST
        }
    }
}

/** The heat map's colours, the iOS app's own: green through yellow, orange and red to purple, without steps. */
object HeatScale {
    data class Rgb(val red: Double, val green: Double, val blue: Double) {
        constructor(hex: Int) : this((hex shr 16 and 0xFF) / 255.0, (hex shr 8 and 0xFF) / 255.0, (hex and 0xFF) / 255.0)

        fun mixed(with: Rgb, by: Double) = Rgb(red + (with.red - red) * by, green + (with.green - green) * by, blue + (with.blue - blue) * by)
    }

    /** By the share they stand at, evenly spaced. */
    val stops: List<Pair<Double, Rgb>> = listOf(0x34C759, 0xFFCC00, 0xFF9500, 0xFF3B30, 0xAF52DE).mapIndexed { index, hex -> index / 4.0 to Rgb(hex) }

    /** For a share of the most trained group; null for one not trained at all, which stays grey. */
    fun color(share: Double): Rgb? {
        if (share <= 0) return null
        val (lower, upper) = stops.zipWithNext().firstOrNull { (_, upper) -> share <= upper.first } ?: return stops.last().second
        return lower.second.mixed(upper.second, (share - lower.first) / (upper.first - lower.first))
    }
}
