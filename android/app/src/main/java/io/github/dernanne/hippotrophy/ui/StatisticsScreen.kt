package io.github.dernanne.hippotrophy.ui

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.exercises.MuscleFilter
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.statistics.BodyFigure
import io.github.dernanne.hippotrophy.statistics.BodyOutlines
import io.github.dernanne.hippotrophy.statistics.CountedCategories
import io.github.dernanne.hippotrophy.statistics.HeatMapPeriod
import io.github.dernanne.hippotrophy.statistics.MuscleHeat
import io.github.dernanne.hippotrophy.statistics.MuscleHistory
import io.github.dernanne.hippotrophy.training.dayAge
import java.time.LocalDate

/** What the screen shows of a history, every period at once, so that turning to another takes no time. */
private class MuscleOverview(history: MuscleHistory) {
    val heats: Map<HeatMapPeriod, MuscleHeat> = HeatMapPeriod.entries.associateWith(history::heat)
    val lastTrained: Map<MuscleGroup, LocalDate?> = MuscleGroup.entries.associateWith(history::lastTrained)
    val unfiled: List<String> = history.unfiled
}

/**
 * Where the training goes: every muscle in the colour of the sets it got in a
 * period, then as a list, which leads to each one's history. The map and the
 * list read the same numbers, so a colour and the number beside it agree.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatisticsScreen(services: Services, onMuscle: (MuscleGroup) -> Unit, onShowUnfiled: () -> Unit) {
    val trained by services.trained.collectAsStateWithLifecycle()
    val choices by services.settings.statistics.choices.collectAsStateWithLifecycle()
    val clock = rememberStatisticsClock()
    val overview by calculated(trained, clock, choices.categories) { Read(trained?.let { MuscleOverview(MuscleHistory(it.workouts, it.exercises, clock, choices.categories)) }) }
    val outlines = bodyOutlines()
    fun change(change: (CountedCategories) -> CountedCategories) = services.settings.statistics.change { it.copy(categories = change(it.categories)) }
    Scaffold(
        topBar = { TopAppBar(title = { Text("Statistics") }, actions = { CategoryMenu(choices.categories) { picked -> change { it.toggling(picked) } } }) },
    ) { padding ->
        val shown = overview?.value ?: return@Scaffold
        val heat = shown.heats.getValue(choices.period)
        PullsToSync(services.sync, Modifier.padding(top = padding.calculateTopPadding())) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                item(key = "map") {
                    HeatCard(heat, choices.period, choices.categories, outlines, choices.figure, { period -> services.settings.statistics.change { it.copy(period = period) } }, onMuscle)
                }
                item(key = "header") {
                    Row(Modifier.fillMaxWidth().padding(16.dp, 16.dp, 16.dp, 4.dp), Arrangement.SpaceBetween) {
                        ListHeader("Muscle Group")
                        ListHeader("Sets")
                    }
                }
                items(MuscleGroup.entries, key = { it.raw }) { muscle -> MuscleRow(muscle, heat, shown.lastTrained[muscle], clock.today) { onMuscle(muscle) } }
                item(key = "about") {
                    Footnote(
                        "A set counts for every muscle group its exercise is filed under: for its main ones as a set, for the ones it only helps as a secondary set, in grey — a set of squats is a set for Quads and Glutes and a secondary one for Adductors. The colour weighs a secondary set as half. Past workouts follow how an exercise is filed today.",
                        Modifier.padding(16.dp, 8.dp),
                    )
                }
                if (shown.unfiled.isNotEmpty()) item(key = "unfiled") { Unfiled(shown.unfiled, onShowUnfiled) }
            }
        }
    }
}

private var read: BodyOutlines? = null

/** The figures the iPhone app draws, read once. */
@Composable
private fun bodyOutlines(): BodyOutlines? {
    val context: Context = LocalContext.current.applicationContext
    val outlines by calculated(Unit) { read ?: BodyOutlines.read(context.assets.open("outlines.json").bufferedReader().use { it.readText() }).also { read = it } }
    return outlines ?: read
}

@Composable
private fun ListHeader(text: String) =
    Text(text, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)

