package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.gyms.PlaceKind
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.MuscleGroup
import io.github.dernanne.hippotrophy.server.LocalOpenEdits
import io.github.dernanne.hippotrophy.server.LooksAfterSync
import io.github.dernanne.hippotrophy.statistics.stored
import java.time.LocalDate
import kotlinx.serialization.Serializable

@Serializable private data object WorkoutsRoute
@Serializable private data class WorkoutRoute(val id: String)
@Serializable private data object ExercisesRoute
@Serializable private data object GymsRoute
@Serializable private data class GymRoute(val id: String)
@Serializable private data class MachineRoute(val id: String)
/** [gymId] is the gym it is to stand in. */
@Serializable private data class NewMachineRoute(val gymId: String? = null)
@Serializable private data object ImportRoute
@Serializable private data object SettingsRoute
@Serializable private data object ServerRoute
@Serializable private data object ServerNoticeRoute
@Serializable private data class EditorRoute(val id: String)
/** A template to be made, as a copy of [from] for [day] when they are given. */
@Serializable private data class NewTemplateRoute(val from: String? = null, val day: String? = null)
@Serializable private data class HistoryRoute(val name: String, val catalogKey: String?, val excluding: String? = null)
@Serializable private data object NewExerciseRoute
/** One of the user's own. */
@Serializable private data class ExerciseRoute(val id: String)
@Serializable private data class CatalogExerciseRoute(val id: String)
@Serializable private data class CopyExerciseRoute(val id: String)
@Serializable private data object MergeRoute
@Serializable private data object ReviewRoute
@Serializable private data class ReviewExerciseRoute(val id: String)
@Serializable private data object DeletedRoute
@Serializable private data object ExportRoute
@Serializable private data object StatisticsRoute
@Serializable private data class MuscleRoute(val muscle: String)
@Serializable private data object UnfiledRoute
/** Every year of the activity graph, opened on one category. */
@Serializable private data class ActivityYearsRoute(val category: String)

private enum class Tab(val route: Any, val title: String, val icon: Int) {
    Workouts(WorkoutsRoute, "Workouts", R.drawable.ic_home),
    Exercises(ExercisesRoute, "Exercises", R.drawable.ic_dumbbell),
    Gyms(GymsRoute, "Gyms", R.drawable.ic_gyms),
    Statistics(StatisticsRoute, "Statistics", R.drawable.ic_statistics),
}

/** On one line whatever the size of the text: four tabs leave a word no room to double. */
@Composable
private fun TabTitle(text: String) {
    val size = LocalTextStyle.current.fontSize
    Text(text, maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(minFontSize = size * 0.4f, maxFontSize = size, stepSize = 0.5.sp))
}

@Composable
fun HippoTrophyRoot(services: Services) {
    val unit by services.settings.weightUnit.collectAsStateWithLifecycle()
    CompositionLocalProvider(LocalOpenEdits provides services.sync.edits, LocalWeightUnit provides unit) {
        Screens(services)
        TrainingQuestions(services.training)
    }
}

