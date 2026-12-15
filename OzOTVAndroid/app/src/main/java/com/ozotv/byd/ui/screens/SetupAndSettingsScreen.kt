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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import com.ozotv.byd.data.XtreamUrlResolver
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.QrCodeView
import com.ozotv.byd.ui.theme.LocalOzPalette
import java.util.UUID

@Composable
fun SetupAndSettingsScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    var addMode by remember { mutableStateOf(ProviderSourceType.XTREAM) }
    var displayName by remember { mutableStateOf("") }
    var server by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var m3uUrl by remember { mutableStateOf("") }
    var pinDraft by remember(state.settings.parentalPin) { mutableStateOf(state.settings.parentalPin) }
    var formError by remember { mutableStateOf<String?>(null) }

    DisposableEffect(Unit) {
        onDispose { viewModel.stopPhonePairing() }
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
                            "Skip typing long Xtream or M3U URLs on a TV, tablet, or car screen. Connect both devices to the same Wi-Fi/hotspot, scan the QR code, and send credentials straight from your phone.",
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
                        CarSecondaryButton(
                            text = "Refresh Library",
                            icon = Icons.Rounded.Refresh,
                            onClick = { viewModel.loadLibrary(forceRefresh = true) }
                        )
                    }

                    state.providers.forEach { provider ->
                        val isActive = provider.id == state.activeProvider.id
                        Surface(
                            onClick = { viewModel.selectProvider(provider) },
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(14.dp),
                            color = if (isActive) palette.accentContainer.copy(alpha = 0.45f) else palette.surfaceElevated,
                            border = BorderStroke(1.dp, if (isActive) palette.accent else palette.border)
                        ) {
                            Row(
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(provider.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                    Text(
                                        text = when (provider.sourceType) {
                                            ProviderSourceType.DEMO -> "Built-in legal Apple HLS & Blender open films"
                                            ProviderSourceType.XTREAM -> "Xtream · ${provider.server}"
                                            ProviderSourceType.M3U -> "M3U · ${provider.m3uUrl}"
                                        },
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = palette.textSecondary
                                    )
                                }
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    if (isActive) {
                                        Icon(Icons.Rounded.CheckCircle, contentDescription = "Active", tint = palette.accent)
                                    }
                                    if (provider.sourceType != ProviderSourceType.DEMO) {
                                        IconButton(onClick = { viewModel.removeProvider(provider) }) {
                                            Icon(Icons.Rounded.Delete, contentDescription = "Remove", tint = palette.danger)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 3. Add Xtream or M3U Manually
        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(22.dp),
                color = palette.surface,
                border = BorderStroke(1.dp, palette.border)
            ) {
                Column(
                    modifier = Modifier.padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    Text("Add Provider Manually", style = MaterialTheme.typography.titleLarge)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        CarChip(
                            label = "Xtream Codes",
                            selected = addMode == ProviderSourceType.XTREAM,
                            onClick = { addMode = ProviderSourceType.XTREAM; formError = null }
                        )
                        CarChip(
                            label = "M3U / M3U8 URL",
                            selected = addMode == ProviderSourceType.M3U,
                            onClick = { addMode = ProviderSourceType.M3U; formError = null }
                        )
                    }

                    OutlinedTextField(
                        value = displayName,
                        onValueChange = { displayName = it },
                        label = { Text("Display Name (optional)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )

                    if (addMode == ProviderSourceType.XTREAM) {
                        OutlinedTextField(
                            value = server,
                            onValueChange = { server = it },
                            label = { Text("Server URL (e.g. http://provider.example:8080)") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
                            OutlinedTextField(
                                value = username,
                                onValueChange = { username = it },
                                label = { Text("Username") },
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                            OutlinedTextField(
                                value = password,
                                onValueChange = { password = it },
                                label = { Text("Password") },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                modifier = Modifier.weight(1f)
                            )
                        }
                    } else {
                        OutlinedTextField(
                            value = m3uUrl,
                            onValueChange = { m3uUrl = it },
                            label = { Text("M3U / M3U8 Playlist URL") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                    }

                    if (formError != null) {
                        Text(formError!!, color = palette.danger, style = MaterialTheme.typography.bodyMedium)
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CarPrimaryButton(
                            text = "Connect & Save",
                            icon = Icons.Rounded.PlayArrow,
                            onClick = {
                                val profile = if (addMode == ProviderSourceType.XTREAM) {
                                    val cleanServer = XtreamUrlResolver.normalizeServer(server)
                                    ProviderProfile(
                                        id = "provider-${UUID.randomUUID().toString().take(8)}",
                                        name = displayName.trim().ifEmpty {
                                            cleanServer.removePrefix("https://").removePrefix("http://").substringBefore("/")
                                        }.ifEmpty { "Xtream Provider" },
                                        sourceType = ProviderSourceType.XTREAM,
                                        server = cleanServer,
                                        username = username.trim(),
                                        password = password.trim()
                                    )
                                } else {
                                    ProviderProfile(
                                        id = "provider-${UUID.randomUUID().toString().take(8)}",
                                        name = displayName.trim().ifEmpty { "M3U Playlist" },
                                        sourceType = ProviderSourceType.M3U,
                                        m3uUrl = m3uUrl.trim()
                                    )
                                }
                                if (!profile.isValid) {
                                    formError = "Please enter valid URL and credentials."
                                } else {
                                    formError = null
                                    viewModel.addOrUpdateProvider(profile)
                                    displayName = ""; server = ""; username = ""; password = ""; m3uUrl = ""
                                }
                            }
                        )
                        CarSecondaryButton(
                            text = "Try Demo Streams",
                            onClick = { viewModel.selectProvider(DemoCatalog.demoProvider) }
                        )
                    }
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
                            Text("Car Mode (Parked Gate & Charging Timer)", style = MaterialTheme.typography.titleMedium)
                            Text(
                                "Auto-enabled on car head units (like BYD DiLink); off by default on phones, tablets & Android TV",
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
