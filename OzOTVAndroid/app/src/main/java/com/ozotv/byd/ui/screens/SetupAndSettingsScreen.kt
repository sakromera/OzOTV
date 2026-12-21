package com.ozotv.byd.ui.screens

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
import com.ozotv.byd.ui.theme.paletteFor

private data class ProviderConfirmation(
    val message: String,
    val button: String,
    val title: String = "Confirm provider change",
    val destructive: Boolean = false,
    val confirm: () -> Unit
)

private enum class SettingsCategory(val title: String) {
    PROVIDERS("Providers & Guide"),
    PLAYBACK("Playback"),
    AUDIO("Audio & Subtitles"),
    APPEARANCE("Appearance & Car Mode"),
    PROFILES("Profiles & Parental"),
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
        Text("Provider Setup", style = MaterialTheme.typography.headlineMedium)
        Text("Connect an Xtream Codes account or M3U playlist, or preview OzOTV with legal Demo Streams.")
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
        Text("Settings", style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(bottom = 8.dp))
        SettingsCategory.entries.forEach { category ->
            SettingsRow(
                title = category.title,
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
            if (onBack != null) TextButton(onClick = onBack) { Text("‹ Back to Settings") }
            Text(
                category.title,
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
            val button = if (editing == null) "Save & Connect" else "Save Changes"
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
                title = { Text(if (editing == null) "Add Provider" else "Edit Provider") },
                text = {
                    Column(
                        modifier = Modifier.verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(
                            if (editing == null) "Adding saves the connection and makes it active."
                            else "Editing replaces the saved details. If this provider is active and its connection changed, OzOTV reconnects."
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
                            enabled = !saving, label = { Text("Display name (optional)") }, singleLine = true
                        )
                        if (value.sourceType == ProviderSourceType.XTREAM) {
                            OutlinedTextField(
                                value.server, { update(value.copy(server = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text("Server URL") }, singleLine = true
                            )
                            OutlinedTextField(
                                value.username, { update(value.copy(username = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text("Username") }, singleLine = true
                            )
                            OutlinedTextField(
                                value.password, { update(value.copy(password = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text("Password") }, singleLine = true,
                                visualTransformation = PasswordVisualTransformation()
                            )
                        } else {
                            OutlinedTextField(
                                value.m3uUrl, { update(value.copy(m3uUrl = it)) }, modifier = Modifier.fillMaxWidth(),
                                enabled = !saving, label = { Text("Playlist URL") }, singleLine = true
                            )
                        }
                        (validation ?: formError)?.let { Text(it, color = palette.danger) }
                        if (saving) CircularProgressIndicator()
                    }
                },
                confirmButton = {
                    TextButton(enabled = validation == null && !saving && !state.isSwitchingProvider, onClick = {
                        when {
                            editing != null -> {
                                val effect = if (editing.id == state.activeProvider.id && !clean.hasSameConnection(editing)) {
                                    "OzOTV will connect with the new details."
                                } else "The active provider will not change."
                                confirmation = ProviderConfirmation(
                                    "Replace the saved details for ${editing.name}?\n${labelFor(editing)}\n$effect", button, confirm = ::save
                                )
                            }
                            savedProviders.isNotEmpty() -> confirmation = ProviderConfirmation(
                                "This saves the new provider and uses it instead of ${state.activeProvider.name}.", button, confirm = ::save
                            )
                            else -> save()
                        }
                    }) { Text(button) }
                },
                dismissButton = { TextButton(onClick = ::close, enabled = !saving) { Text("Cancel") } }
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
            "The saved connection will be deleted. Library and profile data shared with another saved provider will be kept."
        } else {
            "This deletes the saved connection, cached library, and favourites, Watch Later, and watch history for this provider across all profiles."
        }
        val effect = when {
            !isActive -> "The active provider will not change."
            next.sourceType == ProviderSourceType.DEMO -> "OzOTV will switch to Demo Streams."
            else -> "OzOTV will switch to ${next.name}, or to Demo Streams if it can’t connect."
        }
        confirmation = ProviderConfirmation(
            "${provider.name} · ${labelFor(provider)}\n\n$deletion $effect",
            button = if (isActive) "Sign Out" else "Remove",
            title = if (isActive) "Sign out of this provider?" else "Remove saved provider?",
            destructive = true
        ) { viewModel.removeProvider(provider) }
    }

    if (!setup) {
        Text("Active Provider", style = MaterialTheme.typography.labelLarge, color = palette.accent)
        Text(active.name, style = MaterialTheme.typography.titleLarge)
        if (active.sourceType != ProviderSourceType.DEMO) {
            Text(labelFor(active), color = palette.textSecondary)
            state.accountInfo?.let { info ->
                Text(
                    "Account ${info.status}" + (info.maxConnections?.let { " · Max $it connections" } ?: ""),
                    style = MaterialTheme.typography.bodyMedium,
                    color = palette.textSecondary
                )
            }
            SettingsRow("Edit Provider", enabled = canChangeProvider) { openForm(active) }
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
                                "Use ${provider.name} instead of ${active.name}?\n${labelFor(provider)}", "Switch"
                            ) { viewModel.selectProvider(provider) }
                        }) { Text("Switch") }
                        TextButton(enabled = canChangeProvider, onClick = { openForm(provider) }) { Text("Edit") }
                        TextButton(enabled = canChangeProvider, onClick = { confirmRemove(provider) }) {
                            Text("Remove", color = palette.danger)
                        }
                    }
                }
            }
        }
    }

    CarPrimaryButton(text = "Add Provider", enabled = canChangeProvider, onClick = { openForm(null) })
    Text("Quick Phone Pairing (QR)", style = MaterialTheme.typography.titleMedium)
    Text(
        "Connect both devices to the same Wi-Fi or hotspot, scan the code, then review and save the provider here.",
        style = MaterialTheme.typography.bodyMedium,
        color = palette.textSecondary
    )
    state.pairingStatus?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
    val pairingUrl = state.pairingUrl
    if (pairingUrl != null) {
        QrCodeView(content = pairingUrl, size = 180.dp)
        CarSecondaryButton("Stop Pairing", icon = Icons.Rounded.Stop, onClick = viewModel::stopPhonePairing)
    } else {
        CarPrimaryButton(
            text = "Start QR Pairing",
            icon = Icons.Rounded.QrCode2,
            enabled = canChangeProvider,
            onClick = viewModel::startPhonePairing
        )
    }

    if (setup) {
        SettingsRow("Continue with Demo Streams") { viewModel.selectTab(NavTab.LOUNGE) }
    } else {
        SettingsRow("Refresh Library Now", enabled = canChangeProvider) { viewModel.loadLibrary(forceRefresh = true) }
        SettingChoice(
            "Default Category Sort",
            state.settings.defaultCategorySortAlpha,
            listOf(false to "Provider Order", true to "A–Z")
        ) { alpha -> viewModel.updateSettings { it.copy(defaultCategorySortAlpha = alpha) } }
        if (active.sourceType != ProviderSourceType.DEMO) {
            SettingsRow("Try Demo Streams", enabled = canChangeProvider) {
                confirmation = ProviderConfirmation(
                    "Use Demo Streams instead of ${active.name}? Your provider will stay saved.", "Use Demo Streams"
                ) { viewModel.selectProvider(DemoCatalog.demoProvider) }
            }
            SettingsRow("Sign Out", enabled = canChangeProvider, destructive = true) { confirmRemove(active) }
        }
    }
}

@Composable
private fun PlaybackSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val settings = state.settings
    SettingChoice(
        "Live Buffer", settings.liveBufferMs,
        listOf(600 to "Low Latency (0.6s)", 1500 to "Balanced (1.5s)", 3000 to "Stable (3.0s)", 5000 to "Max Stability (5.0s)")
    ) { ms -> viewModel.updateSettings { it.copy(liveBufferMs = ms) } }
    SettingsToggle("Auto-Play Next Episode", settings.autoPlayNextEpisode, viewModel::setAutoPlayNextEpisode)
    SettingChoice(
        "Skip Interval", settings.skipStepSeconds,
        listOf(15, 30, 60, 120).map { it to "${it}s" },
    ) { seconds -> viewModel.updateSettings { it.copy(skipStepSeconds = seconds) } }
    SettingChoice("Data Saver", settings.lowDataMode, LowDataMode.entries.map { it to it.displayName }, onSelect = viewModel::setLowDataMode)
    Text(
        settings.lowDataMode.subtitle + if (state.isNetworkMetered) " · Metered network detected" else "",
        style = MaterialTheme.typography.bodyMedium,
        color = LocalOzPalette.current.textSecondary
    )
}

