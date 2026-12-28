package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.backup.ExerciseRecord
import io.github.dernanne.hippotrophy.backup.ImportPlan
import io.github.dernanne.hippotrophy.backup.ImportPlan.Outcome
import io.github.dernanne.hippotrophy.backup.ImportQuestion
import io.github.dernanne.hippotrophy.backup.ImportQuestion.Answer
import io.github.dernanne.hippotrophy.backup.MuscleFiling
import io.github.dernanne.hippotrophy.backup.listText
import io.github.dernanne.hippotrophy.backup.record
import io.github.dernanne.hippotrophy.exercises.Misfit
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup

/**
 * What the import does with the exercises of the file that are not simply new
 * or the same: what the user has to say first, and below it what happens to the
 * rest, each with the answer that is taken unless another is picked.
 */
fun LazyListScope.review(state: ImportModel.State.Ready, model: ImportModel) {
    val items = state.plan.openItems(state.selection)
    if (state.questions.isNotEmpty()) {
        item { Text("Exercises to decide", style = MaterialTheme.typography.titleMedium) }
        items(state.questions) { question ->
            Section(question.name) {
                Question(question, state.decisions.answers[question.id]) { answer -> model.decide { it.copy(answers = it.answers + (question.id to answer)) } }
            }
        }
    }
    if (items.isNotEmpty()) {
        item { Text("Exercises that differ", style = MaterialTheme.typography.titleMedium) }
        items(items) { item ->
            Section(item.record.name) {
                when (val outcome = item.outcome) {
                    is Outcome.Review -> ReviewChoices(item, outcome, state, model)
                    is Outcome.Catalog -> CatalogChoices(item, outcome, state, model)
                    is Outcome.Merge -> MergeChoices(item, outcome, state, model)
                    is Outcome.Own ->
                        Settled("It comes in as an exercise of your own, next to the catalog's.", outcome.misfit.text("the catalog's ${outcome.local.name}"))
                    is Outcome.Another ->
                        Settled("It comes in as \"${state.plan.nextName(item)}\".", outcome.misfit.text("your ${outcome.local.name}"))
                    Outcome.Add, is Outcome.Same, is Outcome.Question -> {}
                }
            }
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) = Card(Modifier.fillMaxWidth()) {
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        content()
    }
}

@Composable
private fun Choice(text: String, selected: Boolean, modifier: Modifier = Modifier, detail: String? = null, onSelect: () -> Unit) {
    Row(
        modifier.fillMaxWidth().selectable(selected, role = Role.RadioButton, onClick = onSelect).padding(vertical = 4.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        RadioButton(selected, onClick = null)
        Column {
            Text(text)
            if (detail != null) Detail(detail)
        }
    }
}

@Composable
private fun Detail(text: String) = Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)

/** Nothing is picked beforehand: a guess here would be a value under the wrong title. */
@Composable
private fun Question(question: ImportQuestion, answer: Answer?, onAnswer: (Answer) -> Unit) {
    val picked = (answer as? Answer.Catalog)?.picked
    Text(question.text)
    Choice("Use the catalog exercise", picked != null, detail = question.catalogText) { if (picked == null) onAnswer(question.catalogsAnswer) }
    if (picked != null) {
        question.fields.filter { it.candidates.size > 1 }.forEach { field ->
            Text("${field.label} becomes", Modifier.padding(start = 32.dp), style = MaterialTheme.typography.labelLarge)
            question.candidates(field, picked).forEach { candidate ->
                Choice(candidate.label, picked[field.id] == candidate.key, modifier = Modifier.padding(start = 32.dp)) {
                    onAnswer(Answer.Catalog(picked + (field.id to candidate.key)))
                }
            }
        }
    }
    Choice("Keep it as my own exercise", answer == Answer.Own, detail = question.ownText) { onAnswer(Answer.Own) }
}

/** Nothing to answer. */
@Composable
private fun Settled(what: String, why: String) {
    Text(what)
    Detail(why)
}

/** The same exercise, with different details. */
@Composable
private fun ReviewChoices(item: ImportPlan.Item, outcome: Outcome.Review, state: ImportModel.State.Ready, model: ImportModel) {
    val taken = state.decisions.fromFile[item.id].orEmpty()
    fun take(differences: Set<ImportPlan.Difference>) = model.decide { it.copy(fromFile = it.fromFile + (item.id to differences)) }
    outcome.differences.forEach { difference ->
        val (title, mine, theirs) = difference.texts()
        Text(title, style = MaterialTheme.typography.labelLarge)
        Choice("Mine: $mine", difference !in taken) { take(taken - difference) }
        Choice("File: $theirs", difference in taken) { take(taken + difference) }
    }
}

/** The catalog's, filed otherwise. */
@Composable
private fun CatalogChoices(item: ImportPlan.Item, outcome: Outcome.Catalog, state: ImportModel.State.Ready, model: ImportModel) {
    outcome.differences.forEach { difference ->
        val (title, catalogs, theirs) = difference.texts()
        Text(title, style = MaterialTheme.typography.labelLarge)
        Detail("Catalog: $catalogs\nFile: $theirs")
    }
    val keepsOwn = item.id in state.decisions.keepsOwn
    Choice("Use the catalog exercise", !keepsOwn, detail = "Its details stay the catalog's") { model.decide { it.copy(keepsOwn = it.keepsOwn - item.id) } }
    Choice("Keep it as my own exercise", keepsOwn, detail = "With the file's details") { model.decide { it.copy(keepsOwn = it.keepsOwn + item.id) } }
}

/** The user's own of its name logs different things: one of them from now on, with the fields of both, unless the user wants two. */
@Composable
private fun MergeChoices(item: ImportPlan.Item, outcome: Outcome.Merge, state: ImportModel.State.Ready, model: ImportModel) {
    val name = state.decisions.renames[item.id]
    fun rename(name: String) = model.decide { it.copy(renames = it.renames + (item.id to name)) }
    Detail("Mine: ${outcome.local.describe()}\nFile: ${item.record.describe()}")
    Choice("Merge into mine", name == null, detail = "Yours gains the fields it lacks") { model.decide { it.copy(renames = it.renames - item.id) } }
    Choice("Import under another name", name != null, detail = "Both exist afterwards") { if (name == null) rename(state.plan.suggestedName(item, state.decisions)) }
    if (name != null) {
        val refusal = state.refusal(item)
        OutlinedTextField(
            name, ::rename, Modifier.fillMaxWidth(), label = { Text("New name") }, singleLine = true,
            isError = refusal != null, supportingText = refusal?.let { { Text(it) } },
        )
    }
}

/** Why the file's exercise does not go into the one [here]. */
private fun Misfit.text(here: String): String = when (this) {
    Misfit.Sets -> "One of the two has sets and the other has none, so it cannot be $here."
    Misfit.Sides -> "One of the two is bilateral and the other unilateral, so it cannot be $here."
    is Misfit.Fields -> "${listText(labels)} ${if (labels.size == 1) "has" else "have"} no field in $here."
    is Misfit.TooManyFields -> "Together with $here it would have $count fields, and ${Exercise.MAX_FIELDS} is the most an exercise can hold."
}

private fun Exercise.describe(): String = record().describe()

private fun ExerciseRecord.describe(): String = "${if (tracksSets) "sets" else "no sets"} · ${fields.joinToString { it.label }}"

/** Title, what is here, the file's. */
private fun ImportPlan.Difference.texts(): Triple<String, String, String> {
    fun assistance(offered: Boolean) = if (offered) "Can be assisted" else "Never assisted"
    return when (this) {
        is ImportPlan.Difference.Category -> Triple("Category", local.ifEmpty { "None" }, file.ifEmpty { "None" })
        is ImportPlan.Difference.Muscles -> Triple("Muscle groups", local.text(), file.text())
        is ImportPlan.Difference.Sides -> Triple("Sides", local.title, file.title)
        is ImportPlan.Difference.Assistance -> Triple("Assistance", assistance(local), assistance(file))
        is ImportPlan.Difference.FieldOrder -> Triple("Order of fields", local.joinToString(), file.joinToString())
    }
}

private fun MuscleFiling.text(): String {
    fun names(raw: Set<String>) = raw.mapNotNull { MuscleGroup.of(it)?.name }.joinToString()
    return listOf(names(primary), names(secondary).let { if (it.isEmpty()) "" else "secondary: $it" })
        .filter { it.isNotEmpty() }.joinToString("; ").ifEmpty { "None" }
}
