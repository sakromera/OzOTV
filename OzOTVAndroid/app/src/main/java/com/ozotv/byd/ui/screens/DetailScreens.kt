package com.ozotv.byd.ui.screens

import com.ozotv.byd.l10n.tr
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CheckCircleOutline
import androidx.compose.material.icons.rounded.DoneAll
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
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
import com.ozotv.byd.ui.components.DownloadIconButton
import com.ozotv.byd.ui.components.DownloadMovieButton
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import com.ozotv.byd.ui.components.formatDurationSeconds
import com.ozotv.byd.ui.theme.LocalOzPalette

@OptIn(ExperimentalLayoutApi::class)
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
                text = tr("Back"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = { viewModel.closeMovieDetails() }
            )
        }

        item {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 320.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(palette.surfaceElevated)
            ) {
                val bg = details?.backdrop ?: item.backdrop ?: details?.artwork ?: item.artwork
                if (!bg.isNullOrBlank()) {
                    AsyncImage(
                        model = bg,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.matchParentSize()
                    )
                }
                Box(
                    modifier = Modifier
                        .matchParentSize()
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

                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(top = 6.dp)
                    ) {
                        CarPrimaryButton(
                            text = if (resumeMs > 0L) "${tr("Resume")} (${formatDurationSeconds(resumeMs / 1000L)})" else tr("Play Movie"),
                            icon = Icons.Rounded.PlayArrow,
                            onClick = { viewModel.startPlayback(LibrarySection.MOVIES, item) }
                        )
                        if (resumeMs > 0L) {
                            CarSecondaryButton(
                                text = tr("Start Over"),
                                icon = Icons.Rounded.Replay,
                                onClick = { viewModel.startPlayback(LibrarySection.MOVIES, item, startFromBeginning = true) }
                            )
                        }
                        CarSecondaryButton(
                            text = if (isFav) tr("Favourited") else tr("Favourite"),
                            icon = if (isFav) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            active = isFav,
                            onClick = { viewModel.toggleFavourite(LibrarySection.MOVIES, item) }
                        )
                        CarSecondaryButton(
                            text = if (isWatchLater) tr("In Watch Later") else tr("Watch Later"),
                            icon = if (isWatchLater) Icons.Rounded.Bookmark else Icons.Rounded.BookmarkBorder,
                            active = isWatchLater,
                            onClick = { viewModel.toggleWatchLater(LibrarySection.MOVIES, item) }
                        )
                        DownloadMovieButton(state, viewModel, item)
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
                            Text(tr("Fetching synopsis & cast..."), color = palette.textSecondary)
                        }
                    }
                    Text(
                        text = details?.plot ?: tr("Ready to stream on OzOTV."),
                        style = MaterialTheme.typography.bodyLarge,
                        color = palette.textPrimary
                    )
                    if (!details?.director.isNullOrBlank()) {
                        Text("${tr("Director")}: ${details?.director}", style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                    }
                    if (!details?.cast.isNullOrBlank()) {
                        Text("${tr("Cast")}: ${details?.cast}", style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SeriesDetailScreen(
    item: StreamItem,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val details = state.selectedSeriesDetails
    val seasons = details?.seasons.orEmpty()
    val autoSeasonIndex = seasons.indexOfFirst { season ->
        season.episodes.any { ep -> !state.isEpisodeWatched(item.id, ep.id) }
    }.takeIf { it >= 0 } ?: 0
    var manualSeasonIndex by remember(item.id) { mutableStateOf<Int?>(null) }
    val selectedSeasonIndex = (manualSeasonIndex ?: autoSeasonIndex).coerceIn(0, (seasons.size - 1).coerceAtLeast(0))
    var showWatchedEpisodes by remember(item.id, selectedSeasonIndex) { mutableStateOf(false) }
    val activeSeason = seasons.getOrNull(selectedSeasonIndex)
    val isFav = state.isFavourite(LibrarySection.SERIES, item)
    val isWatchLater = state.isWatchLater(LibrarySection.SERIES, item)
    val seriesTitle = details?.title ?: item.name
    val seriesEntry = state.seriesEntry(item.id)

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.background),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        item {
            CarSecondaryButton(
                text = tr("Back"),
                icon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = { viewModel.closeSeriesDetails() }
            )
        }

        item {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 260.dp)
                    .clip(RoundedCornerShape(24.dp))
                    .background(palette.surfaceElevated)
            ) {
                val bg = details?.backdrop ?: item.backdrop ?: details?.artwork ?: item.artwork
                if (!bg.isNullOrBlank()) {
                    AsyncImage(
                        model = bg,
                        contentDescription = item.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.matchParentSize()
                    )
                }
                Box(
                    modifier = Modifier
                        .matchParentSize()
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
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val nextTarget = activeSeason?.let { s ->
                            s.episodes.firstOrNull { !state.isEpisodeWatched(item.id, it.id) }?.let { s to it }
                        } ?: seasons.firstNotNullOfOrNull { s ->
                            s.episodes.firstOrNull { !state.isEpisodeWatched(item.id, it.id) }?.let { s to it }
                        } ?: activeSeason?.let { s ->
                            s.episodes.firstOrNull()?.let { s to it }
                        }
                        if (nextTarget != null) {
                            val (playSeason, nextEp) = nextTarget
                            val nextIdx = playSeason.episodes.indexOfFirst { it.id == nextEp.id }.coerceAtLeast(0)
                            CarPrimaryButton(
                                text = "${tr("Play")} S${playSeason.seasonNumber} E${nextEp.episodeNumber ?: (nextIdx + 1)}",
                                icon = Icons.Rounded.PlayArrow,
                                onClick = {
                                    viewModel.startPlayback(
                                        section = LibrarySection.SERIES,
                                        item = nextEp,
                                        seriesId = item.id,
                                        seriesName = seriesTitle,
                                        seasonNumber = playSeason.seasonNumber,
                                        episodeQueue = playSeason.episodes
                                    )
                                }
                            )
                        }
                        CarSecondaryButton(
                            text = if (isFav) tr("Favourited") else tr("Favourite"),
                            icon = if (isFav) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            active = isFav,
                            onClick = { viewModel.toggleFavourite(LibrarySection.SERIES, item) }
                        )
                        CarSecondaryButton(
                            text = if (isWatchLater) tr("Saved") else tr("Watch Later"),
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
                    Text(tr("Loading seasons & episodes..."), color = palette.textSecondary)
                }
            }
        } else if (seasons.isNotEmpty()) {
            item {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    itemsIndexed(seasons) { idx, season ->
                        val doneInS = season.episodes.count { ep -> state.isEpisodeWatched(item.id, ep.id) }
                        val label = when {
                            season.episodes.isNotEmpty() && doneInS == season.episodes.size ->
                                "${tr("Season {1}", season.seasonNumber)} ✓"
                            doneInS > 0 ->
                                "${tr("Season {1}", season.seasonNumber)} ($doneInS/${season.episodes.size})"
                            else ->
                                "${tr("Season {1}", season.seasonNumber)} (${season.episodes.size})"
                        }
                        CarChip(
                            label = label,
                            selected = idx == selectedSeasonIndex,
                            onClick = {
                                manualSeasonIndex = idx
                                showWatchedEpisodes = false
                            }
                        )
                    }
                }
            }

            if (activeSeason != null) {
                val indexedEpisodes = activeSeason.episodes.mapIndexed { idx, ep -> idx to ep }
                val watchedIndexed = indexedEpisodes.filter { (_, ep) ->
                    state.isEpisodeWatched(item.id, ep.id)
                }
                val unwatchedIndexed = indexedEpisodes.filter { (_, ep) ->
                    !state.isEpisodeWatched(item.id, ep.id)
                }
                val watchedCount = watchedIndexed.size
                val allSeasonWatched = activeSeason.episodes.isNotEmpty() && unwatchedIndexed.isEmpty()

                if (activeSeason.episodes.isNotEmpty()) {
                    item(key = "season-header-${activeSeason.seasonNumber}") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    text = if (watchedCount > 0) {
                                        tr("{1} of {2} watched", watchedCount, activeSeason.episodes.size)
                                    } else {
                                        tr("{1} episodes", activeSeason.episodes.size)
                                    },
                                    style = MaterialTheme.typography.titleSmall,
                                    color = if (allSeasonWatched) Color(0xFF22C55E) else palette.textSecondary,
                                    fontWeight = FontWeight.SemiBold
                                )
                                CarSecondaryButton(
                                    text = if (allSeasonWatched) tr("Mark Season Unwatched") else tr("Mark Season Watched"),
                                    icon = if (allSeasonWatched) Icons.Rounded.VisibilityOff else Icons.Rounded.DoneAll,
                                    onClick = {
                                        if (!allSeasonWatched) {
                                            manualSeasonIndex = null
                                        }
                                        viewModel.setEpisodesWatched(item, activeSeason.episodes, watched = !allSeasonWatched)
                                    }
                                )
                            }
                            if (watchedCount > 0) {
                                LinearProgressIndicator(
                                    progress = { watchedCount.toFloat() / activeSeason.episodes.size.toFloat() },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(5.dp)
                                        .clip(RoundedCornerShape(999.dp)),
                                    color = if (allSeasonWatched) Color(0xFF22C55E) else palette.accent,
                                    trackColor = palette.surfaceElevated
                                )
                            }
                        }
                    }
                }

                if (unwatchedIndexed.isNotEmpty()) {
                    if (watchedCount > 0) {
                        item(key = "remaining-label-${activeSeason.seasonNumber}") {
                            Text(
                                text = "${tr("Remaining")} (${unwatchedIndexed.size})",
                                style = MaterialTheme.typography.titleSmall,
                                color = palette.accent,
                                fontWeight = FontWeight.Bold
                            )
                        }
                    }
                    items(unwatchedIndexed, key = { (idx, ep) -> "unwatched-${ep.id}-$idx" }) { (idx, ep) ->
                        val upToHere = activeSeason.episodes.take(idx + 1)
                        val showCatchUp = idx > 0 && upToHere.any { !state.isEpisodeWatched(item.id, it.id) }
                        AndroidEpisodeRow(
                            seriesItem = item,
                            seriesTitle = seriesTitle,
                            seasonNumber = activeSeason.seasonNumber,
                            episode = ep,
                            episodeIndex = idx,
                            seasonEpisodes = activeSeason.episodes,
                            entry = seriesEntry,
                            isWatched = false,
                            dimmed = false,
                            showCatchUp = showCatchUp,
                            onPlay = {
                                viewModel.startPlayback(
                                    section = LibrarySection.SERIES,
                                    item = ep,
                                    seriesId = item.id,
                                    seriesName = seriesTitle,
                                    seasonNumber = activeSeason.seasonNumber,
                                    episodeQueue = activeSeason.episodes
                                )
                            },
                            onToggleWatched = {
                                viewModel.setEpisodesWatched(item, listOf(ep), watched = true)
                            },
                            onCatchUpToHere = {
                                viewModel.setEpisodesWatched(item, upToHere, watched = true)
                            },
                            downloadButton = { DownloadIconButton(state, viewModel, ep, item, activeSeason.seasonNumber) }
                        )
                    }
                }

                if (watchedIndexed.isNotEmpty()) {
                    if (unwatchedIndexed.isNotEmpty()) {
                        item(key = "watched-drawer-${activeSeason.seasonNumber}") {
                            Surface(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .clickable { showWatchedEpisodes = !showWatchedEpisodes },
                                shape = RoundedCornerShape(14.dp),
                                color = Color(0x1A22C55E),
                                border = BorderStroke(1.dp, Color(0x4D22C55E))
                            ) {
                                Row(
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.CheckCircle,
                                        contentDescription = null,
                                        tint = Color(0xFF22C55E),
                                        modifier = Modifier.size(20.dp)
                                    )
                                    Text(
                                        text = "${tr("Watched Episodes")} (${watchedIndexed.size})",
                                        style = MaterialTheme.typography.titleSmall,
                                        color = palette.textPrimary,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier.weight(1f)
                                    )
                                    Icon(
                                        imageVector = if (showWatchedEpisodes) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                                        contentDescription = if (showWatchedEpisodes) tr("Hide") else tr("Show"),
                                        tint = Color(0xFF22C55E)
                                    )
                                }
                            }
                        }
                        if (showWatchedEpisodes) {
                            items(watchedIndexed, key = { (idx, ep) -> "watched-${ep.id}-$idx" }) { (idx, ep) ->
                                AndroidEpisodeRow(
                                    seriesItem = item,
                                    seriesTitle = seriesTitle,
                                    seasonNumber = activeSeason.seasonNumber,
                                    episode = ep,
                                    episodeIndex = idx,
                                    seasonEpisodes = activeSeason.episodes,
                                    entry = seriesEntry,
                                    isWatched = true,
                                    dimmed = true,
                                    showCatchUp = false,
                                    onPlay = {
                                        viewModel.startPlayback(
                                            section = LibrarySection.SERIES,
                                            item = ep,
                                            seriesId = item.id,
                                            seriesName = seriesTitle,
                                            seasonNumber = activeSeason.seasonNumber,
                                            episodeQueue = activeSeason.episodes
                                        )
                                    },
                                    onToggleWatched = {
                                        viewModel.setEpisodesWatched(item, listOf(ep), watched = false)
                                    },
                                    onCatchUpToHere = {},
                                    downloadButton = { DownloadIconButton(state, viewModel, ep, item, activeSeason.seasonNumber) }
                                )
                            }
                        }
                    } else {
                        items(watchedIndexed, key = { (idx, ep) -> "all-watched-${ep.id}-$idx" }) { (idx, ep) ->
                            AndroidEpisodeRow(
                                seriesItem = item,
                                seriesTitle = seriesTitle,
                                seasonNumber = activeSeason.seasonNumber,
                                episode = ep,
                                episodeIndex = idx,
                                seasonEpisodes = activeSeason.episodes,
                                entry = seriesEntry,
                                isWatched = true,
                                dimmed = false,
                                showCatchUp = false,
                                onPlay = {
                                    viewModel.startPlayback(
                                        section = LibrarySection.SERIES,
                                        item = ep,
                                        seriesId = item.id,
                                        seriesName = seriesTitle,
                                        seasonNumber = activeSeason.seasonNumber,
                                        episodeQueue = activeSeason.episodes
                                    )
                                },
                                onToggleWatched = {
                                    viewModel.setEpisodesWatched(item, listOf(ep), watched = false)
                                },
                                onCatchUpToHere = {},
                                downloadButton = { DownloadIconButton(state, viewModel, ep, item, activeSeason.seasonNumber) }
                            )
                        }
                    }
                }
            }
        } else {
            item {
                Text(
                    text = if (!item.directSource.isNullOrBlank()) {
                        tr("This M3U series item plays directly.")
                    } else {
                        tr("No episodes returned by provider.")
                    },
                    color = palette.textSecondary
                )
                if (!item.directSource.isNullOrBlank()) {
                    Spacer(Modifier.height(10.dp))
                    CarPrimaryButton(
                        text = tr("Play Direct Stream"),
                        icon = Icons.Rounded.PlayArrow,
                        onClick = { viewModel.startPlayback(LibrarySection.SERIES, item) }
                    )
                }
            }
        }
    }
}

