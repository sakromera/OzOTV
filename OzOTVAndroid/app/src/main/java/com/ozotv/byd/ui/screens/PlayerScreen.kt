package com.ozotv.byd.ui.screens

import android.net.Uri
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.ClosedCaption
import androidx.compose.material.icons.rounded.DirectionsCar
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.session.MediaSession
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.ozotv.byd.data.XtreamClient
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.formatDurationSeconds
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.delay

@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(
    request: PlaybackRequest,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val palette = LocalOzPalette.current
    val isLive = request.section == LibrarySection.LIVE

    var showControls by remember { mutableStateOf(true) }
    var isLocked by remember { mutableStateOf(false) }
    var showDrawer by remember { mutableStateOf(false) }
    var showOptions by remember { mutableStateOf(false) }
    var audioOnlyMode by remember(state.drivingAudioOnlyMode) { mutableStateOf(state.drivingAudioOnlyMode) }
    var lowDataCapEnabled by remember(request.resolvedUrl) { mutableStateOf(request.lowDataLabel != null) }

    var isPlaying by remember { mutableStateOf(true) }
    var isBuffering by remember { mutableStateOf(true) }
    var positionMs by remember { mutableLongStateOf(request.startPositionMs) }
    var durationMs by remember { mutableLongStateOf(0L) }
    var isScrubbing by remember { mutableStateOf(false) }
    var scrubPositionMs by remember { mutableLongStateOf(0L) }
    var playbackSpeed by remember { mutableFloatStateOf(1.0f) }
    var resizeMode by remember { mutableIntStateOf(AspectRatioFrameLayout.RESIZE_MODE_FIT) }
    var currentTracks by remember { mutableStateOf(Tracks.EMPTY) }
    var playerError by remember { mutableStateOf<String?>(null) }
    var errorGeneration by remember(request.resolvedUrl) { mutableIntStateOf(0) }
    var reconnectAttempt by remember(request.resolvedUrl) { mutableIntStateOf(0) }
    var pausedByLifecycle by remember { mutableStateOf(false) }

    val trackSelector = remember { DefaultTrackSelector(context) }

    val exoPlayer = remember(context) {
        val dataSourceFactory = OkHttpDataSource.Factory(XtreamClient.sharedHttpClient)
            .setUserAgent(XtreamClient.USER_AGENT)
        // Snappy 1.5s start for Live channel zapping with 35s max buffer for hotspot resilience.
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                /* minBufferMs = */ 8_000,
                /* maxBufferMs = */ 35_000,
                /* bufferForPlaybackMs = */ 1_500,
                /* bufferForPlaybackAfterRebufferMs = */ 3_000
            )
            .build()
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()
        ExoPlayer.Builder(context)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
    }

    // Bind MediaSession so BYD steering wheel media keys & dashboard media widget work natively.
    DisposableEffect(exoPlayer) {
        val session = runCatching {
            MediaSession.Builder(context, exoPlayer)
                .setId("ozotv_byd_session")
                .build()
        }.getOrNull()
        onDispose {
            session?.release()
            exoPlayer.release()
        }
    }

    // Pause video cleanly when BYD switches to reverse camera, navigation, phone call, or screen-off.
    // Keep audio playing in background when Audio-Only Drive Mode is active.
    DisposableEffect(lifecycleOwner, exoPlayer, audioOnlyMode, request) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    viewModel.recordPlaybackProgress(
                        request = request,
                        positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                        durationMs = exoPlayer.duration.coerceAtLeast(0L),
                        forcePersist = true
                    )
                    if (!audioOnlyMode && exoPlayer.playWhenReady) {
                        pausedByLifecycle = true
                        exoPlayer.pause()
                    }
                }
                Lifecycle.Event.ON_START -> {
                    if (pausedByLifecycle) {
                        pausedByLifecycle = false
                        exoPlayer.play()
                    }
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Apply Low Data cap & Audio-Only video disable via Media3 TrackSelector.
    LaunchedEffect(lowDataCapEnabled, audioOnlyMode) {
        val builder = trackSelector.buildUponParameters()
        if (audioOnlyMode) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, true)
        } else {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, false)
            if (lowDataCapEnabled) {
                builder.setMaxVideoSize(854, 480)
                builder.setMaxVideoBitrate(1_500_000)
            } else {
                builder.clearVideoSizeConstraints()
                builder.setMaxVideoBitrate(Int.MAX_VALUE)
            }
        }
        trackSelector.parameters = builder.build()
    }

    // Prepare media item when request changes.
    LaunchedEffect(request.resolvedUrl) {
        playerError = null
        errorGeneration = 0
        reconnectAttempt = 0
        isBuffering = true
        val metadata = MediaMetadata.Builder()
            .setTitle(request.item.name)
            .setSubtitle(request.seriesName ?: request.section.label)
            .build()
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.parse(request.resolvedUrl))
            .setMediaMetadata(metadata)
            .build()
        exoPlayer.setMediaItem(mediaItem)
        if (request.startPositionMs > 0L && !isLive) {
            exoPlayer.seekTo(request.startPositionMs)
        }
        exoPlayer.prepare()
        exoPlayer.playWhenReady = true
    }

    // Player listener (state, track updates, auto-play next episode, error generation).
    DisposableEffect(exoPlayer, request) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                isBuffering = playbackState == Player.STATE_BUFFERING
                if (playbackState == Player.STATE_READY) {
                    playerError = null
                    reconnectAttempt = 0
                    durationMs = exoPlayer.duration.coerceAtLeast(0L)
                }
                if (playbackState == Player.STATE_ENDED && !isLive && state.settings.autoPlayNextEpisode) {
                    val queue = request.episodeQueue
                    val currentIdx = queue.indexOfFirst { it.id == request.item.id }
                    if (currentIdx >= 0 && currentIdx + 1 < queue.size) {
                        val nextEp = queue[currentIdx + 1]
                        viewModel.startPlayback(
                            section = LibrarySection.SERIES,
                            item = nextEp,
                            seriesId = request.seriesId,
                            seriesName = request.seriesName,
                            seasonNumber = request.seasonNumber,
                            episodeQueue = queue,
                            startFromBeginning = true
                        )
                    }
                }
            }

            override fun onTracksChanged(tracks: Tracks) {
                currentTracks = tracks
            }

            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
            }

            override fun onPlayerError(error: PlaybackException) {
                isBuffering = false
                playerError = error.localizedMessage ?: "Stream playback interrupted"
                errorGeneration += 1
            }
        }
        exoPlayer.addListener(listener)
        currentTracks = exoPlayer.currentTracks
        onDispose {
            viewModel.recordPlaybackProgress(
                request = request,
                positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                durationMs = exoPlayer.duration.coerceAtLeast(0L),
                forcePersist = true
            )
            exoPlayer.removeListener(listener)
        }
    }

    // Smart exponential-backoff reconnect (1.5s -> 3s -> 6s) keyed on errorGeneration so an in-flight retry
    // is never interrupted prematurely by a second scheduled prepare().
    LaunchedEffect(errorGeneration) {
        if (errorGeneration > 0 && playerError != null && reconnectAttempt < 3) {
            val backoffMs = when (reconnectAttempt) {
                0 -> 1500L
                1 -> 3000L
                else -> 6000L
            }
            delay(backoffMs)
            reconnectAttempt += 1
            isBuffering = true
            exoPlayer.prepare()
            exoPlayer.playWhenReady = true
        }
    }

    // Periodic position poll + progress save (pauses slider overwrite while user is dragging).
    LaunchedEffect(exoPlayer, request) {
        var tick = 0
        while (true) {
            if (!isScrubbing) {
                positionMs = exoPlayer.currentPosition.coerceAtLeast(0L)
            }
            durationMs = exoPlayer.duration.coerceAtLeast(0L)
            if (tick > 0 && tick % 10 == 0 && positionMs > 5_000L) {
                viewModel.recordPlaybackProgress(request, positionMs, durationMs)
            }
            tick += 1
            delay(1000L)
        }
    }

    // Auto-hide controls after 6 seconds when playing.
    LaunchedEffect(showControls, isPlaying, showDrawer, showOptions, isLocked, audioOnlyMode, isScrubbing) {
        if (showControls && isPlaying && !showDrawer && !showOptions && !isLocked && !audioOnlyMode && !isScrubbing) {
            delay(6000L)
            showControls = false
        }
    }

    val liveChannelPool = state.filteredItems(LibrarySection.LIVE)
    val drawerLivePool = remember(liveChannelPool, request.item.categoryId, state.visibleItemsByCategory) {
        val catId = request.item.categoryId
        val sameCategory = if (catId != null) {
            state.filteredItemsForCategory(LibrarySection.LIVE, catId)
        } else emptyList()
        if (sameCategory.size >= 2) sameCategory else liveChannelPool
    }
    val currentLiveIndex = remember(liveChannelPool, request.item.id) {
        liveChannelPool.indexOfFirst { it.id == request.item.id }
    }

    fun zapLive(delta: Int) {
        if (liveChannelPool.isEmpty() || currentLiveIndex < 0) return
        val nextIndex = (currentLiveIndex + delta + liveChannelPool.size) % liveChannelPool.size
        viewModel.startPlayback(LibrarySection.LIVE, liveChannelPool[nextIndex])
    }

    val playerFocusRequester = remember { FocusRequester() }
    LaunchedEffect(request.resolvedUrl, showControls) {
        if (!showControls) {
            runCatching { playerFocusRequester.requestFocus() }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .focusRequester(playerFocusRequester)
            .focusTarget()
            .onPreviewKeyEvent { keyEvent ->
                if (keyEvent.type != KeyEventType.KeyDown || isLocked || audioOnlyMode) {
                    return@onPreviewKeyEvent false
                }
                when (keyEvent.key) {
                    Key.MediaPlayPause, Key.Spacebar -> {
                        if (exoPlayer.isPlaying) exoPlayer.pause() else exoPlayer.play()
                        showControls = true
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        if (!showControls) {
                            showControls = true
                            true
                        } else {
                            false
                        }
                    }
                    Key.DirectionLeft -> {
                        if (!showControls) {
                            if (isLive) zapLive(-1)
                            else exoPlayer.seekTo((exoPlayer.currentPosition - 10_000L).coerceAtLeast(0L))
                            showControls = true
                            true
                        } else {
                            false
                        }
                    }
                    Key.DirectionRight -> {
                        if (!showControls) {
                            if (isLive) zapLive(1)
                            else exoPlayer.seekTo(exoPlayer.currentPosition + 10_000L)
                            showControls = true
                            true
                        } else {
                            false
                        }
                    }
                    Key.DirectionUp, Key.DirectionDown -> {
                        if (!showControls) {
                            showControls = true
                            true
                        } else {
                            false
                        }
                    }
                    else -> false
                }
            }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null
            ) {
                if (!audioOnlyMode) {
                    showControls = !showControls
                    if (!showControls) {
                        showDrawer = false
                        showOptions = false
                    }
                }
            }
    ) {
        // Video Surface (hidden in Audio-Only Drive Mode)
        if (!audioOnlyMode) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        useController = false
                        player = exoPlayer
                        layoutParams = FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT
                        )
                    }
                },
                update = { view ->
                    view.resizeMode = resizeMode
                    view.keepScreenOn = isPlaying
                }
            )
        }

        // Audio-Only Drive Mode Calm Surface
        if (audioOnlyMode) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .background(palette.background)
                    .safeDrawingPadding()
                    .padding(32.dp),
                verticalArrangement = Arrangement.SpaceBetween,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    CarSecondaryButton(
                        text = "Exit Player",
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        onClick = { viewModel.closePlayback() }
                    )
                    Surface(shape = RoundedCornerShape(14.dp), color = Color(0xFF1A2538)) {
                        Row(
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Icon(Icons.Rounded.DirectionsCar, contentDescription = null, tint = palette.warning)
                            Text("Audio-Only Drive Mode · Video Paused for Safety", color = palette.textPrimary)
                        }
                    }
                    CarPrimaryButton(
                        text = "Parked · Show Video",
                        icon = Icons.Rounded.PlayArrow,
                        onClick = {
                            audioOnlyMode = false
                            viewModel.setDrivingAudioOnlyMode(false)
                        }
                    )
                }

                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(110.dp)
                            .clip(CircleShape)
                            .background(palette.accentContainer),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            Icons.Rounded.Headphones,
                            contentDescription = null,
                            tint = palette.accent,
                            modifier = Modifier.size(54.dp)
                        )
                    }
                    Text(
                        request.item.name,
                        style = MaterialTheme.typography.headlineLarge,
                        color = palette.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = if (isLive) "Live Audio Stream" else "VOD Audio Stream · ${formatDurationSeconds(positionMs / 1000L)}",
                        style = MaterialTheme.typography.titleMedium,
                        color = palette.textSecondary
                    )
                }

                Row(
                    horizontalArrangement = Arrangement.spacedBy(28.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isLive) {
                        LargeRoundControl(Icons.Rounded.SkipPrevious, "Prev Channel") { zapLive(-1) }
                    } else {
                        LargeRoundControl(Icons.Rounded.Replay10, "-15s") {
                            exoPlayer.seekTo((exoPlayer.currentPosition - 15_000L).coerceAtLeast(0L))
                        }
                    }
                    LargeRoundControl(
                        icon = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        description = "Play / Pause",
                        primary = true,
                        sizeDp = 86
                    ) {
                        if (exoPlayer.isPlaying) exoPlayer.pause() else exoPlayer.play()
                    }
                    if (isLive) {
                        LargeRoundControl(Icons.Rounded.SkipNext, "Next Channel") { zapLive(1) }
                    } else {
                        LargeRoundControl(Icons.Rounded.Forward10, "+15s") {
                            exoPlayer.seekTo(exoPlayer.currentPosition + 15_000L)
                        }
                    }
                }
            }
            return
        }

        // Buffering indicator
        if (isBuffering && playerError == null) {
            CircularProgressIndicator(
                color = palette.accent,
                modifier = Modifier
                    .size(56.dp)
                    .align(Alignment.Center)
            )
        }

        // Error overlay with reconnect status & Retry
        if (playerError != null) {
            Surface(
                modifier = Modifier.align(Alignment.Center),
                shape = RoundedCornerShape(20.dp),
                color = Color(0xEE111827),
                border = BorderStroke(1.dp, palette.danger)
            ) {
                Column(
                    modifier = Modifier.padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text(
                        if (reconnectAttempt < 3) "Reconnecting (${reconnectAttempt + 1}/3)..." else "Stream Interrupted",
                        style = MaterialTheme.typography.titleLarge,
                        color = palette.textPrimary
                    )
                    Text(
                        playerError ?: "",
                        style = MaterialTheme.typography.bodyMedium,
                        color = palette.textSecondary
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CarPrimaryButton(
                            text = "Retry Now",
                            icon = Icons.Rounded.Refresh,
                            onClick = {
                                playerError = null
                                reconnectAttempt = 0
                                isBuffering = true
                                exoPlayer.prepare()
                                exoPlayer.playWhenReady = true
                            }
                        )
                        CarSecondaryButton(
                            text = "Close",
                            onClick = { viewModel.closePlayback() }
                        )
                    }
                }
            }
        }

        // Screen-locked minimal unlock button
        if (isLocked && showControls) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(24.dp)
            ) {
                CarPrimaryButton(
                    text = "Unlock Screen",
                    icon = Icons.Rounded.LockOpen,
                    onClick = { isLocked = false }
                )
            }
        }

        // Main Car HUD Overlay
        AnimatedVisibility(
            visible = showControls && !isLocked,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.fillMaxSize()
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(Color(0xCC070A10), Color(0x22070A10), Color(0xDD070A10))
                        )
                    )
                    .safeDrawingPadding()
                    .padding(horizontal = 24.dp, vertical = 18.dp)
            ) {
                // Top Bar
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.TopCenter),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        modifier = Modifier.weight(1f)
                    ) {
                        IconButton(
                            onClick = { viewModel.closePlayback() },
                            modifier = Modifier
                                .size(50.dp)
                                .clip(CircleShape)
                                .background(Color(0x88101624))
                        ) {
                            Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "Back", tint = Color.White)
                        }
                        Column {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                Text(
                                    text = request.item.name,
                                    style = MaterialTheme.typography.titleLarge,
                                    color = Color.White,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                if (isLive) {
                                    Surface(shape = RoundedCornerShape(6.dp), color = palette.danger) {
                                        Text(
                                            "LIVE",
                                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                                            style = MaterialTheme.typography.labelMedium,
                                            color = Color.White,
                                            fontWeight = FontWeight.Bold
                                        )
                                    }
                                }
                                if (lowDataCapEnabled) {
                                    Surface(shape = RoundedCornerShape(6.dp), color = palette.accentContainer) {
                                        Text(
                                            request.lowDataLabel ?: "LOW DATA",
                                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                                            style = MaterialTheme.typography.labelMedium,
                                            color = palette.accent
                                        )
                                    }
                                }
                            }
                            val nowProgram = if (isLive) {
                                state.shortEpgByStreamId[request.item.streamId]?.firstOrNull { it.isNow() }?.title
                            } else request.seriesName
                            if (!nowProgram.isNullOrBlank()) {
                                Text(nowProgram, style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
                            }
                        }
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        PlayerChargingTimerPill(viewModel = viewModel)
                        CarSecondaryButton(
                            text = "Audio-Only",
                            icon = Icons.Rounded.Headphones,
                            onClick = {
                                audioOnlyMode = true
                                viewModel.setDrivingAudioOnlyMode(true)
                            }
                        )
                        CarSecondaryButton(
                            text = "Options",
                            icon = Icons.Rounded.Tune,
                            active = showOptions,
                            onClick = { showOptions = !showOptions; showDrawer = false }
                        )
                        IconButton(
                            onClick = { isLocked = true },
                            modifier = Modifier
                                .size(50.dp)
                                .clip(CircleShape)
                                .background(Color(0x88101624))
                        ) {
                            Icon(Icons.Rounded.Lock, contentDescription = "Lock screen", tint = Color.White)
                        }
                    }
                }

                // Center Play/Pause & Skip / Zap Controls
                if (!showOptions) {
                    Row(
                        modifier = Modifier.align(Alignment.Center),
                        horizontalArrangement = Arrangement.spacedBy(32.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        if (isLive) {
                            LargeRoundControl(Icons.Rounded.SkipPrevious, "Previous Channel") { zapLive(-1) }
                        } else {
                            LargeRoundControl(Icons.Rounded.Replay10, "Back 15s") {
                                exoPlayer.seekTo((exoPlayer.currentPosition - 15_000L).coerceAtLeast(0L))
                            }
                        }

                        LargeRoundControl(
                            icon = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                            description = "Play / Pause",
                            primary = true,
                            sizeDp = 78
                        ) {
                            if (exoPlayer.isPlaying) exoPlayer.pause() else exoPlayer.play()
                        }

                        if (isLive) {
                            LargeRoundControl(Icons.Rounded.SkipNext, "Next Channel") { zapLive(1) }
                        } else {
                            LargeRoundControl(Icons.Rounded.Forward10, "Forward 15s") {
                                exoPlayer.seekTo(exoPlayer.currentPosition + 15_000L)
                            }
                        }
                    }
                }

                // Options Panel (Speed, Aspect, Tracks, Low Data Override)
                if (showOptions) {
                    PlayerOptionsOverlay(
                        tracks = currentTracks,
                        trackSelector = trackSelector,
                        playbackSpeed = playbackSpeed,
                        onSpeedChange = { speed ->
                            playbackSpeed = speed
                            exoPlayer.setPlaybackSpeed(speed)
                        },
                        resizeMode = resizeMode,
                        onResizeModeChange = { resizeMode = it },
                        lowDataEnabled = lowDataCapEnabled,
                        onLowDataToggle = {
                            if (lowDataCapEnabled && request.usedLowDataSibling) {
                                // Switch from auto-selected SD sibling back to original HD/4K stream at current timestamp.
                                viewModel.startPlayback(
                                    section = request.section,
                                    item = request.item,
                                    forceFullQuality = true,
                                    seriesId = request.seriesId,
                                    seriesName = request.seriesName,
                                    seasonNumber = request.seasonNumber,
                                    episodeQueue = request.episodeQueue,
                                    overrideStartPositionMs = if (isLive) 0L else exoPlayer.currentPosition
                                )
                            } else {
                                lowDataCapEnabled = !lowDataCapEnabled
                            }
                        },
                        modifier = Modifier.align(Alignment.Center)
                    )
                }

                // Bottom Bar: Scrubber + On-Demand Channel/Episode Drawer
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.BottomCenter),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    if (!isLive && durationMs > 0L) {
                        val shownPosMs = if (isScrubbing) scrubPositionMs else positionMs
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Text(
                                formatDurationSeconds(shownPosMs / 1000L),
                                style = MaterialTheme.typography.labelLarge,
                                color = Color.White
                            )
                            Slider(
                                value = shownPosMs.toFloat().coerceIn(0f, durationMs.toFloat()),
                                onValueChange = { pos ->
                                    isScrubbing = true
                                    scrubPositionMs = pos.toLong()
                                },
                                onValueChangeFinished = {
                                    positionMs = scrubPositionMs
                                    exoPlayer.seekTo(scrubPositionMs)
                                    isScrubbing = false
                                },
                                valueRange = 0f..durationMs.toFloat().coerceAtLeast(1f),
                                modifier = Modifier.weight(1f),
                                colors = SliderDefaults.colors(
                                    thumbColor = palette.accent,
                                    activeTrackColor = palette.accent,
                                    inactiveTrackColor = Color(0x55FFFFFF)
                                )
                            )
                            Text(
                                formatDurationSeconds(durationMs / 1000L),
                                style = MaterialTheme.typography.labelLarge,
                                color = Color.White
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        val drawerItems = when {
                            isLive -> drawerLivePool
                            request.episodeQueue.isNotEmpty() -> request.episodeQueue
                            else -> emptyList()
                        }
                        if (drawerItems.isNotEmpty()) {
                            CarSecondaryButton(
                                text = if (isLive) "Channels (${drawerItems.size})" else "Episodes (${drawerItems.size})",
                                icon = Icons.AutoMirrored.Rounded.QueueMusic,
                                active = showDrawer,
                                onClick = { showDrawer = !showDrawer; showOptions = false }
                            )
                        } else {
                            Spacer(Modifier.width(1.dp))
                        }

                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            CarChip(
                                label = "${playbackSpeed}x",
                                selected = playbackSpeed != 1.0f,
                                onClick = {
                                    val speeds = listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f)
                                    val next = speeds[(speeds.indexOf(playbackSpeed) + 1) % speeds.size]
                                    playbackSpeed = next
                                    exoPlayer.setPlaybackSpeed(next)
                                }
                            )
                            CarChip(
                                label = when (resizeMode) {
                                    AspectRatioFrameLayout.RESIZE_MODE_FILL -> "Fill"
                                    AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> "Zoom"
                                    else -> "Fit"
                                },
                                selected = resizeMode != AspectRatioFrameLayout.RESIZE_MODE_FIT,
                                onClick = {
                                    resizeMode = when (resizeMode) {
                                        AspectRatioFrameLayout.RESIZE_MODE_FIT -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                                        AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                                        else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                                    }
                                }
                            )
                        }
                    }

                    // On-demand horizontal Channels / Episodes Carousel centered on active item.
                    if (showDrawer) {
                        val drawerItems = if (isLive) drawerLivePool else request.episodeQueue
                        val activeIdx = remember(drawerItems, request.item.id) {
                            drawerItems.indexOfFirst { it.id == request.item.id }.coerceAtLeast(0)
                        }
                        val listState = rememberLazyListState(initialFirstVisibleItemIndex = (activeIdx - 1).coerceAtLeast(0))
                        LaunchedEffect(showDrawer, activeIdx) {
                            if (showDrawer && activeIdx in drawerItems.indices) {
                                listState.scrollToItem((activeIdx - 1).coerceAtLeast(0))
                            }
                        }
                        LazyRow(
                            state = listState,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.padding(top = 4.dp)
                        ) {
                            itemsIndexed(drawerItems, key = { idx, item -> "${item.id}-$idx" }) { _, item ->
                                val isCurrent = item.id == request.item.id
                                CarChip(
                                    label = item.name,
                                    selected = isCurrent,
                                    onClick = {
                                        if (!isCurrent) {
                                            viewModel.startPlayback(
                                                section = request.section,
                                                item = item,
                                                seriesId = request.seriesId,
                                                seriesName = request.seriesName,
                                                seasonNumber = request.seasonNumber,
                                                episodeQueue = request.episodeQueue
                                            )
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlayerChargingTimerPill(viewModel: OzOTVViewModel) {
    val palette = LocalOzPalette.current
    val timer by viewModel.chargingTimerState.collectAsState()
    val secs = timer.remainingSec ?: return
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = if (timer.completed) palette.success else palette.accentContainer
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Icon(Icons.Rounded.Bolt, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
            Text(
                if (timer.completed) "CHARGE DONE" else formatDurationSeconds(secs),
                color = Color.White,
                fontWeight = FontWeight.Bold
            )
        }
    }
}

@Composable
private fun LargeRoundControl(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    description: String,
    primary: Boolean = false,
    sizeDp: Int = 62,
    onClick: () -> Unit
) {
    val palette = LocalOzPalette.current
    Surface(
        onClick = onClick,
        modifier = Modifier.size(sizeDp.dp),
        shape = CircleShape,
        color = if (primary) palette.accent else Color(0xAA101624),
        border = if (primary) null else BorderStroke(1.5.dp, Color(0x55FFFFFF))
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                imageVector = icon,
                contentDescription = description,
                tint = if (primary) Color(0xFF041017) else Color.White,
                modifier = Modifier.size((sizeDp * 0.52f).dp)
            )
        }
    }
}

private data class SelectableTrackOption(
    val group: Tracks.Group,
    val trackIndex: Int,
    val label: String,
    val isSelected: Boolean
)

@OptIn(UnstableApi::class)
@Composable
private fun PlayerOptionsOverlay(
    tracks: Tracks,
    trackSelector: DefaultTrackSelector,
    playbackSpeed: Float,
    onSpeedChange: (Float) -> Unit,
    resizeMode: Int,
    onResizeModeChange: (Int) -> Unit,
    lowDataEnabled: Boolean,
    onLowDataToggle: () -> Unit,
    modifier: Modifier = Modifier
) {
    val palette = LocalOzPalette.current
    val audioOptions = remember(tracks) {
        tracks.groups
            .filter { it.type == C.TRACK_TYPE_AUDIO }
            .flatMap { group ->
                (0 until group.length).map { trackIdx ->
                    val format = group.getTrackFormat(trackIdx)
                    val label = listOfNotNull(format.label, format.language?.uppercase())
                        .distinct()
                        .joinToString(" · ")
                        .ifBlank { "Audio ${trackIdx + 1}" }
                    SelectableTrackOption(
                        group = group,
                        trackIndex = trackIdx,
                        label = label,
                        isSelected = group.isTrackSelected(trackIdx)
                    )
                }
            }
    }
    val subtitleOptions = remember(tracks) {
        tracks.groups
            .filter { it.type == C.TRACK_TYPE_TEXT }
            .flatMap { group ->
                (0 until group.length).map { trackIdx ->
                    val format = group.getTrackFormat(trackIdx)
                    val label = listOfNotNull(format.label, format.language?.uppercase())
                        .distinct()
                        .joinToString(" · ")
                        .ifBlank { "CC ${trackIdx + 1}" }
                    SelectableTrackOption(
                        group = group,
                        trackIndex = trackIdx,
                        label = label,
                        isSelected = group.isTrackSelected(trackIdx)
                    )
                }
            }
    }

    Surface(
        modifier = modifier
            .fillMaxWidth(0.78f)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = {}
            ),
        shape = RoundedCornerShape(22.dp),
        color = Color(0xEE101624),
        border = BorderStroke(1.dp, palette.border)
    ) {
        Column(
            modifier = Modifier.padding(22.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text("Player Options", style = MaterialTheme.typography.titleLarge, color = palette.accent)

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.Speed, contentDescription = null, tint = palette.textSecondary)
                Text("Speed:", style = MaterialTheme.typography.titleMedium)
                listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f).forEach { speed ->
                    CarChip(label = "${speed}x", selected = playbackSpeed == speed, onClick = { onSpeedChange(speed) })
                }
            }

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.AspectRatio, contentDescription = null, tint = palette.textSecondary)
                Text("Aspect:", style = MaterialTheme.typography.titleMedium)
                CarChip("Fit", resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FIT, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_FIT) })
                CarChip("Zoom", resizeMode == AspectRatioFrameLayout.RESIZE_MODE_ZOOM, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_ZOOM) })
                CarChip("Fill", resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FILL, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_FILL) })
                Spacer(Modifier.width(8.dp))
                CarChip(
                    label = if (lowDataEnabled) "Low Data: ON" else "Full Quality",
                    selected = lowDataEnabled,
                    onClick = onLowDataToggle
                )
            }

            if (audioOptions.isNotEmpty()) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Headphones, contentDescription = null, tint = palette.textSecondary)
                    Text("Audio:", style = MaterialTheme.typography.titleMedium)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        itemsIndexed(audioOptions, key = { idx, opt -> "aud-${opt.label}-$idx" }) { _, opt ->
                            CarChip(
                                label = opt.label,
                                selected = opt.isSelected,
                                onClick = {
                                    trackSelector.parameters = trackSelector.buildUponParameters()
                                        .setOverrideForType(TrackSelectionOverride(opt.group.mediaTrackGroup, opt.trackIndex))
                                        .build()
                                }
                            )
                        }
                    }
                }
            }

            if (subtitleOptions.isNotEmpty()) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.ClosedCaption, contentDescription = null, tint = palette.textSecondary)
                    Text("Subtitles:", style = MaterialTheme.typography.titleMedium)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        item(key = "sub-off") {
                            CarChip(
                                label = "Off",
                                selected = subtitleOptions.none { it.isSelected },
                                onClick = {
                                    trackSelector.parameters = trackSelector.buildUponParameters()
                                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                                        .build()
                                }
                            )
                        }
                        itemsIndexed(subtitleOptions, key = { idx, opt -> "sub-${opt.label}-$idx" }) { _, opt ->
                            CarChip(
                                label = opt.label,
                                selected = opt.isSelected,
                                onClick = {
                                    trackSelector.parameters = trackSelector.buildUponParameters()
                                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                                        .setOverrideForType(TrackSelectionOverride(opt.group.mediaTrackGroup, opt.trackIndex))
                                        .build()
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}
