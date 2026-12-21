package com.ozotv.byd.ui.screens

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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.BookmarkBorder
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.formatDurationSeconds
import com.ozotv.byd.ui.theme.LocalOzPalette

@Composable
fun MovieDetailScreen(
    item: StreamItem,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val details = state.selectedMovieDetails
    val resumeMs = state.resumePositionMs(LibrarySection.MOVIES, item)
    val isFav = state.isFavourite(LibrarySection.MOVIES, item)
    val isWatchLater = state.isWatchLater(LibrarySection.MOVIES, item)

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.background),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        item {
            CarSecondaryButton(
                text = "Back",
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = { viewModel.closeMovieDetails() }
            )
        }

        item {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(320.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(palette.surfaceElevated)
            ) {
                val bg = details?.backdrop ?: item.backdrop ?: details?.artwork ?: item.artwork
                if (!bg.isNullOrBlank()) {
                    AsyncImage(
                        model = bg,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.horizontalGradient(
                                colors = listOf(Color(0xF2070A10), Color(0xC8070A10), Color(0x44070A10))
                            )
                        )
                )

                Column(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .padding(28.dp)
                        .fillMaxWidth(0.78f),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text(
                        text = details?.title ?: item.name,
                        style = MaterialTheme.typography.headlineLarge,
                        color = palette.textPrimary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )

                    val meta = listOfNotNull(
                        details?.releaseYear ?: item.releaseYear?.toString(),
                        details?.genre ?: item.genreText,
                        details?.duration,
                        (details?.rating ?: item.rating?.let { String.format("%.1f", it) })?.let { "★ $it" }
                    ).joinToString(" · ")
                    if (meta.isNotEmpty()) {
                        Text(meta, style = MaterialTheme.typography.titleMedium, color = palette.accent)
                    }

                    Row(
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.padding(top = 6.dp)
                    ) {
                        CarPrimaryButton(
                            text = if (resumeMs > 0L) "Resume (${formatDurationSeconds(resumeMs / 1000L)})" else "Play Movie",
                            icon = Icons.Rounded.PlayArrow,
                            onClick = { viewModel.startPlayback(LibrarySection.MOVIES, item) }
                        )
                        if (resumeMs > 0L) {
                            CarSecondaryButton(
                                text = "Start Over",
                                icon = Icons.Rounded.Replay,
                                onClick = { viewModel.startPlayback(LibrarySection.MOVIES, item, startFromBeginning = true) }
                            )
                        }
                        CarSecondaryButton(
                            text = if (isFav) "Favourited" else "Favourite",
                            icon = if (isFav) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            active = isFav,
                            onClick = { viewModel.toggleFavourite(LibrarySection.MOVIES, item) }
                        )
                        CarSecondaryButton(
                            text = if (isWatchLater) "In Watch Later" else "Watch Later",
                            icon = if (isWatchLater) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                            active = isWatchLater,
                            onClick = { viewModel.toggleWatchLater(LibrarySection.MOVIES, item) }
                        )
                    }
                }
            }
        }

        item {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(20.dp),
                color = palette.surface,
                border = BorderStroke(1.dp, palette.border)
            ) {
                Column(
                    modifier = Modifier.padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    if (state.isLoadingMovieDetails) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            CircularProgressIndicator(modifier = Modifier.size(22.dp), color = palette.accent)
                            Text("Fetching synopsis & cast...", color = palette.textSecondary)
                        }
                    }
                    Text(
                        text = details?.plot ?: "Ready to stream on OzOTV.",
                        style = MaterialTheme.typography.bodyLarge,
                        color = palette.textPrimary
                    )
                    if (!details?.director.isNullOrBlank()) {
                        Text("Director: ${details?.director}", style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                    }
                    if (!details?.cast.isNullOrBlank()) {
                        Text("Cast: ${details?.cast}", style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                    }
                }
            }
        }
    }
}

