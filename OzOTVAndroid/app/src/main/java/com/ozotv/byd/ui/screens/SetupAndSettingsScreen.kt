package com.ozotv.byd.ui.screens

import com.ozotv.byd.l10n.LocalLanguage
import com.ozotv.byd.l10n.L10n
import com.ozotv.byd.l10n.tr
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.ozotv.byd.BuildConfig
import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.state.NavTab
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.QrCodeView
import com.ozotv.byd.ui.theme.LocalOzPalette
import com.ozotv.byd.data.TraktConfig
import androidx.compose.runtime.collectAsState
import com.ozotv.byd.ui.components.DownloadList
import androidx.compose.ui.platform.LocalContext
import com.ozotv.byd.ui.theme.paletteFor

private data class ProviderConfirmation(
    val message: String,
    val button: String,
    val title: String,
    val destructive: Boolean = false,
    val confirm: () -> Unit
)

private enum class SettingsCategory(val title: String) {
    PROVIDERS("Providers & Guide"),
    PLAYBACK("Playback"),
    AUDIO("Audio & Subtitles"),
    APPEARANCE("Appearance & Car Mode"),
    PROFILES("Profiles & Parental"),
    DOWNLOADS("Downloads"),
    ABOUT("About & Reset")
}

@Composable
fun SetupAndSettingsScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    wide: Boolean
) {
    SettingsScreen(state, viewModel, wide)
}

@Composable
private fun SetupScreen(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Text(tr("Provider Setup"), style = MaterialTheme.typography.headlineMedium)
        Text(tr("Connect an Xtream Codes account or M3U playlist, or preview OzOTV with legal Demo Streams."))
        ProviderSettings(state, viewModel, setup = true)
    }
}

@Composable
private fun SettingsScreen(state: OzOTVUiState, viewModel: OzOTVViewModel, wide: Boolean) {
    var selected by rememberSaveable { mutableStateOf<SettingsCategory?>(null) }
    val category = selected ?: SettingsCategory.PROVIDERS
    BackHandler(enabled = !wide && selected != null) { selected = null }

    if (wide) {
        Row(modifier = Modifier.fillMaxSize()) {
            Surface(
                modifier = Modifier.width(220.dp).fillMaxHeight(),
                color = LocalOzPalette.current.surface
            ) {
                SettingsCategories(category) { selected = it }
            }
            SettingsDetails(category, state, viewModel, Modifier.weight(1f).fillMaxHeight())
        }
    } else if (selected == null) {
        SettingsCategories(null) { selected = it }
    } else {
        SettingsDetails(category, state, viewModel, Modifier.fillMaxSize(), onBack = { selected = null })
    }
}

@Composable
private fun SettingsCategories(selected: SettingsCategory?, onSelect: (SettingsCategory) -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text(tr("Settings"), style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(bottom = 8.dp))
        SettingsCategory.entries.forEach { category ->
            SettingsRow(
                title = tr(category.title),
                value = if (selected == null) "›" else null,
                selectedOption = selected?.let { it == category },
                onClick = { onSelect(category) }
            )
        }
    }
}

@Composable
private fun SettingsDetails(
    category: SettingsCategory,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    modifier: Modifier,
    onBack: (() -> Unit)? = null
) {
    key(category) {
        Column(modifier.padding(horizontal = 20.dp)) {
            if (onBack != null) TextButton(onClick = onBack) { Text(tr("‹ Back to Settings")) }
            Text(
                tr(category.title),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.padding(top = if (onBack == null) 16.dp else 0.dp, bottom = 12.dp)
            )
            Column(
                modifier = Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                when (category) {
                    SettingsCategory.PROVIDERS -> ProviderSettings(state, viewModel)
                    SettingsCategory.PLAYBACK -> PlaybackSettings(state, viewModel)
                    SettingsCategory.AUDIO -> AudioSettings(state, viewModel)
                    SettingsCategory.APPEARANCE -> AppearanceSettings(state, viewModel)
                    SettingsCategory.PROFILES -> ProfileSettings(state, viewModel)
                    SettingsCategory.DOWNLOADS -> DownloadSettings(state, viewModel)
                    SettingsCategory.ABOUT -> AboutSettings(viewModel)
                }
            }
        }
    }
}

