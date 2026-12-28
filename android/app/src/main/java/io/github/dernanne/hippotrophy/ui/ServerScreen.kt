package io.github.dernanne.hippotrophy.ui

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.dernanne.hippotrophy.Services
import io.github.dernanne.hippotrophy.server.Connection
import io.github.dernanne.hippotrophy.server.LocalNetworkAccess
import io.github.dernanne.hippotrophy.server.ServerAddress
import io.github.dernanne.hippotrophy.server.ServerCenter
import io.github.dernanne.hippotrophy.server.ServerProblem
import io.github.dernanne.hippotrophy.server.ServerState
import io.github.dernanne.hippotrophy.server.Syncing
import io.github.dernanne.hippotrophy.sync.SyncRun
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Settings → Server: signing in on the user's own HippoTrophy server, what the
 * last run did, what it waits for, and leaving it again.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerScreen(services: Services, onDetails: () -> Unit, onBack: () -> Unit) {
    val state by services.sync.center.state.collectAsStateWithLifecycle()
    Scaffold(topBar = { TopAppBar(title = { Text("Server") }, navigationIcon = { BackButton(onBack) }) }) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp, 0.dp, 16.dp, 32.dp), Arrangement.spacedBy(12.dp),
        ) {
            val connection = state.connection
            if (connection == null) Setup(services.sync) else Connected(services, state, connection, onDetails)
        }
    }
}

/** A button that shows it is at work, and cannot be tapped meanwhile. */
@Composable
private fun WorkingButton(title: String, isWorking: Boolean, isEnabled: Boolean = true, onClick: () -> Unit) = Button(onClick, enabled = isEnabled && !isWorking) {
    if (isWorking) CircularProgressIndicator(Modifier.padding(end = 10.dp).size(18.dp), strokeWidth = 2.dp)
    Text(title)
}

@Composable
private fun PasswordField(password: TextFieldState, onDone: () -> Unit) = OutlinedSecureTextField(
    password, Modifier.fillMaxWidth().semantics { contentType = ContentType.Password }, label = { Text("Password") },
    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go), onKeyboardAction = { onDone() },
)

// No server yet

@Composable
private fun ColumnScope.Setup(sync: Syncing) {
    val scope = rememberCoroutineScope()
    var address by rememberSaveable { mutableStateOf("") }
    var user by rememberSaveable { mutableStateOf("") }
    // Not saved: the system would write it down.
    val password = remember { TextFieldState() }
    var isConnecting by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<ServerProblem?>(null) }
    var explainsNetwork by remember { mutableStateOf(false) }
    val canConnect = address.isNotBlank() && user.isNotBlank() && password.text.isNotEmpty() && !isConnecting

    fun connect() {
        isConnecting = true
        scope.launch {
            problem = sync.center.connect(address, user, "${password.text}")
            isConnecting = false
            if (problem == null) sync.center.syncWhatCame()
        }
    }
    // Whatever the answer: the server may be reached all the same, and if not, it is said why.
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { connect() }

    fun ask() {
        if (!canConnect) return
        problem = null
        isConnecting = true
        scope.launch {
            val host = (ServerAddress.parse(address) as? ServerAddress.Parsed.Address)?.address?.host
            if (host != null && withContext(Dispatchers.IO) { sync.network.isMissingFor(host) }) {
                isConnecting = false
                explainsNetwork = true
            } else {
                connect()
            }
        }
    }

    Heading("Your HippoTrophy Server")
    // A warning about what was typed goes once it is typed anew.
    OutlinedTextField(
        address, { address = it; problem = null }, Modifier.fillMaxWidth(), label = { Text("Address") }, placeholder = { Text("https://hippotrophy.example.com") },
        singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next),
    )
    OutlinedTextField(
        user, { user = it; problem = null }, Modifier.fillMaxWidth().semantics { contentType = ContentType.Username }, label = { Text("User Name") },
        singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Next),
    )
    PasswordField(password, ::ask)
    LaunchedEffect(password.text) { problem = null }
    Detail("Keeps this phone and your other devices the same, over a server of your own. Nothing is sent anywhere else. The password is not kept on this phone.")
    problem?.let { Warning(it.whileSigningIn) }
    if (problem == ServerProblem.LocalNetwork) AllowNetworkButton { connect() }
    WorkingButton("Connect", isConnecting, canConnect, ::ask)
    if (explainsNetwork) Question(
        "Let HippoTrophy into Your Network?",
        "Your server seems to be in the same network as this phone. Android asks you before an app may reach anything there; it calls that nearby devices. " +
            "HippoTrophy talks to the server you entered, and to nothing else.",
        "Continue", onDismiss = { explainsNetwork = false },
    ) {
        explainsNetwork = false
        permission.launch(LocalNetworkAccess.PERMISSION)
    }
}