@Composable
private fun Screens(services: Services) {
    val library = services.library
    val running by services.training.running.collectAsStateWithLifecycle()
    val navigation = rememberNavController()
    val current by navigation.currentBackStackEntryAsState()
    fun showHistory(entry: Entry, excluding: String) = navigation.navigate(HistoryRoute(entry.name, entry.catalogKey, excluding))
    fun showHistory(exercise: Exercise) = navigation.navigate(HistoryRoute(exercise.name, exercise.catalogKey))
    fun open(exercise: Exercise) = navigation.navigate(if (exercise.catalogKey == null) ExerciseRoute(exercise.id) else CatalogExerciseRoute(exercise.id))
    // Closed only while it is on top: the end of a workout may say so twice.
    fun close(entry: NavBackStackEntry) { if (navigation.currentBackStackEntry == entry) navigation.popBackStack() }
    val selected = Tab.entries.find { tab -> current?.destination?.route == tab.route::class.qualifiedName }
    Scaffold(
        bottomBar = {
            // Only on the tabs themselves; what they open has the whole screen.
            if (selected != null) Column {
                LooksAfterSync {
                    NoticeCards(services.sync, running != null, onServer = { navigation.navigate(ServerRoute) }, onDetails = { navigation.navigate(ServerNoticeRoute) })
                }
                EndedWorkoutNotice(services) { navigation.navigate(EditorRoute(it)) { popUpTo<WorkoutsRoute>() } }
                running?.let { RunningBanner(it) { navigation.navigate(EditorRoute(it.workout.workout.id)) } }
                NavigationBar {
                    Tab.entries.forEach { tab ->
                        NavigationBarItem(
                            selected = tab == selected,
                            onClick = {
                                navigation.navigate(tab.route) {
                                    popUpTo(navigation.graph.findStartDestination().id) { saveState = true }
                                    launchSingleTop = true
                                    restoreState = true
                                }
                            },
                            icon = { Icon(painterResource(tab.icon), contentDescription = null) },
                            label = { TabTitle(tab.title) },
                        )
                    }
                }
            }
        },
        contentWindowInsets = WindowInsets(0),
    ) { padding ->
        NavHost(navigation, startDestination = WorkoutsRoute, Modifier.padding(padding).consumeWindowInsets(padding)) {
            composable<WorkoutsRoute> {
                WorkoutsScreen(
                    services, onOpen = { navigation.navigate(WorkoutRoute(it)) }, onTrain = { navigation.navigate(EditorRoute(it)) },
                    onEditTemplate = { navigation.navigate(EditorRoute(it)) }, onNewTemplate = { navigation.navigate(NewTemplateRoute()) },
                    onPlan = { from, day -> navigation.navigate(NewTemplateRoute(from, day.toString())) }, onShowDeleted = { navigation.navigate(DeletedRoute) },
                    onImport = { navigation.navigate(ImportRoute) }, onExport = { navigation.navigate(ExportRoute) }, onSettings = { navigation.navigate(SettingsRoute) }, onShowYears = { navigation.navigate(ActivityYearsRoute(it.stored)) },
                )
            }
            composable<WorkoutRoute> { entry ->
                val id = entry.toRoute<WorkoutRoute>().id
                WorkoutScreen(
                    services, id, onBack = { close(entry) }, onEdit = { navigation.navigate(EditorRoute(id)) }, onShowHistory = { shown -> showHistory(shown, id) },
                    // Back from training leads to the list, where the workout is.
                    onTrain = { new -> navigation.navigate(EditorRoute(new)) { popUpTo<WorkoutsRoute>() } },
                )
            }
            composable<EditorRoute> { entry ->
                EditorScreen(services, EditorSource.Stored(entry.toRoute<EditorRoute>().id), onClose = { close(entry) }, ::showHistory)
            }
            composable<NewTemplateRoute> { entry ->
                val route = entry.toRoute<NewTemplateRoute>()
                EditorScreen(services, EditorSource.NewTemplate(route.from, route.day?.let(LocalDate::parse)), onClose = { close(entry) }, ::showHistory)
            }
            composable<HistoryRoute> {
                val route = it.toRoute<HistoryRoute>()
                ExerciseHistoryScreen(services, route.name, route.catalogKey, route.excluding, onBack = navigation::popBackStack)
            }
            composable<DeletedRoute> { RecentlyDeletedScreen(library, onBack = navigation::popBackStack) }
            composable<SettingsRoute> { entry ->
                SettingsScreen(services.settings, services.sync.center.state, onServer = { navigation.navigate(ServerRoute) }, onBack = { close(entry) })
            }
            composable<ServerRoute> { entry -> LooksAfterSync { ServerScreen(services, onDetails = { navigation.navigate(ServerNoticeRoute) }, onBack = { close(entry) }) } }
            composable<ServerNoticeRoute> { entry -> LooksAfterSync { ServerNoticeScreen(services.sync.center, onBack = { close(entry) }) } }
            composable<ExercisesRoute> {
                ExercisesScreen(
                    services, onOpen = ::open, onShowHistory = ::showHistory,
                    onNew = { navigation.navigate(NewExerciseRoute) }, onReview = { navigation.navigate(ReviewRoute) }, onMerge = { navigation.navigate(MergeRoute) },
                )
            }
            composable<NewExerciseRoute> { entry -> ExerciseEditorScreen(services, ExerciseSource.New, onClose = { close(entry) }) }
            composable<ExerciseRoute> { entry -> ExerciseEditorScreen(services, ExerciseSource.Stored(entry.toRoute<ExerciseRoute>().id), onClose = { close(entry) }) }
            composable<CatalogExerciseRoute> { entry ->
                val id = entry.toRoute<CatalogExerciseRoute>().id
                CatalogExerciseScreen(library, id, ::showHistory, onCopy = { navigation.navigate(CopyExerciseRoute(id)) }, onBack = { close(entry) })
            }
            composable<CopyExerciseRoute> { entry ->
                // A copy made is in the list, not in the catalog's page.
                ExerciseEditorScreen(services, ExerciseSource.Copy(entry.toRoute<CopyExerciseRoute>().id), onClose = { close(entry) }, onSaved = { navigation.popBackStack<ExercisesRoute>(inclusive = false) })
            }
            composable<MergeRoute> { entry -> MergeExercisesScreen(services, onClose = { close(entry) }) }
            composable<ReviewRoute> { entry -> ReviewScreen(services, onOpen = { navigation.navigate(ReviewExerciseRoute(it.id)) }, onBack = { close(entry) }) }
            composable<ReviewExerciseRoute> { entry -> ReviewExerciseScreen(services, entry.toRoute<ReviewExerciseRoute>().id, onClose = { close(entry) }) }
            composable<GymsRoute> {
                GymsScreen(services, onOpen = { kind, id -> navigation.navigate(if (kind == PlaceKind.Gym) GymRoute(id) else MachineRoute(id)) }, onNewMachine = { navigation.navigate(NewMachineRoute()) })
            }
            composable<GymRoute> { entry ->
                val id = entry.toRoute<GymRoute>().id
                PlaceScreen(services, PlaceKind.Gym, id, onNewMachine = { navigation.navigate(NewMachineRoute(id)) }, onClose = { close(entry) })
            }
            composable<MachineRoute> { entry -> PlaceScreen(services, PlaceKind.Machine, entry.toRoute<MachineRoute>().id, onNewMachine = {}, onClose = { close(entry) }) }
            composable<NewMachineRoute> { entry -> NewMachineScreen(services, entry.toRoute<NewMachineRoute>().gymId, onClose = { close(entry) }) }
            composable<StatisticsRoute> { StatisticsScreen(services, onMuscle = { navigation.navigate(MuscleRoute(it.raw)) }, onShowUnfiled = { navigation.navigate(UnfiledRoute) }) }
            composable<MuscleRoute> { entry ->
                val muscle = MuscleGroup.of(entry.toRoute<MuscleRoute>().muscle) ?: return@composable
                MuscleHistoryScreen(services, muscle, onShowHistory = { navigation.navigate(HistoryRoute(it.name, it.catalogKey)) }, onBack = { close(entry) })
            }
            composable<UnfiledRoute> { entry -> UnfiledExercisesScreen(services, ::open, onBack = { close(entry) }) }
            composable<ActivityYearsRoute> { entry ->
                val opensOn = CategoryFilter.all.find { it.stored == entry.toRoute<ActivityYearsRoute>().category } ?: CategoryFilter.all.first()
                ActivityYearsScreen(services, opensOn, onOpen = { navigation.navigate(WorkoutRoute(it)) }, onClose = { close(entry) })
            }
            composable<ExportRoute> { ExportScreen(library, onClose = navigation::popBackStack) }
            composable<ImportRoute> { ImportScreen(services, onClose = navigation::popBackStack) }
        }
    }
}
