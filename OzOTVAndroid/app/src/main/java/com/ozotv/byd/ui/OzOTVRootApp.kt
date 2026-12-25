package com.ozotv.byd.ui

import com.ozotv.byd.l10n.tr
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.ChildCare
import androidx.compose.material.icons.rounded.DataSaverOn
import androidx.compose.material.icons.rounded.DirectionsCar
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.LocalParking
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.state.NavTab
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.formatDurationSeconds
import androidx.compose.material.icons.rounded.AutoAwesome
import com.ozotv.byd.ui.screens.CatalogScreen
import com.ozotv.byd.ui.screens.DiscoverScreen
import com.ozotv.byd.ui.screens.LoungeHomeScreen
import com.ozotv.byd.ui.screens.MovieDetailScreen
import com.ozotv.byd.ui.screens.PlayerScreen
import com.ozotv.byd.ui.screens.ProfilesScreen
import com.ozotv.byd.ui.screens.SearchScreen
import com.ozotv.byd.ui.screens.SeriesDetailScreen
import com.ozotv.byd.ui.screens.SettingsPinField
import com.ozotv.byd.ui.screens.SetupAndSettingsScreen
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.delay
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Composable
fun OzOTVRootApp(
    viewModel: OzOTVViewModel,
    state: OzOTVUiState,
    inPictureInPicture: Boolean,
    onPlaybackRunning: (Boolean) -> Unit
) {
    val palette = LocalOzPalette.current
    // Keeps each section's open category and scroll position while a title, the player or another section is shown.
    val pages = key(state.activeProvider.id, state.activeProfile.id) { rememberSaveableStateHolder() }
    var visits by key(state.activeProvider.id, state.activeProfile.id) { rememberSaveable { mutableStateOf(emptyMap<NavTab, Int>()) } }
    fun selectTab(tab: NavTab) {
        // Selecting the section you're already in goes back to its main page.
        if (tab == state.activeTab) {
            pages.removeState(tab.name)
            visits = visits + (tab to (visits[tab] ?: 0) + 1)
        }
        viewModel.selectTab(tab)
    }
    val catalog: @Composable (LibrarySection) -> Unit = { section ->
        // Only stable values: saved state is found by this key after Android recreates the activity.
        key(state.activeProvider.id, state.activeProfile.id, visits[state.activeTab]) {
            pages.SaveableStateProvider(state.activeTab.name) {
                CatalogScreen(section, state, viewModel, opensMainPage = state.activeTab in visits)
            }
        }
    }

    // Back-button handling across overlays
    BackHandler(
        enabled = state.activePlayback != null || state.selectedMovie != null || state.selectedSeries != null
    ) {
        when {
            state.activePlayback != null -> viewModel.closePlayback()
            state.selectedMovie != null -> viewModel.closeMovieDetails()
            state.selectedSeries != null -> viewModel.closeSeriesDetails()
        }
    }

    // Full-screen player overlay
    if (state.activePlayback != null) {
        // Playback controls and the seek bar run left to right in every language.
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            PlayerScreen(
                request = state.activePlayback,
                state = state,
                viewModel = viewModel,
                inPictureInPicture = inPictureInPicture,
                onPlaybackRunning = onPlaybackRunning
            )
        }
        return
    }
    if (inPictureInPicture) {
        Box(Modifier.fillMaxSize().background(Color.Black))
        return
    }

    // Parked-Mode Safety Gate on first entry (Car Mode only)
    if (state.isCarModeEffective && !state.parkedConfirmed) {
        ParkedSafetyGateScreen(
            onConfirmParked = { viewModel.confirmParked() },
            onAudioOnlyLive = {
                viewModel.confirmParked()
                viewModel.toggleDrivingAudioOnlyMode()
                val firstLive = state.filteredItems(LibrarySection.LIVE).firstOrNull()
                if (firstLive != null) {
                    viewModel.startPlayback(LibrarySection.LIVE, firstLive)
                } else {
                    viewModel.selectTab(NavTab.LIVE)
                }
            }
        )
        return
    }

    // Adaptive layout across Android phones, tablets, Android TV, and car infotainment screens
    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.background)
            .safeDrawingPadding()
    ) {
        val wideSettings = maxWidth >= 720.dp
        val isWidescreen = state.isTvDevice || wideSettings

        // One tree for both layouts, so turning a phone keeps the open page.
        Row(modifier = Modifier.fillMaxSize()) {
            if (isWidescreen) {
                BydLeftNavigationRail(
                    tabs = state.visibleTabs,
                    activeTab = state.activeTab,
                    deviceTag = when {
                        state.isTvDevice -> "TV"
                        state.isCarModeEffective -> "CAR"
                        else -> null
                    },
                    onSelectTab = ::selectTab
                )
            }
            Column(modifier = Modifier.weight(1f).fillMaxHeight()) {
                BydTopStatusBar(state = state, viewModel = viewModel, compact = !isWidescreen)
                Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                    MainScreenContent(state, viewModel, wideSettings, catalog)
                }
                if (!isWidescreen) {
                    BydPortraitBottomBar(
                        tabs = state.visibleTabs,
                        activeTab = state.activeTab,
                        onSelectTab = ::selectTab
                    )
                }
            }
        }
    }

    val switchSummary = state.providerSwitchSummary
    if (switchSummary != null) {
        AlertDialog(
            onDismissRequest = { viewModel.dismissProviderSwitchSummary() },
            title = { Text(switchSummary.headline, fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    switchSummary.details.forEach { line ->
                        Text(line, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { viewModel.dismissProviderSwitchSummary() }) {
                    Text("OK")
                }
            }
        )
    }
}

@Composable
private fun MainScreenContent(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    wideSettings: Boolean,
    catalog: @Composable (LibrarySection) -> Unit
) {
    when {
        state.selectedMovie != null -> MovieDetailScreen(state.selectedMovie, state, viewModel)
        state.selectedSeries != null -> SeriesDetailScreen(state.selectedSeries, state, viewModel)
        else -> when (state.activeTab) {
            NavTab.LOUNGE -> LoungeHomeScreen(state, viewModel)
            NavTab.DISCOVER -> DiscoverScreen(state, viewModel)
            NavTab.LIVE -> catalog(LibrarySection.LIVE)
            NavTab.MOVIES -> catalog(LibrarySection.MOVIES)
            NavTab.SERIES -> catalog(LibrarySection.SERIES)
            NavTab.SEARCH -> SearchScreen(state, viewModel)
            NavTab.PROFILES -> ProfilesScreen(state, viewModel)
            NavTab.SETTINGS -> SettingsRoute(state, viewModel, wideSettings)
        }
    }
}

@Composable
private fun SettingsRoute(state: OzOTVUiState, viewModel: OzOTVViewModel, wide: Boolean) {
    if (!state.activeProfile.isKids) {
        SetupAndSettingsScreen(state, viewModel, wide)
        return
    }

    val palette = LocalOzPalette.current
    val adultProfile = state.profiles.firstOrNull { !it.isKids }
    var pin by remember(state.activeProfile.id) { mutableStateOf("") }
    var incorrectPin by remember(state.activeProfile.id) { mutableStateOf(false) }
    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(tr("Settings are locked in Kids Mode"), style = MaterialTheme.typography.headlineSmall)
        if (adultProfile != null && viewModel.hasCustomParentalPin()) {
            Text(tr("Enter the Parental PIN to switch to {1} and open Settings.", adultProfile.name))
            SettingsPinField(tr("Parental PIN"), pin, incorrectPin, Modifier.width(240.dp)) {
                pin = it
                incorrectPin = false
            }
            if (incorrectPin) Text(tr("Incorrect PIN."), color = palette.danger)
            CarPrimaryButton(
                text = tr("Unlock Settings"),
                enabled = pin.length == 4,
                onClick = {
                    incorrectPin = !(viewModel.verifyParentalPin(pin) && viewModel.switchProfile(adultProfile, pin))
                    pin = ""
                }
            )
        } else {
            Text(tr("Switch to an adult profile to manage settings."), color = palette.textSecondary)
            CarSecondaryButton(text = tr("Go to Profiles"), onClick = { viewModel.selectTab(NavTab.PROFILES) })
        }
    }
}

