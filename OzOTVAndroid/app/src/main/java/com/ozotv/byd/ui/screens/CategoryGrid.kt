package com.ozotv.byd.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CardAction
import com.ozotv.byd.ui.theme.LocalOzPalette

private val PAGE = Color(0xFF090B13)
private val TILE = Color(0xFF0E121D)

/** A section's main page: one tile per category, like on Apple TV. */
@Composable
fun CategoryGrid(
    section: LibrarySection, categories: List<ProviderCategory>, grid: LazyGridState, state: OzOTVUiState, viewModel: OzOTVViewModel, onOpen: (String) -> Unit
) {
    LazyVerticalGrid(
        state = grid, columns = GridCells.Adaptive(minSize = 280.dp), contentPadding = PaddingValues(bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), modifier = Modifier.fillMaxSize()
    ) {
        itemsIndexed(categories, key = { index, category -> "${category.id}-$index" }) { _, category ->
            val key = "${section.name}-${category.id}"
            val isPinned = key in state.profileData.pinnedCategories
            CategoryTile(
                name = category.name, items = state.filteredItemsForCategory(section, category.id), section = section, isPinned = isPinned,
                actions = listOf(
                    if (isPinned) CardAction("Unpin Category", Icons.Rounded.PushPin) { viewModel.setCategoryPinned(key, false) }
                    else CardAction("Pin Category to Top", Icons.Rounded.PushPin) { viewModel.setCategoryPinned(key, true) },
                    CardAction("Hide Category", Icons.Rounded.VisibilityOff) { viewModel.setCategoryHidden(key, true) }
                ),
                onClick = { onOpen(category.id) }
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CategoryTile(
    name: String, items: List<StreamItem>, section: LibrarySection, isPinned: Boolean, actions: List<CardAction>, onClick: () -> Unit
) {
    val palette = LocalOzPalette.current
    val isLive = section == LibrarySection.LIVE
    var focused by remember { mutableStateOf(false) }
    var showActions by remember { mutableStateOf(false) }
    val artwork = remember(items) { previewArtwork(items) }
    Surface(
        modifier = Modifier
            .onFocusChanged { focused = it.isFocused }
            .scale(if (focused) 1.03f else 1f)
            .clip(RoundedCornerShape(18.dp))
            .combinedClickable(onLongClick = { showActions = true }, onClick = onClick),
        shape = RoundedCornerShape(18.dp), color = TILE,
        border = BorderStroke(if (focused) 2.5.dp else 1.dp, if (focused) palette.accent else palette.border)
    ) {
        Box(modifier = Modifier.fillMaxWidth().height(if (isLive) 104.dp else 120.dp)) {
            when {
                artwork.isEmpty() -> Icon(
                    when (section) {
                        LibrarySection.LIVE -> Icons.Rounded.LiveTv
                        LibrarySection.MOVIES -> Icons.Rounded.Movie
                        LibrarySection.SERIES -> Icons.Rounded.Tv
                    },
                    contentDescription = null, tint = palette.accent.copy(alpha = 0.32f), modifier = Modifier.align(Alignment.CenterEnd).padding(end = 22.dp).size(44.dp)
                )
                isLive -> Logos(artwork)
                else -> Row(
                    modifier = Modifier.align(Alignment.CenterEnd).fillMaxHeight().fillMaxWidth(0.58f), horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    artwork.forEach { AsyncImage(it, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.weight(1f).fillMaxHeight()) }
                }
            }
            Box(modifier = Modifier.matchParentSize().background(titleScrim(isLive)))
            Column(modifier = Modifier.align(Alignment.CenterStart).fillMaxWidth(0.56f).padding(start = 18.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis
                )
                Text(
                    tr(if (isLive) /* l10n */ "{1} channels" else /* l10n */ "{1} titles", "%,d".format(items.size)),
                    style = MaterialTheme.typography.labelLarge, color = palette.accent, maxLines = 1
                )
            }
            if (isPinned) Icon(
                Icons.Rounded.PushPin, contentDescription = tr("Pinned"), tint = Color.White,
                modifier = Modifier.align(Alignment.TopEnd).padding(8.dp).background(PAGE.copy(alpha = 0.76f), RoundedCornerShape(50)).padding(6.dp).size(14.dp)
            )
            DropdownMenu(expanded = showActions, onDismissRequest = { showActions = false }) {
                actions.forEach { action ->
                    DropdownMenuItem(
                        text = { Text(tr(action.label)) }, leadingIcon = { Icon(action.icon, contentDescription = null) },
                        onClick = { showActions = false; action.onClick() }
                    )
                }
            }
        }
    }
}

@Composable
private fun BoxScope.Logos(artwork: List<String>) {
    Row(modifier = Modifier.align(Alignment.CenterEnd).padding(end = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        artwork.forEach { url ->
            // Many providers list logos that no longer exist.
            var isLoaded by remember(url) { mutableStateOf(false) }
            Box(
                modifier = Modifier.size(width = 50.dp, height = 42.dp).background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(10.dp)).padding(5.dp),
                contentAlignment = Alignment.Center
            ) {
                if (!isLoaded) Icon(Icons.Rounded.LiveTv, contentDescription = null, tint = LocalOzPalette.current.accent.copy(alpha = 0.6f), modifier = Modifier.size(20.dp))
                AsyncImage(url, contentDescription = null, contentScale = ContentScale.Fit, onSuccess = { isLoaded = true }, modifier = Modifier.fillMaxSize())
            }
        }
    }
}

/** Dark behind the title and clear over the artwork. Gradients don't flip for Arabic on their own. */
@Composable
private fun titleScrim(isLive: Boolean): Brush {
    val stops = listOf(0f to 0.98f, 0.48f to 0.95f, 0.76f to (if (isLive) 0.25f else 0.36f), 1f to 0.05f).map { (at, alpha) -> at to PAGE.copy(alpha = alpha) }
    val directed = if (LocalLayoutDirection.current == LayoutDirection.Rtl) stops.map { (at, color) -> 1f - at to color }.reversed() else stops
    return Brush.horizontalGradient(*directed.toTypedArray())
}

/** Up to three different images. Only the first titles are checked, because some categories hold thousands without any. */
internal fun previewArtwork(items: List<StreamItem>): List<String> =
    items.asSequence().take(60).mapNotNull { item -> item.artwork?.takeIf { it.isNotBlank() } }.distinct().take(3).toList()
