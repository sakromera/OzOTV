package com.ozotv.byd

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.OzOTVRootApp
import com.ozotv.byd.ui.theme.OzOTVTheme

class MainActivity : ComponentActivity() {
    private val viewModel: OzOTVViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        WindowCompat.setDecorFitsSystemWindows(window, false)

        setContent {
            val state by viewModel.uiState.collectAsState()
            val immersive = state.activePlayback != null || state.isTvDevice || state.isCarModeEffective
            LaunchedEffect(immersive) {
                configureSystemBars(immersive)
            }
            OzOTVTheme(accentTheme = state.settings.theme) {
                OzOTVRootApp(viewModel = viewModel, state = state)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        viewModel.refreshNetworkState()
        val state = viewModel.uiState.value
        configureSystemBars(state.activePlayback != null || state.isTvDevice || state.isCarModeEffective)
    }

    private fun configureSystemBars(immersive: Boolean) {
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (immersive) {
            controller.hide(WindowInsetsCompat.Type.statusBars())
        } else {
            controller.show(WindowInsetsCompat.Type.statusBars())
        }
    }
}