private val languages = listOf(
    "system" to "System", "en" to "English", "ar" to "Arabic", "fr" to "French",
    "es" to "Spanish", "de" to "German", "tr" to "Turkish"
)

@Composable
private fun AudioSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val settings = state.settings
    SettingChoice("Preferred Audio Language", settings.preferredAudioLanguage, languages) { code ->
        viewModel.updateSettings { it.copy(preferredAudioLanguage = code) }
    }
    SettingChoice("Preferred Subtitles", settings.preferredSubtitleLanguage, listOf("off" to "Off") + languages) { code ->
        viewModel.updateSettings { it.copy(preferredSubtitleLanguage = code) }
    }
    SettingChoice("Subtitle Size", settings.subtitleSize, listOf("small" to "Small", "medium" to "Medium", "large" to "Large")) { size ->
        viewModel.updateSettings { it.copy(subtitleSize = size) }
    }
}

@Composable
private fun AppearanceSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    var confirmDisableDriveAudio by remember { mutableStateOf(false) }
    SettingChoice(
        "Open App To", state.settings.startScreen,
        listOf("home" to "Home", "live" to "Live TV", "movies" to "Movies", "series" to "Series")
    ) { screen -> viewModel.updateSettings { it.copy(startScreen = screen) } }
    SettingChoice(
        "Accent Theme", state.settings.theme,
        OzAccentTheme.entries.map { it to it.displayName },
        swatch = { paletteFor(it).accent },
        onSelect = viewModel::setTheme
    )
    SettingsToggle(
        "Car Mode", state.isCarModeEffective, viewModel::setCarModeEnabled,
        description = "Shows car controls and the charging timer. Turning this off does not remove the Park requirement on car head units."
    )
    if (state.isCarHardware) {
        SettingsToggle(
            "Automatic audio-only while driving", state.settings.automaticDriveAudio,
            onCheckedChange = { if (it) viewModel.setAutomaticDriveAudio(true) else confirmDisableDriveAudio = true },
            description = "Keep listening outside Park. When off, playback pauses. Video and Picture in Picture require verified Park."
        )
        if (state.vehicleGear == VehicleGear.UNKNOWN) {
            Text(
                "Gear unavailable on this device. OzOTV will not show video until it can verify Park.",
                color = LocalOzPalette.current.warning,
                style = MaterialTheme.typography.bodyMedium
            )
        }
    }
    if (confirmDisableDriveAudio) {
        SettingsConfirmation(
            "Turn off automatic driving audio?",
            "Playback will pause outside Park or when the gear cannot be verified. Video and Picture in Picture will still be blocked.",
            "Turn Off",
            onDismiss = { confirmDisableDriveAudio = false },
            onConfirm = { viewModel.setAutomaticDriveAudio(false) }
        )
    }
}

