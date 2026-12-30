package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.exercises.CatalogMove
import io.github.dernanne.hippotrophy.exercises.CatalogReview
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.exercises.ExerciseFilter
import io.github.dernanne.hippotrophy.exercises.ExerciseMerge
import io.github.dernanne.hippotrophy.exercises.FieldMapping
import io.github.dernanne.hippotrophy.exercises.FieldMerge
import io.github.dernanne.hippotrophy.exercises.KeptOwnExercises
import io.github.dernanne.hippotrophy.exercises.MuscleFilter
import io.github.dernanne.hippotrophy.exercises.fieldsWithoutCounterpart
import io.github.dernanne.hippotrophy.exercises.merged
import io.github.dernanne.hippotrophy.exercises.mergedFields
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseSides
import io.github.dernanne.hippotrophy.model.Field
import io.github.dernanne.hippotrophy.model.MuscleGroup
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** One exercise goes into another: merged by hand, or moved to the catalog. */
class MergeExercisesTest {
    @Serializable data class Went(val from: String, val to: String? = null)

    @Serializable
    data class Case(
        val source: String, val target: String, val catalogKey: String? = null, val fields: List<Went>,
        val exercises: Map<String, Document.OwnExercise>, val templates: Map<String, Document.Session>, val workouts: Map<String, Document.Session>,
    )

    @Test
    fun mergesTheSameAsTheOtherApps() {
        val before = exported<Document>("coverage-document.json")
        val cases = exported<List<Case>>("coverage-document-merges.json")
        assertEquals(4, cases.size)
        for (case in cases) {
            val store = before.store()
            val source = store.own.single { it.name == case.source }
            val target = store.exercises.single { it.name == case.target && it.catalogKey == case.catalogKey }
            val mapping = if (case.catalogKey == null) FieldMapping.suggested(source.fields, target.fields) else CatalogMove.mapping(source, target)!!
            assertEquals(case.fields.associate { it.from to it.to }, mapping.destinations)
            val merged = merged(source, target, mapping, store.workouts)!!
            // As the library does it.
            val photos = store.photos.toMutableMap()
            if (source.id in photos) photos.remove(source.id).let { if (target.catalogKey == null && target.id !in photos) photos[target.id] = it }
            val after = Store(
                store.exercises.filter { it.id != source.id }.map { if (it.id == target.id) merged.exercise else it }, store.gyms, store.machines, store.gymMachines, photos, merged.workouts,
            )
            assertSame(before.copy(exercises = case.exercises, templates = before.templates + case.templates, workouts = before.workouts + case.workouts), Document.of(after))
        }
    }

    private val rowing = ownExercise("Rowing", Field("f1", "Time", "time"), Field("f2", "Heart Rate", "number"))
    private val rudern = ownExercise("Rudermaschine", Field("f1", "Dauer", "time"), Field("f2", "Heart Rate", "number"), Field("f3", "Distance", "number"))
    private val suggested = FieldMapping.suggested(rudern.fields, rowing.fields)

    private fun problem(source: Exercise, target: Exercise, mapping: FieldMapping) = (mergedFields(source.fields, target.fields, mapping) as? FieldMerge.Problem)?.text

    @Test
    fun theSuggestionPairsTheSameTitlesAndCarriesTheRest() = assertEquals(mapOf("f1" to null, "f2" to "f2", "f3" to null), suggested.destinations)

    @Test
    fun aFieldThatComesAlongKeepsItsKeyWhereItIsFree() {
        val merged = mergedFields(rudern.fields, rowing.fields, suggested.with("f1", "f1")) as FieldMerge.Merged
        assertEquals(mapOf("f1" to "f1", "f2" to "f2", "f3" to "f3"), merged.keyRewrite)
        assertEquals(listOf("Time", "Heart Rate", "Distance"), merged.fields.map { it.label })
        val calories = Field("f1", "Calories", "number")
        val moved = mergedFields(listOf(calories), rowing.fields, FieldMapping(mapOf("f1" to null))) as FieldMerge.Merged
        assertEquals(Field("f3", "Calories", "number"), moved.fields.last())
    }

    @Test
    fun aMappingThatDoesNotHoldUpSaysWhy() {
        assertEquals("\"Dauer\" and \"Heart Rate\" are different kinds of value.", problem(rudern, rowing, suggested.with("f1", "f2")))
        assertEquals("Two fields point at \"Heart Rate\".", problem(rudern, rowing, suggested.with("f3", "f2")))
        assertEquals("\"Heart Rate\" has nowhere to go yet.", problem(rudern, rowing, FieldMapping(mapOf("f1" to null))))
        val big = ownExercise("Big", *Array(5) { Field("f$it", "F$it", "number") })
        assertEquals("The merged exercise would have 7 fields; 6 is the most an exercise can hold.", problem(big, rowing, FieldMapping.suggested(big.fields, rowing.fields)))
    }

