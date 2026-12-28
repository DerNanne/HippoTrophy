package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.model.Exercise

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExercisesScreen(
    services: Services, onOpen: (Exercise) -> Unit, onShowHistory: (Exercise) -> Unit, onNew: () -> Unit, onReview: () -> Unit, onMerge: () -> Unit,
) {
    val exercises by remember { services.library.dao.watchExercises() }.collectAsStateWithLifecycle(null)
    val kept by services.settings.keptOwnExercises.collectAsStateWithLifecycle()
    val review by catalogReview(exercises, kept)
    Scaffold(
        topBar = {
            TopAppBar(title = { Text("Exercises") }, actions = {
                IconButton(onNew) { Icon(painterResource(R.drawable.ic_add), contentDescription = "New Exercise") }
                if (exercises.orEmpty().any { it.catalogKey == null }) Menu(review?.open?.size ?: 0, onReview, onMerge)
            })
        },
    ) { padding ->
        ExerciseBrowser(services.library, exercises, Modifier.padding(padding), around = { PullsToSync(services.sync, content = it) }, trailing = { exercise -> HistoryButton(exercise) { onShowHistory(exercise) } }, onPick = onOpen)
    }
}

/** [open] is how many exercises the review has something to ask about. */
@Composable
private fun Menu(open: Int, onReview: () -> Unit, onMerge: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    @Composable fun Item(title: String, text: String, onClick: () -> Unit) = DropdownMenuItem({
        Column(Modifier.padding(vertical = 8.dp)) {
            Text(title)
            Detail(text)
        }
    }, {
        isOpen = false
        onClick()
    })
    Box {
        IconButton({ isOpen = true }) {
            BadgedBox({ if (open > 0) Badge() }) { Icon(painterResource(R.drawable.ic_more), contentDescription = if (open > 0) "More, exercises to review" else "More") }
        }
        DropdownMenu(isOpen, { isOpen = false }) {
            val pending = if (open == 1) "1 of your exercises may be in the catalog." else "$open of your exercises may be in the catalog."
            Item("Review My Exercises…", if (open > 0) pending else "Move one to the catalog exercise it is, keep it, or delete it.", onReview)
            Item("Merge Two Exercises…", "For two names that turned out to be one exercise.", onMerge)
        }
    }
}
