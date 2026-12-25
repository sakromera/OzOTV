package com.ozotv.byd.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.rounded.CalendarViewDay
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.HeartBroken
import androidx.compose.material.icons.rounded.HighQuality
import androidx.compose.runtime.collectAsState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ozotv.byd.discover.TitleVersions
import com.ozotv.byd.discover.Titles
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.CardAction
import com.ozotv.byd.ui.components.MediaCard
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class CatalogSort(val title: String) {
    PROVIDER("Provider Order"),
    NAME("A–Z"),
    NEWEST("Recently Added"),
    RATING("Top Rated"),
    YEAR("Release Year")
}

private fun List<TitleVersions>.sorted(by: CatalogSort): List<TitleVersions> = when (by) {
    CatalogSort.PROVIDER -> this
    CatalogSort.NAME -> map { it to Titles.key(it.primary.name) }.sortedBy { it.second }.map { it.first }
    CatalogSort.NEWEST -> sortedByDescending { it.primary.addedTimestamp ?: 0L }
    CatalogSort.RATING -> sortedByDescending { it.primary.rating ?: 0.0 }
    CatalogSort.YEAR -> sortedByDescending { it.primary.releaseYear ?: Titles.year(it.primary.name) ?: 0 }
}

/** Letters to jump to, with the first position of each. Titles that don't start with a letter come under "#". */
private fun letters(groups: List<TitleVersions>): List<Pair<Char, Int>> {
    val first = LinkedHashMap<Char, Int>()
    groups.forEachIndexed { index, group ->
        val letter = Titles.key(group.primary.name).firstOrNull()?.uppercaseChar()?.takeIf(Char::isLetter) ?: '#'
        first.putIfAbsent(letter, index)
    }
    return first.toList()
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CatalogScreen(
    section: LibrarySection,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    /** Ignores the start screen's Favourites or last channel, for someone who asked for the main page. */
    opensMainPage: Boolean = false
) {
    val palette = LocalOzPalette.current
    val isLive = section == LibrarySection.LIVE
    val rawCategories = state.filteredCategories(section)
    val pinned = state.profileData.pinnedCategories
    val categories = remember(rawCategories, pinned, state.settings.defaultCategorySortAlpha) {
        if (!state.settings.defaultCategorySortAlpha) rawCategories
        else rawCategories.sortedWith(compareByDescending<ProviderCategory> { "${section.name}-${it.id}" in pinned }.thenBy { it.name.lowercase() })
    }
    val filters = if (isLive) liveFilters(state) else emptyList()
    // Null for the section's main page, which shows its categories.
    var selection by rememberSaveable {
        mutableStateOf(
            when {
                !isLive || opensMainPage -> null
                state.settings.startScreen == "favourites" && state.profileData.favourites.any { it.section == section } -> OzOTVUiState.FAVOURITES
                state.settings.startScreen == "lastChannel" && state.profileData.recentChannelsMs.isNotEmpty() -> OzOTVUiState.RECENT
                else -> null
            }
        )
    }
    val category = categories.firstOrNull { it.id == selection }
    // A category can disappear when the library refreshes or the user hides it.
    val open = selection.takeIf { category != null || filters.any { filter -> filter.first == it } }
    val showsCategories = open == null && categories.size > 1
    var isShowingGuide by rememberSaveable { mutableStateOf(false) }
    var isEditingCategories by remember { mutableStateOf(false) }
    var listEditor by remember { mutableStateOf<ListEditorTarget?>(null) }
    var chosenSort by rememberSaveable { mutableStateOf<CatalogSort?>(null) }
    val sort = chosenSort ?: if (state.settings.defaultCategorySortAlpha) CatalogSort.NAME else CatalogSort.PROVIDER
    val categoryGrid = rememberLazyGridState()

    // O(1) category lookup from pre-computed ViewModel index.
    val rawItems = when {
        showsCategories && !isShowingGuide -> emptyList()
        isLive -> remember(state.visibleItems, state.visibleItemsByCategory, state.profileData, open) {
            state.liveChannels(open.takeUnless { it == OzOTVUiState.ALL })
        }
        else -> state.filteredItemsForCategory(section, open)
    }
    val groups by produceState<List<TitleVersions>?>(null, rawItems, sort) {
        value = null
        value = withContext(Dispatchers.Default) { Titles.grouped(rawItems).sorted(sort) }
    }
    val shown = groups
    if (isShowingGuide && isLive) {
        val title = category?.name ?: filters.firstOrNull { it.first == open }?.second ?: tr("All Channels")
        GuideScreen(shown?.map { it.primary }.orEmpty(), title, state, viewModel) { isShowingGuide = false }
        return
    }
    BackHandler(enabled = open != null && categories.size > 1) { selection = null }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = 14.dp)
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            val centred = Modifier.align(Alignment.CenterVertically)
            if (category != null && categories.size > 1) {
                CarSecondaryButton(text = tr("Categories"), icon = Icons.AutoMirrored.Rounded.ArrowBack, onClick = { selection = null }, modifier = centred)
            }
            Text(
                text = category?.name ?: tr(section.label),
                style = MaterialTheme.typography.headlineMedium,
                color = palette.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = centred
            )
            Text(
                text = when {
                    showsCategories -> tr("{1} categories", categories.size)
                    isLive -> tr("{1} channels", shown?.size ?: rawItems.size)
                    else -> tr("{1} titles", shown?.size ?: rawItems.size)
                },
                style = MaterialTheme.typography.bodyLarge,
                color = palette.textSecondary,
                modifier = centred
            )
            Spacer(Modifier.weight(1f))
            if (isLive) CarSecondaryButton(text = tr("TV Guide"), icon = Icons.Rounded.CalendarViewDay, onClick = { isShowingGuide = true }, modifier = centred)
            if (category == null && state.allCategories(section).isNotEmpty()) {
                CarSecondaryButton(text = tr("Edit Categories"), icon = Icons.Rounded.Tune, onClick = { isEditingCategories = true }, modifier = centred)
            }
            if (!showsCategories) SortMenu(sort, if (isLive) listOf(CatalogSort.PROVIDER, CatalogSort.NAME) else CatalogSort.entries) { chosenSort = it }
        }

        if (isLive) {
            Spacer(Modifier.height(14.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (categories.size > 1) item { CarChip(label = tr("Categories"), selected = open == null || category != null, onClick = { selection = null }) }
                items(filters, key = { it.first }) { (id, label) ->
                    val isAll = id == OzOTVUiState.ALL && categories.size <= 1 && (open == null || category != null)
                    CarChip(label = label, selected = open == id || isAll, onClick = { selection = id })
                }
                item { CarChip(label = tr("Channel Lists"), selected = false, onClick = { listEditor = ListEditorTarget(null) }) }
            }
        }

        Spacer(Modifier.height(16.dp))

        when {
            showsCategories -> CategoryGrid(section, categories, categoryGrid, state, viewModel) { selection = it }
            rawItems.isEmpty() -> Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = if (state.isLoading) tr("Loading {1}…", tr(section.label)) else tr("Nothing available in this category."),
                    style = MaterialTheme.typography.titleLarge,
                    color = palette.textSecondary
                )
            }
            shown == null -> Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = palette.accent)
            }
            else -> CatalogGrid(section, shown, showLetters = sort == CatalogSort.NAME, state, viewModel) { listEditor = ListEditorTarget(it) }
        }
    }
    if (isEditingCategories) CategoryEditor(section, state, viewModel) { isEditingCategories = false }
    listEditor?.let { ChannelListEditor(it.channel, state, viewModel) { listEditor = null } }
}

