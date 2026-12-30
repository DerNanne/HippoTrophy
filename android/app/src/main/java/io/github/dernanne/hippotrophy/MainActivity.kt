package io.github.dernanne.hippotrophy

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.lifecycleScope
import io.github.dernanne.hippotrophy.rest.TrainingNotifications
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import io.github.dernanne.hippotrophy.ui.HippoTrophyTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Not again when the phone is only turned.
        if (savedInstanceState == null) answer(intent)
        setContent { HippoTrophyTheme { HippoTrophyRoot(services) } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        answer(intent)
    }

    /** Set Time…, from the notification that asks whether a set still goes on. */
    private fun answer(intent: Intent) {
        if (intent.action != TrainingNotifications.PICKS_TIME) return
        TrainingNotifications.closeQuestion(this)
        lifecycleScope.launch {
            services.training.awaitRestored()
            services.training.pickTime(intent.getStringExtra(TrainingNotifications.SET))
        }
    }

    /** Other devices may have written since. */
    override fun onStart() {
        super.onStart()
        TrainingNotifications.isAppOpen = true
        services.sync.center.syncWhatCame()
    }

    /** What changed goes out while the app is still at hand. Broken off, the next run goes on from there. */
    override fun onStop() {
        super.onStop()
        TrainingNotifications.isAppOpen = false
        if (!isChangingConfigurations) services.sync.center.syncAfterChanges()
    }

    override fun onResume() {
        super.onResume()
        services.training.refresh()
    }

    private val services get() = (application as HippoTrophyApp).services
}