@Composable
private fun ParkedSafetyGateScreen(
    onConfirmParked: () -> Unit,
    onAudioOnlyLive: () -> Unit
) {
    val palette = LocalOzPalette.current
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.background)
            .safeDrawingPadding()
            .padding(32.dp),
        contentAlignment = Alignment.Center
    ) {
        Surface(
            modifier = Modifier.fillMaxWidth(0.76f),
            shape = RoundedCornerShape(28.dp),
            color = palette.surface,
            border = BorderStroke(1.5.dp, palette.accent.copy(alpha = 0.6f))
        ) {
            Column(
                modifier = Modifier.padding(34.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(18.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(76.dp)
                        .clip(CircleShape)
                        .background(palette.accentContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Rounded.LocalParking,
                        contentDescription = null,
                        tint = palette.accent,
                        modifier = Modifier.size(42.dp)
                    )
                }

                Text(
                    text = tr("OzOTV · Car Mode"),
                    style = MaterialTheme.typography.headlineLarge,
                    color = palette.textPrimary,
                    textAlign = TextAlign.Center
                )

                Text(
                    text = tr("Video playback and catalog browsing are designed exclusively for parked breaks and charging stops. Always keep your eyes on the road while driving."),
                    style = MaterialTheme.typography.bodyLarge,
                    color = palette.textSecondary,
                    textAlign = TextAlign.Center
                )

                Spacer(Modifier.height(6.dp))

                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    CarPrimaryButton(
                        text = tr("Vehicle Is Parked · Continue"),
                        icon = Icons.Rounded.Bolt,
                        onClick = onConfirmParked
                    )
                    CarSecondaryButton(
                        text = tr("Driving · Audio-Only Live"),
                        icon = Icons.Rounded.Headphones,
                        onClick = onAudioOnlyLive
                    )
                }
            }
        }
    }
}

