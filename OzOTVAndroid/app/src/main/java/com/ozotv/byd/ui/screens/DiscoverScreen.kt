package com.ozotv.byd.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.HeartBroken
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.ThumbDown
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ozotv.byd.discover.Discover
import com.ozotv.byd.discover.DiscoverPick
import com.ozotv.byd.discover.DiscoverResult
import com.ozotv.byd.discover.TasteProfile
import com.ozotv.byd.discover.Vibe
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.CardAction
import com.ozotv.byd.ui.components.MediaCard
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.launch

@Composable
fun DiscoverScreen(state: OzOTVUiState, viewModel: OzOTVViewModel) {
    val palette = LocalOzPalette.current
    var isEditingTaste by rememberSaveable { mutableStateOf(false) }
    var isPickingVibe by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<DiscoverResult?>(null) }
    LaunchedEffect(state.visibleItems, state.profileData.taste, state.activeProfile.id) { result = viewModel.discover() }

    if (isEditingTaste) {
        TasteEditor(state.profileData.taste, onBack = { isEditingTaste = false }, onChange = viewModel::updateTaste)
        return
    }
    // Rejected titles disappear at once; the lists are rebuilt the next time Discover opens.
    val hidden = remember(state.profileData) { Discover.hiddenIds(state.profileData) }
    val found = result
    val shelves = if (found == null) emptyList() else buildList {
        add(Triple(tr("Picked for You"), found.picked, false))
        found.becauseTitle?.let { add(Triple(tr("Because You Watched {1}", it), found.because, false)) }
        found.shelves.forEach { add(Triple(tr(it.title), it.picks, it.isRanked)) }
    }.map { (title, picks, isRanked) -> Triple(title, picks.filter { it.id !in hidden }, isRanked) }.filter { it.second.isNotEmpty() }

    LazyColumn(
        modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 24.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp)
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(tr("Discover"), style = MaterialTheme.typography.headlineMedium, color = palette.textPrimary)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    CarPrimaryButton(text = tr("Play Something"), icon = Icons.Rounded.Shuffle, onClick = { isPickingVibe = true })
                    CarSecondaryButton(text = tr("Taste Studio"), icon = Icons.Rounded.Tune, onClick = { isEditingTaste = true })
                }
                if (!state.profileData.taste.hasPreferences) {
                    Text(tr("Set up languages, genres, moods & quality bar"), style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                }
            }
        }
        if (found == null) {
            item { CircularProgressIndicator(color = palette.accent) }
        } else {
            if (shelves.isEmpty()) item {
                Text(tr("Nothing matches your taste settings. Try allowing more languages or genres."), color = palette.textSecondary)
            }
            itemsIndexed(shelves, key = { index, _ -> "shelf-$index" }) { _, (title, picks, isRanked) ->
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(title, style = MaterialTheme.typography.headlineSmall, color = palette.textPrimary)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        itemsIndexed(picks, key = { _, pick -> pick.id }) { index, pick ->
                            MediaCard(
                                item = pick.item, section = pick.section, width = 215.dp,
                                badge = if (isRanked) "#${index + 1}" else pick.item.rating?.takeIf { it > 0 }?.let { "★ %.1f".format(it) },
                                subtitle = pick.reason?.let { tr(it) },
                                actions = discoverActions(pick, state, viewModel),
                                onClick = { openPick(pick, viewModel) }
                            )
                        }
                    }
                }
            }
        }
    }
    if (isPickingVibe) PlaySomethingDialog(viewModel) { isPickingVibe = false }
}

private fun openPick(pick: DiscoverPick, viewModel: OzOTVViewModel) =
    if (pick.section == LibrarySection.SERIES) viewModel.openSeriesDetails(pick.item) else viewModel.openMovieDetails(pick.item)

