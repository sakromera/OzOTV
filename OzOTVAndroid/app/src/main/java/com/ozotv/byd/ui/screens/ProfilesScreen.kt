package com.ozotv.byd.ui.screens

import com.ozotv.byd.l10n.LocalLanguage
import com.ozotv.byd.l10n.L10n
import com.ozotv.byd.l10n.tr
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.ChildCare
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.sync.SyncBundle
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material3.IconButton
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.theme.LocalOzPalette

@Composable
fun ProfilesScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val language = LocalLanguage.current
    val palette = LocalOzPalette.current
    var pendingExitTarget by remember { mutableStateOf<UserProfile?>(null) }
    var pendingDelete by remember { mutableStateOf<UserProfile?>(null) }
    var pinInput by remember { mutableStateOf("") }
    var pinError by remember { mutableStateOf<String?>(null) }
    var newName by remember { mutableStateOf("") }
    var newIsKids by remember { mutableStateOf(false) }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp)
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(tr("Family & Kids Profiles"), style = MaterialTheme.typography.headlineMedium, color = palette.textPrimary)
                Text(
                    tr("Each profile keeps its own Continue Watching, Favourites, and Watch Later. Exiting Kids Mode requires your 4-digit Parental PIN (default: 0000)."),
                    style = MaterialTheme.typography.bodyLarge,
                    color = palette.textSecondary
                )
            }
        }

        item {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                state.profiles.chunked(2).forEach { rowProfiles ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(16.dp)
                    ) {
                        rowProfiles.forEach { profile ->
                            val isSelected = profile.id == state.activeProfile.id
                            Surface(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(20.dp))
                                    .clickable {
                                        if (isSelected) return@clickable
                                        if (state.activeProfile.isKids && !profile.isKids) {
                                            pendingExitTarget = profile
                                            pinInput = ""
                                            pinError = null
                                        } else {
                                            viewModel.switchProfile(profile)
                                        }
                                    },
                                shape = RoundedCornerShape(20.dp),
                                color = if (isSelected) palette.accentContainer.copy(alpha = 0.45f) else palette.surface,
                                border = BorderStroke(if (isSelected) 2.dp else 1.dp, if (isSelected) palette.accent else palette.border)
                            ) {
                                Row(
                                    modifier = Modifier.padding(20.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(16.dp)
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(56.dp)
                                            .clip(CircleShape)
                                            .background(Color(profile.avatarColorHex)),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(
                                            imageVector = if (profile.isKids) Icons.Rounded.ChildCare else Icons.Rounded.Person,
                                            contentDescription = null,
                                            tint = Color(0xFF041017),
                                            modifier = Modifier.size(30.dp)
                                        )
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(profile.name, style = MaterialTheme.typography.titleLarge, color = palette.textPrimary)
                                        Text(
                                            text = if (profile.isKids) tr("Kids Mode · Filtered") else tr("Full Access"),
                                            style = MaterialTheme.typography.bodyMedium,
                                            color = if (profile.isKids) palette.warning else palette.textSecondary
                                        )
                                    }
                                    if (!isSelected && !state.activeProfile.isKids && profile.id != SyncBundle.MAIN_PROFILE) {
                                        IconButton(onClick = { pendingDelete = profile }) {
                                            Icon(Icons.Rounded.Delete, contentDescription = tr("Delete {1}", profile.name), tint = palette.textSecondary)
                                        }
                                    }
                                    if (isSelected) {
                                        Icon(Icons.Rounded.CheckCircle, contentDescription = tr("Active"), tint = palette.accent)
                                    } else if (state.activeProfile.isKids && !profile.isKids) {
                                        Icon(Icons.Rounded.Lock, contentDescription = tr("PIN protected"), tint = palette.textSecondary)
                                    }
                                }
                            }
                        }
                        if (rowProfiles.size == 1) {
                            Spacer(modifier = Modifier.weight(1f))
                        }
                    }
                }
            }
        }

        if (!state.activeProfile.isKids) {
            item {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(20.dp),
                    color = palette.surface,
                    border = BorderStroke(1.dp, palette.border)
                ) {
                    Column(
                        modifier = Modifier.padding(22.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        Text(tr("Add Passenger Profile"), style = MaterialTheme.typography.titleLarge, color = palette.textPrimary)
                        OutlinedTextField(
                            value = newName,
                            onValueChange = { newName = it },
                            label = { Text(tr("Profile Name (e.g. Rear Seat Kids)")) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Column {
                                Text(tr("Kids Mode"), style = MaterialTheme.typography.titleMedium)
                                Text(
                                    tr("Hide mature/adult categories & require PIN to switch out"),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = palette.textSecondary
                                )
                            }
                            Switch(checked = newIsKids, onCheckedChange = { newIsKids = it })
                        }
                        CarPrimaryButton(
                            text = tr("Create Profile"),
                            icon = Icons.Rounded.Add,
                            enabled = newName.trim().isNotEmpty(),
                            onClick = {
                                viewModel.addUserProfile(newName, newIsKids)
                                newName = ""
                                newIsKids = false
                            }
                        )
                    }
                }
            }
        }
    }

    pendingDelete?.let { profile ->
        AlertDialog(
            onDismissRequest = { pendingDelete = null },
            containerColor = palette.surface,
            title = { Text(tr("Delete {1}?", profile.name), fontWeight = FontWeight.Bold) },
            text = { Text(tr("Its watch history, favourites and Watch Later are removed here and on devices you sync with.")) },
            confirmButton = {
                TextButton(onClick = { viewModel.deleteUserProfile(profile.id); pendingDelete = null }) {
                    Text(tr("Delete"), color = palette.danger, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = { TextButton(onClick = { pendingDelete = null }) { Text(tr("Cancel")) } }
        )
    }

    val target = pendingExitTarget
    if (target != null) {
        AlertDialog(
            onDismissRequest = { pendingExitTarget = null },
            containerColor = palette.surface,
            title = { Text(tr("Exit Kids Mode"), fontWeight = FontWeight.Bold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(tr("Enter your 4-digit Parental PIN to switch to {1}.", target.name))
                    OutlinedTextField(
                        value = pinInput,
                        onValueChange = { pinInput = it.filter(Char::isDigit).take(4) },
                        label = { Text(tr("4-Digit PIN")) },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation()
                    )
                    if (pinError != null) {
                        Text(pinError!!, color = palette.danger, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        if (viewModel.switchProfile(target, pinInput)) {
                            pendingExitTarget = null
                        } else {
                            pinError = L10n.text("Incorrect PIN (default is 0000)", language)
                        }
                    }
                ) {
                    Text(tr("Unlock"), color = palette.accent, fontWeight = FontWeight.Bold)
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingExitTarget = null }) {
                    Text(tr("Cancel"))
                }
            }
        )
    }
}
