package io.github.dernanne.hippotrophy.model

import java.text.Normalizer
import java.util.Locale

// The iOS app's kinds of things. `raw` is how the backup file spells each.

/** What two names are compared by. NFC, because Swift takes both spellings of "ü" for one. */
val String.exerciseKey: String
    get() = Normalizer.normalize(trim(), Normalizer.Form.NFC).lowercase(Locale.ROOT)

enum class FieldType(val raw: String, val displayName: String, val standardKey: String? = null) {
    Weight("weight", "Weight", "weight"),
    Reps("reps", "Reps", "reps"),

    /** Help logged in place of the weight; never the type of an exercise's field. */
    Assistance("assistance", "Assist"),
    Text("text", "Text"),
    Number("number", "Number"),
    Time("time", "Duration"),
    HeartRate("heartRate", "Heart Rate");

    companion object {
        fun of(raw: String): FieldType? = entries.find { it.raw == raw }
    }
}

enum class Assistance(val raw: String) {
    Unassisted("unassisted"), Machine("machine");

    fun loggedType(type: String): String =
        if (this != Unassisted && type == FieldType.Weight.raw) FieldType.Assistance.raw else type

    fun loggedLabel(type: String, label: String): String =
        if (loggedType(type) == type) label else FieldType.Assistance.displayName

    companion object {
        fun of(raw: String): Assistance = entries.find { it.raw == raw } ?: Unassisted
    }
}

/** How a set of an entry is trained. */
enum class UnilateralMode(val raw: String, val shortTitle: String) {
    Bilateral("bilateral", "Bilateral"), OneSided("oneSided", "Unilateral"), PerSide("perSide", "L/R");

    companion object {
        fun of(raw: String): UnilateralMode = entries.find { it.raw == raw } ?: Bilateral
    }
}

/** How an exercise is trained, which decides the modes its entries offer. */
enum class ExerciseSides(val raw: String, val title: String) {
    Both("both", "Bilateral"), Either("either", "Undecided"), One("one", "Unilateral");

    fun canMerge(into: ExerciseSides): Boolean = !(this == Both && into == One) && !(this == One && into == Both)

    companion object {
        fun of(raw: String): ExerciseSides = entries.find { it.raw == raw } ?: Either
    }
}

enum class SetSide(val raw: String, val short: String) {
    Both("both", ""), Left("left", "L"), Right("right", "R");

    companion object {
        fun of(raw: String): SetSide = entries.find { it.raw == raw } ?: Both
    }
}

/** What an entry's ratings mean. */
enum class EffortScale(val raw: String) {
    Off("off"), Levels("levels"), Rir("rir");

    /** The rating as this scale holds it; null for one it cannot. */
    fun accepted(value: Double?): Double? = when (this) {
        Off -> null
        Levels -> value?.takeIf { it == 0.0 || it == 1.0 || it == 2.0 }
        Rir -> value?.takeIf { it in 0.0..10.0 && it * 2 == Math.rint(it * 2) }
    }

    companion object {
        fun of(raw: String): EffortScale = entries.find { it.raw == raw } ?: Off
    }
}

enum class ExerciseCategory(val title: String) {
    Strength("Strength"), Cardio("Cardio"), Mobility("Mobility"), Isometrics("Isometrics");

    companion object {
        fun resolve(name: String): ExerciseCategory? = entries.find { it.title.equals(name.trim(), ignoreCase = true) }
    }
}

enum class MuscleGroup(val raw: String) {
    Chest("chest"), Back("back"), Traps("traps"), Shoulders("shoulders"), Biceps("biceps"), Triceps("triceps"),
    Forearms("forearms"), Core("core"), Glutes("glutes"), Quads("quads"), Hamstrings("hamstrings"),
    Adductors("adductors"), Abductors("abductors"), Calves("calves");

    companion object {
        fun of(raw: String): MuscleGroup? = entries.find { it.raw.equals(raw.trim(), ignoreCase = true) }
    }
}

/** Which exercise is meant: a catalog one by its key, one of the user's own by its name. */
sealed interface ExerciseIdentity {
    data class Catalog(val key: String) : ExerciseIdentity
    data class Own(val nameKey: String) : ExerciseIdentity

    companion object {
        fun of(name: String, catalogKey: String?): ExerciseIdentity =
            if (catalogKey != null) Catalog(catalogKey) else Own(name.exerciseKey)

        /**
         * The candidate that is meant: the same one, or else one of that name, its own kind first.
         */
        fun match(identity: ExerciseIdentity, name: String, among: List<Pair<ExerciseIdentity, String>>): Int? {
            among.indexOfFirst { it.first == identity }.takeIf { it >= 0 }?.let { return it }
            val key = name.exerciseKey
            val named = among.indices.filter { among[it].second.exerciseKey == key }
            return named.firstOrNull { (among[it].first is Catalog) == (identity is Catalog) } ?: named.firstOrNull()
        }
    }
}