@Composable
private fun BydLeftNavigationRail(
    tabs: List<NavTab>,
    activeTab: NavTab,
    deviceTag: String?,
    onSelectTab: (NavTab) -> Unit
) {
    val palette = LocalOzPalette.current
    Surface(
        modifier = Modifier
            .width(106.dp)
            .fillMaxHeight(),
        color = palette.surface,
        border = BorderStroke(1.dp, palette.border)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(vertical = 16.dp, horizontal = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(
                text = "OzOTV",
                style = MaterialTheme.typography.titleMedium,
                color = palette.accent,
                fontWeight = FontWeight.ExtraBold
            )
            if (deviceTag != null) {
                Text(
                    text = deviceTag,
                    style = MaterialTheme.typography.labelMedium,
                    color = palette.textSecondary
                )
            }
            Spacer(Modifier.height(8.dp))

            tabs.forEach { tab ->
                val selected = tab == activeTab
                var focused by remember { mutableStateOf(false) }
                Surface(
                    onClick = { onSelectTab(tab) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(64.dp)
                        .onFocusChanged { focused = it.isFocused },
                    shape = RoundedCornerShape(16.dp),
                    color = when {
                        selected -> palette.accentContainer
                        focused -> palette.surfaceElevated
                        else -> Color.Transparent
                    },
                    border = if (focused) BorderStroke(2.dp, palette.accent) else null
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center
                    ) {
                        Icon(
                            imageVector = iconForTab(tab),
                            contentDescription = tr(tab.title),
                            tint = if (selected || focused) palette.accent else palette.textSecondary,
                            modifier = Modifier.size(24.dp)
                        )
                        Spacer(Modifier.height(3.dp))
                        Text(
                            text = tr(tab.title),
                            style = MaterialTheme.typography.labelMedium,
                            color = if (selected || focused) palette.textPrimary else palette.textSecondary,
                            maxLines = 1
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun BydPortraitBottomBar(
    tabs: List<NavTab>,
    activeTab: NavTab,
    onSelectTab: (NavTab) -> Unit
) {
    val palette = LocalOzPalette.current
    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = palette.surface,
        border = BorderStroke(1.dp, palette.border)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(vertical = 8.dp, horizontal = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            tabs.forEach { tab ->
                val selected = tab == activeTab
                Column(
                    modifier = Modifier
                        .clip(RoundedCornerShape(12.dp))
                        .background(if (selected) palette.accentContainer.copy(alpha = 0.5f) else Color.Transparent)
                        .clickable { onSelectTab(tab) }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(
                        imageVector = iconForTab(tab),
                        contentDescription = tr(tab.title),
                        tint = if (selected) palette.accent else palette.textSecondary,
                        modifier = Modifier.size(22.dp)
                    )
                    Text(
                        text = tr(tab.title),
                        style = MaterialTheme.typography.labelMedium,
                        color = if (selected) palette.accent else palette.textSecondary,
                        maxLines = 1
                    )
                }
            }
        }
    }
}

@Composable
private fun BydTopStatusBar(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    compact: Boolean = false
) {
    val palette = LocalOzPalette.current
    var clockText by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        val formatter = SimpleDateFormat("HH:mm", Locale.getDefault())
        while (true) {
            clockText = formatter.format(Date())
            delay(15_000L)
        }
    }

    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = palette.surface.copy(alpha = 0.85f),
        border = BorderStroke(1.dp, palette.border)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = if (compact) 14.dp else 20.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.weight(1f)
            ) {
                if (state.isCarModeEffective) {
                    Surface(shape = RoundedCornerShape(10.dp), color = Color(0xFF0E3426)) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp)
                        ) {
                            Icon(
                                if (state.drivingAudioOnlyMode) Icons.Rounded.DirectionsCar else Icons.Rounded.LocalParking,
                                contentDescription = null,
                                tint = if (state.drivingAudioOnlyMode) palette.warning else palette.success,
                                modifier = Modifier.size(16.dp)
                            )
                            Text(
                                text = if (state.drivingAudioOnlyMode) tr("AUDIO-ONLY") else tr("PARKED"),
                                style = MaterialTheme.typography.labelMedium,
                                color = Color.White,
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                } else if (compact) {
                    Text(
                        text = "OzOTV",
                        style = MaterialTheme.typography.titleMedium,
                        color = palette.accent,
                        fontWeight = FontWeight.ExtraBold
                    )
                }

                if (!compact) {
                    Text(
                        text = state.activeProvider.name,
                        style = MaterialTheme.typography.titleMedium,
                        color = palette.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }

                if (state.isLowDataEffective) {
                    Surface(shape = RoundedCornerShape(10.dp), color = palette.accentContainer) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            Icon(Icons.Rounded.DataSaverOn, contentDescription = null, tint = palette.accent, modifier = Modifier.size(16.dp))
                            Text("LOW DATA", style = MaterialTheme.typography.labelMedium, color = palette.accent)
                        }
                    }
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                TopBarChargingTimerPill(viewModel = viewModel)

                Surface(
                    onClick = { viewModel.selectTab(NavTab.PROFILES) },
                    shape = RoundedCornerShape(12.dp),
                    color = palette.surfaceElevated,
                    border = BorderStroke(1.dp, palette.border)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Icon(
                            if (state.activeProfile.isKids) Icons.Rounded.ChildCare else Icons.Rounded.Person,
                            contentDescription = null,
                            tint = Color(state.activeProfile.avatarColorHex),
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = state.activeProfile.name,
                            style = MaterialTheme.typography.labelLarge,
                            color = palette.textPrimary,
                            maxLines = 1
                        )
                    }
                }

                if (state.isTvDevice || state.isCarModeEffective) {
                    Text(
                        text = clockText,
                        style = MaterialTheme.typography.titleLarge,
                        color = palette.textPrimary,
                        fontWeight = FontWeight.Bold
                    )
                }
            }
        }
    }
}

@Composable
private fun TopBarChargingTimerPill(viewModel: OzOTVViewModel) {
    val palette = LocalOzPalette.current
    val timer by viewModel.chargingTimerState.collectAsState()
    val secs = timer.remainingSec ?: return
    Surface(
        onClick = { viewModel.selectTab(NavTab.LOUNGE) },
        shape = RoundedCornerShape(10.dp),
        color = if (timer.completed) palette.success else palette.accentContainer
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp)
        ) {
            Icon(Icons.Rounded.Bolt, contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
            Text(
                text = if (timer.completed) "DONE" else formatDurationSeconds(secs),
                style = MaterialTheme.typography.labelMedium,
                color = Color.White,
                fontWeight = FontWeight.Bold
            )
        }
    }
}

private fun iconForTab(tab: NavTab): ImageVector = when (tab) {
    NavTab.LOUNGE -> Icons.Rounded.Home
    NavTab.DISCOVER -> Icons.Rounded.AutoAwesome
    NavTab.LIVE -> Icons.Rounded.LiveTv
    NavTab.MOVIES -> Icons.Rounded.Movie
    NavTab.SERIES -> Icons.Rounded.Tv
    NavTab.SEARCH -> Icons.Rounded.Search
    NavTab.PROFILES -> Icons.Rounded.Person
    NavTab.SETTINGS -> Icons.Rounded.Settings
}
