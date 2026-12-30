package io.github.dernanne.hippotrophy.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.backup.countText
import io.github.dernanne.hippotrophy.rest.RestNotifications
import io.github.dernanne.hippotrophy.training.OpenSets
import io.github.dernanne.hippotrophy.training.RestSettings
import kotlinx.coroutines.launch

@Composable
internal fun StartRestMenu(onStart: (Int) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_timer), "Start Rest") }
        DropdownMenu(isOpen, { isOpen = false }) {
            RestSettings.choices.filter { it > 0 }.forEach { seconds ->
                DropdownMenuItem({ Text(restText(seconds)) }, {
                    isOpen = false
                    onStart(seconds)
                })
            }
        }
    }
}

@Composable
internal fun MoreMenu(onSettings: () -> Unit, onDiscard: (() -> Unit)?) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
        DropdownMenu(isOpen, { isOpen = false }) {
            DropdownMenuItem({ Text("Editor Settings") }, {
                isOpen = false
                onSettings()
            })
            if (onDiscard != null) DropdownMenuItem({ Text("Discard Workout") }, {
                isOpen = false
                onDiscard()
            })
        }
    }
}

@Composable
internal fun OpenSetsDialog(count: Int, onClose: () -> Unit, onChoose: (OpenSets) -> Unit) {
    AlertDialog(
        onClose,
        title = { Text("${countText(count, "Set")} Not Done") },
        text = { Text("Kept, they stay in the workout greyed out and count nowhere: a record of what was planned.") },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                TextButton({ onChoose(OpenSets.Keep) }) { Text("Keep as Not Done") }
                TextButton({ onChoose(OpenSets.MarkDone) }) { Text("Count as Done") }
                TextButton({ onChoose(OpenSets.Remove) }) { Text("Remove", color = MaterialTheme.colorScheme.error) }
                TextButton(onClose) { Text("Back to Workout") }
            }
        },
    )
}

/** With the first rest or clock, as its end is what there is to notify of. Android asks no more than twice. */
@Composable
internal fun AskForNotifications() {
    val context = LocalContext.current
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    var hasAsked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (hasAsked || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || RestNotifications.mayPost(context)) return@LaunchedEffect
        hasAsked = true
        request.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}