@Composable
private fun ProviderSettings(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    setup: Boolean = false
) {
    val language = LocalLanguage.current
    val confirmTitle = tr("Confirm provider change")
    val switchLabel = tr("Switch")
    val demoLabel = tr("Use Demo Streams")
    val palette = LocalOzPalette.current
    var draft by remember { mutableStateOf<ProviderProfile?>(null) }
    var original by remember { mutableStateOf<ProviderProfile?>(null) }
    var formError by remember { mutableStateOf<String?>(null) }
    var confirmation by remember { mutableStateOf<ProviderConfirmation?>(null) }
    var saving by remember { mutableStateOf(false) }
    val savedProviders = state.providers.filter { it.sourceType != ProviderSourceType.DEMO }
    fun labelFor(provider: ProviderProfile): String {
        val label = provider.connectionLabel
        val matches = savedProviders.filter { it.name == provider.name && it.connectionLabel == label }
        return if (matches.size > 1) "$label · ${matches.indexOf(provider) + 1}" else label
    }

    LaunchedEffect(state.pairedProvider, draft == null, saving) {
        if (draft == null && !saving) {
            state.pairedProvider?.let {
                original = null
                draft = it
                formError = null
                viewModel.clearPairedProvider()
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose { viewModel.stopPhonePairing() }
    }

    draft?.let { value ->
        if (confirmation == null) {
            val editing = original
            val validation = ProviderProfile.saveError(value, editing, state.providers)
            val button = if (editing == null) tr("Save & Connect") else tr("Save Changes")
            val clean = value.copy(name = value.name.trim().ifEmpty { value.defaultName }).let { profile ->
                if (profile.sourceType == ProviderSourceType.M3U) {
                    profile.copy(server = "", username = "", password = "", m3uUrl = profile.m3uUrl.trim())
                } else {
                    profile.copy(server = profile.server.trim(), username = profile.username.trim(), m3uUrl = "")
                }
            }
            fun update(profile: ProviderProfile) {
                draft = profile
                formError = null
            }
            fun close() {
                draft = null
                formError = null
            }
            fun save() {
                saving = true
                viewModel.saveProvider(clean, editing) { error ->
                    saving = false
                    formError = error
                    if (error == null) close()
                }
            }
            AlertDialog(
                onDismissRequest = { if (!saving) close() },
                title = { Text(if (editing == null) tr("Add Provider") else tr("Edit Provider")) },
                text = {
                    Column(
                        modifier = Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(
                            if (editing == null) tr("Adding saves the connection and makes it active.")
                            else tr("Editing replaces the saved details. If this provider is active and its connection changed, OzOTV reconnects.")
                        )
                        Row(
                            modifier = Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            CarChip("Xtream Codes", selected = value.sourceType == ProviderSourceType.XTREAM, onClick = {
                                if (!saving) update(value.copy(sourceType = ProviderSourceType.XTREAM))
                            })
                            CarChip("M3U/M3U8", selected = value.sourceType == ProviderSourceType.M3U, onClick = {
                                if (!saving) update(value.copy(sourceType = ProviderSourceType.M3U))
                            })
                        }
                        OutlinedTextField(
                            value.name, { update(value.copy(name = it)) }, modifier = Modifier.fillMaxWidth(),
                            enabled = !saving, label = { Text(tr("Display name (optional)")) }, singleLine = true
                        )
                        if (value.sourceType == ProviderSourceType.XTREAM) {
                            OutlinedTextField(
                                value.server, { update(value.copy(server = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text(tr("Server URL")) }, singleLine = true
                            )
                            OutlinedTextField(
                                value.username, { update(value.copy(username = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text(tr("Username")) }, singleLine = true
                            )
                            OutlinedTextField(
                                value.password, { update(value.copy(password = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text(tr("Password")) }, singleLine = true,
                                visualTransformation = PasswordVisualTransformation()
                            )
                        } else {
                            OutlinedTextField(
                                value.m3uUrl, { update(value.copy(m3uUrl = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text(tr("Playlist URL")) }, singleLine = true
                            )
                        }
                        OutlinedTextField(
                            value.guideUrl, { update(value.copy(guideUrl = it)) }, modifier = Modifier.fillMaxWidth(),
                            enabled = !saving, label = { Text(tr("TV guide link (XMLTV, optional)")) }, singleLine = true
                        )
                        (validation ?: formError)?.let { Text(it, color = palette.danger) }
                        if (saving) CircularProgressIndicator()
                    }
                },
                confirmButton = {
                    TextButton(enabled = validation == null && !saving && !state.isSwitchingProvider, onClick = {
                        when {
                            editing != null -> {
                                val effect = if (editing.id == state.activeProvider.id && !clean.hasSameConnection(editing)) {
                                    L10n.text("OzOTV will connect with the new details.", language)
                                } else L10n.text("The active provider will not change.", language)
                                confirmation = ProviderConfirmation(
                                    "${L10n.text("Replace the saved details for {1}?", language, editing.name)}\n${labelFor(editing)}\n$effect", button, confirmTitle, confirm = ::save
                                )
                            }
                            savedProviders.isNotEmpty() -> confirmation = ProviderConfirmation(
                                L10n.text("This saves the new provider and uses it instead of {1}.", language, state.activeProvider.name), button, confirmTitle, confirm = ::save
                            )
                            else -> save()
                        }
                    }) { Text(button) }
                },
                dismissButton = { TextButton(onClick = ::close, enabled = !saving) { Text(tr("Cancel")) } }
            )
        }
    }

    confirmation?.let { action ->
        SettingsConfirmation(
            action.title, action.message, action.button, action.destructive,
            onDismiss = { confirmation = null },
            onConfirm = action.confirm
        )
    }

    val active = state.activeProvider
    val canChangeProvider = !saving && !state.isSwitchingProvider
    fun openForm(provider: ProviderProfile?) {
        original = provider
        formError = null
        draft = provider ?: ProviderProfile("", "", ProviderSourceType.XTREAM)
    }

    fun confirmRemove(provider: ProviderProfile) {
        val isActive = provider.id == active.id
        val next = state.providers.firstOrNull { it.id != provider.id } ?: DemoCatalog.demoProvider
        val shared = savedProviders.any { it.id != provider.id && it.accountKey == provider.accountKey }
        val deletion = if (shared) {
            L10n.text("The saved connection will be deleted. Library and profile data shared with another saved provider will be kept.", language)
        } else {
            L10n.text("This deletes the saved connection, cached library, and favourites, Watch Later, and watch history for this provider across all profiles.", language)
        }
        val effect = when {
            !isActive -> L10n.text("The active provider will not change.", language)
            next.sourceType == ProviderSourceType.DEMO -> L10n.text("OzOTV will switch to Demo Streams.", language)
            else -> L10n.text("OzOTV will switch to {1}, or to Demo Streams if it can’t connect.", language, next.name)
        }
        confirmation = ProviderConfirmation(
            "${provider.name} · ${labelFor(provider)}\n\n$deletion $effect",
            button = if (isActive) L10n.text("Sign Out", language) else L10n.text("Remove", language),
            title = if (isActive) L10n.text("Sign out of this provider?", language) else L10n.text("Remove saved provider?", language),
            destructive = true
        ) { viewModel.removeProvider(provider) }
    }

    if (!setup) {
        Text(tr("Active Provider"), style = MaterialTheme.typography.labelLarge, color = palette.accent)
        Text(active.name, style = MaterialTheme.typography.titleLarge)
        if (active.sourceType != ProviderSourceType.DEMO) {
            Text(labelFor(active), color = palette.textSecondary)
            state.accountInfo?.let { info ->
                Text(
                    tr("Account {1}", info.status) + (info.maxConnections?.let { " · ${tr("Max {1} connections", it)}" } ?: ""),
                    style = MaterialTheme.typography.bodyMedium,
                    color = palette.textSecondary
                )
            }
            SettingsRow(tr("Edit Provider"), enabled = canChangeProvider) { openForm(active) }
        }
        savedProviders.filterNot { it.id == active.id }.forEach { provider ->
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = palette.surfaceElevated
            ) {
                Column(modifier = Modifier.padding(12.dp)) {
                    Text(provider.name, style = MaterialTheme.typography.titleMedium)
                    Text(labelFor(provider), style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                    Row(modifier = Modifier.horizontalScroll(rememberScrollState())) {
                        TextButton(enabled = canChangeProvider, onClick = {
                            confirmation = ProviderConfirmation(
                                "${L10n.text("Use {1} instead of {2}?", language, provider.name, active.name)}\n${labelFor(provider)}", switchLabel, confirmTitle
                            ) { viewModel.selectProvider(provider) }
                        }) { Text(tr("Switch")) }
                        TextButton(enabled = canChangeProvider, onClick = { openForm(provider) }) { Text(tr("Edit")) }
                        TextButton(enabled = canChangeProvider, onClick = { confirmRemove(provider) }) {
                            Text(tr("Remove"), color = palette.danger)
                        }
                    }
                }
            }
        }
    }

    CarPrimaryButton(text = tr("Add Provider"), enabled = canChangeProvider, onClick = { openForm(null) })
    Text(tr("Quick Phone Pairing (QR)"), style = MaterialTheme.typography.titleMedium)
    Text(
        tr("Connect both devices to the same Wi-Fi or hotspot, scan the code, then review and save the provider here."),
        style = MaterialTheme.typography.bodyMedium,
        color = palette.textSecondary
    )
    state.pairingStatus?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
    val pairingUrl = state.pairingUrl
    if (pairingUrl != null) {
        QrCodeView(content = pairingUrl, size = 180.dp)
        CarSecondaryButton(tr("Stop Pairing"), icon = Icons.Rounded.Stop, onClick = viewModel::stopPhonePairing)
    } else {
        CarPrimaryButton(
            text = tr("Start QR Pairing"),
            icon = Icons.Rounded.QrCode2,
            enabled = canChangeProvider,
            onClick = viewModel::startPhonePairing
        )
    }

    if (setup) {
        SettingsRow(tr("Continue with Demo Streams")) { viewModel.selectTab(NavTab.LOUNGE) }
    } else {
        SettingsRow(tr("Refresh Library Now"), enabled = canChangeProvider) { viewModel.loadLibrary(forceRefresh = true) }
        SettingChoice(
            tr("Default Category Sort"),
            state.settings.defaultCategorySortAlpha,
            listOf(false to tr("Provider Order"), true to "A–Z")
        ) { alpha -> viewModel.updateSettings { it.copy(defaultCategorySortAlpha = alpha) } }
        if (active.sourceType != ProviderSourceType.DEMO) {
            SettingsRow(tr("Try Demo Streams"), enabled = canChangeProvider) {
                confirmation = ProviderConfirmation(
                    L10n.text("Use Demo Streams instead of {1}? Your provider will stay saved.", language, active.name), demoLabel, confirmTitle
                ) { viewModel.selectProvider(DemoCatalog.demoProvider) }
            }
            SettingsRow(tr("Sign Out"), enabled = canChangeProvider, destructive = true) { confirmRemove(active) }
        }
    }
}

@Composable
private fun PlaybackSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val settings = state.settings
    SettingChoice(
        tr("Live Buffer"), settings.liveBufferMs,
        listOf(600 to tr("Low Latency (0.6s)"), 1500 to tr("Balanced (1.5s)"), 3000 to tr("Stable (3.0s)"), 5000 to tr("Max Stability (5.0s)"))
    ) { ms -> viewModel.updateSettings { it.copy(liveBufferMs = ms) } }
    SettingsToggle(tr("Auto-Play Next Episode"), settings.autoPlayNextEpisode, viewModel::setAutoPlayNextEpisode)
    SettingChoice(
        tr("Skip Interval"), settings.skipStepSeconds,
        listOf(15, 30, 60, 120).map { it to "${it}s" },
    ) { seconds -> viewModel.updateSettings { it.copy(skipStepSeconds = seconds) } }
    SettingChoice(tr("Data Saver"), settings.lowDataMode, LowDataMode.entries.map { it to tr(it.displayName) }, onSelect = viewModel::setLowDataMode)
    Text(
        tr(settings.lowDataMode.subtitle) + if (state.isNetworkMetered) " · ${tr("Metered network detected")}" else "",
        style = MaterialTheme.typography.bodyMedium,
        color = LocalOzPalette.current.textSecondary
    )
}

@Composable
private fun trackLanguages(): List<Pair<String, String>> = listOf(
    "system" to tr("System"), "en" to tr("English"), "ar" to tr("Arabic"), "fr" to tr("French"),
    "es" to tr("Spanish"), "de" to tr("German"), "tr" to tr("Turkish")
)

@Composable
private fun AudioSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val settings = state.settings
    SettingChoice(tr("Preferred Audio Language"), settings.preferredAudioLanguage, trackLanguages()) { code ->
        viewModel.updateSettings { it.copy(preferredAudioLanguage = code) }
    }
    SettingChoice(tr("Preferred Subtitles"), settings.preferredSubtitleLanguage, listOf("off" to tr("Off")) + trackLanguages()) { code ->
        viewModel.updateSettings { it.copy(preferredSubtitleLanguage = code) }
    }
    SettingChoice(tr("Subtitle Size"), settings.subtitleSize, listOf("small" to tr("Small"), "medium" to tr("Medium"), "large" to tr("Large"))) { size ->
        viewModel.updateSettings { it.copy(subtitleSize = size) }
    }
    SettingChoice(
        tr("Subtitle Color"), settings.subtitleColor,
        listOf("white" to tr("White"), "yellow" to tr("Yellow"), "cyan" to tr("Cyan"), "green" to tr("Green"))
    ) { color -> viewModel.updateSettings { it.copy(subtitleColor = color) } }
    SettingChoice(
        tr("Subtitle Background"), settings.subtitleBackground, listOf(0 to tr("None"), 128 to "50%", 204 to "80%", 255 to "100%")
    ) { opacity -> viewModel.updateSettings { it.copy(subtitleBackground = opacity) } }
}

@Composable
private fun AppearanceSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    var confirmDisableDriveAudio by remember { mutableStateOf(false) }
    SettingChoice(tr("Language"), state.settings.appLanguage, listOf("system" to tr("System")) + L10n.languages.toList()) { code ->
        viewModel.updateSettings { it.copy(appLanguage = code) }
    }
    SettingChoice(
        tr("Open App To"), state.settings.startScreen,
        listOf("home" to tr("Home"), "live" to tr("Live TV"), "movies" to tr("Movies"), "series" to tr("Series"), "favourites" to tr("Favourite Channels"), "lastChannel" to tr("Recent Channels"))
    ) { screen -> viewModel.updateSettings { it.copy(startScreen = screen) } }
    SettingsToggle(
        tr("Show Discover Tab"), state.settings.showDiscover,
        { on -> viewModel.updateSettings { it.copy(showDiscover = on) } },
        description = tr("Suggests movies and series from your provider. Picks are made on this device.")
    )
    val rejected = state.profileData.dismissedIds.size + state.profileData.taste.dislikedIds.size
    if (rejected > 0) SettingsRow(tr("Reset Not Interested"), value = "$rejected") { viewModel.resetNotInterested() }
    SettingChoice(
        tr("Accent Theme"), state.settings.theme,
        OzAccentTheme.entries.map { it to tr(it.displayName) },
        swatch = { paletteFor(it).accent },
        onSelect = viewModel::setTheme
    )
    SettingsToggle(
        tr("Car Mode"), state.isCarModeEffective, viewModel::setCarModeEnabled,
        description = tr("Shows car controls and the charging timer. Turning this off does not remove the Park requirement on car head units.")
    )
    if (state.isCarHardware) {
        SettingsToggle(
            tr("Automatic audio-only while driving"), state.settings.automaticDriveAudio,
            onCheckedChange = { if (it) viewModel.setAutomaticDriveAudio(true) else confirmDisableDriveAudio = true },
            description = tr("Keep listening outside Park. When off, playback pauses. Video and Picture in Picture require verified Park.")
        )
        if (state.vehicleGear == VehicleGear.UNKNOWN) {
            Text(
                tr("The gear can't be read right now, so OzOTV won't show video. On BYD cars, keep the OzO Assist app running."),
                color = LocalOzPalette.current.warning,
                style = MaterialTheme.typography.bodyMedium
            )
        }
    }
    if (confirmDisableDriveAudio) {
        SettingsConfirmation(
            tr("Turn off automatic driving audio?"),
            tr("Playback will pause outside Park or when the gear cannot be verified. Video and Picture in Picture will still be blocked."),
            tr("Turn Off"),
            onDismiss = { confirmDisableDriveAudio = false },
            onConfirm = { viewModel.setAutomaticDriveAudio(false) }
        )
    }
}

@Composable
private fun ProfileSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val language = LocalLanguage.current
    val hasPin = viewModel.hasCustomParentalPin()
    var editPin by remember { mutableStateOf(false) }
    var clearHistory by remember { mutableStateOf(false) }

    SettingsRow(tr("Manage Profiles")) { viewModel.selectTab(NavTab.PROFILES) }
    SettingsToggle(
        tr("Sync with iPhone and Apple TV"), state.settings.deviceSyncEnabled,
        { on -> viewModel.updateSettings { it.copy(deviceSyncEnabled = on) } },
        description = tr("Shares Up Next, watched episodes, favourites, profiles and settings. Both devices need OzOTV open on the same Wi-Fi with the same provider. Use Sync Now once to connect them; after that it's automatic.")
    )
    SettingsRow(
        tr("Sync Now"),
        value = when {
            state.isSyncingDevices -> tr("Syncing…")
            state.devicesSyncedAtMs == 0L -> tr("Never")
            else -> listOfNotNull(
                state.devicesSyncedWith,
                android.text.format.DateUtils.getRelativeTimeSpanString(state.devicesSyncedAtMs).toString()
            ).joinToString(" · ")
        },
        enabled = !state.isSyncingDevices
    ) { viewModel.syncNow() }
    state.devicesSyncError?.let { Text(it, color = LocalOzPalette.current.warning, style = MaterialTheme.typography.bodyMedium) }
    SettingsRow(tr("Parental PIN"), value = if (hasPin) tr("Set") else tr("Not set")) { editPin = true }
    TraktSettings(viewModel)
    SettingsRow(tr("Clear Watch History"), destructive = true) { clearHistory = true }

    if (editPin) {
        var currentPin by remember { mutableStateOf("") }
        var newPin by remember { mutableStateOf("") }
        var error by remember { mutableStateOf<String?>(null) }
        val removing = hasPin && newPin.isEmpty()
        val invalidNewPin = newPin == "0000"
        AlertDialog(
            onDismissRequest = { editPin = false },
            title = { Text(if (hasPin) tr("Change Parental PIN") else tr("Set Parental PIN")) },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    if (hasPin) {
                        SettingsPinField(tr("Current PIN"), currentPin, error != null, Modifier.fillMaxWidth(), allowLegacyDigits = true) {
                            currentPin = it
                            error = null
                        }
                    }
                    SettingsPinField(tr("New PIN (4 digits)"), newPin, invalidNewPin, Modifier.fillMaxWidth()) {
                        newPin = it
                        error = null
                    }
                    if (hasPin) Text(tr("Leave the new PIN blank to remove it."))
                    if (invalidNewPin) Text(tr("Choose a PIN other than four zeros."), color = LocalOzPalette.current.danger)
                    error?.let { Text(it, color = LocalOzPalette.current.danger) }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !invalidNewPin && (!hasPin || currentPin.length == 4) && (newPin.length == 4 || removing),
                    onClick = {
                        if (viewModel.updateParentalPin(currentPin, newPin)) editPin = false
                        else error = L10n.text("Could not update the PIN. Check the current PIN and try again.", language)
                    }
                ) {
                    if (removing) Text(tr("Remove PIN"), color = LocalOzPalette.current.danger) else Text(tr("Save PIN"))
                }
            },
            dismissButton = { TextButton(onClick = { editPin = false }) { Text(tr("Cancel")) } }
        )
    }
    if (clearHistory) {
        SettingsConfirmation(
            tr("Clear watch history?"),
            tr("This clears Continue Watching and playback progress for {1} on {2}.", state.activeProfile.name, state.activeProvider.name),
            tr("Clear History"),
            destructive = true,
            onDismiss = { clearHistory = false },
            onConfirm = viewModel::clearWatchHistory
        )
    }
}

@Composable
private fun TraktSettings(viewModel: OzOTVViewModel) {
    val config by viewModel.trakt.collectAsState()
    var draft by remember { mutableStateOf<TraktConfig?>(null) }
    SettingsRow(tr("Trakt.tv Sync"), value = if (config.isReady) tr("Connected") else tr("Off")) { draft = config }
    draft?.let { value ->
        AlertDialog(
            onDismissRequest = { draft = null },
            title = { Text(tr("Trakt.tv Sync")) },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(tr("Auto-scrobble movies and episodes to your Trakt account"))
                    OutlinedTextField(
                        value.clientId, { draft = value.copy(clientId = it) }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text("Client ID") }
                    )
                    OutlinedTextField(
                        value.accessToken, { draft = value.copy(accessToken = it) }, modifier = Modifier.fillMaxWidth(), singleLine = true,
                        label = { Text("Access Token") }, visualTransformation = PasswordVisualTransformation()
                    )
                }
            },
            confirmButton = {
                TextButton(enabled = value.clientId.isNotBlank() && value.accessToken.isNotBlank(), onClick = {
                    viewModel.updateTrakt(value.copy(enabled = true))
                    draft = null
                }) { Text(tr("Save")) }
            },
            dismissButton = {
                if (config.isReady) TextButton(onClick = { viewModel.updateTrakt(TraktConfig()); draft = null }) { Text(tr("Disconnect"), color = LocalOzPalette.current.danger) }
                else TextButton(onClick = { draft = null }) { Text(tr("Cancel")) }
            }
        )
    }
}

@Composable
private fun DownloadSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val palette = LocalOzPalette.current
    val used = state.downloads.sumOf { it.bytesWritten }
    SettingsToggle(
        tr("Download on Mobile Data"), state.settings.downloadOnMobileData,
        { on -> viewModel.updateSettings { it.copy(downloadOnMobileData = on) } },
        description = tr("When off, downloads wait for Wi-Fi. A phone hotspot counts as mobile data.")
    )
    Text(
        tr("Downloads run while OzOTV is open and wait while something is streaming. Unfinished ones continue where they stopped."),
        style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary
    )
    if (state.downloads.isEmpty()) {
        Text(tr("Nothing downloaded yet. Use the download button on a movie or episode."), color = palette.textSecondary)
    } else {
        Text(tr("{1} used", android.text.format.Formatter.formatShortFileSize(LocalContext.current, used)), style = MaterialTheme.typography.titleSmall)
        DownloadList(state, viewModel)
    }
}

