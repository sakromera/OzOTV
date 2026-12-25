package com.ozotv.byd.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.theme.LocalOzPalette

/** Pins categories to the front, or hides the ones the user never watches. */
@Composable
fun CategoryEditor(section: LibrarySection, state: OzOTVUiState, viewModel: OzOTVViewModel, onDismiss: () -> Unit) {
    val palette = LocalOzPalette.current
    var query by remember { mutableStateOf("") }
    val categories = state.allCategories(section).filter { it.name.contains(query.trim(), ignoreCase = true) }
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = palette.surface,
        title = { Text(tr("Edit Categories")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(query, { query = it }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text(tr("Find a category")) })
                LazyColumn(modifier = Modifier.heightIn(max = 380.dp)) {
                    itemsIndexed(categories, key = { index, category -> "${category.id}-$index" }) { _, category ->
                        val key = "${section.name}-${category.id}"
                        val isHidden = key in state.profileData.hiddenCategories
                        val isPinned = key in state.profileData.pinnedCategories
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(category.name, modifier = Modifier.weight(1f), color = if (isHidden) palette.textSecondary else palette.textPrimary)
                            IconButton(onClick = { viewModel.setCategoryPinned(key, !isPinned) }) {
                                Icon(
                                    if (isPinned) Icons.Rounded.PushPin else Icons.Outlined.PushPin, tint = if (isPinned) palette.accent else palette.textSecondary,
                                    contentDescription = if (isPinned) tr("Unpin {1}", category.name) else tr("Pin {1}", category.name)
                                )
                            }
                            IconButton(onClick = { viewModel.setCategoryHidden(key, !isHidden) }) {
                                Icon(
                                    if (isHidden) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, tint = palette.textSecondary,
                                    contentDescription = if (isHidden) tr("Show {1}", category.name) else tr("Hide {1}", category.name)
                                )
                            }
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("Done"), color = palette.accent) } }
    )
}

/** Adds [channel] to the user's lists. Without a channel it only manages the lists. */
@Composable
fun ChannelListEditor(channel: StreamItem?, state: OzOTVUiState, viewModel: OzOTVViewModel, onDismiss: () -> Unit) {
    val palette = LocalOzPalette.current
    var name by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = palette.surface,
        title = { Text(channel?.let { tr("Add {1} to a List", it.name) } ?: tr("Channel Lists")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                LazyColumn(modifier = Modifier.heightIn(max = 300.dp)) {
                    itemsIndexed(state.profileData.channelLists, key = { index, list -> "${list.id}-$index" }) { _, list ->
                        val isIncluded = channel != null && channel.id in list.channelIds
                        Row(
                            modifier = Modifier.fillMaxWidth().clickable(enabled = channel != null) { channel?.let { viewModel.toggleInChannelList(list.id, it.id) } },
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            if (channel != null) Checkbox(checked = isIncluded, onCheckedChange = { viewModel.toggleInChannelList(list.id, channel.id) })
                            Text("${list.name} (${list.channelIds.size})", modifier = Modifier.weight(1f).padding(vertical = 12.dp), color = palette.textPrimary)
                            IconButton(onClick = { viewModel.deleteChannelList(list.id) }) {
                                Icon(Icons.Rounded.Delete, contentDescription = tr("Delete {1}", list.name), tint = palette.textSecondary)
                            }
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(name, { name = it.take(40) }, modifier = Modifier.weight(1f), singleLine = true, label = { Text(tr("New list name")) })
                    TextButton(enabled = name.isNotBlank(), onClick = { viewModel.createChannelList(name.trim(), channel?.id); name = "" }) { Text(tr("Create")) }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("Done"), color = palette.accent) } }
    )
}
