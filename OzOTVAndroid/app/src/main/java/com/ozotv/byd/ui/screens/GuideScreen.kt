package com.ozotv.byd.ui.screens

import android.Manifest
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.ozotv.byd.guide.CatchUp
import com.ozotv.byd.guide.Reminders
import com.ozotv.byd.l10n.tr
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.delay
import java.text.DateFormat
import java.util.Date

private const val WINDOW_SEC = 6 * 3_600L
private const val STEP_SEC = 3 * 3_600L
private val MINUTE_WIDTH = 4.dp
private val CHANNEL_WIDTH = 170.dp

internal fun clock(epochSec: Long): String = DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(epochSec * 1_000L))

private fun currentWindow(): Long = System.currentTimeMillis() / 1_000L / 1_800L * 1_800L - 1_800L

@Composable
fun GuideScreen(channels: List<StreamItem>, title: String, state: OzOTVUiState, viewModel: OzOTVViewModel, onBack: () -> Unit) {
    val palette = LocalOzPalette.current
    val guide by viewModel.guide.collectAsState()
    var windowStart by remember { mutableLongStateOf(currentWindow()) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis() / 1_000L) }
    var selected by remember { mutableStateOf<Pair<StreamItem, EpgProgram>?>(null) }
    val scroll = rememberScrollState()
    BackHandler(onBack = onBack)
    LaunchedEffect(Unit) {
        viewModel.loadGuide()
        while (true) {
            delay(30_000L)
            now = System.currentTimeMillis() / 1_000L
        }
    }

    Column(modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            CarSecondaryButton(text = tr("Back"), icon = Icons.AutoMirrored.Rounded.ArrowBack, onClick = onBack)
            Text("${tr("TV Guide")} · $title", style = MaterialTheme.typography.headlineSmall, color = palette.textPrimary)
            CarSecondaryButton(
                text = tr("Earlier"), icon = Icons.AutoMirrored.Rounded.KeyboardArrowLeft,
                onClick = { windowStart = maxOf(windowStart - STEP_SEC, now - 48 * 3_600L) }
            )
            CarSecondaryButton(text = tr("Now"), icon = Icons.Rounded.Schedule, onClick = { windowStart = currentWindow() })
            CarSecondaryButton(
                text = tr("Later"), icon = Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                onClick = { windowStart = minOf(windowStart + STEP_SEC, now + 30 * 3_600L) }
            )
            if (guide.isLoading) CircularProgressIndicator(modifier = Modifier.size(24.dp), color = palette.accent)
            else CarSecondaryButton(
                text = if (guide.guide == null) tr("Download Guide") else tr("Refresh Guide"),
                icon = if (guide.guide == null) Icons.Rounded.Download else Icons.Rounded.Refresh,
                onClick = { viewModel.loadGuide(force = true) }
            )
        }
        guide.error?.let { Text(tr(it), color = palette.warning, style = MaterialTheme.typography.bodyMedium) }

        Row {
            Text(
                DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(windowStart * 1_000L)),
                modifier = Modifier.width(CHANNEL_WIDTH), style = MaterialTheme.typography.labelLarge, color = palette.textSecondary
            )
            Row(modifier = Modifier.weight(1f).horizontalScroll(scroll)) {
                for (slot in windowStart until windowStart + WINDOW_SEC step 1_800L) {
                    Text(clock(slot), modifier = Modifier.width(MINUTE_WIDTH * 30), style = MaterialTheme.typography.labelLarge, color = palette.textSecondary)
                }
            }
        }
        LazyColumn(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            itemsIndexed(channels, key = { index, channel -> "${channel.id}-$index" }) { _, channel ->
                val fromGuide = remember(guide.guide, channel) { guide.guide?.forChannel(channel).orEmpty() }
                LaunchedEffect(channel.id, fromGuide.isEmpty()) { if (fromGuide.isEmpty() && !guide.isLoading) viewModel.fetchShortEpgIfNeeded(channel) }
                val programs = fromGuide.ifEmpty { state.shortEpgByStreamId[channel.streamId].orEmpty() }
                Row(modifier = Modifier.height(68.dp)) {
                    ChannelCell(channel) { viewModel.startPlayback(LibrarySection.LIVE, channel) }
                    Box(modifier = Modifier.weight(1f).fillMaxHeight().horizontalScroll(scroll)) {
                        Box(modifier = Modifier.width(MINUTE_WIDTH * (WINDOW_SEC / 60).toInt()).fillMaxHeight().clipToBounds()) {
                            val shown = programs.filter { it.endEpochSec > windowStart && it.startEpochSec < windowStart + WINDOW_SEC }
                            if (shown.isEmpty()) Text(
                                tr("No program information"), modifier = Modifier.padding(16.dp), color = palette.textSecondary, style = MaterialTheme.typography.bodyMedium
                            )
                            shown.forEach { program ->
                                ProgramCell(
                                    program, windowStart, now, hasReminder = state.reminders.any { it.id == viewModel.reminderId(channel, program) }
                                ) { selected = channel to program }
                            }
                        }
                    }
                }
            }
        }
    }
    selected?.let { (channel, program) -> ProgramDialog(channel, program, now, state, viewModel) { selected = null } }
}