private fun discoverActions(pick: DiscoverPick, state: OzOTVUiState, viewModel: OzOTVViewModel) = listOf(
    if (pick.id in state.profileData.taste.lovedIds) CardAction("Remove Love", Icons.Rounded.HeartBroken) { viewModel.setLoved(pick.section, pick.item, false) }
    else CardAction("Love It", Icons.Rounded.Favorite) { viewModel.setLoved(pick.section, pick.item, true) },
    CardAction("Already Watched", Icons.Rounded.CheckCircle) { viewModel.markAlreadyWatched(pick.section, pick.item) },
    CardAction("Not Interested", Icons.Rounded.ThumbDown) { viewModel.setNotInterested(pick.section, pick.item) }
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PlaySomethingDialog(viewModel: OzOTVViewModel, onDismiss: () -> Unit) {
    val palette = LocalOzPalette.current
    val scope = rememberCoroutineScope()
    var vibe by remember { mutableStateOf(Vibe.SURPRISE) }
    var pick by remember { mutableStateOf<DiscoverPick?>(null) }
    var offered by remember { mutableStateOf(emptySet<String>()) }
    var hasLooked by remember { mutableStateOf(false) }
    fun look(next: Vibe) {
        vibe = next
        scope.launch {
            pick = viewModel.playSomething(next, offered)
            hasLooked = true
            pick?.let { offered = offered + it.id }
        }
    }
    LaunchedEffect(Unit) { look(vibe) }
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = palette.surface,
        title = { Text(tr("Play Something")) },
        text = {
            Column(modifier = Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Vibe.entries.forEach { CarChip(label = tr(it.title), selected = it == vibe, onClick = { look(it) }) }
                }
                val current = pick
                if (current != null) {
                    MediaCard(
                        item = current.item, section = current.section, width = 300.dp,
                        badge = current.item.rating?.takeIf { it > 0 }?.let { "★ %.1f".format(it) },
                        subtitle = current.reason?.let { tr(it) },
                        onClick = { onDismiss(); openPick(current, viewModel) }
                    )
                } else if (hasLooked) {
                    Text(tr("No more matches. Try another mood."), color = palette.textSecondary)
                } else CircularProgressIndicator(color = palette.accent)
            }
        },
        confirmButton = {
            TextButton(enabled = pick != null, onClick = { pick?.let { onDismiss(); viewModel.startPlayback(it.section, it.item) } }) { Text(tr("Play"), color = palette.accent) }
        },
        dismissButton = { TextButton(onClick = { look(vibe) }) { Text(tr("Another")) } }
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TasteEditor(taste: TasteProfile, onBack: () -> Unit, onChange: ((TasteProfile) -> TasteProfile) -> Unit) {
    androidx.activity.compose.BackHandler(onBack = onBack)

    @Composable
    fun Choices(title: String, options: List<Pair<String, String>>, isSelected: (String) -> Boolean, onSelect: (String) -> Unit) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, color = LocalOzPalette.current.textPrimary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                options.forEach { (id, label) -> CarChip(label = tr(label), selected = isSelected(id), onClick = { onSelect(id) }) }
            }
        }
    }
    fun List<String>.toggling(id: String) = if (id in this) this - id else this + id

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            CarSecondaryButton(text = tr("Back"), icon = Icons.AutoMirrored.Rounded.ArrowBack, onClick = onBack)
            Text(tr("Taste Studio"), style = MaterialTheme.typography.headlineMedium)
        }
        Choices(tr("Languages"), Discover.languages, { it in taste.languages }) { id -> onChange { it.copy(languages = it.languages.toggling(id)) } }
        Choices(tr("Favourite Genres"), Discover.genres, { it in taste.genres }) { id ->
            onChange { it.copy(genres = it.genres.toggling(id), excludedGenres = it.excludedGenres - id) }
        }
        Choices(tr("Blocked Genres"), Discover.genres, { it in taste.excludedGenres }) { id ->
            onChange { it.copy(excludedGenres = it.excludedGenres.toggling(id), genres = it.genres - id) }
        }
        Choices(tr("Moods"), Discover.moods, { it in taste.moods }) { id -> onChange { it.copy(moods = it.moods.toggling(id)) } }
        Choices(
            tr("Release Years"),
            listOf("all" to /* l10n */ "Any Year", "recent" to /* l10n */ "2021 or Newer", "modern" to /* l10n */ "2010 or Newer", "classics" to /* l10n */ "2005 or Older"), { it == taste.era }
        ) { id -> onChange { it.copy(era = id) } }
        Choices(
            tr("Minimum Rating"), listOf("0.0" to /* l10n */ "Any Rating", "6.5" to /* l10n */ "★ 6.5+", "7.5" to /* l10n */ "★ 7.5+"), { it.toDouble() == taste.minRating }
        ) { id -> onChange { it.copy(minRating = id.toDouble()) } }
        Choices(
            tr("Show Me"), listOf("balanced" to /* l10n */ "Movies & Series", "movies" to /* l10n */ "Movies", "series" to /* l10n */ "Series"), { it == taste.contentMix }
        ) { id -> onChange { it.copy(contentMix = id) } }
    }
}
