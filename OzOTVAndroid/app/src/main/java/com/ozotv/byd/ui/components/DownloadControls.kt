package com.ozotv.byd.ui.components

import android.text.format.Formatter
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ozotv.byd.data.DownloadEntry
import com.ozotv.byd.data.DownloadStatus
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.theme.LocalOzPalette

/** What can be done with [entry], in the order shown in menus. */
fun downloadActions(entry: DownloadEntry, viewModel: OzOTVViewModel): List<CardAction> = if (viewModel.uiState.value.activeProfile.isKids) emptyList() else listOfNotNull(
    when (entry.status) {
        DownloadStatus.WAITING, DownloadStatus.DOWNLOADING -> CardAction("Pause Download", Icons.Rounded.Pause) { viewModel.pauseDownload(entry.id) }
        DownloadStatus.PAUSED -> CardAction("Resume Download", Icons.Rounded.Download) { viewModel.resumeDownload(entry.id) }
        DownloadStatus.FAILED -> CardAction("Try Again", Icons.Rounded.Refresh) { viewModel.resumeDownload(entry.id) }
        DownloadStatus.DONE -> null
    },
    CardAction("Delete Download", Icons.Rounded.Delete) { viewModel.deleteDownload(entry.id) }
)

@Composable
fun downloadStatusText(entry: DownloadEntry): String {
    val context = LocalContext.current
    fun size(bytes: Long) = Formatter.formatShortFileSize(context, bytes)
    return when (entry.status) {
        DownloadStatus.WAITING -> tr("Waiting")
        DownloadStatus.DOWNLOADING ->
            if (entry.totalBytes > 0L) "${(entry.progress * 100).toInt()}% · ${size(entry.bytesWritten)} / ${size(entry.totalBytes)}" else size(entry.bytesWritten)
        DownloadStatus.PAUSED -> "${tr("Paused")} · ${size(entry.bytesWritten)}"
        DownloadStatus.FAILED -> tr(entry.error ?: "The connection was lost. Try again to continue.")
        DownloadStatus.DONE -> size(entry.totalBytes)
    }
}

private fun canDownload(state: OzOTVUiState, item: StreamItem) =
    !state.activeProfile.isKids && state.activeProvider.sourceType != ProviderSourceType.DEMO && item.directSource?.substringBefore('?')?.endsWith(".m3u8", ignoreCase = true) != true

/** Download button for an episode row: starts a download, then shows its progress and a menu. */
@Composable
fun DownloadIconButton(state: OzOTVUiState, viewModel: OzOTVViewModel, episode: StreamItem, series: StreamItem, seasonNumber: Int) {
    if (!canDownload(state, episode)) return
    val palette = LocalOzPalette.current
    val entry = state.download(LibrarySection.SERIES, episode.id)
    var menu by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { if (entry == null) viewModel.download(LibrarySection.SERIES, episode, series, seasonNumber) else menu = true }) {
            if (entry?.status == DownloadStatus.DOWNLOADING && entry.totalBytes > 0L) {
                CircularProgressIndicator(progress = { entry.progress }, modifier = Modifier.size(22.dp), color = palette.accent, strokeWidth = 2.5.dp)
            } else {
                Icon(
                    statusIcon(entry), contentDescription = if (entry == null) tr("Download") else "${tr("Download")}: ${downloadStatusText(entry)}",
                    tint = if (entry?.status == DownloadStatus.FAILED) palette.danger else if (entry != null) palette.accent else palette.textSecondary
                )
            }
        }
        if (entry != null) DownloadMenu(menu, entry, viewModel) { menu = false }
    }
}

