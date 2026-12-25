package com.ozotv.byd

import com.ozotv.byd.l10n.LocalLanguage
import com.ozotv.byd.l10n.L10n
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.runtime.CompositionLocalProvider
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.state.OzOTVViewModel
import android.content.Intent
import com.ozotv.byd.guide.Reminders
import com.ozotv.byd.ui.OzOTVRootApp
import com.ozotv.byd.ui.theme.OzOTVTheme
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val viewModel: OzOTVViewModel by viewModels()
    private var inPictureInPicture by mutableStateOf(false)
    private var playbackRunning = false
    private val pipSupported by lazy { packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        WindowCompat.setDecorFitsSystemWindows(window, false)
        lifecycleScope.launch {
            viewModel.uiState
                .map { it.vehiclePlaybackMode to (it.activePlayback != null) }
                .distinctUntilChanged()
                .collect { updatePictureInPicture() }
        }

        openReminder(intent)

        setContent {
            val state by viewModel.uiState.collectAsState()
            val immersive = state.activePlayback != null || state.isTvDevice || state.isCarModeEffective
            LaunchedEffect(immersive) {
                configureSystemBars(immersive)
            }
            val language = L10n.resolve(state.settings.appLanguage)
            CompositionLocalProvider(
                LocalLanguage provides language,
                LocalLayoutDirection provides if (language == "ar") LayoutDirection.Rtl else LayoutDirection.Ltr
            ) {
                OzOTVTheme(accentTheme = state.settings.theme) {
                    OzOTVRootApp(
                        viewModel = viewModel,
                        state = state,
                        inPictureInPicture = inPictureInPicture,
                        onPlaybackRunning = { running ->
                            playbackRunning = running
                            updatePictureInPicture()
                        }
                    )
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openReminder(intent)
    }

    private fun openReminder(intent: Intent?) {
        val id = intent?.getStringExtra(Reminders.EXTRA_REMINDER) ?: return
        intent.removeExtra(Reminders.EXTRA_REMINDER)
        viewModel.openReminder(id)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if ((Build.VERSION.SDK_INT < Build.VERSION_CODES.S || viewModel.uiState.value.isCarHardware) &&
            canEnterPictureInPicture()
        ) {
            try {
                enterPictureInPictureMode(pictureInPictureParams())
            } catch (error: IllegalStateException) {
                Log.w("OzOTVPiP", "Android did not allow Picture in Picture: ${error.javaClass.simpleName}")
            }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPictureInPicture = isInPictureInPictureMode
        updatePictureInPicture()
    }

    private fun canEnterPictureInPicture(): Boolean {
        val state = viewModel.uiState.value
        return pipSupported && playbackRunning && state.activePlayback != null &&
            viewModel.canShowVideoNow()
    }

    private fun pictureInPictureParams(): PictureInPictureParams {
        val params = PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Park must be checked when Home is pressed, not inferred from an earlier auto-enter flag.
            params.setAutoEnterEnabled(!viewModel.uiState.value.isCarHardware && canEnterPictureInPicture())
        }
        return params.build()
    }

    private fun updatePictureInPicture() {
        if (!pipSupported || isFinishing || isDestroyed) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setPictureInPictureParams(pictureInPictureParams())
        val state = viewModel.uiState.value
        if (isInPictureInPictureMode &&
            (state.activePlayback == null || !viewModel.canShowVideoNow())
        ) {
            moveTaskToBack(true)
        }
    }

    override fun onStart() {
        super.onStart()
        viewModel.setAppVisible(true)
    }

    override fun onStop() {
        viewModel.setAppVisible(false)
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        viewModel.refreshNetworkState()
        viewModel.scanNewEpisodesIfNeeded()
        viewModel.syncIfDue()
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