/** The categories to tick. It stays open, for picking several is the point. */
@Composable
private fun CategoryMenu(counted: CountedCategories, onToggle: (CategoryFilter) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_filter), contentDescription = "Categories") }
        DropdownMenu(isOpen, { isOpen = false }) {
            MenuTitle("Count Exercises In")
            CategoryFilter.all.forEach { category ->
                val isCounted = category in counted.picked
                DropdownMenuItem(
                    { Text(category.title) }, { onToggle(category) }, Modifier.semantics { toggleableState = ToggleableState(isCounted) },
                    leadingIcon = { CategoryDot(category) }, trailingIcon = { Checkbox(isCounted, onCheckedChange = null) },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HeatCard(
    heat: MuscleHeat, period: HeatMapPeriod, categories: CountedCategories, outlines: BodyOutlines?, figure: BodyFigure, onPeriod: (HeatMapPeriod) -> Unit, onMuscle: (MuscleGroup) -> Unit,
) {
    val color = MaterialTheme.colorScheme.surfaceContainerLow
    Card(Modifier.fillMaxWidth().padding(16.dp, 8.dp), colors = CardDefaults.cardColors(containerColor = color)) {
        Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                HeatMapPeriod.entries.forEachIndexed { index, choice ->
                    SegmentedButton(
                        choice == period, { onPeriod(choice) }, SegmentedButtonDefaults.itemShape(index, HeatMapPeriod.entries.size),
                        Modifier.semantics { contentDescription = choice.title }, icon = {},
                    ) { Text(choice.short, Modifier.clearAndSetSemantics {}, maxLines = 1, softWrap = false) }
                }
            }
            // The date goes below a title that leaves it no room.
            FlowRow(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Arrangement.Center) {
                Text("${period.title} · ${categories.title}", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
                heat.start?.let { Detail("since ${it.dayText()}") }
            }
            if (outlines != null) BodyMap(heat, outlines, figure, gap = color, onPick = onMuscle)
            HeatLegend()
            Footnote("Shaded against the muscle group that got the most sets in the period. Tap a muscle for its history.", Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun MuscleRow(muscle: MuscleGroup, heat: MuscleHeat, last: LocalDate?, today: LocalDate, onClick: () -> Unit) {
    val sets = heat.sets(muscle)
    ListItem(
        // Its colour on the map, so that the list is the key to it.
        leadingContent = { Box(Modifier.size(12.dp).background(HeatColors.of(heat.share(muscle)), CircleShape)) },
        supportingContent = { Text(if (last == null) "Not trained yet" else "Last trained ${dayAge(last, today)}") },
        trailingContent = {
            Column(Modifier.clearAndSetSemantics { contentDescription = sets.text }, horizontalAlignment = Alignment.End) {
                if (sets.main > 0 || sets.secondary == 0) {
                    Text(
                        if (sets.isEmpty) "—" else "${sets.main}", style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold,
                        color = if (sets.isEmpty) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.onSurface,
                    )
                }
                if (sets.secondary > 0) Text("+${sets.secondary} secondary", style = MaterialTheme.typography.bodySmall)
            }
        },
        modifier = Modifier.clickable(role = Role.Button, onClick = onClick),
    ) { Text(muscle.name) }
}

@Composable
private fun Unfiled(names: List<String>, onShow: () -> Unit) = Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
    Heading("${countText(names.size, "Exercise")} Not Filed")
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(painterResource(R.drawable.ic_warning), contentDescription = null, tint = MaterialTheme.colorScheme.error)
        Detail("Not counted, because no muscle group is picked for ${if (names.size == 1) "it" else "them"}: ${names.joinToString()}.")
    }
    TextButton(onShow) { Text("Exercises Without Muscle Groups") }
}

/** Where those are filed: the exercises, narrowed to the ones without a muscle. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UnfiledExercisesScreen(services: Services, onOpen: (Exercise) -> Unit, onBack: () -> Unit) {
    val trained by services.trained.collectAsStateWithLifecycle()
    Scaffold(topBar = { TopAppBar(title = { Text("Exercises") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        ExerciseBrowser(services.library, trained?.exercises, Modifier.padding(padding), muscle = MuscleFilter(null), onPick = onOpen)
    }
}
