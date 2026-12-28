package io.github.dernanne.hippotrophy

import io.github.dernanne.hippotrophy.backup.BackupCoding
import io.github.dernanne.hippotrophy.backup.BackupFile
import io.github.dernanne.hippotrophy.backup.BackupImporter
import io.github.dernanne.hippotrophy.backup.BackupPackage
import io.github.dernanne.hippotrophy.backup.FramingRecord
import io.github.dernanne.hippotrophy.backup.ImportDecisions
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportPlan.Outcome
import io.github.dernanne.hippotrophy.backup.ImportQuestion
import io.github.dernanne.hippotrophy.backup.ImportSelection
import io.github.dernanne.hippotrophy.exercises.ExtraValues
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cases of `export/` that say what a store holds before and after: this app has to come to the same as the iOS app. */
class SharedImportsTest {
    @Serializable data class AskedField(val label: String, val type: String, val candidates: List<String>, val picked: String? = null)

    @Serializable
    data class Asked(
        val about: String, val name: String, val text: String, val catalogText: String, val ownText: String, val fields: List<AskedField>, val answer: String? = null,
    )

    @Serializable data class Reviewed(val name: String, val comes: String, val reason: FieldFitTest.Reason? = null, val becomes: String? = null, val keepsOwn: Boolean? = null)

    @Serializable
    data class Case(
        val withExercises: Boolean, val myExercises: Boolean, val file: BackupFile? = null, val questions: List<Asked>, val review: List<Reviewed>,
        val before: Document, val after: Document,
    )

    @Serializable data class ExtraCase(val before: Document, val after: Document)

    private val cases = exported<List<Case>>("coverage-document-imports.json")

    private fun assertSame(expected: Document, actual: Document) {
        val (a, b) = expected.byNames() to actual.byNames()
        // Part by part, so a difference says where it is.
        assertEquals(a.exercises.keys, b.exercises.keys)
        a.exercises.forEach { (name, exercise) -> assertEquals(exercise, b.exercises[name]) }
        a.workouts.forEach { (id, workout) -> workout.exercises.zip(b.workouts.getValue(id).exercises).forEach { (one, other) -> assertEquals(one, other) } }
        assertEquals(a.gyms to a.machines, b.gyms to b.machines)
        assertEquals(a.templateOrder to a.templates, b.templateOrder to b.templates)
        assertEquals(a.catalogSettings to a.measurements, b.catalogSettings to b.measurements)
        a.workouts.forEach { (id, workout) -> assertEquals(workout.copy(exercises = emptyList()), b.workouts[id]?.copy(exercises = emptyList())) }
        assertEquals(a, b)
    }

    private fun spelled(question: ImportQuestion) = Asked(
        if (question.id is ImportQuestion.Id.Logged) "logged" else "exercise", question.name, question.text, question.catalogText, question.ownText,
        question.fields.map { field -> AskedField(field.label, field.id.shape.type, field.candidates.map { it.key }) },
    )

    private fun spelled(item: ImportPlan.Item, plan: ImportPlan) = when (val outcome = item.outcome) {
        is Outcome.Catalog -> Reviewed(item.record.name, "catalog")
        is Outcome.Own -> Reviewed(item.record.name, "own", FieldFitTest.Reason.of(outcome.misfit))
        is Outcome.Merge -> Reviewed(item.record.name, "merge")
        is Outcome.Another -> Reviewed(item.record.name, "another", FieldFitTest.Reason.of(outcome.misfit), plan.nextName(item))
        else -> null
    }

    @Test
    fun thereIsACaseOfEachKind() {
        assertEquals(8, cases.size)
        assertEquals(setOf(null, "catalog", "own"), cases.flatMap { it.questions }.map { it.answer }.toSet())
        assertEquals(setOf("catalog", "own", "merge", "another"), cases.flatMap { it.review }.map { it.comes }.toSet())
        assertTrue(cases.any { !it.myExercises } && cases.any { !it.withExercises })
    }

    @Test
    fun anImportAsksAndDoesTheSame() = cases.forEach { case ->
        val photos = repository.resolve("HippoTrophyTests/Backup/CoverageBackup.zip").inputStream().use(BackupPackage::read).photos
        val file = (case.file ?: BackupCoding.read(repository.resolve("export/coverage-backup.json").readText())).let { if (case.withExercises) it else it.copy(exercises = null) }
        val store = case.before.store()
        val plan = ImportPlan.of(file, store.exercises, store.ids(templates = false), store.ids(templates = true), catalog.byKey.keys)
        val selection = ImportSelection(exercises = case.myExercises)

        // Asked the same, in the same words, about the same fields.
        val questions = plan.questions(selection)
        assertEquals(case.questions.map { it.copy(answer = null, fields = it.fields.map { field -> field.copy(picked = null) }) }, questions.map(::spelled))
        val shown = plan.openItems(selection).filter { it.outcome !is Outcome.Review }
        assertEquals(
            case.review.map { it.copy(keepsOwn = null, becomes = it.becomes.takeIf { _ -> it.comes == "another" }) }, shown.map { spelled(it, plan) },
        )

        // And answered the same, the same comes of it.
        val decisions = ImportDecisions(
            answers = questions.zip(case.questions).mapNotNull { (question, asked) ->
                when (asked.answer) {
                    "own" -> question.id to ImportQuestion.Answer.Own
                    "catalog" -> question.id to ImportQuestion.Answer.Catalog(question.fields.zip(asked.fields) { field, said -> field.id to said.picked!! }.toMap())
                    else -> null
                }
            }.toMap(),
            keepsOwn = shown.zip(case.review).filter { it.second.keepsOwn == true }.map { it.first.id }.toSet(),
            renames = shown.zip(case.review).filter { it.second.comes == "merge" && it.second.becomes != null }.associate { (item, said) -> item.id to said.becomes!! },
        )
        val result = BackupImporter(store.forImport, catalog.byKey.keys, plan, decisions, selection, photos).run()
        val shifted = store.workouts.map { if (it.workout.isTemplate) it.copy(workout = it.workout.copy(templateOrder = it.workout.templateOrder + result.templateShift)) else it }
        val framings = result.photos.associate { it.ownerId to if (it.zoom == 1.0) null else FramingRecord(it.x, it.y, it.zoom) }
        assertSame(case.after, Document.of(Store(result.exercises, result.gyms, result.machines, result.gymMachines, store.photos + framings, shifted + result.workouts)))
    }

    @Test
    fun valuesWithoutAFieldAreSettledTheSameAndOnlyOnce() {
        val case = exported<ExtraCase>("coverage-extra-values.json")
        val store = case.before.store()
        fun settle(store: Store): Pair<ExtraValues.Changes, Store> {
            val changes = ExtraValues(store.exercises, store.workouts, catalog.byKey.keys).settle()
            val entries = changes.entries.associateBy { it.id }
            return changes to Store(
                (store.exercises.associateBy { it.id } + changes.exercises.associateBy { it.id }).values.toList(),
                workouts = store.workouts.map { WorkoutWithEntries(it.workout, it.entries.map { entry -> entries[entry.id] ?: entry }) },
            )
        }
        val (_, settled) = settle(store)
        assertSame(case.after, Document.of(settled))
        assertTrue(settle(settled).first.isEmpty)
    }
}