@Composable
private fun AndroidEpisodeRow(
    seriesItem: StreamItem,
    seriesTitle: String,
    seasonNumber: Int,
    episode: StreamItem,
    episodeIndex: Int,
    seasonEpisodes: List<StreamItem>,
    entry: com.ozotv.byd.model.WatchHistoryEntry?,
    isWatched: Boolean,
    dimmed: Boolean,
    showCatchUp: Boolean,
    onPlay: () -> Unit,
    onToggleWatched: () -> Unit,
    onCatchUpToHere: () -> Unit,
    downloadButton: @Composable () -> Unit
) {
    val palette = LocalOzPalette.current
    val resumeMs = entry?.resumeMs(episode.id) ?: 0L
    // Only the current episode's length is saved, so only it can show how far along it is.
    val progress = if (resumeMs > 0L && entry?.playableItem?.id == episode.id) entry.progressFraction else 0f
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (dimmed) 0.72f else 1f)
            .clip(RoundedCornerShape(18.dp))
            .clickable(onClick = onPlay),
        shape = RoundedCornerShape(18.dp),
        color = palette.surface,
        border = BorderStroke(1.dp, palette.border)
    ) {
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val compact = maxWidth < 460.dp
            val thumbWidth = if (compact) 110.dp else 150.dp
            val thumbHeight = if (compact) 64.dp else 86.dp
            Row(
                modifier = Modifier.padding(if (compact) 10.dp else 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(if (compact) 10.dp else 16.dp)
            ) {
                Box(
                    modifier = Modifier
                        .width(thumbWidth)
                        .height(thumbHeight)
                        .clip(RoundedCornerShape(12.dp))
                        .background(palette.surfaceElevated)
                ) {
                    val thumb = episode.artwork ?: seriesItem.artwork
                    if (!thumb.isNullOrBlank()) {
                        AsyncImage(
                            model = thumb,
                            contentDescription = episode.episodeTitle(episodeIndex + 1),
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize()
                        )
                    }
                    Box(
                        modifier = Modifier
                            .align(Alignment.Center)
                            .size(if (compact) 32.dp else 38.dp)
                            .clip(CircleShape)
                            .background(palette.accent.copy(alpha = 0.92f)),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(Icons.Rounded.PlayArrow, contentDescription = null, tint = Color(0xFF041017))
                    }
                    if (!isWatched && progress > 0.02f) {
                        LinearProgressIndicator(
                            progress = { progress },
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
                            text = "S$seasonNumber · E${episode.episodeNumber ?: (episodeIndex + 1)}",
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
                                    text = tr("WATCHED"),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = Color(0xFF041017),
                                    fontWeight = FontWeight.ExtraBold,
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp)
                                )
                            }
                        }
                    }
                    Text(
                        text = episode.episodeTitle(episodeIndex + 1),
                        style = MaterialTheme.typography.titleMedium,
                        color = palette.textPrimary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (resumeMs > 0L && !isWatched) {
                        Text(
                            text = tr("Resume at {1}", formatDurationSeconds(resumeMs / 1000L)),
                            style = MaterialTheme.typography.bodyMedium,
                            color = palette.textSecondary
                        )
                    }
                    if (compact && showCatchUp) {
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .clickable(onClick = onCatchUpToHere)
                                .padding(vertical = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.DoneAll,
                                contentDescription = null,
                                tint = palette.accent,
                                modifier = Modifier.size(16.dp)
                            )
                            Text(
                                text = tr("Watched up to here"),
                                style = MaterialTheme.typography.labelSmall,
                                color = palette.accent,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                    }
                }
                if (!compact && showCatchUp) {
                    IconButton(onClick = onCatchUpToHere) {
                        Icon(
                            imageVector = Icons.Rounded.DoneAll,
                            contentDescription = tr("Mark Episode & Previous as Watched"),
                            tint = palette.accent
                        )
                    }
                }
                downloadButton()
                IconButton(onClick = onToggleWatched) {
                    Icon(
                        imageVector = if (isWatched) Icons.Rounded.CheckCircle else Icons.Rounded.CheckCircleOutline,
                        contentDescription = if (isWatched) tr("Mark as Unwatched") else tr("Mark as Watched"),
                        tint = if (isWatched) Color(0xFF22C55E) else palette.textSecondary
                    )
                }
            }
        }
    }
}