private class ListEditorTarget(val channel: StreamItem?)

@Composable
private fun liveFilters(state: OzOTVUiState): List<Pair<String, String>> = buildList {
    if (state.profileData.favourites.any { it.section == LibrarySection.LIVE }) add(OzOTVUiState.FAVOURITES to "♥ ${tr("Favourites")}")
    if (state.profileData.recentChannelsMs.isNotEmpty()) add(OzOTVUiState.RECENT to tr("Recently Played"))
    add(OzOTVUiState.ALL to tr("All Channels"))
    state.profileData.channelLists.forEach { add("${OzOTVUiState.LIST_PREFIX}${it.id}" to "★ ${it.name}") }
}

@Composable
private fun SortMenu(selected: CatalogSort, options: List<CatalogSort>, onSelect: (CatalogSort) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        CarSecondaryButton(text = tr(selected.title), icon = Icons.AutoMirrored.Rounded.Sort, onClick = { isOpen = true })
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            options.forEach { option ->
                DropdownMenuItem(
                    text = { Text(tr(option.title)) },
                    trailingIcon = { if (option == selected) Icon(Icons.Rounded.Check, contentDescription = tr("Selected")) },
                    onClick = { isOpen = false; onSelect(option) }
                )
            }
        }
    }
}

@Composable
private fun CatalogGrid(
    section: LibrarySection, groups: List<TitleVersions>, showLetters: Boolean, state: OzOTVUiState, viewModel: OzOTVViewModel,
    onAddToList: (StreamItem) -> Unit
) {
    val guide by viewModel.guide.collectAsState()
    val palette = LocalOzPalette.current
    val scope = rememberCoroutineScope()
    val grid = rememberLazyGridState()
    val jumps = remember(groups, showLetters) { if (showLetters && groups.size > 30) letters(groups) else emptyList() }
    fun open(item: StreamItem) = when (section) {
        LibrarySection.LIVE -> viewModel.startPlayback(LibrarySection.LIVE, item)
        LibrarySection.MOVIES -> viewModel.openMovieDetails(item)
        LibrarySection.SERIES -> viewModel.openSeriesDetails(item)
    }

    Row(modifier = Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        LazyVerticalGrid(
            state = grid,
            columns = GridCells.Adaptive(minSize = 220.dp),
            contentPadding = PaddingValues(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.weight(1f).fillMaxHeight()
        ) {
            itemsIndexed(groups, key = { idx, group -> "${section.name}-${group.primary.id}-$idx" }) { _, group ->
                val item = group.primary
                // Any version may be the one that was watched.
                val history = group.versions.firstNotNullOfOrNull { state.historyEntry(section, it) }
                val isWatched = history?.isNearlyComplete == true || group.versions.any { it.entryId(section) in state.profileData.watchedIds }
                MediaCard(
                    item = item,
                    section = section,
                    width = 240.dp,
                    progressFraction = history?.takeUnless { it.isNearlyComplete }?.progressFraction,
                    badge = when {
                        section == LibrarySection.LIVE -> "LIVE"
                        isWatched -> tr("WATCHED")
                        history != null && history.positionMs > 0L -> tr("RESUME")
                        else -> null
                    },
                    subtitle = when {
                        section == LibrarySection.LIVE -> (remember(guide.guide, item) { guide.guide?.forChannel(item) }?.ifEmpty { null }
                            ?: state.shortEpgByStreamId[item.streamId])?.firstOrNull { it.isNow() }?.title
                        group.versions.size > 1 -> tr("{1} versions", group.versions.size)
                        else -> null
                    },
                    actions = buildList {
                        if (section == LibrarySection.LIVE) {
                            add(
                                if (state.isFavourite(section, item)) CardAction("Remove from Favourites", Icons.Rounded.HeartBroken) { viewModel.toggleFavourite(section, item) }
                                else CardAction("Add to Favourites", Icons.Rounded.Favorite) { viewModel.toggleFavourite(section, item) }
                            )
                            add(CardAction("Add to a List", Icons.AutoMirrored.Rounded.PlaylistAdd) { onAddToList(item) })
                        }
                        if (group.versions.size > 1) group.versions.forEach { version -> add(CardAction(version.name, Icons.Rounded.HighQuality) { open(version) }) }
                    },
                    onClick = { open(group.versions.firstOrNull { state.historyEntry(section, it) != null } ?: item) }
                )
            }
        }
        if (jumps.size > 1) {
            LazyColumn(modifier = Modifier.fillMaxHeight(), horizontalAlignment = Alignment.CenterHorizontally) {
                items(jumps, key = { it.first }) { (letter, index) ->
                    Text(
                        "$letter", style = MaterialTheme.typography.titleMedium, color = palette.accent, fontWeight = FontWeight.Bold,
                        modifier = Modifier.clickable { scope.launch { grid.scrollToItem(index) } }.padding(horizontal = 14.dp, vertical = 7.dp)
                    )
                }
            }
        }
    }
}