    @Test
    fun whatIsOfAnotherKindCannotBeMerged() {
        fun problem(source: Exercise, target: Exercise) = ExerciseMerge(source.record(), target.record(), FieldMapping.suggested(source.fields, target.fields)).misfit
        assertNull(problem(rudern, rowing))
        assertTrue(problem(rudern, rowing.copy(tracksSets = true))!!.startsWith("One of these tracks sets"))
        assertTrue(problem(rudern.copy(sides = ExerciseSides.One), rowing)!!.startsWith("One of these is bilateral"))
        assertNull(problem(rudern.copy(sides = ExerciseSides.Either), rowing))
    }

    @Test
    fun theCatalogsKeepsItsFields() {
        val catalogs = rowing.copy(id = "c", catalogKey = "rowing")
        assertEquals(listOf("Distance"), fieldsWithoutCounterpart(rudern.fields, rowing.fields))
        assertEquals(
            "\"Rowing\" comes with the app and keeps its fields. It has no field for \"Distance\", so these two cannot be merged.",
            ExerciseMerge(rudern.record(), catalogs.record(), suggested).misfit,
        )
        val short = rudern.copy(fields = rudern.fields.take(2))
        val mapping = FieldMapping.suggested(short.fields, catalogs.fields)
        assertEquals("\"Rowing\" comes with the app and keeps its fields. Map every field to one it has.", ExerciseMerge(short.record(), catalogs.record(), mapping).problem)
        assertNull(merged(short, catalogs, mapping, emptyList()))
        assertEquals(catalogs, merged(short, catalogs, mapping.with("f1", "f1"), emptyList())!!.exercise)
        assertNull("The catalog's goes into nothing.", merged(catalogs, rudern, FieldMapping.suggested(catalogs.fields, rudern.fields), emptyList()))
    }

    @Test
    fun aValueOfAFieldLandsWhereThatWentAndAStrayOneStays() {
        val distance = rudern.fields[2]
        val stray = Field("f2", "Mood", "text")
        val logged = workout("a", rudern.logged(listOf(rudern.fields[0].number(90.0), distance.number(5.0), stray.text("fine"))))
        val values = merged(rudern, rowing, suggested.with("f1", "f1"), listOf(logged))!!.workouts.single().entries.single().also { assertEquals("Rowing", it.name) }.sets.single().values
        assertEquals(listOf("Time" to 90.0, "Heart Rate" to null, "Distance" to 5.0, "Mood" to null), values.map { it.label to it.number })
        assertEquals("fine", values.last().text)
        assertEquals(4, values.map { it.key }.toSet().size)
    }

    // Review My Exercises

    private fun plain(name: String, catalogKey: String? = null) =
        ownExercise(name, *Exercise.standardFields.toTypedArray(), tracksSets = true, sides = ExerciseSides.Either, catalogKey = catalogKey).copy(category = "Strength")

    private val bench = plain("Barbell Bench Press", "bench")
    private val tempo = Field("f3", "Tempo", "text")

    @Test
    fun aFieldFindsOneOfItsKindWhateverItIsCalled() {
        assertEquals(mapOf("weight" to "weight", "reps" to "reps"), CatalogMove.mapping(plain("Bankdrücken"), bench)!!.destinations)
        val german = plain("Bankdrücken").copy(fields = listOf(Field("f1", "Gewicht", "weight"), Field("f2", "Wdh", "reps")))
        assertEquals(mapOf("f1" to "weight", "f2" to "reps"), CatalogMove.mapping(german, bench)!!.destinations)
        assertNotNull(CatalogMove.mapping(plain("Push-ups").let { it.copy(fields = it.fields.drop(1)) }, bench))
        assertNull(CatalogMove.mapping(plain("Bench").let { it.copy(fields = it.fields + tempo) }, bench))
        assertNull(CatalogMove.mapping(plain("Bench").let { it.copy(fields = it.fields + Field("f3", "Extra", "weight")) }, bench))
        assertNull(CatalogMove.mapping(plain("Bench").copy(tracksSets = false), bench))
    }

