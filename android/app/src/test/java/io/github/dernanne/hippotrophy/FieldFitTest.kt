package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.EntryRecord
import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.exercises.CatalogFit
import io.github.dernanne.hippotrophy.exercises.EntryFit
import io.github.dernanne.hippotrophy.exercises.FieldFit
import io.github.dernanne.hippotrophy.exercises.LoggedId
import io.github.dernanne.hippotrophy.exercises.Misfit
import io.github.dernanne.hippotrophy.exercises.OwnExercises
import io.github.dernanne.hippotrophy.exercises.aligned
import io.github.dernanne.hippotrophy.exercises.sureKeys
import io.github.dernanne.hippotrophy.model.Assistance
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.LoggedValue
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Every case the iOS app has written down in `export/field-fits.json`, decided here as it is there. */
class FieldFitTest {
    @Serializable data class Place(val place: String, val keys: List<String>)

    /** A [Misfit] as the files in `export/` spell it. */
    @Serializable
    data class Reason(val kind: String, val fields: List<String>? = null, val count: Int? = null) {
        companion object {
            fun of(misfit: Misfit) = when (misfit) {
                Misfit.Sets -> Reason("sets")
                Misfit.Sides -> Reason("sides")
                is Misfit.Fields -> Reason("fields", fields = misfit.labels)
                is Misfit.TooManyFields -> Reason("tooManyFields", count = misfit.count)
            }
        }
    }

    @Serializable data class FieldsCase(val name: String, val isOneExercise: Boolean, val fields: List<Field>, val target: List<Field>, val places: List<Place>, val verdict: String)
    @Serializable data class CatalogCase(val name: String, val exercise: ExerciseRecord, val catalog: ExerciseRecord, val result: String, val reason: Reason? = null)
    @Serializable data class OwnCase(val name: String, val exercise: ExerciseRecord, val own: List<ExerciseRecord>, val becomes: String, val isNew: Boolean, val moves: Map<String, String>)
    @Serializable data class EntryCase(val name: String, val entry: EntryRecord, val target: List<Field>, val logged: List<Field>, val places: List<Place>)
    @Serializable data class Cases(val fields: List<FieldsCase>, val catalog: List<CatalogCase>, val own: List<OwnCase>, val entries: List<EntryCase>)

    private val cases = exported<Cases>("field-fits.json")

    private fun spelled(places: List<FieldFit.Place>) = places.map {
        when (it) {
            is FieldFit.Place.Sure -> Place("sure", listOf(it.key))
            is FieldFit.Place.Maybe -> Place("maybe", it.keys)
            FieldFit.Place.Nowhere -> Place("nowhere", emptyList())
        }
    }

    @Test
    fun thereAreCasesOfEach() = assertTrue(listOf(cases.fields, cases.catalog, cases.own, cases.entries).all { it.size > 5 })

    @Test
    fun fields() = cases.fields.forEach { case ->
        val fit = FieldFit(case.fields, case.target, case.isOneExercise)
        assertEquals(case.name, case.places, spelled(fit.places))
        assertEquals(case.name, case.verdict, fit.verdict.name.replaceFirstChar(Char::lowercase))
    }

    @Test
    fun whetherAnExerciseIsTheCatalogs() = cases.catalog.forEach { case ->
        val (result, reason) = when (val fit = CatalogFit.of(case.exercise, case.catalog)) {
            CatalogFit.Fits -> "fits" to null
            is CatalogFit.Maybe -> "maybe" to null
            is CatalogFit.Not -> "not" to Reason.of(fit.misfit)
        }
        assertEquals(case.name, case.result to case.reason, result to reason)
    }

    @Test
    fun whichOfTheUsersOwnItBecomes() = cases.own.forEach { case ->
        val (becomes, moves) = when (val place = OwnExercises.place(case.exercise, case.own)) {
            is OwnExercises.Place.New -> place.name to null
            is OwnExercises.Place.Into -> case.own[place.index].let { own -> own.name to sureKeys(case.exercise.fields, FieldFit(case.exercise.fields, own.fields).places) }
        }
        assertEquals(case.name, case.becomes to case.isNew, becomes to (moves == null))
        assertEquals(case.name, case.moves, moves.orEmpty())
    }

    @Test
    fun entries() = cases.entries.forEach { case ->
        val fit = EntryFit(case.entry.sets.map { it.values }, into = case.target)
        assertEquals(case.name, case.logged, fit.logged.fields)
        assertEquals(case.name, case.places, spelled(fit.places))
    }

    @Test
    fun aValueNobodyHasAFieldForStaysBehindTheFieldsAndUnderNoKeyOfTheirs() {
        val fields = listOf(Field("f1", "Laps", "number"), Field("f2", "Duration", "time"))
        val duration = LoggedValue("f2", "Duration", "time", number = 1745.0)
        val values = listOf(LoggedValue("f1", "Distance (km)", "number", number = 5.2), duration, LoggedValue("f3", "Route", "text"))
        assertEquals(
            listOf(LoggedValue("f1", "Laps", "number"), duration, LoggedValue("f3", "Distance (km)", "number", number = 5.2)),
            aligned(values, fields, mapOf(LoggedId.of(duration) to "f2"), Assistance.Unassisted),
        )
    }
}
