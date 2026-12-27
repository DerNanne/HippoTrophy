package io.github.dernanne.hippotrophy.ui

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
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.data.Library
import kotlinx.serialization.Serializable

@Serializable private data object WorkoutsRoute
@Serializable private data class WorkoutRoute(val id: String)
@Serializable private data object ExercisesRoute
@Serializable private data object ImportRoute

private enum class Tab(val route: Any, val title: String, val icon: Int) {
    Workouts(WorkoutsRoute, "Workouts", R.drawable.ic_home),
    Exercises(ExercisesRoute, "Exercises", R.drawable.ic_dumbbell),
}

@Composable
fun HippoTrophyRoot(library: Library) {
    val navigation = rememberNavController()
    val current by navigation.currentBackStackEntryAsState()
    val selected = Tab.entries.find { tab -> current?.destination?.route == tab.route::class.qualifiedName }
    Scaffold(
        bottomBar = {
            // Only on the tabs themselves; what they open has the whole screen.
            if (selected != null) {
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
                WorkoutsScreen(library, onOpen = { navigation.navigate(WorkoutRoute(it)) }, onImport = { navigation.navigate(ImportRoute) })
            }
            composable<WorkoutRoute> { WorkoutScreen(library, it.toRoute<WorkoutRoute>().id, onBack = navigation::popBackStack) }
            composable<ExercisesRoute> { ExercisesScreen(library) }
            composable<ImportRoute> { ImportScreen(library, onClose = navigation::popBackStack) }
        }
    }
}
