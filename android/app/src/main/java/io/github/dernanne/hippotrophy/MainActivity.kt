package io.github.dernanne.hippotrophy

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import io.github.dernanne.hippotrophy.ui.HippoTrophyRoot
import io.github.dernanne.hippotrophy.ui.HippoTrophyTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { HippoTrophyTheme { HippoTrophyRoot((application as HippoTrophyApp).library) } }
    }
}