@Composable
private fun ChannelCell(channel: StreamItem, onClick: () -> Unit) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    Surface(
        onClick = onClick, modifier = Modifier.width(CHANNEL_WIDTH - 8.dp).fillMaxHeight().onFocusChanged { focused = it.isFocused },
        shape = RoundedCornerShape(12.dp), color = palette.surface, border = BorderStroke(if (focused) 2.dp else 1.dp, if (focused) palette.accent else palette.border)
    ) {
        Row(modifier = Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!channel.artwork.isNullOrBlank()) AsyncImage(model = channel.artwork, contentDescription = null, modifier = Modifier.size(36.dp))
            Text(channel.name, style = MaterialTheme.typography.labelLarge, color = palette.textPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
    Box(Modifier.width(8.dp))
}

@Composable
private fun ProgramCell(program: EpgProgram, windowStart: Long, now: Long, hasReminder: Boolean, onClick: () -> Unit) {
    val palette = LocalOzPalette.current
    var focused by remember { mutableStateOf(false) }
    val start = maxOf(program.startEpochSec, windowStart)
    val end = minOf(program.endEpochSec, windowStart + WINDOW_SEC)
    val isNow = program.isNow(now)
    val density = LocalDensity.current
    val left = MINUTE_WIDTH * ((start - windowStart) / 60f)
    val width = MINUTE_WIDTH * ((end - start) / 60f)
    if (with(density) { width.toPx() } < 8f) return
    Surface(
        onClick = onClick,
        modifier = Modifier.offset(x = left).width(width - 3.dp).fillMaxHeight().onFocusChanged { focused = it.isFocused },
        shape = RoundedCornerShape(10.dp),
        color = if (isNow) palette.accentContainer else if (program.endEpochSec <= now) palette.background else palette.surface,
        border = BorderStroke(if (focused) 2.dp else 1.dp, if (focused) palette.accent else palette.border)
    ) {
        Box {
            if (isNow) Box(Modifier.fillMaxHeight().fillMaxWidth(program.progress(now)).background(palette.accent.copy(alpha = 0.18f)))
            Column(modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
                Text(
                    (if (hasReminder) "⏰ " else "") + program.title, style = MaterialTheme.typography.labelLarge, color = palette.textPrimary,
                    fontWeight = if (isNow) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                Text(clock(program.startEpochSec), style = MaterialTheme.typography.labelMedium, color = palette.textSecondary, maxLines = 1)
            }
        }
    }
}

@Composable
private fun ProgramDialog(
    channel: StreamItem, program: EpgProgram, now: Long, state: OzOTVUiState, viewModel: OzOTVViewModel, onDismiss: () -> Unit
) {
    val palette = LocalOzPalette.current
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed ->
        if (isAllowed) viewModel.toggleReminder(channel, program)
        onDismiss()
    }
    val hasReminder = state.reminders.any { it.id == viewModel.reminderId(channel, program) }
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = palette.surface,
        title = { Text(program.title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${channel.name} · ${clock(program.startEpochSec)} – ${clock(program.endEpochSec)}", color = palette.accent)
                program.description?.let { Text(it) }
            }
        },
        confirmButton = {
            Row {
                if (CatchUp.isAvailable(program, channel, now)) TextButton(onClick = { onDismiss(); viewModel.startCatchUp(channel, program) }) {
                    Text(if (program.isNow(now)) tr("Watch from Start") else tr("Watch Catch-Up"), color = palette.accent)
                }
                if (program.isNow(now)) TextButton(onClick = { onDismiss(); viewModel.startPlayback(LibrarySection.LIVE, channel) }) {
                    Text(tr("Watch Live"), color = palette.accent)
                }
                if (program.startEpochSec > now) TextButton(onClick = {
                    if (!hasReminder && Reminders.needsPermission(context) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    } else {
                        viewModel.toggleReminder(channel, program)
                        onDismiss()
                    }
                }) { Text(if (hasReminder) tr("Remove Reminder") else tr("Remind Me"), color = palette.accent) }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("Close")) } }
    )
}
