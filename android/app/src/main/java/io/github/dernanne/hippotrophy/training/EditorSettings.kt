package io.github.dernanne.hippotrophy.training

import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import kotlinx.serialization.Serializable

/**
 * Whether the sets of a workout have a tick. A tick tells what was done from
 * what was planned, and starts the rest; without either there is nothing for
 * it to say, and a set with a value in it was done.
 */
enum class TickOff(/** As the iOS app stores it. */ val raw: String, val explanation: String) {
    /** In a planned workout, and in one started empty while the rest timer needs the tick to start from. */
    Automatic("automatic", "Tick a set to mark it as done. Workouts you start empty have no ticks while the rest timer is off: every set you enter counts as done."),
    Always("always", "Tick a set to mark it as done, in every workout."),

    /** Not even in a planned workout. No rest is timed then. */
    Never("never", "No ticks and no rest timer. When you finish, every set with a value counts as done. In a planned workout, delete the sets you skipped.");

    fun ticksSets(isPlanned: Boolean, usesRestTimer: Boolean): Boolean = when (this) {
        Automatic -> isPlanned || usesRestTimer
        Always -> true
        Never -> false
    }

    companion object {
        fun of(raw: String?): TickOff? = entries.find { it.raw == raw }
    }
}

/** What the workout editor goes by. */
data class EditorSettings(
    val rest: RestSettings = RestSettings(),
    /** How exercises added from now on are rated. */
    val effortScale: EffortScale = EffortScale.Levels,
    /** Whether a new exercise comes with its first set. */
    val startWithOneSet: Boolean = false,
    val showLastTime: Boolean = true,
    /** The instructions and the note under an exercise's name. */
    val showTexts: Boolean = true,
    val tickOff: TickOff = TickOff.Automatic,
    /** Whether sets of cardio and isometrics offer Start. */
    val timesSets: Boolean = true,
) {
    fun ticksSets(isPlanned: Boolean): Boolean = tickOff.ticksSets(isPlanned, rest.isOn)

    /** A tick starts the rest: without ticks there is none. */
    fun inEffect(ticksSets: Boolean): EditorSettings = if (ticksSets) this else copy(rest = rest.copy(isOn = false))
}

/**
 * What one workout changed about the editor. Null follows the settings, so
 * what was left alone here still moves with them. It lives as long as the
 * workout is in the editor, and never reaches the next one.
 */
@Serializable
data class EditorOverrides(
    val usesRestTimer: Boolean? = null,
    val restAfterSet: Int? = null,
    val restBetweenSides: Int? = null,
    val effortScale: EffortScale? = null,
    val startWithOneSet: Boolean? = null,
    val showLastTime: Boolean? = null,
    val showTexts: Boolean? = null,
    val tickOff: TickOff? = null,
    val timesSets: Boolean? = null,
) {
    val isEmpty: Boolean get() = this == EditorOverrides()

    fun applied(to: EditorSettings) = EditorSettings(
        RestSettings(usesRestTimer ?: to.rest.isOn, restAfterSet ?: to.rest.afterSet, restBetweenSides ?: to.rest.betweenSides),
        effortScale ?: to.effortScale, startWithOneSet ?: to.startWithOneSet, showLastTime ?: to.showLastTime, showTexts ?: to.showTexts,
        tickOff ?: to.tickOff, timesSets ?: to.timesSets,
    )

    companion object {
        /** Whatever [wanted] has different from the [defaults]. Back at its default, a setting follows it again. */
        fun between(defaults: EditorSettings, wanted: EditorSettings): EditorOverrides {
            fun <T> changed(of: (EditorSettings) -> T): T? = of(wanted).takeIf { it != of(defaults) }
            return EditorOverrides(
                changed { it.rest.isOn }, changed { it.rest.afterSet }, changed { it.rest.betweenSides }, changed { it.effortScale },
                changed { it.startWithOneSet }, changed { it.showLastTime }, changed { it.showTexts }, changed { it.tickOff }, changed { it.timesSets },
            )
        }
    }
}

/**
 * What becomes of the open sets of a workout without ticks: one with a value
 * in it was done, at some point; an empty one goes. An exercise logged once per
 * workout keeps its only row, which cannot be added again; [tracksSets] says
 * of an exercise's id whether it has more, null for one that is gone.
 */
fun WorkoutWithEntries.settlingWithoutTicks(tracksSets: (exerciseId: String) -> Boolean?): WorkoutWithEntries =
    openSets.fold(this) { workout, set ->
        val entry = workout.entries.first { entry -> entry.sets.any { it.id == set.id } }
        if (set.hasValues || !(tracksSets(entry.exerciseId) ?: (entry.sets.size > 1))) workout.withSet(set.id) { it.marked(true, null) } else workout.deletingSet(set.id)
    }

/** The sets Discard would delete: without ticks, those with a value. */
fun WorkoutWithEntries.loggedSets(ticksSets: Boolean): Int = entries.sumOf { entry -> if (ticksSets) entry.loggedSetCount else entry.sets.count { it.hasValues } }

/** What one editor goes by: the settings, and what its workout changed for itself. */
data class EditorRules(val defaults: EditorSettings = EditorSettings(), val overrides: EditorOverrides = EditorOverrides(), val ticksSets: Boolean = true) {
    /** As chosen, for the page they are changed on. */
    val chosen: EditorSettings = overrides.applied(defaults)
    val settings: EditorSettings = chosen.inEffect(ticksSets)
}
