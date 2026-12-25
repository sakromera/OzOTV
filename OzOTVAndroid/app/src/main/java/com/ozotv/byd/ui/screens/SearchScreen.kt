package com.ozotv.byd.ui.screens

import com.ozotv.byd.l10n.tr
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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.MediaCard
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable
fun SearchScreen(
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val palette = LocalOzPalette.current
    var query by remember { mutableStateOf("") }
    var scope by remember { mutableStateOf<LibrarySection?>(null) }
    var results by remember { mutableStateOf<List<Pair<LibrarySection, StreamItem>>>(emptyList()) }

    // Run debounced search off the Main thread so 50k+ catalogs stay 60fps while typing on BYD screens.
    LaunchedEffect(query, scope, state.visibleItems, state.activeProfile.id) {
        val clean = query.trim().lowercase()
        if (clean.isNotEmpty()) delay(180L)
        val sections = if (scope != null) listOf(scope!!) else LibrarySection.entries
        val snapshot = sections.map { sec -> sec to state.filteredItems(sec) }
        results = withContext(Dispatchers.Default) {
            val out = ArrayList<Pair<LibrarySection, StreamItem>>(64)
            val capPerSection = if (clean.isEmpty()) 12 else 60
            for ((sec, list) in snapshot) {
                var matched = 0
                for (item in list) {
                    if (clean.isEmpty() ||
                        item.name.contains(clean, ignoreCase = true) ||
                        item.genreText?.contains(clean, ignoreCase = true) == true
                    ) {
                        out.add(sec to item)
                        matched += 1
                        if (matched >= capPerSection) break
                    }
                }
            }
            out
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = 16.dp)
    ) {
        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(18.dp),
            singleLine = true,
            placeholder = { Text(tr("Search channels, movies, series, or genres...")) },
            leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null, tint = palette.accent) },
            trailingIcon = {
                if (query.isNotEmpty()) {
                    IconButton(onClick = { query = "" }) {
                        Icon(Icons.Rounded.Close, contentDescription = tr("Clear"), tint = palette.textSecondary)
                    }
                }
            },
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = palette.accent,
                unfocusedBorderColor = palette.border,
                focusedContainerColor = palette.surface,
                unfocusedContainerColor = palette.surface,
                focusedTextColor = palette.textPrimary,
                unfocusedTextColor = palette.textPrimary
            )
        )

        Spacer(Modifier.height(14.dp))

        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            CarChip(label = tr("All Titles"), selected = scope == null, onClick = { scope = null })
            LibrarySection.entries.forEach { sec ->
                CarChip(label = tr(sec.label), selected = scope == sec, onClick = { scope = sec })
            }
        }

        Spacer(Modifier.height(16.dp))

        if (results.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(tr("No matching titles found for “{1}”", query), style = MaterialTheme.typography.titleLarge, color = palette.textSecondary)
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 220.dp),
                contentPadding = PaddingValues(bottom = 28.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.fillMaxSize()
            ) {
                itemsIndexed(results, key = { idx, (sec, item) -> "${sec.name}-${item.id}-$idx" }) { _, (sec, item) ->
                    MediaCard(
                        item = item,
                        section = sec,
                        width = 240.dp,
                        badge = tr(sec.label).uppercase(),
                        onClick = {
                            when (sec) {
                                LibrarySection.LIVE -> viewModel.startPlayback(sec, item)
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
