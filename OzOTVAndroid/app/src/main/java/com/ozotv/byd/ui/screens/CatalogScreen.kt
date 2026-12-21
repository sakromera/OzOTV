package com.ozotv.byd.ui.screens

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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.MediaCard
import com.ozotv.byd.ui.theme.LocalOzPalette

@Composable
fun CatalogScreen(
    section: LibrarySection,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    val rawCategories = state.filteredCategories(section)
    val categories = remember(rawCategories, state.settings.defaultCategorySortAlpha) {
        if (state.settings.defaultCategorySortAlpha) rawCategories.sortedBy { it.name.lowercase() } else rawCategories
    }
    val allItems = state.filteredItems(section)
    var selectedCategoryId by remember(section, state.activeProvider.id) { mutableStateOf<String?>(null) }

    // O(1) category lookup from pre-computed ViewModel index.
    val rawDisplayedItems = state.filteredItemsForCategory(section, selectedCategoryId)
    val displayedItems = remember(rawDisplayedItems, state.settings.defaultCategorySortAlpha) {
        if (state.settings.defaultCategorySortAlpha) rawDisplayedItems.sortedBy { it.name.lowercase() } else rawDisplayedItems
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = 14.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(
                text = section.label,
                style = MaterialTheme.typography.headlineMedium,
                color = palette.textPrimary
            )
            Text(
                text = "${displayedItems.size} titles",
                style = MaterialTheme.typography.bodyLarge,
                color = palette.textSecondary
            )
        }

        if (categories.isNotEmpty()) {
            Spacer(Modifier.height(14.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                item {
                    CarChip(
                        label = "All (${allItems.size})",
                        selected = selectedCategoryId == null,
                        onClick = { selectedCategoryId = null }
                    )
                }
                itemsIndexed(categories, key = { idx, cat -> "cat-${cat.id}-$idx" }) { _, cat ->
                    CarChip(
                        label = cat.name,
                        selected = selectedCategoryId == cat.id,
                        onClick = { selectedCategoryId = cat.id }
                    )
                }
            }
        }

        Spacer(Modifier.height(16.dp))

        if (displayedItems.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = if (state.isLoading) "Loading ${section.label}..." else "No ${section.label.lowercase()} available in this category.",
                    style = MaterialTheme.typography.titleLarge,
                    color = palette.textSecondary
                )
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 220.dp),
                contentPadding = PaddingValues(bottom = 28.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.fillMaxSize()
            ) {
                itemsIndexed(displayedItems, key = { idx, item -> "${section.name}-${item.id}-$idx" }) { _, item ->
                    val history = state.historyEntry(section, item)
                    val resumeMs = if (history != null && !history.isNearlyComplete) history.positionMs else 0L
                    val progress = history?.takeUnless { it.isNearlyComplete }?.progressFraction
                    val nowEpg = if (section == LibrarySection.LIVE) {
                        state.shortEpgByStreamId[item.streamId]?.firstOrNull { it.isNow() }?.title
                    } else null

                    MediaCard(
                        item = item,
                        section = section,
                        width = 240.dp,
                        progressFraction = progress,
                        badge = when {
                            section == LibrarySection.LIVE -> "LIVE"
                            history?.isNearlyComplete == true -> "WATCHED"
                            resumeMs > 0L -> "RESUME"
                            else -> null
                        },
                        subtitle = nowEpg,
                        onClick = {
                            when (section) {
                                LibrarySection.LIVE -> viewModel.startPlayback(LibrarySection.LIVE, item)
                                LibrarySection.MOVIES -> viewModel.openMovieDetails(item)
                                LibrarySection.SERIES -> viewModel.openSeriesDetails(item)
                            }
                        }
                    )
                }
            }
        }
    }
}
