package com.ozotv.byd.ui.components

import com.ozotv.byd.l10n.tr
import androidx.compose.material3.IconButton
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenu
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.ui.theme.LocalOzPalette

@Composable
fun CarPrimaryButton(
    text: String,
    icon: ImageVector? = null,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true
) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier
            .height(54.dp)
            .onFocusChanged { focused = it.isFocused }
            .scale(if (focused) 1.03f else 1f),
        shape = RoundedCornerShape(16.dp),
        border = if (focused) BorderStroke(2.dp, Color.White) else null,
        colors = ButtonDefaults.buttonColors(
            containerColor = palette.accent,
            contentColor = Color(0xFF041017)
        ),
        contentPadding = PaddingValues(horizontal = 22.dp, vertical = 12.dp)
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(10.dp))
        }
        Text(text, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold)
    }
}

@Composable
fun CarSecondaryButton(
    text: String,
    icon: ImageVector? = null,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    active: Boolean = false
) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    OutlinedButton(
        onClick = onClick,
        modifier = modifier
            .height(54.dp)
            .onFocusChanged { focused = it.isFocused }
            .scale(if (focused) 1.03f else 1f),
        shape = RoundedCornerShape(16.dp),
        border = BorderStroke(
            width = if (focused) 2.5.dp else 1.5.dp,
            color = if (focused || active) palette.accent else palette.border
        ),
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = if (active || focused) palette.accentContainer.copy(alpha = 0.55f) else palette.surfaceElevated,
            contentColor = palette.textPrimary
        ),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp)
    ) {
        if (icon != null) {
            Icon(
                icon,
                contentDescription = null,
                tint = if (active || focused) palette.accent else palette.textPrimary,
                modifier = Modifier.size(20.dp)
            )
            Spacer(Modifier.width(8.dp))
        }
        Text(text, style = MaterialTheme.typography.labelLarge)
    }
}