@Composable
private fun AboutSettings(viewModel: OzOTVViewModel) {
    var reset by remember { mutableStateOf(false) }
    Text(tr("Version {1}", BuildConfig.VERSION_NAME), style = MaterialTheme.typography.titleMedium)
    Text(
        tr("OzOTV is a media player only. It does not host, provide, or sell channels or playlists. When used in a vehicle, video playback and browsing are intended only while safely parked."),
        style = MaterialTheme.typography.bodyMedium,
        color = LocalOzPalette.current.textSecondary
    )
    SettingsRow(tr("Reset All Settings"), destructive = true) { reset = true }
    if (reset) {
        SettingsConfirmation(
            tr("Reset all settings?"),
            tr("Preferences will return to their defaults. Your parental PIN, providers, profiles, and watch history will be kept."),
            tr("Reset Settings"),
            destructive = true,
            onDismiss = { reset = false },
            onConfirm = viewModel::resetAllSettingsPreservingPin
        )
    }
}

@Composable
internal fun SettingsPinField(
    label: String,
    value: String,
    isError: Boolean,
    modifier: Modifier,
    allowLegacyDigits: Boolean = false,
    onValueChange: (String) -> Unit
) {
    OutlinedTextField(
        value = value,
        onValueChange = { raw ->
            onValueChange(raw.filter { char -> if (allowLegacyDigits) char.isDigit() else char in '0'..'9' }.take(4))
        },
        modifier = modifier,
        label = { Text(label) },
        isError = isError,
        singleLine = true,
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword)
    )
}