@Composable
fun DownloadMovieButton(state: OzOTVUiState, viewModel: OzOTVViewModel, movie: StreamItem) {
    if (!canDownload(state, movie)) return
    val entry = state.download(LibrarySection.MOVIES, movie.id)
    var menu by remember { mutableStateOf(false) }
    Box {
        CarSecondaryButton(
            text = when (entry?.status) {
                null -> tr("Download")
                DownloadStatus.DONE -> tr("Downloaded")
                DownloadStatus.DOWNLOADING -> "${(entry.progress * 100).toInt()}%"
                DownloadStatus.WAITING -> tr("Waiting")
                DownloadStatus.PAUSED -> tr("Paused")
                DownloadStatus.FAILED -> tr("Try Again")
            },
            icon = statusIcon(entry),
            active = entry?.status == DownloadStatus.DONE,
            onClick = { if (entry == null) viewModel.download(LibrarySection.MOVIES, movie) else menu = true }
        )
        if (entry != null) DownloadMenu(menu, entry, viewModel) { menu = false }
    }
}

@Composable
private fun DownloadMenu(expanded: Boolean, entry: DownloadEntry, viewModel: OzOTVViewModel, onDismiss: () -> Unit) {
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        Text(
            downloadStatusText(entry), style = MaterialTheme.typography.bodyMedium, color = LocalOzPalette.current.textSecondary,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp)
        )
        downloadActions(entry, viewModel).forEach { action ->
            DropdownMenuItem(
                text = { Text(tr(action.label)) }, leadingIcon = { Icon(action.icon, contentDescription = null) },
                onClick = { onDismiss(); action.onClick() }
            )
        }
    }
}

private fun statusIcon(entry: DownloadEntry?): ImageVector = when (entry?.status) {
    null, DownloadStatus.DOWNLOADING -> Icons.Rounded.Download
    DownloadStatus.WAITING -> Icons.Rounded.Schedule
    DownloadStatus.PAUSED -> Icons.Rounded.Pause
    DownloadStatus.FAILED -> Icons.Rounded.ErrorOutline
    DownloadStatus.DONE -> Icons.Rounded.DownloadDone
}

/** Every download, grouped by series, with its controls. */
@Composable
fun DownloadList(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val palette = LocalOzPalette.current
    val groups = state.visibleDownloads
        .sortedWith(compareBy({ it.seasonNumber ?: 0 }, { it.item.episodeNumber ?: 0 }))
        .groupBy { it.series?.name.orEmpty() }.toSortedMap()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        groups.forEach { (series, entries) ->
            if (series.isNotEmpty()) Text(series, style = MaterialTheme.typography.titleMedium, color = palette.accent)
            entries.forEach { entry ->
                Surface(
                    modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp),
                    color = palette.surface, border = BorderStroke(1.dp, palette.border)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                downloadTitle(entry), style = MaterialTheme.typography.titleSmall, color = palette.textPrimary,
                                maxLines = 2, overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                downloadStatusText(entry), style = MaterialTheme.typography.bodyMedium,
                                color = if (entry.status == DownloadStatus.FAILED) palette.danger else palette.textSecondary
                            )
                            if (entry.status == DownloadStatus.DOWNLOADING && entry.totalBytes > 0L) {
                                LinearProgressIndicator(progress = { entry.progress }, modifier = Modifier.fillMaxWidth(), color = palette.accent)
                            }
                        }
                        if (entry.status == DownloadStatus.DONE) {
                            IconButton(onClick = { viewModel.playDownload(entry) }) {
                                Icon(Icons.Rounded.PlayArrow, contentDescription = tr("Play"), tint = palette.accent)
                            }
                        }
                        downloadActions(entry, viewModel).forEach { action ->
                            IconButton(onClick = action.onClick) {
                                Icon(action.icon, contentDescription = tr(action.label), tint = palette.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

fun downloadTitle(entry: DownloadEntry): String =
    if (entry.series == null) entry.item.name
    else listOfNotNull(
        entry.seasonNumber?.let { "S$it" }?.plus(entry.item.episodeNumber?.let { " E$it" }.orEmpty()),
        entry.item.episodeTitle(entry.item.episodeNumber ?: 1)
    ).joinToString(" · ")
