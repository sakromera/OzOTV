package com.ozotv.byd.ui.screens

import com.ozotv.byd.ui.components.CardAction
import com.ozotv.byd.model.WatchHistoryEntry
import com.ozotv.byd.l10n.tr
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Timer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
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
import com.ozotv.byd.state.NavTab
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.MediaCard
import com.ozotv.byd.data.DownloadStatus
import com.ozotv.byd.ui.components.downloadActions
import com.ozotv.byd.ui.components.downloadStatusText
import com.ozotv.byd.ui.components.downloadTitle
import com.ozotv.byd.ui.components.formatDurationSeconds
import com.ozotv.byd.ui.theme.LocalOzPalette

@Composable
fun LoungeHomeScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val liveItems = state.filteredItems(LibrarySection.LIVE)
    val movieItems = state.filteredItems(LibrarySection.MOVIES)
    val seriesItems = state.filteredItems(LibrarySection.SERIES)
    val upNext = remember(state.profileData, state.items) { state.upNext() }
    val favourites = state.visibleFavourites
    val watchLater = state.visibleWatchLater
    val downloads = state.visibleDownloads

    val heroHistoryEntry = upNext.current
    val heroCandidate: Pair<LibrarySection, StreamItem>? = when {
        heroHistoryEntry != null -> heroHistoryEntry.section to heroHistoryEntry.item
        movieItems.isNotEmpty() -> LibrarySection.MOVIES to movieItems.first()
        seriesItems.isNotEmpty() -> LibrarySection.SERIES to seriesItems.first()
        liveItems.isNotEmpty() -> LibrarySection.LIVE to liveItems.first()
        else -> null
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 24.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp)
    ) {
        // Charging Stop Timer Strip (Car Mode only, subscribes to isolated timer flow)
        if (state.isCarModeEffective) {
            item {
                ChargingTimerBanner(viewModel = viewModel)
            }
        }

        // Error or loading banner
        if (state.isLoading && heroCandidate == null) {
            item {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(22.dp),
                    color = palette.surface,
                    border = BorderStroke(1.dp, palette.border)
                ) {
                    Row(
                        modifier = Modifier.padding(28.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(18.dp)
                    ) {
                        CircularProgressIndicator(color = palette.accent)
                        Column {
                            Text(tr("Connecting to {1}", state.activeProvider.name), style = MaterialTheme.typography.titleLarge)
                            Text(
                                state.statusMessage ?: tr("Loading channels and VOD library..."),
                                style = MaterialTheme.typography.bodyMedium,
                                color = palette.textSecondary
                            )
                        }
                    }
                }
            }
        }

        if (state.errorMessage != null) {
            item {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(18.dp),
                    color = Color(0xFF2B1218),
                    border = BorderStroke(1.dp, palette.danger.copy(alpha = 0.6f))
                ) {
                    Row(
                        modifier = Modifier.padding(18.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(tr("Provider Connection Issue"), style = MaterialTheme.typography.titleMedium, color = Color(0xFFFECDD3))
                            Text(state.errorMessage, style = MaterialTheme.typography.bodyMedium, color = Color(0xFFFDA4AF))
                        }
                        Spacer(Modifier.width(12.dp))
                        CarSecondaryButton(
                            text = tr("Retry"),
                            icon = Icons.Rounded.Refresh,
                            onClick = { viewModel.loadLibrary(forceRefresh = true) }
                        )
                    }
                }
            }
        }

        // Featured Hero Banner
        if (heroCandidate != null) {
            item {
                val (heroSection, heroItem) = heroCandidate
                val resumeMs = heroHistoryEntry?.resumeMs(heroHistoryEntry.playableItem.id) ?: 0L
                val isFav = state.isFavourite(heroSection, heroItem)
                FeaturedLoungeHero(
                    section = heroSection,
                    item = heroItem,
                    resumeMs = resumeMs,
                    episodeLabel = heroHistoryEntry?.let { episodeLabel(it) },
                    isFavourite = isFav,
                    providerName = state.activeProvider.name,
                    onPlay = {
                        if (heroHistoryEntry != null) {
                            viewModel.resume(heroHistoryEntry)
                        } else {
                            when (heroSection) {
                                LibrarySection.SERIES -> viewModel.openSeriesDetails(heroItem)
                                else -> viewModel.startPlayback(heroSection, heroItem)
                            }
                        }
                    },
                    onDetails = {
                        when (heroSection) {
                            LibrarySection.MOVIES -> viewModel.openMovieDetails(heroItem)
                            LibrarySection.SERIES -> viewModel.openSeriesDetails(heroItem)
                            LibrarySection.LIVE -> viewModel.startPlayback(heroSection, heroItem)
                        }
                    },
                    onToggleFav = { viewModel.toggleFavourite(heroSection, heroItem) }
                )
            }
        } else if (!state.isLoading) {
            item {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(22.dp),
                    color = palette.surface,
                    border = BorderStroke(1.dp, palette.border)
                ) {
                    Column(
                        modifier = Modifier.padding(28.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(tr("Welcome to OzOTV"), style = MaterialTheme.typography.headlineMedium)
                        Text(
                            tr("Connect an Xtream Codes account, M3U playlist via Phone QR Pairing, or preview instantly with legal Demo Streams."),
                            style = MaterialTheme.typography.bodyLarge,
                            color = palette.textSecondary
                        )
                        CarPrimaryButton(
                            text = tr("Open Setup & QR Pairing"),
                            icon = Icons.Rounded.Settings,
                            onClick = { viewModel.selectTab(NavTab.SETTINGS) }
                        )
                    }
                }
            }
        }

        if (upNext.newEpisodes.isNotEmpty() || upNext.others.isNotEmpty()) {
            item {
                SectionShelfHeader(title = tr("Up Next"), count = upNext.newEpisodes.size + upNext.others.size)
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(upNext.newEpisodes, key = { "new-${it.alert.seriesId}" }) { card ->
                        MediaCard(
                            item = card.series,
                            section = LibrarySection.SERIES,
                            width = 240.dp,
                            badge = "+${card.alert.newCount} ${tr("NEW")}",
                            highlightBadge = true,
                            subtitle = card.entry?.takeIf { it.playableItem.id == card.alert.episodeId }?.let { episodeLabel(it) }
                                ?: "${card.alert.latestEpisodeCount} ${tr("Episodes")}",
                            actions = upNextActions(LibrarySection.SERIES, card.series, viewModel),
                            onClick = { viewModel.openSeriesDetails(card.series) }
                        )
                    }
                    items(upNext.others, key = { it.entryId }) { entry ->
                        MediaCard(
                            item = entry.item,
                            section = entry.section,
                            width = 240.dp,
                            progressFraction = entry.progressFraction,
                            subtitle = listOfNotNull(
                                episodeLabel(entry),
                                tr("{1} watched", formatDurationSeconds(entry.positionMs / 1000L)).takeIf { entry.episode == null }
                            ).joinToString(" · "),
                            actions = upNextActions(entry.section, entry.item, viewModel),
                            onClick = { viewModel.resume(entry) }
                        )
                    }
                }
            }
        }

        // Live TV Quick Zap Shelf
        if (liveItems.isNotEmpty()) {
            item {
                SectionShelfHeader(
                    title = tr("Live TV · Quick Zap"),
                    count = liveItems.size,
                    actionLabel = tr("All Live"),
                    onAction = { viewModel.selectTab(NavTab.LIVE) }
                )
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    itemsIndexed(liveItems.take(18), key = { idx, item -> "live-${item.id}-$idx" }) { _, item ->
                        MediaCard(
                            item = item,
                            section = LibrarySection.LIVE,
                            width = 215.dp,
                            badge = "LIVE",
                            onClick = { viewModel.startPlayback(LibrarySection.LIVE, item) }
                        )
                    }
                }
            }
        }

        // Favourites Shelf
        if (favourites.isNotEmpty()) {
            item {
                SectionShelfHeader(title = tr("Favourites"), count = favourites.size)
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(favourites, key = { "fav-${it.entryId}" }) { saved ->
                        MediaCard(
                            item = saved.item,
                            section = saved.section,
                            width = 215.dp,
                            badge = tr(saved.section.label).uppercase(),
                            onClick = { openItemBySection(saved.section, saved.item, viewModel) }
                        )
                    }
                }
            }
        }

        // Watch Later Shelf
        if (watchLater.isNotEmpty()) {
            item {
                SectionShelfHeader(title = tr("Watch Later"), count = watchLater.size)
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(watchLater, key = { "wl-${it.entryId}" }) { saved ->
                        MediaCard(
                            item = saved.item,
                            section = saved.section,
                            width = 215.dp,
                            badge = tr("SAVED"),
                            onClick = { openItemBySection(saved.section, saved.item, viewModel) }
                        )
                    }
                }
            }
        }

        if (downloads.isNotEmpty()) {
            item {
                SectionShelfHeader(title = tr("Downloads"), count = downloads.size)
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(downloads, key = { "download-${it.id}" }) { entry ->
                        val isReady = entry.status == DownloadStatus.DONE
                        MediaCard(
                            item = entry.series ?: entry.item,
                            section = entry.section,
                            width = 215.dp,
                            progressFraction = entry.progress.takeIf { !isReady && it > 0f },
                            badge = if (isReady) tr("DOWNLOADED") else null,
                            subtitle = (if (entry.series != null) "${downloadTitle(entry)} · " else "") + downloadStatusText(entry),
                            actions = downloadActions(entry, viewModel),
                            onClick = { if (isReady) viewModel.playDownload(entry) else openItemBySection(entry.section, entry.series ?: entry.item, viewModel) }
                        )
                    }
                }
            }
        }

        // Movies Shelf
        if (movieItems.isNotEmpty()) {
            item {
                SectionShelfHeader(
                    title = tr("Movies for Your Stop"),
                    count = movieItems.size,
                    actionLabel = tr("All Movies"),
                    onAction = { viewModel.selectTab(NavTab.MOVIES) }
                )
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    itemsIndexed(movieItems.take(20), key = { idx, item -> "movie-${item.id}-$idx" }) { _, item ->
                        MediaCard(
                            item = item,
                            section = LibrarySection.MOVIES,
                            width = 220.dp,
                            onClick = { viewModel.openMovieDetails(item) }
                        )
                    }
                }
            }
        }

        // Series Shelf
        if (seriesItems.isNotEmpty()) {
            item {
                SectionShelfHeader(
                    title = tr("Series & Shorts"),
                    count = seriesItems.size,
                    actionLabel = tr("All Series"),
                    onAction = { viewModel.selectTab(NavTab.SERIES) }
                )
                Spacer(Modifier.height(12.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    itemsIndexed(seriesItems.take(20), key = { idx, item -> "series-${item.id}-$idx" }) { _, item ->
                        MediaCard(
                            item = item,
                            section = LibrarySection.SERIES,
                            width = 220.dp,
                            onClick = { viewModel.openSeriesDetails(item) }
                        )
                    }
                }
            }
        }

        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
private fun ChargingTimerBanner(
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val timer by viewModel.chargingTimerState.collectAsState()
    val remaining = timer.remainingSec

    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = if (timer.completed) Color(0xFF0E3426) else palette.surface,
        border = BorderStroke(
            1.dp,
            if (timer.completed) palette.success else palette.border
        )
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Icon(
                imageVector = if (timer.completed) Icons.Rounded.CheckCircle else Icons.Rounded.Bolt,
                contentDescription = null,
                tint = if (timer.completed) palette.success else palette.accent,
                modifier = Modifier.size(28.dp)
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = when {
                        timer.completed -> tr("Charging Stop Complete — Ready to Roll!")
                        remaining != null -> "${tr("Charging Stop Timer")} · ${tr("{1} left", formatDurationSeconds(remaining))}"
                        else -> tr("Charging Stop Timer")
                    },
                    style = MaterialTheme.typography.titleMedium,
                    color = palette.textPrimary
                )
                Text(
                    text = when {
                        timer.completed -> tr("Unplug when ready or add 5 minutes if you need more charge.")
                        remaining != null -> tr("Timer stays visible in the top bar and video player.")
                        else -> tr("Set a quick reminder so you don't lose track of time while charging.")
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = palette.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }

            if (remaining == null) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(15, 20, 30, 45).forEach { mins ->
                        CarChip(
                            label = "${mins}m",
                            selected = false,
                            onClick = { viewModel.startChargingTimer(mins) }
                        )
                    }
                }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CarSecondaryButton(
                        text = "+5m",
                        icon = Icons.Rounded.Add,
                        onClick = { viewModel.extendChargingTimer(5) }
                    )
                    CarSecondaryButton(
                        text = tr("Clear"),
                        icon = Icons.Rounded.Close,
                        onClick = { viewModel.cancelChargingTimer() }
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FeaturedLoungeHero(
    section: LibrarySection,
    item: StreamItem,
    resumeMs: Long,
    episodeLabel: String?,
    isFavourite: Boolean,
    providerName: String,
    onPlay: () -> Unit,
    onDetails: () -> Unit,
    onToggleFav: () -> Unit
) {
    val palette = LocalOzPalette.current
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 270.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(palette.surfaceElevated)
    ) {
        val imageUrl = item.backdrop ?: item.artwork
        if (!imageUrl.isNullOrBlank()) {
            AsyncImage(
                model = imageUrl,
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
                        colors = listOf(Color(0xEE070A10), Color(0xBB070A10), Color(0x33070A10))
                    )
                )
        )

        Column(
            modifier = Modifier
                .align(Alignment.CenterStart)
                .padding(28.dp)
                .fillMaxWidth(0.75f),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Surface(
                    shape = RoundedCornerShape(8.dp),
                    color = palette.accentContainer
                ) {
                    Text(
                        text = if (resumeMs > 0L || episodeLabel != null) tr("CONTINUE WATCHING") else "${tr("Featured")} · ${tr(section.label)}".uppercase(),
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                        style = MaterialTheme.typography.labelMedium,
                        color = palette.accent,
                        fontWeight = FontWeight.Bold
                    )
                }
                Text(
                    text = providerName,
                    style = MaterialTheme.typography.labelMedium,
                    color = palette.textSecondary
                )
            }

            Text(
                text = item.name,
                style = MaterialTheme.typography.headlineLarge,
                color = palette.textPrimary,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )

            val meta = listOfNotNull(
                episodeLabel,
                item.releaseYear?.toString(),
                item.genreText,
                item.rating?.let { "★ ${String.format("%.1f", it)}" },
                if (resumeMs > 0L) tr("Resume at {1}", formatDurationSeconds(resumeMs / 1000L)) else null
            ).joinToString(" · ")
            if (meta.isNotEmpty()) {
                Text(
                    text = meta,
                    style = MaterialTheme.typography.bodyLarge,
                    color = palette.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }

            Spacer(Modifier.height(4.dp))

            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                CarPrimaryButton(
                    text = when {
                        resumeMs > 0L -> tr("Resume")
                        episodeLabel != null -> tr("Play Now")
                        section == LibrarySection.SERIES -> tr("Open Episodes")
                        else -> tr("Play Now")
                    },
                    icon = Icons.Rounded.PlayArrow,
                    onClick = onPlay
                )
                if (section == LibrarySection.MOVIES || episodeLabel != null) {
                    CarSecondaryButton(
                        text = if (section == LibrarySection.SERIES) tr("Episodes") else tr("Details"),
                        icon = Icons.Rounded.Timer,
                        onClick = onDetails
                    )
                }
                CarSecondaryButton(
                    text = if (isFavourite) tr("Favourited") else tr("Favourite"),
                    icon = if (isFavourite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                    active = isFavourite,
                    onClick = onToggleFav
                )
            }
        }
    }
}

@Composable
private fun SectionShelfHeader(
    title: String,
    count: Int,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null
) {
    val palette = LocalOzPalette.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text(title, style = MaterialTheme.typography.headlineSmall, color = palette.textPrimary)
            Surface(shape = RoundedCornerShape(10.dp), color = palette.surfaceElevated) {
                Text(
                    text = "$count",
                    modifier = Modifier.padding(horizontal = 9.dp, vertical = 3.dp),
                    style = MaterialTheme.typography.labelMedium,
                    color = palette.textSecondary
                )
            }
        }
        if (actionLabel != null && onAction != null) {
            CarChip(label = actionLabel, selected = false, onClick = onAction)
        }
    }
}

