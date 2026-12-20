package com.ozotv.byd.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.QrCodeView
import com.ozotv.byd.ui.theme.LocalOzPalette

private data class ProviderConfirmation(val message: String, val button: String, val confirm: () -> Unit)

@Composable
fun SetupAndSettingsScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    var pinDraft by remember(state.settings.parentalPin) { mutableStateOf(state.settings.parentalPin) }
    var draft by remember { mutableStateOf<ProviderProfile?>(null) }
    var original by remember { mutableStateOf<ProviderProfile?>(null) }
    var formError by remember { mutableStateOf<String?>(null) }
    var confirmation by remember { mutableStateOf<ProviderConfirmation?>(null) }
    var confirmDisableDriveAudio by remember { mutableStateOf(false) }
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

    if (confirmDisableDriveAudio) {
        AlertDialog(
            onDismissRequest = { confirmDisableDriveAudio = false },
            title = { Text("Turn off automatic driving audio?") },
            text = { Text("Playback will pause outside Park or when the gear cannot be verified. Video and Picture in Picture will still be blocked.") },
            confirmButton = {
                TextButton(onClick = {
                    viewModel.setAutomaticDriveAudio(false)
                    confirmDisableDriveAudio = false
                }) { Text("Turn off") }
            },
            dismissButton = { TextButton(onClick = { confirmDisableDriveAudio = false }) { Text("Cancel") } }
        )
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
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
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
                                    "Replace the saved details for ${editing.name}?\n${labelFor(editing)}\n$effect", button, ::save
                                )
                            }
                            savedProviders.isNotEmpty() -> confirmation = ProviderConfirmation(
                                "This saves the new provider and uses it instead of ${state.activeProvider.name}.", button, ::save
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
        AlertDialog(
            onDismissRequest = { confirmation = null },
            title = { Text("Confirm provider change") },
            text = { Text(action.message) },
            confirmButton = {
                TextButton(onClick = { confirmation = null; action.confirm() }) { Text(action.button) }
            },
            dismissButton = { TextButton(onClick = { confirmation = null }) { Text("Cancel") } }
        )
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp)
    ) {
        item {
            Text("Setup & Settings", style = MaterialTheme.typography.headlineMedium, color = palette.textPrimary)
        }

        // 1. Phone QR Quick Pairing (handy on TV, Tablet, and Car screens)
        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(22.dp),
                color = palette.surface,
                border = BorderStroke(1.dp, if (state.pairingUrl != null) palette.accent else palette.border)
            ) {
                Row(
                    modifier = Modifier.padding(22.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(22.dp)
                ) {
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Text("Phone Quick Pairing (QR)", style = MaterialTheme.typography.titleLarge, color = palette.accent)
                        Text(
                            "Connect both devices to the same Wi-Fi or hotspot, scan the code, then review and save the provider here.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = palette.textSecondary
                        )
                        if (state.pairingStatus != null) {
                            Text(state.pairingStatus, style = MaterialTheme.typography.bodyLarge, color = palette.textPrimary)
                        }
                        if (state.pairingUrl == null) {
                            CarPrimaryButton(
                                text = "Start Phone QR Pairing",
                                icon = Icons.Rounded.QrCode2,
                                onClick = { viewModel.startPhonePairing() }
                            )
                        } else {
                            CarSecondaryButton(
                                text = "Stop Pairing Server",
                                icon = Icons.Rounded.Stop,
                                onClick = { viewModel.stopPhonePairing() }
                            )
                        }
                    }
                    if (state.pairingUrl != null) {
                        QrCodeView(content = state.pairingUrl, size = 180.dp)
                    }
                }
            }
        }

        // 2. Saved Providers
        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(22.dp),
                color = palette.surface,
                border = BorderStroke(1.dp, palette.border)
            ) {
                Column(
                    modifier = Modifier.padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column {
                            Text("Saved Providers", style = MaterialTheme.typography.titleLarge)
                            state.accountInfo?.let { info ->
                                Text(
                                    text = "Account ${info.status}" +
                                        (info.maxConnections?.let { " · Max $it connections" } ?: ""),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = palette.accent
                                )
                            }
                        }
                        TextButton(
                            enabled = !state.isSwitchingProvider,
                            onClick = { viewModel.loadLibrary(forceRefresh = true) }
                        ) { Text("Refresh Library") }
                    }

                    Text("A provider is your TV service login or playlist link. OzOTV uses it to load channels, movies, and shows.")
                    if (savedProviders.isEmpty()) {
                        Text("No providers saved yet. Add the login or playlist link from your TV service.")
                    }
                    CarPrimaryButton(
                        text = "Add Provider",
                        enabled = !state.isSwitchingProvider,
                        onClick = {
                            original = null
                            formError = null
                            draft = ProviderProfile("", "", ProviderSourceType.XTREAM)
                        }
                    )

                    savedProviders.forEach { provider ->
                        val isActive = provider.id == state.activeProvider.id
                        Surface(
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(14.dp),
                            color = if (isActive) palette.accentContainer.copy(alpha = 0.45f) else palette.surfaceElevated,
                            border = BorderStroke(1.dp, if (isActive) palette.accent else palette.border)
                        ) {
                            Column(
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                Text(provider.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                Text(labelFor(provider), style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                                if (isActive) Text("Active", color = palette.accent)
                                Row {
                                    if (!isActive) {
                                        TextButton(enabled = !state.isSwitchingProvider, onClick = {
                                            confirmation = ProviderConfirmation(
                                                "Use ${provider.name} instead of ${state.activeProvider.name}?\n${labelFor(provider)}", "Use"
                                            ) { viewModel.selectProvider(provider) }
                                        }) { Text("Use") }
                                    }
                                    TextButton(enabled = !state.isSwitchingProvider, onClick = {
                                        original = provider
                                        draft = provider
                                        formError = null
                                    }) { Text("Edit") }
                                    TextButton(enabled = !state.isSwitchingProvider, onClick = {
                                        val next = state.providers.firstOrNull { it.id != provider.id } ?: DemoCatalog.demoProvider
                                        val shared = savedProviders.any { it.id != provider.id && it.accountKey == provider.accountKey }
                                        val deletion = if (shared) {
                                            "This deletes the saved connection. The cached library and profile data shared with another saved provider will be kept."
                                        } else {
                                            "This deletes its saved connection, cached library, and its data for every profile, including favourites, Watch Later, and watch history."
                                        }
                                        val effect = if (!isActive) {
                                            "The active provider will not change."
                                        } else if (next.sourceType == ProviderSourceType.DEMO) {
                                            "OzOTV will switch to Demo Streams."
                                        } else {
                                            "OzOTV will switch to ${next.name}, or to Demo Streams if it can’t connect."
                                        }
                                        confirmation = ProviderConfirmation(
                                            "Remove ${provider.name}?\n${labelFor(provider)}\n$deletion $effect",
                                            "Remove"
                                        ) { viewModel.removeProvider(provider) }
                                    }) { Text("Remove", color = palette.danger) }
                                }
                            }
                        }
                    }
                    TextButton(enabled = !state.isSwitchingProvider && state.activeProvider.sourceType != ProviderSourceType.DEMO, onClick = {
                        confirmation = ProviderConfirmation(
                            "Use Demo Streams instead of ${state.activeProvider.name}? Your provider will stay saved.", "Use"
                        ) { viewModel.selectProvider(DemoCatalog.demoProvider) }
                    }) { Text(if (state.activeProvider.sourceType == ProviderSourceType.DEMO) "Demo Streams are active" else "Try Demo Streams") }
                }
            }
        }

        // 4. Hotspot / Low Data Mode & Theme & Playback
        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(22.dp),
                color = palette.surface,
                border = BorderStroke(1.dp, palette.border)
            ) {
                Column(
                    modifier = Modifier.padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(18.dp)
                ) {
                    Text("Playback & Device Preferences", style = MaterialTheme.typography.titleLarge)

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("Car Mode", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "Shows car controls and the charging timer. Turning this off does not remove the Park requirement on car head units.",
                                style = MaterialTheme.typography.bodyMedium,
                                color = palette.textSecondary
                            )
                        }
                        Spacer(Modifier.width(12.dp))
                        Switch(
                            checked = state.isCarModeEffective,
                            onCheckedChange = { viewModel.setCarModeEnabled(it) }
                        )
                    }

                    if (state.isCarHardware) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text("Automatic audio-only while driving", style = MaterialTheme.typography.titleMedium)
                                Text(
                                    "Keep listening outside Park. When off, playback pauses. Video and Picture in Picture require verified Park.",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = palette.textSecondary
                                )
                                if (state.vehicleGear == VehicleGear.UNKNOWN) {
                                    Text(
                                        "Gear unavailable on this device. OzOTV will not show video until it can verify Park.",
                                        color = palette.warning,
                                        style = MaterialTheme.typography.bodyMedium
                                    )
                                }
                            }
                            Spacer(Modifier.width(12.dp))
                            Switch(
                                checked = state.settings.automaticDriveAudio,
                                onCheckedChange = { if (it) viewModel.setAutomaticDriveAudio(true) else confirmDisableDriveAudio = true }
                            )
                        }
                    }

                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            "Low Data Mode (Mobile / Hotspot Saver)" +
                                if (state.isNetworkMetered) " · Metered network detected" else "",
                            style = MaterialTheme.typography.titleMedium
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            LowDataMode.entries.forEach { mode ->
                                CarChip(
                                    label = mode.displayName,
                                    selected = state.settings.lowDataMode == mode,
                                    onClick = { viewModel.setLowDataMode(mode) }
                                )
                            }
                        }
                        Text(
                            state.settings.lowDataMode.subtitle,
                            style = MaterialTheme.typography.bodyMedium,
                            color = palette.textSecondary
                        )
                    }

                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Accent Theme", style = MaterialTheme.typography.titleMedium)
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            OzAccentTheme.entries.forEach { theme ->
                                CarChip(
                                    label = theme.displayName,
                                    selected = state.settings.theme == theme,
                                    onClick = { viewModel.setTheme(theme) }
                                )
                            }
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column {
                            Text("Auto-Play Next Episode", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "Automatically advance to the next episode in a series",
                                style = MaterialTheme.typography.bodyMedium,
                                color = palette.textSecondary
                            )
                        }
                        Switch(
                            checked = state.settings.autoPlayNextEpisode,
                            onCheckedChange = { viewModel.setAutoPlayNextEpisode(it) }
                        )
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        OutlinedTextField(
                            value = pinDraft,
                            onValueChange = { pinDraft = it.filter(Char::isDigit).take(4) },
                            label = { Text("Kids Mode Exit PIN (4 digits)") },
                            singleLine = true,
                            modifier = Modifier.width(240.dp)
                        )
                        CarSecondaryButton(
                            text = "Save PIN",
                            onClick = { viewModel.setParentalPin(pinDraft) }
                        )
                    }
                }
            }
        }

        item {
            Text(
                "OzOTV is a media player only. It does not host, provide, or sell channels or playlists. When used in a vehicle, video playback and browsing are intended only while safely parked.",
                style = MaterialTheme.typography.bodyMedium,
                color = palette.textSecondary
            )
            Spacer(Modifier.height(24.dp))
        }
    }
}
