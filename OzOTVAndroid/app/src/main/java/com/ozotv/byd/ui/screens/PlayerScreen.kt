package com.ozotv.byd.ui.screens

import com.ozotv.byd.l10n.tr
import android.net.Uri
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.HighQuality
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
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import kotlinx.coroutines.launch
import com.ozotv.byd.state.DownloadedSubtitle
import com.ozotv.byd.data.Trakt
import com.ozotv.byd.data.SubtitleResult
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.material.icons.rounded.Timer
import androidx.compose.material.icons.rounded.Search
import androidx.media3.ui.CaptionStyleCompat
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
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
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.source.UnrecognizedInputFormatException
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.session.MediaSession
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.ozotv.byd.data.PlaybackSourcePolicy
import com.ozotv.byd.data.XtreamClient
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.state.OzOTVViewModel
import com.ozotv.byd.ui.components.CarChip
import com.ozotv.byd.ui.components.CarPrimaryButton
import com.ozotv.byd.ui.components.CarSecondaryButton
import com.ozotv.byd.ui.components.formatDurationSeconds
import com.ozotv.byd.ui.theme.LocalOzPalette
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import java.io.IOException
import java.util.Locale

@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(
    request: PlaybackRequest,
    state: OzOTVUiState,
    viewModel: OzOTVViewModel,
    inPictureInPicture: Boolean,
    onPlaybackRunning: (Boolean) -> Unit
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val palette = LocalOzPalette.current
    val isLive = request.section == LibrarySection.LIVE && request.catchUp == null
    val guide by viewModel.guide.collectAsState()

    var showControls by remember { mutableStateOf(true) }
    var isLocked by remember { mutableStateOf(false) }
    var showDrawer by remember { mutableStateOf(false) }
    var showOptions by remember { mutableStateOf(false) }
    var showCcPanel by remember { mutableStateOf(false) }
    var optionsPage by remember { mutableStateOf(PlayerOptionsPage.MAIN) }
    var sleepChoice by remember { mutableIntStateOf(SLEEP_OFF) }
    var sleepEndElapsedMs by remember { mutableLongStateOf(0L) }
    var sleepRemainingSec by remember { mutableLongStateOf(0L) }
    var sleepPaused by remember { mutableStateOf(false) }
    var showDiagnostics by remember { mutableStateOf(false) }
    var diagnosticLines by remember { mutableStateOf<List<String>>(emptyList()) }
    var resumeTick by remember { mutableIntStateOf(0) }
    val compactWidth = LocalConfiguration.current.screenWidthDp < 700
    val skipStepSeconds = state.settings.skipStepSeconds.coerceAtLeast(1)
    val skipStepMs = skipStepSeconds * 1000L
    // Latest VOD position survives Activity recreation instead of jumping back to request.startPositionMs.
    var savedVodPositionMs by rememberSaveable(request.item.id, request.resolvedUrl) {
        mutableStateOf(if (isLive) 0L else request.startPositionMs)
    }
    val playbackMode = state.vehiclePlaybackMode
    val audioOnlyMode = playbackMode != VehiclePlaybackMode.VIDEO
    val playbackBlocked = playbackMode == VehiclePlaybackMode.PAUSED
    val notifyPlaybackRunning by rememberUpdatedState(onPlaybackRunning)
    var lowDataCapEnabled by remember(request.resolvedUrl) { mutableStateOf(request.lowDataLabel != null) }

    var isPlaying by remember { mutableStateOf(false) }
    var isBuffering by remember { mutableStateOf(true) }
    var positionMs by remember { mutableLongStateOf(if (isLive) 0L else savedVodPositionMs) }
    var durationMs by remember { mutableLongStateOf(0L) }
    var isScrubbing by remember { mutableStateOf(false) }
    var scrubPositionMs by remember { mutableLongStateOf(0L) }
    var playbackSpeed by remember { mutableFloatStateOf(1.0f) }
    var resizeMode by remember { mutableIntStateOf(AspectRatioFrameLayout.RESIZE_MODE_FIT) }
    var currentTracks by remember { mutableStateOf(Tracks.EMPTY) }
    var playerError by remember(request.resolvedUrl) { mutableStateOf<PlaybackSourcePolicy.Failure?>(null) }
    var errorGeneration by remember(request.resolvedUrl) { mutableIntStateOf(0) }
    var reconnectAttempt by remember(request.resolvedUrl) { mutableIntStateOf(0) }
    var pausedByLifecycle by remember { mutableStateOf(false) }
    var pausedBackgroundDriveAudio by remember { mutableStateOf(false) }
    var videoSurface by remember { mutableStateOf<PlayerView?>(null) }

    val trackSelector = remember { DefaultTrackSelector(context) }

    val exoPlayer = remember(context) {
        val dataSourceFactory = DefaultDataSource.Factory(
            context, OkHttpDataSource.Factory(XtreamClient.sharedHttpClient).setUserAgent(XtreamClient.USER_AGENT)
        )
        // Live uses the user's buffer preference (0.6s-5s start); VOD keeps a snappy 1.5s start.
        // 35s max buffer for hotspot resilience.
        val startBufferMs = if (isLive) state.settings.liveBufferMs.coerceIn(250, 8_000) else 1_500
        val rebufferMs = maxOf(startBufferMs, 3_000)
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                /* minBufferMs = */ maxOf(8_000, rebufferMs),
                /* maxBufferMs = */ 35_000,
                /* bufferForPlaybackMs = */ startBufferMs,
                /* bufferForPlaybackAfterRebufferMs = */ rebufferMs
            )
            .build()
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()
        ExoPlayer.Builder(context)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(
                DefaultMediaSourceFactory(dataSourceFactory).setLoadErrorHandlingPolicy(
                    object : DefaultLoadErrorHandlingPolicy() {
                        override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                            val http = loadErrorInfo.exception as? HttpDataSource.InvalidResponseCodeException
                            return if (http?.responseCode == 401 || http?.responseCode == 403) C.TIME_UNSET
                            else super.getRetryDelayMsFor(loadErrorInfo)
                        }
                    }
                )
            )
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
    }

    fun canPlay(): Boolean = when (viewModel.uiState.value.vehiclePlaybackMode) {
        VehiclePlaybackMode.VIDEO -> lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        VehiclePlaybackMode.AUDIO_ONLY -> true
        VehiclePlaybackMode.PAUSED -> false
    }
    fun updatePiPReadiness() = notifyPlaybackRunning(exoPlayer.isPlaying && exoPlayer.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO))

    // Bind MediaSession so BYD steering wheel media keys & dashboard media widget work natively.
    DisposableEffect(exoPlayer) {
        val session = runCatching {
            MediaSession.Builder(context, exoPlayer)
                .setId("ozotv_byd_session")
                .build()
        }.getOrNull()
        onDispose {
            notifyPlaybackRunning(false)
            session?.release()
            exoPlayer.release()
        }
    }

    // Pause video cleanly when BYD switches to reverse camera, navigation, phone call, or screen-off.
    // Keep audio playing in background when Audio-Only Drive Mode is active.
    DisposableEffect(lifecycleOwner, exoPlayer, request) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    if (!isLive && exoPlayer.playbackState != Player.STATE_IDLE && exoPlayer.playbackState != Player.STATE_ENDED) {
                        savedVodPositionMs = exoPlayer.currentPosition.coerceAtLeast(0L)
                    }
                    viewModel.recordPlaybackProgress(
                        request = request,
                        positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                        durationMs = exoPlayer.duration.coerceAtLeast(0L),
                        forcePersist = true
                    )
                    if (viewModel.uiState.value.vehiclePlaybackMode != VehiclePlaybackMode.AUDIO_ONLY && exoPlayer.playWhenReady) {
                        pausedByLifecycle = true
                        exoPlayer.pause()
                    }
                }
                Lifecycle.Event.ON_START -> {
                    if (pausedByLifecycle) {
                        pausedByLifecycle = false
                        pausedBackgroundDriveAudio = false
                        if (canPlay()) exoPlayer.play()
                    }
                }
                // Re-arms a reconnect that was interrupted while the Activity was backgrounded.
                Lifecycle.Event.ON_RESUME -> resumeTick += 1
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Apply Low Data cap & Audio-Only video disable via Media3 TrackSelector.
    LaunchedEffect(exoPlayer, lowDataCapEnabled) {
        var previousMode: VehiclePlaybackMode? = null
        viewModel.uiState.map { it.vehiclePlaybackMode }.distinctUntilChanged().collect { mode ->
            val allowVideo = viewModel.canShowVideoNow()
            videoSurface?.apply {
                visibility = if (allowVideo) View.VISIBLE else View.INVISIBLE
                player = if (allowVideo) exoPlayer else null
            }
            if (mode == VehiclePlaybackMode.PAUSED) {
                pausedByLifecycle = false
                pausedBackgroundDriveAudio = false
                exoPlayer.pause()
            } else if (!canPlay() && exoPlayer.playWhenReady) {
                pausedByLifecycle = true
                pausedBackgroundDriveAudio = previousMode == VehiclePlaybackMode.AUDIO_ONLY
                exoPlayer.pause()
            } else if (mode == VehiclePlaybackMode.AUDIO_ONLY && pausedBackgroundDriveAudio) {
                pausedByLifecycle = false
                pausedBackgroundDriveAudio = false
                exoPlayer.play()
            }
            previousMode = mode
            trackSelector.parameters = trackSelector.buildUponParameters()
                .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, !allowVideo)
                .setMaxVideoSize(if (lowDataCapEnabled) 854 else Int.MAX_VALUE, if (lowDataCapEnabled) 480 else Int.MAX_VALUE)
                .setMaxVideoBitrate(if (lowDataCapEnabled) 1_500_000 else Int.MAX_VALUE)
                .build()
            updatePiPReadiness()
        }
    }

    var downloadedSubtitle by remember(request.resolvedUrl) { mutableStateOf<DownloadedSubtitle?>(null) }

    fun prepareMedia(url: String, asHls: Boolean = false, playWhenReady: Boolean = true) {
        val metadata = MediaMetadata.Builder()
            .setTitle(request.item.name)
            .setSubtitle(request.seriesName ?: request.section.label)
            .build()
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.parse(url))
            .setMimeType(if (asHls) MimeTypes.APPLICATION_M3U8 else null)
            .setMediaMetadata(metadata)
            .setSubtitleConfigurations(listOfNotNull(downloadedSubtitle?.let { subtitle ->
                MediaItem.SubtitleConfiguration.Builder(Uri.fromFile(subtitle.file))
                    .setMimeType(
                        when (subtitle.format) {
                            "vtt" -> MimeTypes.TEXT_VTT
                            "ass", "ssa" -> MimeTypes.TEXT_SSA
                            else -> MimeTypes.APPLICATION_SUBRIP
                        }
                    )
                    .setLanguage(subtitle.language).setLabel(DOWNLOADED_SUBTITLE).setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
            }))
            .build()
        exoPlayer.setMediaItem(mediaItem)
        if (!isLive && savedVodPositionMs > 0L) {
            exoPlayer.seekTo(savedVodPositionMs)
        }
        exoPlayer.prepare()
        exoPlayer.playWhenReady = playWhenReady && canPlay()
    }

    /** Media3 only reads extra subtitles while preparing, so the video reloads at the same position. */
    fun showDownloadedSubtitle(subtitle: DownloadedSubtitle) {
        savedVodPositionMs = exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = exoPlayer.playWhenReady
        downloadedSubtitle = subtitle
        trackSelector.parameters = trackSelector.buildUponParameters().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).clearOverridesOfType(C.TRACK_TYPE_TEXT).build()
        prepareMedia(request.resolvedUrl, playWhenReady = wasPlaying)
    }

    // Reconnects after an error or an unexpected end. Live rejoins the live edge; VOD resumes in place.
    fun reconnectPlayer(userInitiated: Boolean = false) {
        if (userInitiated) sleepPaused = false
        if (sleepPaused && !userInitiated) return
        if (exoPlayer.playbackState != Player.STATE_IDLE) exoPlayer.stop()
        if (isLive) exoPlayer.seekToDefaultPosition()
        exoPlayer.prepare()
        exoPlayer.playWhenReady = !sleepPaused && canPlay()
    }

    // Apply preferred audio/subtitle languages from Settings whenever settings or player change.
    LaunchedEffect(
        exoPlayer,
        state.settings.preferredAudioLanguage,
        state.settings.preferredSubtitleLanguage
    ) {
        val builder = exoPlayer.trackSelectionParameters.buildUpon()
        val audioLang = state.settings.preferredAudioLanguage
        if (audioLang == "system" || audioLang.isBlank()) {
            builder.setPreferredAudioLanguages()
        } else {
            builder.setPreferredAudioLanguage(audioLang)
        }
        val subLang = state.settings.preferredSubtitleLanguage
        if (subLang == "off") {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        } else {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
            if (subLang == "system" || subLang.isBlank()) {
                builder.setPreferredTextLanguages()
            } else {
                builder.setPreferredTextLanguage(subLang)
            }
        }
        exoPlayer.trackSelectionParameters = builder.build()
    }

    // Prepare media item when request changes.
    LaunchedEffect(request.resolvedUrl) {
        sleepPaused = false
        playerError = null
        errorGeneration = 0
        reconnectAttempt = 0
        isBuffering = true
        prepareMedia(request.resolvedUrl)
    }

    // Player listener (state, track updates, auto-play next episode, error generation).
    DisposableEffect(exoPlayer, request) {
        var triedHls = false
        var selectedSubtitleFor: DownloadedSubtitle? = null
        var loadFailure: LoadEventInfo? = null
        val analyticsListener = object : AnalyticsListener {
            override fun onLoadError(
                eventTime: AnalyticsListener.EventTime,
                loadEventInfo: LoadEventInfo,
                mediaLoadData: MediaLoadData,
                error: IOException,
                wasCanceled: Boolean
            ) {
                if (error is UnrecognizedInputFormatException && loadEventInfo.dataSpec.uri.toString() == request.resolvedUrl) {
                    loadFailure = loadEventInfo
                }
            }
        }
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                isBuffering = playbackState == Player.STATE_BUFFERING
                if (playbackState == Player.STATE_READY) {
                    playerError = null
                    reconnectAttempt = 0
                    durationMs = exoPlayer.duration.coerceAtLeast(0L)
                }
                if (playbackState == Player.STATE_ENDED && isLive) {
                    // A live stream should never end; recover through the same path as a playback error.
                    isBuffering = false
                    playerError = PlaybackSourcePolicy.Failure(/* l10n */ "The live stream ended. Reconnecting to the live edge.", true)
                    errorGeneration += 1
                }
                if (playbackState == Player.STATE_ENDED && !isLive) {
                    // Saved before the next episode starts, which makes this one no longer the current episode.
                    val length = exoPlayer.duration.coerceAtLeast(0L)
                    viewModel.recordPlaybackProgress(request, length, length, forcePersist = true)
                    if (sleepChoice == SLEEP_END_OF_EPISODE) {
                        sleepChoice = SLEEP_OFF
                        exoPlayer.pause()
                        return
                    }
                    if (!viewModel.uiState.value.settings.autoPlayNextEpisode) return
                    val queue = request.episodeQueue
                    val currentIdx = queue.indexOfFirst { it.id == request.item.id }
                    if (currentIdx >= 0 && currentIdx + 1 < queue.size) {
                        val currentUi = viewModel.uiState.value
                        // A download from another provider isn't in the active provider's watch history.
                        val hasHistory = request.providerAccountKey == currentUi.activeProvider.accountKey
                        val nextEp = queue.subList(currentIdx + 1, queue.size).firstOrNull { ep ->
                            !hasHistory || !currentUi.isEpisodeWatched(request.seriesId, ep.id)
                        }?.takeIf(request::mayFollow) ?: return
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
                // The video may have its own track in the same language; the one just downloaded should show.
                val subtitle = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.getTrackFormat(0).label == DOWNLOADED_SUBTITLE }
                if (subtitle != null && selectedSubtitleFor != downloadedSubtitle) {
                    selectedSubtitleFor = downloadedSubtitle
                    trackSelector.parameters = trackSelector.buildUponParameters()
                        .setOverrideForType(TrackSelectionOverride(subtitle.mediaTrackGroup, 0)).build()
                }
                updatePiPReadiness()
            }

            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
                viewModel.scrobble(request, if (playing) Trakt.Action.START else Trakt.Action.PAUSE, exoPlayer.currentPosition, exoPlayer.duration)
                updatePiPReadiness()
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (playWhenReady && !canPlay()) exoPlayer.pause()
            }

            override fun onPlayerError(error: PlaybackException) {
                val causes = generateSequence<Throwable>(error) { it.cause }.take(8).toList()
                val status = causes.filterIsInstance<HttpDataSource.InvalidResponseCodeException>().firstOrNull()?.responseCode
                val unrecognized = causes.any { it is UnrecognizedInputFormatException }
                if (isLive && unrecognized && status == null && !triedHls) {
                    triedHls = true
                    val contentType = loadFailure?.responseHeaders?.entries
                        ?.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value?.firstOrNull()
                    val retryUrl = PlaybackSourcePolicy.liveHlsRetry(
                        request.resolvedUrl, request.liveHlsFallbackUrl, loadFailure?.uri?.toString(), contentType
                    )
                    if (retryUrl != null) {
                        Log.i("OzOTVPlayback", "Retrying an unrecognized live response as HLS")
                        playerError = null
                        isBuffering = true
                        prepareMedia(retryUrl, asHls = true, playWhenReady = exoPlayer.playWhenReady)
                        return
                    }
                }

                val invalidFormat = unrecognized || error.errorCode in setOf(
                    PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
                    PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED,
                    PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
                    PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
                    PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE
                )
                isBuffering = false
                playerError = PlaybackSourcePolicy.failure(status, invalidFormat)
                Log.w("OzOTVPlayback", "Playback failed: ${error.errorCodeName}${status?.let { " (HTTP $it)" }.orEmpty()}")
                errorGeneration += 1
            }
        }
        exoPlayer.addAnalyticsListener(analyticsListener)
        exoPlayer.addListener(listener)
        updatePiPReadiness()
        currentTracks = exoPlayer.currentTracks
        onDispose {
            viewModel.recordPlaybackProgress(
                request = request,
                positionMs = exoPlayer.currentPosition.coerceAtLeast(0L),
                durationMs = exoPlayer.duration.coerceAtLeast(0L),
                forcePersist = true
            )
            exoPlayer.removeListener(listener)
            exoPlayer.removeAnalyticsListener(analyticsListener)
        }
    }

    // Separate from the listener above, which restarts when the rest of the series loads during playback.
    DisposableEffect(exoPlayer, request.item.id, request.resolvedUrl) {
        onDispose { viewModel.scrobble(request, Trakt.Action.STOP, exoPlayer.currentPosition, exoPlayer.duration) }
    }

    // Smart exponential-backoff reconnect (1.5s -> 3s -> 6s) keyed on errorGeneration so an in-flight retry
    // is never interrupted prematurely by a second scheduled prepare(). resumeTick rearms a retry that was
    // dropped while the Activity was backgrounded.
    LaunchedEffect(request.resolvedUrl, errorGeneration, playbackBlocked, resumeTick) {
        if (playbackBlocked || errorGeneration == 0 || playerError?.retryable != true || reconnectAttempt >= 3) {
            return@LaunchedEffect
        }
        if (!canPlay()) return@LaunchedEffect
        val backoffMs = when (reconnectAttempt) {
            0 -> 1500L
            1 -> 3000L
            else -> 6000L
        }
        delay(backoffMs)
        if (!canPlay() || playerError?.retryable != true) return@LaunchedEffect
        reconnectAttempt += 1
        isBuffering = true
        reconnectPlayer()
    }

    // Sleep timer: pauses playback when the countdown elapses ("End of Episode" is handled by the player listener).
    LaunchedEffect(sleepEndElapsedMs) {
        if (sleepEndElapsedMs <= 0L) {
            sleepRemainingSec = 0L
            return@LaunchedEffect
        }
        while (true) {
            val remainingMs = sleepEndElapsedMs - SystemClock.elapsedRealtime()
            if (remainingMs <= 0L) {
                sleepPaused = true
                playerError = null
                errorGeneration = 0
                exoPlayer.pause()
                sleepEndElapsedMs = 0L
                sleepChoice = SLEEP_OFF
                sleepRemainingSec = 0L
                break
            }
            sleepRemainingSec = (remainingMs + 999L) / 1000L
            delay(1000L)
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
            val playbackState = exoPlayer.playbackState
            if (!isLive && playbackState != Player.STATE_IDLE && playbackState != Player.STATE_ENDED) {
                savedVodPositionMs = exoPlayer.currentPosition.coerceAtLeast(0L)
            }
            if (showDiagnostics) diagnosticLines = streamDiagnostics(exoPlayer)
            if (tick > 0 && tick % 10 == 0 && positionMs > 5_000L) {
                viewModel.recordPlaybackProgress(request, positionMs, durationMs)
            }
            tick += 1
            delay(1000L)
        }
    }

    // Auto-hide controls after 6 seconds when playing.
    LaunchedEffect(showControls, isPlaying, showDrawer, showOptions, showCcPanel, isLocked, audioOnlyMode, isScrubbing) {
        if (showControls && isPlaying && !showDrawer && !showOptions && !showCcPanel && !isLocked && !audioOnlyMode && !isScrubbing) {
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

    // Overlays only exist while the HUD is visible and unlocked; drop stale flags otherwise.
    LaunchedEffect(audioOnlyMode, isLocked, playbackBlocked) {
        if (audioOnlyMode || isLocked || playbackBlocked) {
            showOptions = false
            showCcPanel = false
            showDrawer = false
        }
    }
    LaunchedEffect(showOptions) {
        if (!showOptions) optionsPage = PlayerOptionsPage.MAIN
    }
    LaunchedEffect(request.item.id) {
        if (sleepChoice == SLEEP_END_OF_EPISODE) sleepChoice = SLEEP_OFF
    }

    // Back dismisses only the topmost open overlay (never the player). Registered after the root BackHandler
    // so it takes priority while enabled.
    val overlayOpen = (showOptions || showCcPanel || showDrawer) && showControls && !isLocked && !audioOnlyMode
    BackHandler(enabled = overlayOpen && !inPictureInPicture) {
        when {
            showOptions && optionsPage != PlayerOptionsPage.MAIN -> optionsPage = PlayerOptionsPage.MAIN
            showOptions -> showOptions = false
            showCcPanel -> showCcPanel = false
            showDrawer -> showDrawer = false
        }
        runCatching { playerFocusRequester.requestFocus() }
    }

    fun restartLiveStream() {
        playerError = null
        errorGeneration = 0
        reconnectAttempt = 0
        isBuffering = true
        reconnectPlayer(userInitiated = true)
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .focusRequester(playerFocusRequester)
            .focusTarget()
            .onPreviewKeyEvent { keyEvent ->
                if (keyEvent.type != KeyEventType.KeyDown || isLocked || audioOnlyMode || inPictureInPicture) {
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
                            else exoPlayer.seekTo((exoPlayer.currentPosition - skipStepMs).coerceAtLeast(0L))
                            showControls = true
                            true
                        } else {
                            false
                        }
                    }
                    Key.DirectionRight -> {
                        if (!showControls) {
                            if (isLive) zapLive(1)
                            else exoPlayer.seekTo(exoPlayer.currentPosition + skipStepMs)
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
                        showCcPanel = false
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
                        videoSurface = this
                        val allowVideo = viewModel.canShowVideoNow()
                        player = if (allowVideo) exoPlayer else null
                        visibility = if (allowVideo) View.VISIBLE else View.INVISIBLE
                        layoutParams = FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT
                        )
                    }
                },
                update = { view ->
                    view.subtitleView?.setFractionalTextSize(
                        when (state.settings.subtitleSize) {
                            "small" -> 0.042f
                            "large" -> 0.072f
                            else -> 0.056f
                        }
                    )
                    view.subtitleView?.setApplyEmbeddedStyles(state.settings.subtitleColor == "white")
                    view.subtitleView?.setStyle(
                        CaptionStyleCompat(
                            when (state.settings.subtitleColor) {
                                "yellow" -> android.graphics.Color.YELLOW
                                "cyan" -> android.graphics.Color.CYAN
                                "green" -> android.graphics.Color.GREEN
                                else -> android.graphics.Color.WHITE
                            },
                            android.graphics.Color.argb(state.settings.subtitleBackground, 0, 0, 0), android.graphics.Color.TRANSPARENT,
                            CaptionStyleCompat.EDGE_TYPE_OUTLINE, android.graphics.Color.BLACK, null
                        )
                    )
                    view.resizeMode = resizeMode
                    view.keepScreenOn = isPlaying
                },
                onRelease = { view ->
                    view.player = null
                    if (videoSurface === view) videoSurface = null
                }
            )
        }

        if (inPictureInPicture) return@Box

        if (playbackBlocked) {
            Column(
                modifier = Modifier.align(Alignment.Center).safeDrawingPadding().padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Text(tr("Playback paused until Park is confirmed"), style = MaterialTheme.typography.titleLarge)
                Text(
                    if (state.vehicleGear == VehicleGear.UNKNOWN) tr("OzOTV cannot verify the vehicle gear.")
                    else tr("Video is only available in Park. Automatic driving audio is off.")
                )
                CarSecondaryButton(text = tr("Close"), onClick = { viewModel.closePlayback() })
            }
            return@Box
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
                        text = tr("Exit Player"),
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
                            Text(
                                if (state.isCarHardware && state.vehicleGear == VehicleGear.UNKNOWN) tr("Audio only · Park could not be verified")
                                else tr("Audio only · Video is off"),
                                color = palette.textPrimary
                            )
                        }
                    }
                    if (state.isVideoParked) {
                        CarPrimaryButton(
                            text = tr("Show Video"),
                            icon = Icons.Rounded.PlayArrow,
                            onClick = { viewModel.setDrivingAudioOnlyMode(false) }
                        )
                    }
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
                        text = if (isLive) tr("Live Audio Stream") else "${tr("Audio Only")} · ${formatDurationSeconds(positionMs / 1000L)}",
                        style = MaterialTheme.typography.titleMedium,
                        color = palette.textSecondary
                    )
                }

                Row(
                    horizontalArrangement = Arrangement.spacedBy(28.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isLive) {
                        LargeRoundControl(Icons.Rounded.SkipPrevious, tr("Prev Channel")) { zapLive(-1) }
                    } else {
                        LargeRoundControl(Icons.Rounded.Replay10, "-${skipStepSeconds}s") {
                            exoPlayer.seekTo((exoPlayer.currentPosition - skipStepMs).coerceAtLeast(0L))
                        }
                    }
                    LargeRoundControl(
                        icon = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        description = tr("Play / Pause"),
                        primary = true,
                        sizeDp = 86
                    ) {
                        if (exoPlayer.isPlaying) exoPlayer.pause() else exoPlayer.play()
                    }
                    if (isLive) {
                        LargeRoundControl(Icons.Rounded.SkipNext, tr("Next Channel")) { zapLive(1) }
                    } else {
                        LargeRoundControl(Icons.Rounded.Forward10, "+${skipStepSeconds}s") {
                            exoPlayer.seekTo(exoPlayer.currentPosition + skipStepMs)
                        }
                    }
                }
            }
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
                        if (playerError?.retryable == true && reconnectAttempt < 3) tr("Reconnecting ({1}/3)…", reconnectAttempt + 1) else tr("Stream Interrupted"),
                        style = MaterialTheme.typography.titleLarge,
                        color = palette.textPrimary
                    )
                    Text(
                        playerError?.let { tr(it.message) + it.httpStatus?.let { code -> " (HTTP $code)" }.orEmpty() }.orEmpty(),
                        style = MaterialTheme.typography.bodyMedium,
                        color = palette.textSecondary
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CarPrimaryButton(
                            text = tr("Retry Now"),
                            icon = Icons.Rounded.Refresh,
                            onClick = {
                                playerError = null
                                reconnectAttempt = 0
                                isBuffering = true
                                reconnectPlayer(userInitiated = true)
                            }
                        )
                        CarSecondaryButton(
                            text = tr("Close"),
                            onClick = { viewModel.closePlayback() }
                        )
                    }
                }
            }
        }

        // Compact stream diagnostics HUD (codec / resolution / buffer / bitrate)
        if (showDiagnostics && diagnosticLines.isNotEmpty() && !audioOnlyMode) {
            Surface(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .safeDrawingPadding()
                    .padding(start = 24.dp, top = if (showControls && !isLocked) 84.dp else 12.dp),
                shape = RoundedCornerShape(10.dp),
                color = Color(0xCC070A10)
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    diagnosticLines.forEach { line ->
                        Text(line, style = MaterialTheme.typography.labelSmall, color = Color.White)
                    }
                }
            }
        }

        // Screen-locked minimal unlock button
        if (isLocked && showControls && !audioOnlyMode) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(24.dp)
            ) {
                CarPrimaryButton(
                    text = tr("Unlock Screen"),
                    icon = Icons.Rounded.LockOpen,
                    onClick = { isLocked = false }
                )
            }
        }

        // Main Car HUD Overlay
        AnimatedVisibility(
            visible = showControls && !isLocked && !audioOnlyMode,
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
                            Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = tr("Back"), tint = Color.White)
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
                                (remember(guide.guide, request.item) { guide.guide?.forChannel(request.item) }?.ifEmpty { null }
                                    ?: state.shortEpgByStreamId[request.item.streamId])?.firstOrNull { it.isNow() }?.title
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
                        if (compactWidth) {
                            HudIconButton(Icons.Rounded.Headphones, tr("Audio-Only")) { viewModel.setDrivingAudioOnlyMode(true) }
                            HudIconButton(Icons.Rounded.Settings, tr("Player Options"), active = showOptions) {
                                showOptions = !showOptions; showDrawer = false; showCcPanel = false
                            }
                        } else {
                            CarSecondaryButton(
                                text = tr("Audio-Only"),
                                icon = Icons.Rounded.Headphones,
                                onClick = { viewModel.setDrivingAudioOnlyMode(true) }
                            )
                            CarSecondaryButton(
                                text = tr("Options"),
                                icon = Icons.Rounded.Settings,
                                active = showOptions,
                                onClick = { showOptions = !showOptions; showDrawer = false; showCcPanel = false }
                            )
                        }
                        IconButton(
                            onClick = { isLocked = true },
                            modifier = Modifier
                                .size(50.dp)
                                .clip(CircleShape)
                                .background(Color(0x88101624))
                        ) {
                            Icon(Icons.Rounded.Lock, contentDescription = tr("Lock screen"), tint = Color.White)
                        }
                    }
                }

                // Center Play/Pause & Skip / Zap Controls
                if (!showOptions && !showCcPanel && playerError == null) {
                    Row(
                        modifier = Modifier.align(Alignment.Center),
                        horizontalArrangement = Arrangement.spacedBy(32.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        if (isLive) {
                            LargeRoundControl(Icons.Rounded.SkipPrevious, tr("Previous Channel")) { zapLive(-1) }
                        } else {
                            LargeRoundControl(Icons.Rounded.Replay10, tr("Back {1} seconds", skipStepSeconds)) {
                                exoPlayer.seekTo((exoPlayer.currentPosition - skipStepMs).coerceAtLeast(0L))
                            }
                        }

                        LargeRoundControl(
                            icon = if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                            description = tr("Play / Pause"),
                            primary = true,
                            sizeDp = 78
                        ) {
                            if (exoPlayer.isPlaying) exoPlayer.pause() else exoPlayer.play()
                        }

                        if (isLive) {
                            LargeRoundControl(Icons.Rounded.SkipNext, tr("Next Channel")) { zapLive(1) }
                        } else {
                            LargeRoundControl(Icons.Rounded.Forward10, tr("Forward {1} seconds", skipStepSeconds)) {
                                exoPlayer.seekTo(exoPlayer.currentPosition + skipStepMs)
                            }
                        }
                    }
                }

                // Player Gear: Speed (VOD), Sleep Timer, Aspect Ratio, Quality, Fix Playback.
                if (showOptions) {
                    PlayerOptionsOverlay(
                        isLive = isLive,
                        compact = compactWidth,
                        page = optionsPage,
                        onPageChange = { optionsPage = it },
                        playbackSpeed = playbackSpeed,
                        onSpeedChange = { speed ->
                            playbackSpeed = speed
                            exoPlayer.setPlaybackSpeed(speed)
                        },
                        sleepChoice = sleepChoice,
                        sleepRemainingSec = sleepRemainingSec,
                        onSleepChange = { choice ->
                            sleepChoice = choice
                            sleepEndElapsedMs = if (choice > 0) SystemClock.elapsedRealtime() + choice * 60_000L else 0L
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
                        onRestartStream = {
                            restartLiveStream()
                            showOptions = false
                        },
                        diagnosticsEnabled = showDiagnostics,
                        onDiagnosticsToggle = {
                            showDiagnostics = !showDiagnostics
                            diagnosticLines = if (showDiagnostics) streamDiagnostics(exoPlayer) else emptyList()
                        },
                        modifier = Modifier.align(Alignment.Center)
                    )
                }

                // Separate Audio & Subtitles (CC) panel
                if (showCcPanel) {
                    AudioSubtitlesPanel(
                        tracks = currentTracks,
                        trackSelector = trackSelector,
                        search = if (isLive) null else ({ viewModel.searchSubtitles(request) }),
                        downloaded = downloadedSubtitle,
                        onDownload = { result -> viewModel.downloadSubtitle(result)?.also(::showDownloadedSubtitle) != null },
                        onDelay = { change ->
                            downloadedSubtitle?.let { current -> showDownloadedSubtitle(viewModel.withSubtitleDelay(current, current.delayMs + change)) }
                        },
                        compact = compactWidth,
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
                                text = if (isLive) "${tr("Channels")} (${drawerItems.size})" else "${tr("Episodes")} (${drawerItems.size})",
                                icon = Icons.AutoMirrored.Rounded.QueueMusic,
                                active = showDrawer,
                                onClick = { showDrawer = !showDrawer; showOptions = false; showCcPanel = false }
                            )
                        } else {
                            Spacer(Modifier.width(1.dp))
                        }

                        CarSecondaryButton(
                            text = if (compactWidth) "CC" else tr("Audio & Subtitles"),
                            icon = Icons.Rounded.ClosedCaption,
                            active = showCcPanel,
                            onClick = { showCcPanel = !showCcPanel; showOptions = false; showDrawer = false }
                        )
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
    icon: ImageVector,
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

@Composable
private fun HudIconButton(
    icon: ImageVector,
    description: String,
    active: Boolean = false,
    onClick: () -> Unit
) {
    val palette = LocalOzPalette.current
    IconButton(
        onClick = onClick,
        modifier = Modifier
            .size(46.dp)
            .clip(CircleShape)
            .background(if (active) palette.accentContainer else Color(0x88101624))
    ) {
        Icon(icon, contentDescription = description, tint = if (active) palette.accent else Color.White)
    }
}

private const val DOWNLOADED_SUBTITLE = "OpenSubtitles"

private enum class PlayerOptionsPage { MAIN, FIX_PLAYBACK }

private const val SLEEP_OFF = 0
private const val SLEEP_END_OF_EPISODE = -1
private val SLEEP_MINUTES = listOf(15, 30, 45, 60, 90)
private val SPEED_OPTIONS = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

private fun speedLabel(speed: Float): String =
    "${if (speed % 1f == 0f) speed.toInt().toString() else speed.toString()}×"

private data class SelectableTrackOption(
    val group: Tracks.Group,
    val trackIndex: Int,
    val label: String,
    val isSelected: Boolean
)

private fun trackOptions(tracks: Tracks, type: Int, fallback: String): List<SelectableTrackOption> =
    tracks.groups
        .filter { it.type == type }
        .flatMap { group ->
            (0 until group.length).map { trackIdx ->
                val format = group.getTrackFormat(trackIdx)
                val label = listOfNotNull(format.label, format.language?.uppercase())
                    .distinct()
                    .joinToString(" · ")
                    .ifBlank { "$fallback ${trackIdx + 1}" }
                SelectableTrackOption(
                    group = group,
                    trackIndex = trackIdx,
                    label = label,
                    isSelected = group.isTrackSelected(trackIdx)
                )
            }
        }

private fun formatBitrate(bitsPerSecond: Int): String =
    if (bitsPerSecond <= 0) "" else "%.1f Mbps".format(Locale.US, bitsPerSecond / 1_000_000.0)

@OptIn(UnstableApi::class)
private fun streamDiagnostics(player: ExoPlayer): List<String> {
    fun describe(format: Format?, withResolution: Boolean): String {
        if (format == null) return "off"
        val codec = (format.codecs ?: format.sampleMimeType?.substringAfter('/'))?.uppercase().orEmpty()
        val resolution = if (withResolution && format.width > 0 && format.height > 0) "${format.width}×${format.height}" else ""
        val bitrate = formatBitrate(if (format.bitrate != Format.NO_VALUE) format.bitrate else format.peakBitrate)
        return listOf(codec, resolution, bitrate).filter { it.isNotBlank() }.joinToString(" · ").ifBlank { "n/a" }
    }
    return listOf(
        "Video  ${describe(player.videoFormat, withResolution = true)}",
        "Audio  ${describe(player.audioFormat, withResolution = false)}",
        "Buffer  %.1fs".format(Locale.US, player.totalBufferedDuration / 1000.0)
    )
}

// Width-adaptive, vertically scrollable container shared by the Player Gear and CC panels.
@Composable
private fun PlayerPanel(
    title: String,
    compact: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit
) {
    val palette = LocalOzPalette.current
    val maxPanelHeight = (LocalConfiguration.current.screenHeightDp * 0.68f).dp
    Surface(
        modifier = modifier
            .then(
                if (compact) Modifier.fillMaxWidth(0.96f)
                else Modifier.fillMaxWidth(0.62f).widthIn(max = 560.dp)
            )
            .heightIn(max = maxPanelHeight)
            .pointerInput(Unit) { detectTapGestures { } },
        shape = RoundedCornerShape(22.dp),
        color = Color(0xEE101624),
        border = BorderStroke(1.dp, palette.border)
    ) {
        Column(
            modifier = Modifier
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text(title, style = MaterialTheme.typography.titleLarge, color = palette.accent)
            content()
        }
    }
}

@kotlin.OptIn(ExperimentalLayoutApi::class)
@Composable
private fun OptionSection(
    icon: ImageVector,
    title: String,
    detail: String? = null,
    content: @Composable () -> Unit
) {
    val palette = LocalOzPalette.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, contentDescription = null, tint = palette.textSecondary, modifier = Modifier.size(20.dp))
            Text(title, style = MaterialTheme.typography.titleMedium, color = palette.textPrimary)
            if (detail != null) {
                Text(detail, style = MaterialTheme.typography.bodyMedium, color = palette.accent)
            }
        }
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            content()
        }
    }
}