/** Asks for the local network, and where Android does not ask any more, leads to its settings. */
@Composable
private fun AllowNetworkButton(onAllowed: () -> Unit) {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed ->
        if (isAllowed) onAllowed()
        else context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
    }
    OutlinedButton({ permission.launch(LocalNetworkAccess.PERMISSION) }) { Text("Allow the Local Network") }
}

// Connected

@Composable
private fun ColumnScope.Connected(services: Services, state: ServerState, connection: Connection, onDetails: () -> Unit) {
    val center = services.sync.center
    val scope = rememberCoroutineScope()
    var isAsking by remember { mutableStateOf(false) }
    var isDisconnecting by remember { mutableStateOf(false) }
    var syncsHealthData by remember { mutableStateOf(center.syncsHealthData) }

    Heading("Your HippoTrophy Server")
    Line("Address", connection.address.text)
    Line("User Name", connection.user)

    if (state.isSignedOut) SignIn(center)
    when (val question = state.question) {
        is SyncRun.Question.WhoseData -> ChoiceSection(services, question, isEnabled = !state.isSyncing)
        is SyncRun.Question.Deletions -> DeletionsSection(center, question, isEnabled = !state.isSyncing)
        null -> {}
    }

    Heading("Sync")
    Line("Last Sync", lastSyncText(state.lastSync, currentTime(everyMillis = 10_000)))
    // Being signed out is said once, in its own section.
    state.lastError?.takeIf { !state.isSignedOut }?.let { Warning(it) }
    if (state.lastProblem == ServerProblem.LocalNetwork) AllowNetworkButton { center.syncWhatCame() }
    WorkingButton("Sync Now", state.isSyncing, !state.waitsForUser) { scope.launch { center.sync() } }
    state.notice?.let { OutlinedButton(onDetails) { Text("From Other Devices: ${it.items.size}") } }
    Detail("Syncs when you open the app, when you leave it, when you finish a workout and when you pull down the list on a tab. While you train or edit something, it waits.")

    Heading("Health Data")
    Row(
        Modifier.fillMaxWidth().toggleable(syncsHealthData, role = Role.Switch) {
            syncsHealthData = it
            center.syncsHealthData = it
        }.padding(vertical = 4.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Text("Include Health Data", Modifier.weight(1f))
        Switch(syncsHealthData, onCheckedChange = null)
    }
    Detail("The heart rate and calories measured in a workout. Off, this phone neither sends them nor takes those of your other devices. What is on the server already stays there.")

    OutlinedButton({ isAsking = true }, enabled = !isDisconnecting) { Text("Disconnect", color = MaterialTheme.colorScheme.error) }
    if (isAsking) Question(
        "Disconnect from the server?",
        "What is on this phone stays, and so does what is on the server. They no longer follow each other. To connect again, you choose which of the two stands.",
        "Disconnect", onDismiss = { isAsking = false }, losesData = true,
    ) {
        isAsking = false
        isDisconnecting = true
        scope.launch { center.disconnect() }
    }
}

/** What it is, and at the end of the line what it says. */
@Composable
fun Line(title: String, value: String) = Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(16.dp)) {
    Text(title)
    Text(value, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End)
}

private val dayAndTime = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)

private fun lastSyncText(at: Instant?, now: Instant): String {
    if (at == null) return "Not yet"
    val minutes = Duration.between(at, now).toMinutes()
    return when {
        minutes < 1 -> "Just now"
        minutes < 60 -> if (minutes == 1L) "1 minute ago" else "$minutes minutes ago"
        else -> dayAndTime.format(at.atZone(ZoneId.systemDefault()))
    }
}

@Composable
private fun ColumnScope.SignIn(center: ServerCenter) {
    val scope = rememberCoroutineScope()
    val password = remember { TextFieldState() }
    var isSigningIn by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<ServerProblem?>(null) }
    fun signIn() {
        if (password.text.isEmpty() || isSigningIn) return
        isSigningIn = true
        problem = null
        scope.launch {
            problem = center.signInAgain("${password.text}")
            isSigningIn = false
            if (problem == null) center.syncWhatCame()
        }
    }
    Heading("Signed Out")
    Warning(ServerProblem.SignedOut.text)
    PasswordField(password, ::signIn)
    LaunchedEffect(password.text) { problem = null }
    problem?.let { Warning(it.whileSigningIn) }
    WorkingButton("Sign In", isSigningIn, password.text.isNotEmpty(), ::signIn)
}