@Composable
fun SeriesDetailScreen(
    item: StreamItem,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val details = state.selectedSeriesDetails
    val seasons = details?.seasons.orEmpty()
    var selectedSeasonIndex by remember(item.id, seasons.size) { mutableIntStateOf(0) }
    val activeSeason = seasons.getOrNull(selectedSeasonIndex)
    val isFav = state.isFavourite(LibrarySection.SERIES, item)
    val isWatchLater = state.isWatchLater(LibrarySection.SERIES, item)

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.background),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        item {
            CarSecondaryButton(
                text = "Back",
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = { viewModel.closeSeriesDetails() }
            )
        }

        item {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(260.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(palette.surfaceElevated)
            ) {
                val bg = details?.backdrop ?: item.backdrop ?: details?.artwork ?: item.artwork
                if (!bg.isNullOrBlank()) {
                    AsyncImage(
                        model = bg,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize()
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.horizontalGradient(
                                colors = listOf(Color(0xF2070A10), Color(0xC8070A10), Color(0x44070A10))
                            )
                        )
                )
                Column(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .padding(24.dp)
                        .fillMaxWidth(0.8f),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text(
                        text = details?.title ?: item.name,
                        style = MaterialTheme.typography.headlineLarge,
                        color = palette.textPrimary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (!details?.plot.isNullOrBlank()) {
                        Text(
                            text = details?.plot.orEmpty(),
                            style = MaterialTheme.typography.bodyLarge,
                            color = palette.textSecondary,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        val firstEp = activeSeason?.episodes?.firstOrNull()
                        if (firstEp != null) {
                            CarPrimaryButton(
                                text = "Play S${activeSeason.seasonNumber} E${firstEp.episodeNumber ?: 1}",
                                icon = Icons.Rounded.PlayArrow,
                                onClick = {
                                    viewModel.startPlayback(
                                        section = LibrarySection.SERIES,
                                        item = firstEp,
                                        seriesId = item.id,
                                        seriesName = details?.title ?: item.name,
                                        seasonNumber = activeSeason.seasonNumber,
                                        episodeQueue = activeSeason.episodes
                                    )
                                }
                            )
                        }
                        CarSecondaryButton(
                            text = if (isFav) "Favourited" else "Favourite",
                            icon = if (isFav) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            active = isFav,
                            onClick = { viewModel.toggleFavourite(LibrarySection.SERIES, item) }
                        )
                        CarSecondaryButton(
                            text = if (isWatchLater) "Saved" else "Watch Later",
                            icon = if (isWatchLater) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                            active = isWatchLater,
                            onClick = { viewModel.toggleWatchLater(LibrarySection.SERIES, item) }
                        )
                    }
                }
            }
        }

        if (state.isLoadingSeriesDetails) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    CircularProgressIndicator(modifier = Modifier.size(24.dp), color = palette.accent)
                    Text("Loading seasons & episodes...", color = palette.textSecondary)
                }
            }
        } else if (seasons.isNotEmpty()) {
            item {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    itemsIndexed(seasons) { idx, season ->
                        CarChip(
                            label = "Season ${season.seasonNumber} (${season.episodes.size})",
                            selected = idx == selectedSeasonIndex,
                            onClick = { selectedSeasonIndex = idx }
                        )
                    }
                }
            }

            if (activeSeason != null) {
                itemsIndexed(activeSeason.episodes, key = { idx, ep -> "ep-${ep.id}-$idx" }) { idx, ep ->
                    val history = state.historyEntry(LibrarySection.SERIES, ep)
                    val isWatched = state.isEpisodeWatched(item.id, ep.id) || history?.isNearlyComplete == true
                    Surface(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .clickable {
                                viewModel.startPlayback(
                                    section = LibrarySection.SERIES,
                                    item = ep,
                                    seriesId = item.id,
                                    seriesName = details?.title ?: item.name,
                                    seasonNumber = activeSeason.seasonNumber,
                                    episodeQueue = activeSeason.episodes
                                )
                            },
                        shape = RoundedCornerShape(18.dp),
                        color = palette.surface,
                        border = BorderStroke(1.dp, palette.border)
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(16.dp)
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(150.dp)
                                    .height(86.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(palette.surfaceElevated)
                            ) {
                                val thumb = ep.artwork ?: item.artwork
                                if (!thumb.isNullOrBlank()) {
                                    AsyncImage(
                                        model = thumb,
                                        contentDescription = ep.episodeTitle(idx + 1),
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize()
                                    )
                                }
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.Center)
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(palette.accent.copy(alpha = 0.92f)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = Color(0xFF041017))
                                }
                                if (history != null && !isWatched && history.progressFraction > 0.02f) {
                                    LinearProgressIndicator(
                                        progress = { history.progressFraction },
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .height(4.dp)
                                            .align(Alignment.BottomCenter),
                                        color = palette.accent,
                                        trackColor = Color(0x55FFFFFF)
                                    )
                                }
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Text(
                                        text = "S${activeSeason.seasonNumber} · E${ep.episodeNumber ?: (idx + 1)}",
                                        style = MaterialTheme.typography.labelMedium,
                                        color = palette.accent,
                                        fontWeight = FontWeight.Bold
                                    )
                                    if (isWatched) {
                                        Surface(
                                            shape = RoundedCornerShape(999.dp),
                                            color = Color(0xFF22C55E)
                                        ) {
                                            Text(
                                                text = "WATCHED",
                                                style = MaterialTheme.typography.labelSmall,
                                                color = Color(0xFF041017),
                                                fontWeight = FontWeight.ExtraBold,
                                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp)
                                            )
                                        }
                                    }
                                }
                                Text(
                                    text = ep.episodeTitle(idx + 1),
                                    style = MaterialTheme.typography.titleMedium,
                                    color = palette.textPrimary,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                                if (history != null && !isWatched) {
                                    Text(
                                        text = "Resume at ${formatDurationSeconds(history.positionMs / 1000L)}",
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = palette.textSecondary
                                    )
                                }
                            }
                        }
                    }
                }
            }
        } else {
            item {
                Text(
                    text = if (!item.directSource.isNullOrBlank()) {
                        "This M3U series item plays directly."
                    } else {
                        "No episodes returned by provider."
                    },
                    color = palette.textSecondary
                )
                if (!item.directSource.isNullOrBlank()) {
                    Spacer(Modifier.height(10.dp))
                    CarPrimaryButton(
                        text = "Play Direct Stream",
                        icon = Icons.Rounded.PlayArrow,
                        onClick = { viewModel.startPlayback(LibrarySection.SERIES, item) }
                    )
                }
            }
        }
    }
}