@Composable
private fun PlayerOptionsOverlay(
    isLive: Boolean,
    compact: Boolean,
    page: PlayerOptionsPage,
    onPageChange: (PlayerOptionsPage) -> Unit,
    playbackSpeed: Float,
    onSpeedChange: (Float) -> Unit,
    sleepChoice: Int,
    sleepRemainingSec: Long,
    onSleepChange: (Int) -> Unit,
    resizeMode: Int,
    onResizeModeChange: (Int) -> Unit,
    lowDataEnabled: Boolean,
    onLowDataToggle: () -> Unit,
    onRestartStream: () -> Unit,
    diagnosticsEnabled: Boolean,
    onDiagnosticsToggle: () -> Unit,
    modifier: Modifier = Modifier
) {
    val firstFocus = remember { FocusRequester() }
    LaunchedEffect(page) { runCatching { firstFocus.requestFocus() } }

    PlayerPanel(
        title = if (page == PlayerOptionsPage.MAIN) tr("Player Options") else tr("Fix Playback"),
        compact = compact,
        modifier = modifier
    ) {
        if (page == PlayerOptionsPage.MAIN) {
            if (!isLive) {
                OptionSection(Icons.Rounded.Speed, tr("Playback Speed")) {
                    SPEED_OPTIONS.forEachIndexed { idx, speed ->
                        CarChip(
                            label = speedLabel(speed),
                            selected = playbackSpeed == speed,
                            onClick = { onSpeedChange(speed) },
                            modifier = if (idx == 0) Modifier.focusRequester(firstFocus) else Modifier
                        )
                    }
                }
            }

            val sleepDetail = when {
                sleepChoice == SLEEP_END_OF_EPISODE -> tr("End of episode")
                sleepChoice > 0 && sleepRemainingSec > 0L -> tr("{1} left", formatDurationSeconds(sleepRemainingSec))
                else -> null
            }
            OptionSection(Icons.Rounded.Bedtime, tr("Sleep Timer"), sleepDetail) {
                CarChip(
                    label = tr("Off"),
                    selected = sleepChoice == SLEEP_OFF,
                    onClick = { onSleepChange(SLEEP_OFF) },
                    modifier = if (isLive) Modifier.focusRequester(firstFocus) else Modifier
                )
                SLEEP_MINUTES.forEach { minutes ->
                    CarChip(
                        label = "${minutes}m",
                        selected = sleepChoice == minutes,
                        onClick = { onSleepChange(minutes) }
                    )
                }
                if (!isLive) {
                    CarChip(
                        label = tr("End of Episode"),
                        selected = sleepChoice == SLEEP_END_OF_EPISODE,
                        onClick = { onSleepChange(SLEEP_END_OF_EPISODE) }
                    )
                }
            }

            OptionSection(Icons.Rounded.AspectRatio, tr("Aspect Ratio")) {
                CarChip(tr("Auto / Fit"), resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FIT, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_FIT) })
                CarChip(tr("Fill / Crop"), resizeMode == AspectRatioFrameLayout.RESIZE_MODE_ZOOM, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_ZOOM) })
                CarChip(tr("Stretch"), resizeMode == AspectRatioFrameLayout.RESIZE_MODE_FILL, { onResizeModeChange(AspectRatioFrameLayout.RESIZE_MODE_FILL) })
            }

            OptionSection(Icons.Rounded.HighQuality, tr("Quality")) {
                CarChip(tr("Full Quality"), !lowDataEnabled, { if (lowDataEnabled) onLowDataToggle() })
                CarChip(tr("Low Data"), lowDataEnabled, { if (!lowDataEnabled) onLowDataToggle() })
            }

            CarSecondaryButton(
                text = tr("Fix Playback ›"),
                icon = Icons.Rounded.Build,
                onClick = { onPageChange(PlayerOptionsPage.FIX_PLAYBACK) },
                modifier = Modifier.fillMaxWidth()
            )
        } else {
            CarChip(
                label = tr("‹ Back"),
                selected = false,
                onClick = { onPageChange(PlayerOptionsPage.MAIN) },
                modifier = Modifier.focusRequester(firstFocus)
            )
            if (isLive) {
                OptionSection(Icons.Rounded.Refresh, tr("Restart Stream"), tr("Reconnects at the live edge")) {
                    CarChip(tr("Restart Stream"), false, onRestartStream)
                }
            }
            OptionSection(Icons.Rounded.Build, tr("Stream Diagnostics"), if (diagnosticsEnabled) tr("On") else tr("Off")) {
                CarChip(tr("On"), diagnosticsEnabled, { if (!diagnosticsEnabled) onDiagnosticsToggle() })
                CarChip(tr("Off"), !diagnosticsEnabled, { if (diagnosticsEnabled) onDiagnosticsToggle() })
            }
        }
    }
}