@Composable
private fun SettingsConfirmation(
    title: String,
    message: String,
    action: String,
    destructive: Boolean = false,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit
) {
    val palette = LocalOzPalette.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(message) },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onConfirm() }) {
                Text(action, color = if (destructive) palette.danger else palette.accent)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Cancel")) } }
    )
}

@Composable
private fun SettingsToggle(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    description: String? = null
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            description?.let {
                Text(it, style = MaterialTheme.typography.bodyMedium, color = LocalOzPalette.current.textSecondary)
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            modifier = Modifier.semantics { contentDescription = title }
        )
    }
}

@Composable
private fun <T> SettingChoice(
    title: String,
    selectedValue: T,
    options: List<Pair<T, String>>,
    swatch: ((T) -> Color)? = null,
    onSelect: (T) -> Unit
) {
    var choosing by remember { mutableStateOf(false) }
    SettingsRow(
        title = title,
        value = options.firstOrNull { it.first == selectedValue }?.second,
        swatch = swatch?.invoke(selectedValue),
        onClick = { choosing = true }
    )
    if (choosing) {
        AlertDialog(
            onDismissRequest = { choosing = false },
            title = { Text(title) },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    options.forEach { (value, label) ->
                        SettingsRow(label, selectedOption = value == selectedValue, swatch = swatch?.invoke(value)) {
                            choosing = false
                            onSelect(value)
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { choosing = false }) { Text(tr("Cancel")) } }
        )
    }
}

@Composable
private fun SettingsRow(
    title: String,
    value: String? = null,
    selectedOption: Boolean? = null,
    swatch: Color? = null,
    enabled: Boolean = true,
    destructive: Boolean = false,
    onClick: () -> Unit
) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth()
            .onFocusChanged { focused = it.isFocused }
            .semantics { if (selectedOption != null) selected = selectedOption },
        shape = RoundedCornerShape(12.dp),
        color = if (selectedOption == true) palette.accentContainer else palette.surfaceElevated,
        border = BorderStroke(if (focused) 2.dp else 1.dp, if (focused) palette.accent else palette.border)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            swatch?.let { Box(Modifier.size(18.dp).background(it, CircleShape)) }
            Text(
                title,
                modifier = Modifier.weight(1f),
                style = MaterialTheme.typography.titleMedium,
                color = when {
                    !enabled -> palette.textSecondary
                    destructive -> palette.danger
                    else -> palette.textPrimary
                }
            )
            value?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary) }
        }
    }
}