@Composable
private fun ProfileSettings(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val hasPin = viewModel.hasCustomParentalPin()
    var editPin by remember { mutableStateOf(false) }
    var clearHistory by remember { mutableStateOf(false) }

    SettingsRow("Manage Profiles") { viewModel.selectTab(NavTab.PROFILES) }
    SettingsRow("Parental PIN", value = if (hasPin) "Set" else "Not set") { editPin = true }
    SettingsRow("Clear Watch History", destructive = true) { clearHistory = true }

    if (editPin) {
        var currentPin by remember { mutableStateOf("") }
        var newPin by remember { mutableStateOf("") }
        var error by remember { mutableStateOf<String?>(null) }
        val removing = hasPin && newPin.isEmpty()
        val invalidNewPin = newPin == "0000"
        AlertDialog(
            onDismissRequest = { editPin = false },
            title = { Text(if (hasPin) "Change Parental PIN" else "Set Parental PIN") },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    if (hasPin) {
                        SettingsPinField("Current PIN", currentPin, error != null, Modifier.fillMaxWidth(), allowLegacyDigits = true) {
                            currentPin = it
                            error = null
                        }
                    }
                    SettingsPinField("New PIN (4 digits)", newPin, invalidNewPin, Modifier.fillMaxWidth()) {
                        newPin = it
                        error = null
                    }
                    if (hasPin) Text("Leave the new PIN blank to remove it.")
                    if (invalidNewPin) Text("Choose a PIN other than four zeros.", color = LocalOzPalette.current.danger)
                    error?.let { Text(it, color = LocalOzPalette.current.danger) }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !invalidNewPin && (!hasPin || currentPin.length == 4) && (newPin.length == 4 || removing),
                    onClick = {
                        if (viewModel.updateParentalPin(currentPin, newPin)) editPin = false
                        else error = "Could not update the PIN. Check the current PIN and try again."
                    }
                ) {
                    if (removing) Text("Remove PIN", color = LocalOzPalette.current.danger) else Text("Save PIN")
                }
            },
            dismissButton = { TextButton(onClick = { editPin = false }) { Text("Cancel") } }
        )
    }
    if (clearHistory) {
        SettingsConfirmation(
            "Clear watch history?",
            "This clears Continue Watching and playback progress for ${state.activeProfile.name} on ${state.activeProvider.name}.",
            "Clear History",
            destructive = true,
            onDismiss = { clearHistory = false },
            onConfirm = viewModel::clearWatchHistory
        )
    }
}

@Composable
private fun AboutSettings(viewModel: OzOTVViewModel) {
    var reset by remember { mutableStateOf(false) }
    Text("Version ${BuildConfig.VERSION_NAME}", style = MaterialTheme.typography.titleMedium)
    Text(
        "OzOTV is a media player only. It does not host, provide, or sell channels or playlists. When used in a vehicle, video playback and browsing are intended only while safely parked.",
        style = MaterialTheme.typography.bodyMedium,
        color = LocalOzPalette.current.textSecondary
    )
    SettingsRow("Reset All Settings", destructive = true) { reset = true }
    if (reset) {
        SettingsConfirmation(
            "Reset all settings?",
            "Preferences will return to their defaults. Your parental PIN, providers, profiles, and watch history will be kept.",
            "Reset Settings",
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
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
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
            confirmButton = { TextButton(onClick = { choosing = false }) { Text("Cancel") } }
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