    @Test
    fun theOnesThatShareMoreWordsComeFirst() {
        val catalog = listOf("Dumbbell Curl", "Barbell Row", "Barbell Bench Press", "Dumbbell Bench Press", "Push-Up").map { plain(it, it) }
        fun suggested(name: String) = CatalogMove.suggestions(plain(name), CatalogMove.targets(plain(name), catalog)).map { it.name }
        assertEquals(
            listOf("Barbell Bench Press", "Dumbbell Bench Press", "Barbell Row", "Dumbbell Curl", "Push-Up"), CatalogMove.targets(plain("bench press barbell"), catalog).map { it.name },
        )
        assertEquals(listOf("Push-Up"), suggested("push ups"))
        assertTrue(suggested("Bankdrücken").isEmpty())
    }

    @Test
    fun theReviewAsksAboutWhatCanMoveAndWasNotDecided() {
        val timed = plain("Fox Bench").let { it.copy(fields = it.fields + tempo) }
        val review = CatalogReview(listOf(bench, plain("Zebra Press"), plain("ÜbungXY"), plain("Heron Press"), timed), kept = setOf("Heron Press", "gone"))
        assertEquals(listOf("Zebra Press" to listOf(bench), "ÜbungXY" to emptyList()), review.open.map { it.exercise.name to it.suggestions })
        assertEquals(listOf(timed), review.others)
        assertEquals(listOf("Heron Press"), review.kept.map { it.name })
        assertEquals(setOf("A", "B"), KeptOwnExercises.read(KeptOwnExercises.text(setOf("B", "A"))))
        assertTrue(KeptOwnExercises.read(null).isEmpty() && KeptOwnExercises.read("").isEmpty())
    }

    // The list

    private val press = plain("Heron Press").copy(muscles = listOf("chest", "shoulders"), secondaryMuscles = listOf("triceps"))
    private val listed = listOf(rowing.copy(category = "cardio"), press, bench.copy(muscles = listOf("chest")), rudern)

    private fun found(filter: ExerciseFilter) = filter.apply(listed).map { it.name }

    @Test
    fun aFilterNarrowsByAllItHas() {
        assertEquals(listOf("Barbell Bench Press", "Heron Press", "Rowing", "Rudermaschine"), found(ExerciseFilter()))
        assertEquals(listOf("Barbell Bench Press", "Heron Press"), found(ExerciseFilter(" PRESS ")))
        assertEquals(listOf("Heron Press"), found(ExerciseFilter(muscle = MuscleFilter(MuscleGroup.Shoulders))))
        assertTrue(found(ExerciseFilter(muscle = MuscleFilter(MuscleGroup.Triceps))).isEmpty())
        assertEquals(listOf("Rowing", "Rudermaschine"), found(ExerciseFilter(muscle = MuscleFilter(null))))
        assertEquals(listOf("Rowing"), found(ExerciseFilter(category = CategoryFilter(ExerciseCategory.Cardio))))
        assertEquals(listOf("Rudermaschine"), found(ExerciseFilter(category = CategoryFilter(null))))
        assertEquals(listOf("Heron Press"), found(ExerciseFilter("press", CategoryFilter(ExerciseCategory.Strength), MuscleFilter(MuscleGroup.Chest), onlyOwn = true)))
        assertTrue(!ExerciseFilter(" ").isNarrowed && ExerciseFilter(onlyOwn = true).isNarrowed)
    }

    @Test
    fun aChoiceIsOfferedOnlyWhereItLeadsSomewhere() {
        assertEquals(listOf("Strength", "Cardio", "No Category"), ExerciseFilter().categories(listed).map { it.title })
        assertEquals(listOf("Cardio", "No Category"), ExerciseFilter(onlyOwn = true).categories(listed - press).map { it.title })
        assertEquals(listOf("Strength", "Mobility"), ExerciseFilter(category = CategoryFilter(ExerciseCategory.Mobility)).categories(listOf(bench)).map { it.title })
        assertTrue(ExerciseFilter().offersOnlyOwn(listed) && ExerciseFilter(onlyOwn = true).offersOnlyOwn(listOf(bench)))
        assertTrue(!ExerciseFilter().offersOnlyOwn(listOf(bench)))
    }

    @Test
    fun aSearchNamesANewExerciseWhileTheNameIsFree() {
        assertEquals("Fox Run", ExerciseFilter(" Fox Run ").newName(listed))
        assertNull(ExerciseFilter("rowing", onlyOwn = true, muscle = MuscleFilter(MuscleGroup.Core)).newName(listed))
        assertNull(ExerciseFilter(" ").newName(listed))
        MuscleFilter.all.forEach { assertEquals(it, MuscleFilter.of(it.stored)) }
        assertNull(MuscleFilter.of("tail"))
    }
}