private fun openItemBySection(
    section: LibrarySection,
    item: StreamItem,
    viewModel: OzOTVViewModel
) {
    when (section) {
        LibrarySection.LIVE -> viewModel.startPlayback(section, item)
        LibrarySection.MOVIES -> viewModel.openMovieDetails(item)
        LibrarySection.SERIES -> viewModel.openSeriesDetails(item)
    }
}

/** "S2 · E3 · Episode title", or null for a movie. */
private fun episodeLabel(entry: WatchHistoryEntry): String? {
    val episode = entry.episode ?: return null
    val number = listOfNotNull(entry.seasonNumber?.let { "S$it" }, episode.episodeNumber?.let { "E$it" }).joinToString(" · ")
    return listOf(number, episode.episodeTitle()).filter { it.isNotEmpty() }.joinToString(" · ")
}

private fun upNextActions(section: LibrarySection, title: StreamItem, viewModel: OzOTVViewModel): List<CardAction> = listOfNotNull(
    CardAction("View All Episodes", Icons.Rounded.Tv) { viewModel.openSeriesDetails(title) }.takeIf { section == LibrarySection.SERIES },
    CardAction("Already Watched", Icons.Rounded.CheckCircle) { viewModel.markAlreadyWatched(section, title) },
    CardAction("Remove from Continue Watching", Icons.Rounded.VisibilityOff) { viewModel.removeFromUpNext(section, title) }
)