@Composable
fun CarChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    Surface(
        onClick = onClick,
        modifier = modifier
            .height(46.dp)
            .onFocusChanged { focused = it.isFocused }
            .scale(if (focused) 1.04f else 1f),
        shape = RoundedCornerShape(24.dp),
        color = if (selected) palette.accent else palette.surfaceElevated,
        border = BorderStroke(
            width = if (focused) 2.dp else 1.dp,
            color = when {
                focused -> Color.White
                selected -> palette.accent
                else -> palette.border
            }
        )
    ) {
        Box(
            modifier = Modifier.padding(horizontal = 18.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                color = if (selected) Color(0xFF041017) else palette.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

/** [label] is an English key for [tr]. */
data class CardAction(val label: String, val icon: ImageVector, val onClick: () -> Unit)

@Composable
@OptIn(ExperimentalFoundationApi::class)
fun MediaCard(
    item: StreamItem,
    section: LibrarySection,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp = 210.dp,
    progressFraction: Float? = null,
    subtitle: String? = null,
    badge: String? = null,
    highlightBadge: Boolean = false,
    /** Shown behind a "more" button on the card, so it works by touch, remote and mouse. */
    actions: List<CardAction> = emptyList()
) {
    val palette = LocalOzPalette.current
    val isLive = section == LibrarySection.LIVE
    var showActions by remember { mutableStateOf(false) }
    val aspect = if (isLive) 16f / 10f else 16f / 10f
    var focused by remember { mutableStateOf(false) }

    Surface(
        modifier = modifier
            .width(width)
            .onFocusChanged { focused = it.isFocused }
            .scale(if (focused) 1.04f else 1f)
            .clip(RoundedCornerShape(18.dp))
            .combinedClickable(onLongClick = if (actions.isEmpty()) null else ({ showActions = true }), onClick = onClick),
        shape = RoundedCornerShape(18.dp),
        color = palette.surface,
        border = BorderStroke(if (focused) 2.5.dp else 1.dp, if (focused) palette.accent else palette.border)
    ) {
        Column {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(aspect)
                    .background(
                        Brush.linearGradient(
                            colors = listOf(palette.surfaceElevated, Color(0xFF0A0F1D))
                        )
                    )
            ) {
                // Prefer poster/logo artwork for compact cards and downsample to card resolution to save BYD RAM.
                val imageUrl = item.artwork ?: item.backdrop
                if (!imageUrl.isNullOrBlank()) {
                    val context = LocalContext.current
                    val imageRequest = androidx.compose.runtime.remember(imageUrl) {
                        ImageRequest.Builder(context)
                            .data(imageUrl)
                            .size(480, 300)
                            .crossfade(150)
                            .build()
                    }
                    AsyncImage(
                        model = imageRequest,
                        contentDescription = item.name,
                        contentScale = if (isLive) ContentScale.Fit else ContentScale.Crop,
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(if (isLive) 18.dp else 0.dp)
                    )
                } else {
                    Icon(
                        imageVector = when (section) {
                            LibrarySection.LIVE -> Icons.Rounded.LiveTv
                            LibrarySection.MOVIES -> Icons.Rounded.Movie
                            LibrarySection.SERIES -> Icons.Rounded.Tv
                        },
                        contentDescription = null,
                        tint = palette.accent.copy(alpha = 0.65f),
                        modifier = Modifier
                            .size(44.dp)
                            .align(Alignment.Center)
                    )
                }

                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(Color.Transparent, Color(0xAA070A10)),
                                startY = 80f
                            )
                        )
                )

                if (actions.isNotEmpty()) {
                    Box(modifier = Modifier.align(Alignment.TopEnd)) {
                        IconButton(onClick = { showActions = true }, modifier = Modifier.size(48.dp)) {
                            Icon(Icons.Rounded.MoreVert, contentDescription = tr("More Options"), tint = Color.White)
                        }
                        DropdownMenu(expanded = showActions, onDismissRequest = { showActions = false }) {
                            actions.forEach { action ->
                                DropdownMenuItem(
                                    text = { Text(tr(action.label)) },
                                    leadingIcon = { Icon(action.icon, contentDescription = null) },
                                    onClick = {
                                        showActions = false
                                        action.onClick()
                                    }
                                )
                            }
                        }
                    }
                }

                if (badge != null) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .padding(10.dp),
                        shape = RoundedCornerShape(8.dp),
                        color = when {
                            highlightBadge -> Color(0xFF22C55E)
                            isLive -> palette.danger
                            else -> palette.accentContainer.copy(alpha = 0.92f)
                        }
                    ) {
                        Text(
                            text = badge,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
                            style = MaterialTheme.typography.labelMedium,
                            color = Color.White,
                            fontWeight = FontWeight.Bold
                        )
                    }
                }

                if (item.rating != null && !isLive) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(10.dp),
                        shape = RoundedCornerShape(8.dp),
                        color = Color(0xCC070A10)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 7.dp, vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                Icons.Rounded.Star,
                                contentDescription = null,
                                tint = Color(0xFFF5B838),
                                modifier = Modifier.size(14.dp)
                            )
                            Spacer(Modifier.width(3.dp))
                            Text(
                                text = String.format("%.1f", item.rating),
                                style = MaterialTheme.typography.labelMedium,
                                color = Color.White
                            )
                        }
                    }
                }

                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(10.dp)
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(palette.accent.copy(alpha = 0.92f)),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Rounded.PlayArrow,
                        contentDescription = tr("Play"),
                        tint = Color(0xFF041017),
                        modifier = Modifier.size(22.dp)
                    )
                }

                if (progressFraction != null && progressFraction > 0.01f) {
                    LinearProgressIndicator(
                        progress = { progressFraction },
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(4.dp)
                            .align(Alignment.BottomCenter),
                        color = palette.accent,
                        trackColor = Color(0x55FFFFFF)
                    )
                }
            }

            Column(
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp)
            ) {
                Text(
                    text = item.name,
                    style = MaterialTheme.typography.titleMedium,
                    color = palette.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                val meta = subtitle ?: listOfNotNull(
                    item.releaseYear?.toString(),
                    item.genreText
                ).joinToString(" · ").ifBlank { tr(section.label) }
                Text(
                    text = meta,
                    style = MaterialTheme.typography.bodyMedium,
                    color = palette.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

fun formatDurationSeconds(totalSec: Long): String {
    val safe = totalSec.coerceAtLeast(0L)
    val h = safe / 3600L
    val m = (safe % 3600L) / 60L
    val s = safe % 60L
    return if (h > 0L) {
        String.format("%d:%02d:%02d", h, m, s)
    } else {
        String.format("%02d:%02d", m, s)
    }
}
