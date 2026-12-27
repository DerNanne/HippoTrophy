package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import kotlinx.serialization.Serializable

@Serializable private data object WorkoutsRoute
@Serializable private data class WorkoutRoute(val id: String)
@Serializable private data object ExercisesRoute
@Serializable private data object ImportRoute
@Serializable private data object SettingsRoute
@Serializable private data class EditorRoute(val id: String)

private enum class Tab(val route: Any, val title: String, val icon: Int) {
    Workouts(WorkoutsRoute, "Workouts", R.drawable.ic_home),
    Exercises(ExercisesRoute, "Exercises", R.drawable.ic_dumbbell),
}

@Composable
fun HippoTrophyRoot(services: Services) {
    val library = services.library
    val running by services.training.running.collectAsStateWithLifecycle()
    val navigation = rememberNavController()
    val current by navigation.currentBackStackEntryAsState()
    val selected = Tab.entries.find { tab -> current?.destination?.route == tab.route::class.qualifiedName }
    Scaffold(
        bottomBar = {
            // Only on the tabs themselves; what they open has the whole screen.
            if (selected != null) Column {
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
                            label = { Text(tab.title) },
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
                    onImport = { navigation.navigate(ImportRoute) }, onSettings = { navigation.navigate(SettingsRoute) },
                )
            }
            composable<WorkoutRoute> {
                val id = it.toRoute<WorkoutRoute>().id
                WorkoutScreen(
                    services, id, onBack = navigation::popBackStack, onEdit = { navigation.navigate(EditorRoute(id)) },
                    // Back from training leads to the list, where the workout is.
                    onTrain = { new -> navigation.navigate(EditorRoute(new)) { popUpTo<WorkoutsRoute>() } },
                )
            }
            composable<EditorRoute> { entry ->
                // Closed only while it is on top: the end of a workout may say so twice.
                EditorScreen(services, entry.toRoute<EditorRoute>().id, onClose = { if (navigation.currentBackStackEntry == entry) navigation.popBackStack() })
            }
            composable<SettingsRoute> { SettingsScreen(services.settings, onBack = navigation::popBackStack) }
            composable<ExercisesRoute> { ExercisesScreen(library) }
            composable<ImportRoute> { ImportScreen(library, onClose = navigation::popBackStack) }
        }
    }
}