@Composable
private fun AudioSubtitlesPanel(
    tracks: Tracks,
    trackSelector: DefaultTrackSelector,
    search: (suspend () -> List<SubtitleResult>?)?,
    downloaded: DownloadedSubtitle?,
    onDownload: suspend (SubtitleResult) -> Boolean,
    onDelay: suspend (Long) -> Unit,
    compact: Boolean,
    modifier: Modifier = Modifier
) {
    val palette = LocalOzPalette.current
    val scope = rememberCoroutineScope()
    var results by remember { mutableStateOf<List<SubtitleResult>?>(null) }
    var isBusy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    fun run(work: suspend () -> Unit) {
        if (isBusy) return
        scope.launch {
            isBusy = true
            message = null
            try { work() } finally { isBusy = false }
        }
    }
    val audioLabel = tr("Audio")
    val audioOptions = remember(tracks, audioLabel) { trackOptions(tracks, C.TRACK_TYPE_AUDIO, audioLabel) }
    val subtitleOptions = remember(tracks) { trackOptions(tracks, C.TRACK_TYPE_TEXT, "CC") }
    val firstFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { firstFocus.requestFocus() } }

    PlayerPanel(title = tr("Audio & Subtitles"), compact = compact, modifier = modifier) {
        OptionSection(Icons.Rounded.Headphones, tr("Audio")) {
            if (audioOptions.isEmpty()) {
                Text(tr("No alternate audio tracks"), style = MaterialTheme.typography.bodyMedium, color = palette.textSecondary)
            }
            audioOptions.forEachIndexed { idx, opt ->
                CarChip(
                    label = opt.label,
                    selected = opt.isSelected,
                    onClick = {
                        trackSelector.parameters = trackSelector.buildUponParameters()
                            .setOverrideForType(TrackSelectionOverride(opt.group.mediaTrackGroup, opt.trackIndex))
                            .build()
                    },
                    modifier = if (idx == 0) Modifier.focusRequester(firstFocus) else Modifier
                )
            }
        }

        OptionSection(Icons.Rounded.ClosedCaption, tr("Subtitles")) {
            CarChip(
                label = tr("Off"),
                selected = subtitleOptions.none { it.isSelected },
                onClick = {
                    trackSelector.parameters = trackSelector.buildUponParameters()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                        .build()
                },
                modifier = if (audioOptions.isEmpty()) Modifier.focusRequester(firstFocus) else Modifier
            )
            subtitleOptions.forEach { opt ->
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

        if (search != null) {
            OptionSection(Icons.Rounded.Search, tr("Download Subtitles"), "OpenSubtitles") {
                results?.forEach { result ->
                    CarChip(label = listOf(result.language, result.title.take(48)).filter { it.isNotBlank() }.joinToString(" · "), selected = false, onClick = {
                        run { message = if (onDownload(result)) null else /* l10n */ "Could not download these subtitles. Try another." }
                    })
                }
                if (results == null) CarChip(label = tr("Search"), selected = false, onClick = {
                    run {
                        val found = search()
                        results = found?.ifEmpty { null }
                        message = if (found == null) /* l10n */ "Subtitle search is unavailable right now." else if (found.isEmpty()) /* l10n */ "No subtitles found." else null
                    }
                })
                if (isBusy) CircularProgressIndicator(modifier = Modifier.size(24.dp), color = palette.accent)
                message?.let { Text(tr(it), style = MaterialTheme.typography.bodyMedium, color = palette.warning) }
            }
        }
        if (downloaded != null) {
            OptionSection(Icons.Rounded.Timer, tr("Subtitle Timing"), "%+.1fs".format(Locale.US, downloaded.delayMs / 1000.0)) {
                CarChip(label = tr("0.5s Earlier"), selected = false, onClick = { run { onDelay(-500L) } })
                CarChip(label = tr("0.5s Later"), selected = false, onClick = { run { onDelay(500L) } })
            }
        }
    }
}
