import AVFoundation
import AVKit
import MediaPlayer
import OSLog
import SwiftUI
import UIKit
import VLCKit

final class IOSWatchOrientationDelegate: NSObject, UIApplicationDelegate {
    private static var active: [ObjectIdentifier: (session: UUID, mask: UIInterfaceOrientationMask)] = [:]

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if let scene = window?.windowScene, let allowed = Self.active[ObjectIdentifier(scene)] {
            return allowed.mask
        }
        return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    @discardableResult
    static func set(_ mask: UIInterfaceOrientationMask?, for scene: UIWindowScene, session: UUID) -> Bool {
        let key = ObjectIdentifier(scene)
        if let mask {
            guard active[key]?.session != session || active[key]?.mask != mask else { return true }
            active[key] = (session, mask)
        } else {
            guard active[key]?.session == session else { return false }
            active.removeValue(forKey: key)
        }
        for window in scene.windows where window.isKeyWindow {
            var controller = window.rootViewController
            while let presented = controller {
                presented.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = presented.presentedViewController
            }
        }
        return true
    }
}

private struct IOSAirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemCyan
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private final class IOSVLCPiPMediaController: NSObject, VLCPictureInPictureMediaControlling {
    weak var player: VLCMediaPlayer?

    func play() {
        player?.play()
    }

    func pause() {
        player?.pause()
    }

    func seek(by offset: Int64, completion: @escaping () -> Void) {
        if let player {
            let target = max(0, Int64(player.time.intValue) + offset)
            player.time = VLCTime(int: Int32(clamping: target))
        }
        completion()
    }

    func mediaLength() -> Int64 {
        guard let length = player?.media?.length.intValue, length > 0 else { return 0 }
        return Int64(length)
    }

    func mediaTime() -> Int64 {
        guard let time = player?.time.intValue, time > 0 else { return 0 }
        return Int64(time)
    }

    func isMediaSeekable() -> Bool {
        player?.isSeekable ?? false
    }

    func isMediaPlaying() -> Bool {
        player?.isPlaying ?? false
    }
}

private final class IOSVLCPiPDrawableProxy: NSObject, VLCDrawable, VLCPictureInPictureDrawable {
    weak var containerView: UIView?
    let controller = IOSVLCPiPMediaController()
    var onPiPReady: ((any VLCPictureInPictureWindowControlling)?) -> Void = { _ in }

    func addSubview(_ view: UIView) {
        guard let containerView else { return }
        view.frame = containerView.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        containerView.addSubview(view)
    }

    func bounds() -> CGRect {
        containerView?.bounds ?? .zero
    }

    func mediaController() -> (any VLCPictureInPictureMediaControlling)? {
        controller
    }

    func pictureInPictureReady() -> (((any VLCPictureInPictureWindowControlling)?) -> Void)? {
        { [weak self] pipController in
            DispatchQueue.main.async {
                self?.onPiPReady(pipController)
            }
        }
    }
}

private struct IOSVLCPlayerSurface: UIViewRepresentable {
    let player: VLCMediaPlayer
    let onGeometryReady: (OzVLCAutoLayoutView) -> Void
    let onPiPReady: ((any VLCPictureInPictureWindowControlling)?) -> Void

    final class Coordinator {
        let proxy = IOSVLCPiPDrawableProxy()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> OzVLCAutoLayoutView {
        let view = OzVLCAutoLayoutView()
        view.onVideoSubviewAttachedOrResized = { [weak view] in
            if let view {
                onGeometryReady(view)
            }
        }
        let proxy = context.coordinator.proxy
        proxy.containerView = view
        proxy.controller.player = player
        proxy.onPiPReady = onPiPReady
        player.drawable = proxy
        DispatchQueue.main.async {
            onGeometryReady(view)
        }
        return view
    }

    func updateUIView(_ uiView: OzVLCAutoLayoutView, context: Context) {
        uiView.onVideoSubviewAttachedOrResized = { [weak uiView] in
            if let uiView {
                onGeometryReady(uiView)
            }
        }
        let proxy = context.coordinator.proxy
        proxy.containerView = uiView
        proxy.controller.player = player
        proxy.onPiPReady = onPiPReady
    }
}

struct IOSPlaybackSession: Identifiable {
    let id = UUID()
    let section: LibrarySection
    let item: StreamItem
    let parentSeries: StreamItem?
    let seasonNumber: String?
    let queue: [StreamItem]
    let startSecondsOverride: Double?
    let originProviderScopeKey: String
}

struct IOSPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let session: IOSPlaybackSession
    let store: IPTVStore
    let userStore: UserLibraryStore
    let downloadManager: DownloadManager
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let isLowDataActive: Bool
    let urlProvider: (StreamItem) -> URL?

    private let youtubeRed = Color(red: 1.0, green: 0.04, blue: 0.04)
    private let logger = Logger(subsystem: "com.sakromera.ozotv", category: "iOSPlayer")

    @State private var player = VLCMediaPlayer()
    @State private var currentItem: StreamItem
    @State private var watchLayout = IOSWatchLayout.inline
    @State private var detailsPull = IOSWatchLayout.DetailsPull()
    @State private var playerScene: UIWindowScene?
    @State private var initialOrientation: UIInterfaceOrientation?
    @State private var showHUD = true
    @State private var hudHideTask: Task<Void, Never>?
    @State private var pollTask: Task<Void, Never>?
    @State private var isPlaying = false
    @State private var isLoadingStream = true
    @State private var currentSeconds: Double = 0
    @State private var durationSeconds: Double = 0
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var pendingSeekTarget: Double?
    @State private var seekCommitTask: Task<Void, Never>?
    @State private var seekInFlightTarget: Double?
    @State private var seekGraceUntil: ContinuousClock.Instant?
    @State private var skipRippleSide = 0 // -1 left, +1 right
    @State private var skipRippleSeconds = 0
    @State private var skipFeedbackTask: Task<Void, Never>?
    @State private var isHolding2x = false
    @State private var hold2xTask: Task<Void, Never>?
    @State private var liveEdge = LiveEdgeTracker()

    @State private var pipController: (any VLCPictureInPictureWindowControlling)?
    @State private var isPiPActive = false
    @State private var pipStartTask: Task<Void, Never>?
    @State private var suppressLatePiPStart = false
    @State private var pipUnavailable = false
    @State private var pipReturnLayout = IOSWatchLayout.inline
    @State private var pipNextItem: StreamItem?

    @State private var aspectMode: String
    @State private var playbackSpeed: Double
    @State private var audioDelayMs: Int
    @State private var subtitleDelayMs: Int = 0
    @State private var forceFullQuality = false
    @State private var isPlayingLocalFile = false
    @State private var activeLowDataQualityLabel: String?
    @State private var sleepTimerRemainingSeconds: Int?
    @State private var reconnectAttempt = 0
    @State private var reconnectTask: Task<Void, Never>?
    @State private var reconnectFailed = false
    @State private var reconnectMessage: String?

    @State private var audioTrackNames: [String] = []
    @State private var selectedAudioIndex: Int?
    @State private var subtitleTrackNames: [String] = []
    @State private var selectedSubtitleIndex: Int?
    @State private var appliedInitialTrackPrefs = false
    @State private var appliedResumeSeek = false
    @State private var lastProgressSaveAt = Date.distantPast
    @State private var hasEndedCurrent = false

    @State private var detectedChapters: [MediaChapter] = []
    @State private var chapterCheckAttempts = 0
    @State private var isShelfExpanded = false
    @State private var showTracksSheet = false
    @State private var showOptionsSheet = false
    @State private var showInfoSheet = false
    @State private var showChaptersSheet = false
    @State private var showExternalSubtitlesSheet = false
    @State private var showSendToTVSheet = false
    @State private var showDiagnosticsHUD = false
    @State private var audioBoostPercent: Int = 100
    @State private var deinterlaceMode: String = "auto"
    @State private var forceSoftwareDecoder: Bool = false
    @State private var activeVariantItem: StreamItem?
    @State private var siblingVariants: [StreamVariant] = []
    @State private var failedVariantIDs: Set<String> = []
    @State private var isScreenLocked = false
    @State private var showUnlockButton = false
    @State private var unlockHideTask: Task<Void, Never>?
    @State private var liveEPG: [EPGProgram] = []
    @State private var catchUpStartOverURL: URL?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var isLoadingInfo = false
    @State private var iosDrawableView: OzVLCAutoLayoutView?
    @State private var didSyncIOSVideoGeometry = false
    @State private var lastObservedIOSVideoSize: CGSize = .zero

    init(
        session: IOSPlaybackSession,
        store: IPTVStore,
        userStore: UserLibraryStore,
        downloadManager: DownloadManager,
        credentials: ProviderCredentials,
        appSettings: AppSettings,
        isLowDataActive: Bool = false,
        urlProvider: @escaping (StreamItem) -> URL?
    ) {
        self.session = session
        self.store = store
        self.userStore = userStore
        self.downloadManager = downloadManager
        self.credentials = credentials
        self.appSettings = appSettings
        self.isLowDataActive = isLowDataActive
        self.urlProvider = urlProvider
        _currentItem = State(initialValue: session.item)
        _aspectMode = State(initialValue: appSettings.defaultAspectRatio)
        _playbackSpeed = State(initialValue: appSettings.defaultPlaybackSpeed)
        _audioDelayMs = State(initialValue: appSettings.audioDelayMs)
        _sleepTimerRemainingSeconds = State(
            initialValue: appSettings.sleepTimerMinutes > 0 ? appSettings.sleepTimerMinutes * 60 : nil
        )
        _showDiagnosticsHUD = State(initialValue: appSettings.showStreamStats)
        _audioBoostPercent = State(initialValue: appSettings.audioBoostPercent)
        _deinterlaceMode = State(initialValue: appSettings.deinterlaceMode)
        _forceSoftwareDecoder = State(initialValue: !appSettings.hardwareDecoding)
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var isLive: Bool { session.section == .live }
    private var isUsingLowData: Bool { isLowDataActive && !forceFullQuality }
    private var primaryEntity: StreamItem { session.parentSeries ?? currentItem }
    private var historyTitle: StreamItem { store.catalogItem(matching: primaryEntity, in: session.section) ?? primaryEntity }
    private var neighbors: (previous: StreamItem?, next: StreamItem?) {
        PlaybackQueue.neighbors(of: currentItem, in: session.queue)
    }
    private var isFavourite: Bool {
        userStore.isFavourite(primaryEntity, in: session.section)
    }
    private var hasChapters: Bool {
        !isLive && detectedChapters.count > 1
    }
    private var currentChapter: MediaChapter? {
        guard hasChapters else { return nil }
        return ChapterNavigator.currentChapter(in: detectedChapters, at: currentSeconds)
    }
    private var queueTitle: String {
        t(isLive ? "Channels" : (session.section == .series ? "Episodes" : "Movies"))
    }

    var body: some View {
        GeometryReader { rootGeo in
            let isLandscape = rootGeo.size.width > rootGeo.size.height
            let inlineHeight = min(rootGeo.size.width * 9 / 16, rootGeo.size.height * 0.55)
            let fullscreen = watchLayout.isFullscreen && !isPiPActive
            let videoHeight = fullscreen ? rootGeo.size.height : inlineHeight
            ZStack(alignment: .top) {
                videoStage(isLandscape: isLandscape, fullscreen: fullscreen)
                    .frame(width: rootGeo.size.width, height: videoHeight)
                    .clipped()
                    .contentShape(Rectangle())
                    .simultaneousGesture(videoSwipe(height: videoHeight, isLandscape: isLandscape))
                    .allowsHitTesting(!isPiPActive)
                    .accessibilityHidden(isPiPActive)

                if !fullscreen {
                    watchDetails
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                        .padding(.top, isPiPActive ? 0 : inlineHeight)
                }
            }
            .onChange(of: isLandscape) { _, _ in applyWatchOrientation() }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(watchLayout.isFullscreen && (!showHUD || isScreenLocked))
        .persistentSystemOverlays(watchLayout.isFullscreen && (!showHUD || isScreenLocked) ? .hidden : .automatic)
        .onAppear {
            configureAudioSession()
            configureRemoteCommands()
            loadAndPlay(currentItem, initialStartOverride: session.startSecondsOverride)
            startPolling()
        }
        .onDisappear {
            pipStartTask?.cancel()
            pipController?.stateChangeEventHandler = nil
            if isPiPActive || pipStartTask != nil { pipController?.stopPictureInPicture() }
            if let initialOrientation, let scene = playerScene,
               IOSWatchOrientationDelegate.set(nil, for: scene, session: session.id) {
                requestOrientation(initialOrientation.isLandscape ? .landscape : .portrait, in: scene)
            }
            hold2xTask?.cancel()
            unlockHideTask?.cancel()
            reconnectTask?.cancel()
            if isHolding2x {
                isHolding2x = false
                player.rate = Float(playbackSpeed)
            }
            saveProgress(force: true)
            scrobbleTrakt(action: .stop)
            pollTask?.cancel()
            seekCommitTask?.cancel()
            hudHideTask?.cancel()
            skipFeedbackTask?.cancel()
            clearRemoteCommands()
            player.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { applyWatchOrientation() }
        }
        .onChange(of: isPlaying) { _, playing in
            if playing {
                scheduleHUDHide()
            } else {
                hudHideTask?.cancel()
                if !isScreenLocked { showHUD = true }
            }
        }
        .sheet(isPresented: $showTracksSheet) { tracksSheet }
        .sheet(isPresented: $showOptionsSheet) { optionsSheet }
        .sheet(isPresented: $showInfoSheet) { infoSheet }
        .sheet(isPresented: $showChaptersSheet) { chaptersSheet }
        .sheet(isPresented: $showExternalSubtitlesSheet) { externalSubtitlesSheet }
        .sheet(isPresented: $showSendToTVSheet) { sendToTVSheet }
        .task(id: currentItem.id) {
            let resolved = await store.resolveStackedVariants(for: currentItem, in: session.section)
            if !Task.isCancelled {
                siblingVariants = resolved
            }
        }
        .task(id: primaryEntity.id) { await loadInfo() }
        .onChange(of: showTracksSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: showOptionsSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: showInfoSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: showChaptersSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: showExternalSubtitlesSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: showSendToTVSheet) { _, isOpen in if !isOpen { scheduleHUDHide() } else { hudHideTask?.cancel() } }
        .onChange(of: downloadManager.downloads.count) { _, _ in
            guard !isLive, !isPlayingLocalFile else { return }
            if downloadManager.localMediaURL(section: session.section, itemID: currentItem.id) != nil {
                // Seamlessly switch from online stream to the completed local download at exact current timestamp
                loadAndPlay(currentItem, initialStartOverride: currentSeconds, silentReconnect: true)
            }
        }
    }

    // Keep the same drawable in the hierarchy for inline, fullscreen, and native PiP.
    private func videoStage(isLandscape: Bool, fullscreen: Bool) -> some View {
        ZStack {
            IOSVLCPlayerSurface(
                player: player,
                onGeometryReady: { container in
                    iosDrawableView = container
                    if playerScene == nil, let scene = container.window?.windowScene {
                        playerScene = scene
                        initialOrientation = scene.effectiveGeometry.interfaceOrientation
                        applyWatchOrientation()
                    }
                    if player.hasVideoOut {
                        OzVLCPlayerConfig.syncVideoOutputGeometry(
                            player: player,
                            aspectRatio: aspectMode,
                            drawableView: container
                        )
                    }
                },
                onPiPReady: installPiPController
            )
            .background(.black)

            if isScreenLocked {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        revealUnlockButton()
                    }
            } else {
                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            guard !isLive else { return }
                            seek(by: -Double(appSettings.skipStepSeconds))
                        }
                        .onTapGesture(count: 1) { toggleHUD() }
                        .onLongPressGesture(
                            minimumDuration: 0.35,
                            pressing: { pressing in
                                handleHold2x(pressing: pressing)
                            }, perform: {})

                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            guard !isLive else { return }
                            seek(by: Double(appSettings.skipStepSeconds))
                        }
                        .onTapGesture(count: 1) { toggleHUD() }
                        .onLongPressGesture(
                            minimumDuration: 0.35,
                            pressing: { pressing in
                                handleHold2x(pressing: pressing)
                            }, perform: {})
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.layoutDirection, .leftToRight)
            }

            // YouTube double-tap ripple arc indicator
            if skipRippleSide != 0 && !isScreenLocked {
                youtubeSkipRipple(side: skipRippleSide, seconds: skipRippleSeconds)
                    .environment(\.layoutDirection, .leftToRight)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // YouTube press-and-hold 2x speed pill
            if isHolding2x && !isScreenLocked {
                VStack {
                    HStack(spacing: 6) {
                        Text("2×")
                            .font(.subheadline.weight(.heavy).monospacedDigit())
                        Image(systemName: "forward.fill")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(.top, 12)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if let reconnectMessage {
                VStack(spacing: 12) {
                    if !reconnectFailed {
                        ProgressView().tint(.white)
                    }
                    Text(reconnectMessage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    if reconnectFailed {
                        Button {
                            reconnectTask?.cancel()
                            reconnectTask = nil
                            reconnectAttempt = 0
                            reconnectFailed = false
                            self.reconnectMessage = nil
                            loadAndPlay(currentItem, initialStartOverride: isLive ? nil : currentSeconds)
                        } label: {
                            Label(t("Retry"), systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if isLoadingStream && !isPlaying {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
            }

            if isScreenLocked && showUnlockButton {
                VStack {
                    Spacer()
                    Button {
                        unlockScreen()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                            Text("\(t("Screen Locked")) · \(t("Tap to Unlock"))")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.black.opacity(0.78), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.24), lineWidth: 1))
                    }
                    .padding(.bottom, fullscreen ? 34 : 12)
                }
                .transition(.opacity)
            }

            if showHUD && !isHolding2x && !isScreenLocked {
                hudOverlay(isLandscape: isLandscape, fullscreen: fullscreen)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if showDiagnosticsHUD && fullscreen {
                StreamDiagnosticsOverlay(player: player, hardwareDecoding: !forceSoftwareDecoder)
                    .padding(.top, 52)
                    .padding(.leading, 16)
                    .allowsHitTesting(false)
            }
        }
    }

    private func youtubeSkipRipple(side: Int, seconds: Int) -> some View {
        HStack(spacing: 0) {
            if side > 0 { Spacer(minLength: 0) }
            ZStack {
                Circle()
                    .fill(.white.opacity(0.16))
                    .frame(width: 260, height: 260)
                    .offset(x: side < 0 ? -70 : 70)
                VStack(spacing: 6) {
                    Image(systemName: side < 0 ? "gobackward" : "goforward")
                        .font(.title.weight(.bold))
                    Text("\(seconds)s")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            if side < 0 { Spacer(minLength: 0) }
        }
        .ignoresSafeArea()
    }

    private func videoSwipe(height: CGFloat, isLandscape: Bool) -> some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            guard !isScreenLocked, !isPiPActive, !isScrubbing, !isHolding2x else { return }
            let bottomControlsHeight: CGFloat = if isShelfExpanded {
                isLandscape ? 235 : 253
            } else {
                watchLayout.isFullscreen ? 85 : 44
            }
            guard !showHUD || value.startLocation.y < height - bottomControlsHeight else { return }
            switch watchLayout.videoSwipe(horizontal: value.translation.width, vertical: value.translation.height) {
            case .enterLandscape: setWatchLayout(.landscapeFullscreen)
            case .pictureInPicture: startPictureInPicture()
            case nil: break
            }
        }
    }

    private func hudOverlay(isLandscape: Bool, fullscreen: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.78), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: fullscreen ? 104 : 56)
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [.clear, .black.opacity(isShelfExpanded ? 0.68 : 0.45), .black.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: fullscreen ? (isShelfExpanded ? 230 : 160) : 82)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if fullscreen {
                        playerIcon("chevron.down", "Exit Fullscreen") { setWatchLayout(.inline) }
                        Text(currentItem.name)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                    playerIcon("pip.enter", "Picture in Picture", action: startPictureInPicture)
                        .disabled(pipStartTask != nil)
                    playerIcon(selectedSubtitleIndex != nil ? "captions.bubble.fill" : "captions.bubble", "Audio & Subtitles") {
                        refreshTracks()
                        showTracksSheet = true
                    }
                    playerIcon("gearshape", "Player Options") {
                        showOptionsSheet = true
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)

                Spacer(minLength: 0)
                if !isShelfExpanded {
                    let transportSize: CGFloat = fullscreen ? 66 : 52
                    HStack(spacing: 18) {
                        if let previous = neighbors.previous {
                            playerIcon("backward.end.fill", "Previous") { switchItem(previous) }
                                .background(.black.opacity(0.42), in: Circle())
                        } else {
                            Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
                        }
                        Button(action: togglePlayPause) {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: fullscreen ? 32 : 24, weight: .bold))
                                .frame(width: transportSize, height: transportSize)
                                .background(.black.opacity(0.52), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t(isPlaying ? "Pause" : "Play"))
                        if let next = neighbors.next {
                            playerIcon("forward.end.fill", "Next") { switchItem(next) }
                                .background(.black.opacity(0.42), in: Circle())
                        } else {
                            Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .foregroundStyle(.white)
                }

                Spacer(minLength: 0)

                VStack(spacing: 0) {
                    HStack(alignment: .center) {
                        if isLive {
                            HStack(spacing: 8) {
                                Button {
                                    catchUpStartOverURL = nil
                                    loadAndPlay(currentItem, initialStartOverride: nil)
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill((catchUpStartOverURL == nil && liveEdge.lagSeconds < 4) ? youtubeRed : Color.orange)
                                            .frame(width: 8, height: 8)
                                        Text(catchUpStartOverURL != nil ? "Back to Live" : (liveEdge.lagSeconds < 4 ? t("LIVE") : t("Go Live")))
                                            .font(.caption.weight(.bold))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(.black.opacity(0.50), in: Capsule())
                                }
                                .foregroundStyle(.white)

                                if catchUpStartOverURL == nil,
                                   let cur = EPGNowNext.resolve(from: liveEPG).current,
                                   Date.now.timeIntervalSince(cur.start) >= 120,
                                   CatchUpURLBuilder.isEligible(cur, for: currentItem),
                                   let cuURL = CatchUpURLBuilder.buildURL(for: currentItem, program: cur, credentials: credentials) {
                                    Button {
                                        catchUpStartOverURL = cuURL
                                        loadAndPlay(currentItem, initialStartOverride: nil)
                                    } label: {
                                        Label("Start Over", systemImage: "arrow.counterclockwise")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(.white.opacity(0.18), in: Capsule())
                                    }
                                    .foregroundStyle(.white)
                                }
                            }
                        } else {
                            HStack(spacing: 4) {
                                Text(PlaybackClock.format(isScrubbing ? scrubValue : currentSeconds))
                                    .foregroundStyle(.white)
                                Text("/")
                                    .foregroundStyle(.white.opacity(0.45))
                                Text(PlaybackClock.format(durationSeconds))
                                    .foregroundStyle(.white.opacity(0.72))
                                if let chapterName = currentChapter?.name.trimmingCharacters(in: .whitespacesAndNewlines), !chapterName.isEmpty {
                                    Button {
                                        showChaptersSheet = true
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text("· \(chapterName)")
                                                .lineLimit(1)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .bold))
                                        }
                                        .foregroundStyle(.white.opacity(0.86))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .font(.caption.weight(.semibold).monospacedDigit())
                        }

                        Spacer()

                        if !isLive && abs(playbackSpeed - 1.0) > 0.01 {
                            Text(String(format: "%.2g×", playbackSpeed))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.white.opacity(0.18), in: Capsule())
                        }

                        playerIcon(
                            watchLayout == .landscapeFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                            watchLayout == .landscapeFullscreen ? "Exit Fullscreen" : "Landscape Fullscreen"
                        ) {
                            setWatchLayout(watchLayout == .landscapeFullscreen ? .inline : .landscapeFullscreen)
                        }
                        .foregroundStyle(.white)
                    }

                    if !isLive {
                        youtubeScrubber
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Rectangle()
                            .fill(liveEdge.lagSeconds < 4 ? youtubeRed : Color.orange)
                            .frame(height: 3)
                    }

                    if fullscreen && !isShelfExpanded { playerQuickActions(fullscreen: true) }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, fullscreen && !isShelfExpanded ? 10 : 0)

                if fullscreen && isShelfExpanded {
                    iosBottomQueueShelf(isLandscape: isLandscape)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: isShelfExpanded)
        }
    }

    private func playerIcon(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t(label))
    }

    private func playerQuickActions(fullscreen: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if fullscreen {
                    Button {
                        showInfoSheet = true
                    } label: {
                        Label(t("Description"), systemImage: "text.alignleft")
                            .foregroundStyle(.white)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                }

                Button {
                    userStore.toggleFavourite(
                        primaryEntity, in: session.section,
                        playbackURLProvider: { item, sec in
                            store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                        })
                    scheduleHUDHide()
                } label: {
                    Label(isFavourite ? t("Favourited") : t("Favourite"), systemImage: isFavourite ? "heart.fill" : "heart")
                        .foregroundStyle(isFavourite ? .pink : .white)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.14), in: Capsule())
                }

                if fullscreen && session.queue.count > 1 {
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            isShelfExpanded.toggle()
                        }
                        if isShelfExpanded {
                            hudHideTask?.cancel()
                        } else {
                            scheduleHUDHide()
                        }
                    } label: {
                        Label(queueTitle, systemImage: isShelfExpanded ? "chevron.down" : "list.bullet")
                            .foregroundStyle(isShelfExpanded ? .black : .white)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isShelfExpanded ? Color.white : Color.white.opacity(0.14), in: Capsule())
                    }
                }

                if hasChapters {
                    Button {
                        showChaptersSheet = true
                    } label: {
                        Label(t("Chapters"), systemImage: "bookmark.fill")
                            .foregroundStyle(.white)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                }

                if !isLive {
                    let isDL = isPlayingLocalFile || downloadManager.isDownloaded(section: session.section, itemID: currentItem.id)
                    let dlJob = downloadManager.activeJob(section: session.section, itemID: currentItem.id)
                    Button {
                        if let dlJob {
                            switch dlJob.state {
                            case .downloading, .queued:
                                downloadManager.pauseDownload(id: dlJob.id)
                            case .paused:
                                downloadManager.resumeDownload(id: dlJob.id)
                            case .failed:
                                downloadManager.retryDownload(id: dlJob.id)
                            }
                        } else if !isDL {
                            let remote = store.playbackURL(
                                for: currentItem,
                                section: session.section,
                                server: credentials.server,
                                username: credentials.username,
                                password: credentials.password
                            )
                            downloadManager.enqueueDownload(
                                section: session.section,
                                item: currentItem,
                                parentSeries: session.parentSeries,
                                seasonNumber: session.seasonNumber,
                                url: remote
                            )
                        }
                        scheduleHUDHide()
                    } label: {
                        let labelText: String =
                            if isDL {
                                t("Offline")
                            } else if let dlJob {
                                dlJob.state == .paused ? "\(t("Paused")) \(Int(dlJob.progress * 100))%" : "\(Int(dlJob.progress * 100))%"
                            } else {
                                t("Download")
                            }
                        let iconName: String =
                            if isDL {
                                "checkmark.circle.fill"
                            } else if let dlJob {
                                dlJob.state == .paused ? "play.circle.fill" : "pause.circle.fill"
                            } else {
                                "arrow.down.circle"
                            }
                        Label(labelText, systemImage: iconName)
                            .foregroundStyle(isDL ? .green : (dlJob?.state == .paused ? .orange : (dlJob != nil ? theme.accent : .white)))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                }

                if fullscreen || !isPiPActive {
                    Button {
                        lockScreen()
                    } label: {
                        Image(systemName: "lock.open")
                            .foregroundStyle(.white)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                    .accessibilityLabel(t("Lock Screen"))
                }
            }
            .lineLimit(1)
            .buttonStyle(.plain)
        }
    }

    private func iosBottomQueueShelf(isLandscape: Bool) -> some View {
        let cardWidth: CGFloat = isLandscape ? 144 : 156
        let thumbHeight: CGFloat = isLandscape ? 80 : 88
        let expandedHeight: CGFloat = isLandscape ? 146 : 164

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.22)) {
                    isShelfExpanded = false
                }
                scheduleHUDHide()
            } label: {
                HStack(spacing: 6) {
                    Text(queueTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                    Text("\(session.queue.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.70))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(session.queue.enumerated()), id: \.element.id) { index, item in
                            let isCurrent = item.id == currentItem.id
                            let number = session.section == .series ? (item.episodeNumber ?? (index + 1)) : (index + 1)
                            let label = session.section == .series ? item.episodeTitle(fallbackNumber: number) : item.name

                            Button {
                                selectWatchItem(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    ZStack(alignment: .topLeading) {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color(red: 0.12, green: 0.15, blue: 0.22))

                                        if let artwork = item.artwork {
                                            AsyncImage(url: artwork) { phase in
                                                if case .success(let image) = phase {
                                                    if isLive {
                                                        image.resizable().scaledToFit().padding(10)
                                                    } else {
                                                        image.resizable().scaledToFill()
                                                    }
                                                } else {
                                                    Image(systemName: isLive ? "tv" : "film")
                                                        .foregroundStyle(.white.opacity(0.32))
                                                }
                                            }
                                            .frame(width: cardWidth, height: thumbHeight)
                                            .clipped()
                                        } else {
                                            Image(systemName: isLive ? "tv" : "film")
                                                .foregroundStyle(.white.opacity(0.32))
                                                .frame(width: cardWidth, height: thumbHeight)
                                        }

                                        HStack(spacing: 4) {
                                            Text(session.section == .series ? String(format: "E%02d", number) : String(format: "%02d", number))
                                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))

                                            if isCurrent {
                                                Text(isLive ? t("LIVE") : t("PLAYING"))
                                                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 2)
                                                    .background(youtubeRed, in: RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                        .padding(6)
                                    }
                                    .frame(width: cardWidth, height: thumbHeight)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(isCurrent ? youtubeRed : Color.white.opacity(0.16), lineWidth: isCurrent ? 2 : 1)
                                    )

                                    Text(label)
                                        .font(.caption2.weight(isCurrent ? .bold : .medium))
                                        .foregroundStyle(.white.opacity(isCurrent ? 1.0 : 0.84))
                                        .lineLimit(1)
                                        .frame(width: cardWidth, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .onAppear {
                    proxy.scrollTo(currentItem.id, anchor: .center)
                }
                .onChange(of: isShelfExpanded) { _, expanded in
                    if expanded {
                        proxy.scrollTo(currentItem.id, anchor: .center)
                    }
                }
                .onChange(of: currentItem.id) { _, newID in
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
        .frame(height: expandedHeight, alignment: .top)
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 16)
                .onEnded { value in
                    if value.translation.height > 18 && isShelfExpanded {
                        withAnimation(.easeOut(duration: 0.20)) { isShelfExpanded = false }
                        scheduleHUDHide()
                    }
                }
        )
    }

    private var watchDetails: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    Text(primaryEntity.name)
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    playerIcon("rectangle.portrait", "Portrait Fullscreen", action: expandPortrait)
                    playerIcon("xmark", "Close") { dismiss() }
                }
                if primaryEntity.id != currentItem.id {
                    Text(currentItem.episodeTitle(fallbackNumber: currentItem.episodeNumber ?? 1))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if isPiPActive {
                    Label(t("Playing in Picture in Picture"), systemImage: "pip")
                        .foregroundStyle(.secondary)
                    Button(t("Return to Video")) { restoreVideo(to: .inline) }
                        .buttonStyle(.bordered)
                } else if pipUnavailable {
                    Label(t("Picture in Picture is unavailable. Video will stay here."), systemImage: "pip")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    if isPlayingLocalFile {
                        Label(t("Offline"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if isUsingLowData {
                        if let quality = activeLowDataQualityLabel {
                            Label(quality, systemImage: "leaf.fill").foregroundStyle(.green)
                        } else if LowDataVariantMatcher.isHighBandwidth(title: currentItem.name) {
                            Label("4K", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    if let remaining = sleepTimerRemainingSeconds {
                        Label("\(max(1, remaining / 60))m", systemImage: "moon.zzz.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.weight(.semibold))

                playerQuickActions(fullscreen: false)

                if showDiagnosticsHUD {
                    StreamDiagnosticsOverlay(player: player, hardwareDecoding: !forceSoftwareDecoder)
                }

                if isLive {
                    let schedule = EPGNowNext.resolve(from: liveEPG)
                    playbackDetails(programs: [schedule.current, schedule.next].compactMap { $0 })
                }
                if session.section == .series || (isLive && session.queue.count > 1) {
                    Text(queueTitle).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(session.queue.indices, id: \.self) { index in
                        let item = session.queue[index]
                        let title = isLive ? item.name : item.episodeTitle(fallbackNumber: item.episodeNumber ?? index + 1)
                        let current = item.id == currentItem.id
                        Button {
                            selectWatchItem(item)
                        } label: {
                            HStack {
                                Text(title)
                                Spacer()
                                if current {
                                    Image(systemName: "play.fill").foregroundStyle(theme.accent)
                                }
                            }
                            .padding(12)
                            .frame(minHeight: 44)
                            .background(.white.opacity(current ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
                if !isLive {
                    Text(t("Description")).font(.headline).accessibilityAddTraits(.isHeader)
                    playbackDetails(programs: [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top <= IOSWatchLayout.DetailsPull.threshold
        } action: { _, pastThreshold in
            if pastThreshold { detailsPull.crossedTopOverscroll() }
        }
        .onScrollPhaseChange { old, phase, context in
            let offset = context.geometry.contentOffset.y + context.geometry.contentInsets.top
            if phase == .interacting {
                detailsPull.begin(at: offset)
            } else if old == .interacting, detailsPull.finish(at: offset), !isScreenLocked {
                expandPortrait()
            }
        }
        .disabled(isScreenLocked)
    }

    private var youtubeScrubber: some View {
        let activeValue = isScrubbing ? scrubValue : currentSeconds
        let fraction = durationSeconds > 0 ? min(max(activeValue / durationSeconds, 0), 1) : 0
        let scrubChapterName = hasChapters
            ? ChapterNavigator.currentChapter(in: detectedChapters, at: activeValue)?.name.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        return GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let thumbX = width * fraction
            let bubbleX = min(max(thumbX, 54), max(width - 54, 54))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.28))
                    .frame(height: isScrubbing ? 6 : 3.5)

                Capsule()
                    .fill(youtubeRed)
                    .frame(width: max(thumbX, 2), height: isScrubbing ? 6 : 3.5)

                if hasChapters && durationSeconds > 0 {
                    ForEach(detectedChapters, id: \.startSeconds) { chapter in
                        if chapter.startSeconds > 0 && chapter.startSeconds < durationSeconds {
                            Rectangle()
                                .fill(.black.opacity(0.8))
                                .frame(width: 2, height: isScrubbing ? 6 : 3.5)
                                .position(x: width * (chapter.startSeconds / durationSeconds), y: geo.size.height / 2)
                        }
                    }
                }

                Circle()
                    .fill(youtubeRed)
                    .frame(width: isScrubbing ? 20 : 14, height: isScrubbing ? 20 : 14)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .position(x: min(max(thumbX, 7), width - 7), y: geo.size.height / 2)

                if isScrubbing && durationSeconds > 0 {
                    VStack(spacing: 1) {
                        Text(PlaybackClock.format(scrubValue))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                        if let scrubChapterName, !scrubChapterName.isEmpty {
                            Text(scrubChapterName)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.80))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .position(x: bubbleX, y: scrubChapterName?.isEmpty == false ? -22 : -16)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard durationSeconds > 0 else { return }
                        if !isScrubbing {
                            isScrubbing = true
                            hudHideTask?.cancel()
                        }
                        let ratio = min(max(value.location.x / width, 0), 1)
                        scrubValue = ratio * durationSeconds
                    }
                    .onEnded { value in
                        guard durationSeconds > 0 else { return }
                        let ratio = min(max(value.location.x / width, 0), 1)
                        let target = ratio * durationSeconds
                        scrubValue = target
                        isScrubbing = false
                        seekCommitTask?.cancel()
                        pendingSeekTarget = nil
                        seekAbsolute(to: target)
                        scheduleHUDHide()
                    }
            )
        }
        .frame(height: 44)
        .disabled(durationSeconds <= 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Playback Position"))
        .accessibilityValue("\(PlaybackClock.format(activeValue)) / \(PlaybackClock.format(durationSeconds))")
        .accessibilityAdjustableAction { direction in
            guard durationSeconds > 0 else { return }
            switch direction {
            case .increment: seek(by: Double(appSettings.skipStepSeconds))
            case .decrement: seek(by: -Double(appSettings.skipStepSeconds))
            @unknown default: break
            }
            scheduleHUDHide()
        }
    }

    // MARK: - Sheets

    private var tracksSheet: some View {
        NavigationStack {
            List {
                Section(t("Audio Track")) {
                    if audioTrackNames.isEmpty {
                        Text(t("Default")).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(audioTrackNames.enumerated()), id: \.offset) { idx, name in
                            Button {
                                let tracks = player.audioTracks
                                if tracks.indices.contains(idx) {
                                    tracks[idx].isSelectedExclusively = true
                                    selectedAudioIndex = idx
                                    if appSettings.rememberTrackLanguages,
                                       let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
                                        var updated = AppSettingsStore.load()
                                        updated.preferredAudioLanguage = code
                                        AppSettingsStore.save(updated)
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(name)
                                    Spacer()
                                    if idx == selectedAudioIndex {
                                        Image(systemName: "checkmark").foregroundStyle(theme.accent)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }

                Section(t("Subtitles")) {
                    Button {
                        player.textTracks.forEach { $0.isSelected = false }
                        selectedSubtitleIndex = nil
                        if appSettings.rememberTrackLanguages {
                            var updated = AppSettingsStore.load()
                            updated.preferredSubtitleLanguage = "off"
                            AppSettingsStore.save(updated)
                        }
                    } label: {
                        HStack {
                            Text(t("Off"))
                            Spacer()
                            if selectedSubtitleIndex == nil {
                                Image(systemName: "checkmark").foregroundStyle(theme.accent)
                            }
                        }
                    }
                    .foregroundStyle(.primary)

                    ForEach(Array(subtitleTrackNames.enumerated()), id: \.offset) { idx, name in
                        Button {
                            let tracks = player.textTracks
                            if tracks.indices.contains(idx) {
                                tracks[idx].isSelectedExclusively = true
                                selectedSubtitleIndex = idx
                                if appSettings.rememberTrackLanguages,
                                   let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
                                    var updated = AppSettingsStore.load()
                                    updated.preferredSubtitleLanguage = code
                                    AppSettingsStore.save(updated)
                                }
                            }
                        } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                if idx == selectedSubtitleIndex {
                                    Image(systemName: "checkmark").foregroundStyle(theme.accent)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }

                    Button {
                        showTracksSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showExternalSubtitlesSheet = true
                        }
                    } label: {
                        Label(t("Search / Load External Subtitles (.srt / .vtt)"), systemImage: "magnifyingglass.circle")
                            .foregroundStyle(theme.accent)
                    }
                }
            }
            .navigationTitle(t("Audio & Subtitles"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showTracksSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var optionsSheet: some View {
        NavigationStack {
            Form {
                Section(t("Sleep Timer")) {
                    ForEach([0, 15, 30, 45, 60, 90], id: \.self) { mins in
                        Button {
                            sleepTimerRemainingSeconds = mins > 0 ? mins * 60 : nil
                        } label: {
                            HStack {
                                Text(mins == 0 ? t("Off") : "\(mins)m")
                                Spacer()
                                if (mins == 0 && sleepTimerRemainingSeconds == nil)
                                    || (mins > 0 && sleepTimerRemainingSeconds != nil && abs((sleepTimerRemainingSeconds ?? 0) - mins * 60) < 60) {
                                    Image(systemName: "checkmark").foregroundStyle(theme.accent)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }

                Section {
                    Stepper(value: $audioDelayMs, in: -2000...2000, step: 50) {
                        HStack {
                            Text(t("Audio Delay"))
                            Spacer()
                            Text("\(audioDelayMs >= 0 ? "+" : "")\(audioDelayMs) ms")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: audioDelayMs) { _, newValue in
                        player.currentAudioPlaybackDelay = newValue * 1000
                    }

                    Stepper(value: $subtitleDelayMs, in: -5000...5000, step: 100) {
                        HStack {
                            Text(t("Subtitle Delay"))
                            Spacer()
                            Text("\(subtitleDelayMs >= 0 ? "+" : "")\(subtitleDelayMs) ms")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: subtitleDelayMs) { _, newValue in
                        player.currentVideoSubTitleDelay = newValue * 1000
                    }

                    Picker(t("Aspect Ratio"), selection: $aspectMode) {
                        Text(t("Auto (Default)")).tag("default")
                        Text("16:9").tag("16:9")
                        Text("Fill / Crop 16:9").tag("crop16:9")
                        Text("4:3").tag("4:3")
                        Text("21:9").tag("21:9")
                    }
                    .onChange(of: aspectMode) { _, newValue in
                        OzVLCPlayerConfig.syncVideoOutputGeometry(
                            player: player,
                            aspectRatio: newValue,
                            drawableView: iosDrawableView
                        )
                    }
                }

                if isLowDataActive {
                    Section(t("Stream Quality")) {
                        Button {
                            forceFullQuality.toggle()
                            showOptionsSheet = false
                            loadAndPlay(
                                currentItem,
                                initialStartOverride: isLive ? nil : currentSeconds,
                                silentReconnect: true
                            )
                        } label: {
                            HStack {
                                Label(
                                    t(forceFullQuality ? "Use Low Data Variant" : "Use Full Quality"),
                                    systemImage: forceFullQuality ? "leaf.fill" : "sparkles.tv"
                                )
                                Spacer()
                                Text(forceFullQuality ? t("Full Quality") : (activeLowDataQualityLabel ?? t("Low Data Mode")))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(forceFullQuality ? theme.accent : .green)
                            }
                        }
                    }
                }

                if !isLive {
                    Section(t("Playback Speed")) {
                        Picker(t("Speed"), selection: $playbackSpeed) {
                            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                Text(rate == 1.0 ? "1× (Normal)" : String(format: "%.2g×", rate)).tag(rate)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: playbackSpeed) { _, newValue in
                            player.rate = Float(newValue)
                        }
                    }
                }

                if siblingVariants.count > 1 {
                    Section(t("Source / Quality")) {
                        let activeID = activeVariantItem?.id ?? currentItem.id
                        ForEach(siblingVariants) { variant in
                            Button {
                                activeVariantItem = variant.item
                                failedVariantIDs = []
                                showOptionsSheet = false
                                loadAndPlay(
                                    currentItem,
                                    initialStartOverride: isLive ? nil : currentSeconds,
                                    silentReconnect: true
                                )
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(variant.qualityLabel).font(.subheadline.weight(.semibold))
                                        Text(variant.item.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if variant.item.id == activeID {
                                        Image(systemName: "checkmark").foregroundStyle(theme.accent)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }

                Section(t("Broadcast & Diagnostics")) {
                    Toggle(t("Stream Diagnostics (Stats for Nerds)"), isOn: $showDiagnosticsHUD)

                    Stepper(value: $audioBoostPercent, in: 100...200, step: 25) {
                        HStack {
                            Text(t("Audio Boost"))
                            Spacer()
                            Text("\(audioBoostPercent)%").foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: audioBoostPercent) { _, newValue in
                        player.audio?.volume = Int32(newValue)
                    }

                    if isLive {
                        Picker(t("Deinterlace"), selection: $deinterlaceMode) {
                            Text(t("Auto")).tag("auto")
                            Text(t("Off")).tag("off")
                            Text(t("On (Yadif 2x)")).tag("on")
                        }
                        .onChange(of: deinterlaceMode) { _, newValue in
                            var runtime = appSettings
                            runtime.deinterlaceMode = newValue
                            OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: runtime, isLive: true)
                        }
                    }

                    Toggle(t("Software Decoder Fallback"), isOn: $forceSoftwareDecoder)
                        .onChange(of: forceSoftwareDecoder) { _, _ in
                            loadAndPlay(
                                currentItem,
                                initialStartOverride: isLive ? nil : currentSeconds,
                                silentReconnect: true
                            )
                        }
                }

                Section {
                    LabeledContent("AirPlay") {
                        IOSAirPlayRoutePicker().frame(width: 44, height: 44)
                    }

                    if isLive, let previous = userStore.previousLiveChannel(in: store.items[.live] ?? []), previous.id != currentItem.id {
                        Button {
                            showOptionsSheet = false
                            selectWatchItem(previous)
                        } label: {
                            Label(t("Last Channel"), systemImage: "arrow.uturn.backward.circle")
                        }
                    }

                    Button {
                        showOptionsSheet = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            showSendToTVSheet = true
                        }
                    } label: {
                        Label(t("Send to Apple TV"), systemImage: "appletv.fill")
                    }

                    Button {
                        showOptionsSheet = false
                        lockScreen()
                    } label: {
                        Label(t("Lock Screen"), systemImage: "lock.fill")
                    }
                }
            }
            .navigationTitle(t("Player Options"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showOptionsSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var infoSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(primaryEntity.name)
                        .font(.title3.bold())
                    playbackDetails(programs: Array(liveEPG.prefix(8)))
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(t("Description"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showInfoSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func playbackDetails(programs: [EPGProgram]) -> some View {
        if isLive {
            if programs.isEmpty {
                Text(t("No program guide available.")).foregroundStyle(.secondary)
            } else {
                ForEach(programs) { program in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(program.title).font(.headline)
                        Text("\(program.start.formatted(date: .omitted, time: .shortened)) – \(program.end.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                        if !program.description.isEmpty {
                            Text(program.description).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } else if isLoadingInfo {
            ProgressView()
        } else if let info = mediaInfo {
            HStack(spacing: 12) {
                if let year = info.releaseYear { Text(year) }
                if let rating = info.rating { Label(rating, systemImage: "star.fill").foregroundStyle(.yellow) }
                if let duration = info.duration { Text(duration) }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let plot = info.plot { Text(plot).font(.body) }
            if let cast = info.cast { Text("\(t("Cast")): \(cast)").font(.footnote).foregroundStyle(.secondary) }
            if let director = info.director { Text("\(t("Director")): \(director)").font(.footnote).foregroundStyle(.secondary) }
        } else {
            Text(t("No additional details available.")).foregroundStyle(.secondary)
        }
    }

    private var chaptersSheet: some View {
        NavigationStack {
            List(Array(detectedChapters.enumerated()), id: \.offset) { index, chapter in
                let isCurrent = currentChapter == chapter
                let name = chapter.name.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    showChaptersSheet = false
                    jumpToChapter(chapter)
                } label: {
                    HStack(spacing: 12) {
                        Text(PlaybackClock.format(chapter.startSeconds))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isCurrent ? youtubeRed : .secondary)
                            .frame(width: 56, alignment: .leading)
                        Text(name.isEmpty ? "\(t("Chapters")) \(index + 1)" : name)
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                            .fontWeight(isCurrent ? .bold : .regular)
                        Spacer()
                        if isCurrent {
                            Image(systemName: "checkmark").foregroundStyle(youtubeRed)
                        }
                    }
                }
            }
            .navigationTitle(t("Chapters"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showChaptersSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Playback Engine

    private func loadAndPlay(_ item: StreamItem, initialStartOverride: Double?, silentReconnect: Bool = false) {
        if !silentReconnect {
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectAttempt = 0
            reconnectFailed = false
            reconnectMessage = nil
            subtitleDelayMs = 0
            if item.id != currentItem.id {
                forceFullQuality = false
                activeVariantItem = nil
                failedVariantIDs = []
            }
        }
        player.stop()
        currentItem = item
        isLoadingStream = true
        isPlaying = false
        if !silentReconnect {
            currentSeconds = 0
            durationSeconds = 0
        }
        hasEndedCurrent = false
        appliedInitialTrackPrefs = false
        appliedResumeSeek = false
        detectedChapters = []
        chapterCheckAttempts = 0
        liveEdge = LiveEdgeTracker()

        let directURL = urlProvider(item)
        let isLocalDownload = directURL?.isFileURL == true
        isPlayingLocalFile = isLocalDownload
        let lowDataMatch = (!isLocalDownload && activeVariantItem == nil && isUsingLowData) ? store.lowDataVariant(for: item, in: session.section) : nil
        let targetPlayable = activeVariantItem ?? lowDataMatch?.item ?? item
        let resolvedURL = catchUpStartOverURL ?? (isLocalDownload ? directURL : (urlProvider(targetPlayable) ?? directURL))
        activeLowDataQualityLabel = (lowDataMatch != nil && urlProvider(targetPlayable) != nil) ? lowDataMatch?.qualityLabel : nil

        guard let url = resolvedURL, let media = VLCMedia(url: url) else {
            isLoadingStream = false
            return
        }
        var effectiveSettings = appSettings
        effectiveSettings.hardwareDecoding = !forceSoftwareDecoder
        effectiveSettings.deinterlaceMode = deinterlaceMode
        effectiveSettings.audioBoostPercent = audioBoostPercent
        OzVLCPlayerConfig.applyMediaOptions(
            to: media,
            settings: effectiveSettings,
            isLive: isLive,
            useLowData: isUsingLowData
        )
        if !isLive && url.pathExtension.lowercased() == "mkv" {
            media.addOption(":demux=avformat")
        }
        let currentTitle = historyTitle
        let resolvedStartSeconds: Double = {
            guard !isLive else { return 0 }
            if let initialStartOverride {
                return initialStartOverride >= 10 ? initialStartOverride : 0
            }
            if let saved = userStore.historyEntry(for: currentTitle.id, in: session.section) {
                let savedPlayableID = session.section == .series ? item.id : currentTitle.id
                let remembered = saved.resumeSeconds(forEpisodeID: savedPlayableID)
                if remembered >= 10 {
                    return remembered
                }
            }
            return 0
        }()
        if !isLive && url.isFileURL && resolvedStartSeconds >= 10 {
            // Only pass `:start-time` for local files; remote HTTP IPTV VOD seeks cleanly after Open() via `startPolling`.
            media.addOption(":start-time=\(Int(resolvedStartSeconds))")
        }
        if !isLive && resolvedStartSeconds >= 10 {
            currentSeconds = resolvedStartSeconds
        }
        let baseCaching = isLive ? appSettings.liveCachingMs : 1500
        let caching = isUsingLowData ? min(baseCaching, isLive ? 1000 : 800) : baseCaching
        media.addOption(":network-caching=\(caching)")
        media.addOption(":live-caching=\(caching)")
        if !isLive && isUsingLowData {
            media.addOption(":file-caching=600")
        }

        seekCommitTask?.cancel()
        pendingSeekTarget = nil
        seekInFlightTarget = resolvedStartSeconds >= 10 ? resolvedStartSeconds : nil
        seekGraceUntil = resolvedStartSeconds >= 10 ? (.now + .seconds(6)) : nil
        appliedResumeSeek = resolvedStartSeconds < 10
        didSyncIOSVideoGeometry = false
        lastObservedIOSVideoSize = .zero
        player.media = media
        player.rate = isLive ? 1.0 : Float(playbackSpeed)
        player.currentAudioPlaybackDelay = audioDelayMs * 1000
        if subtitleDelayMs != 0 {
            player.currentVideoSubTitleDelay = subtitleDelayMs * 1000
        }
        player.play()
        OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: effectiveSettings, isLive: isLive)
        if isLive {
            userStore.recordLiveChannelTune(item.id)
        } else {
            scrobbleTrakt(action: .start)
        }

        userStore.recordPlaybackStart(
            section: session.section,
            item: currentTitle,
            episode: session.section == .series ? item : nil,
            seasonNumber: session.seasonNumber,
            playbackURL: url,
            playbackURLProvider: { target, sec in
                store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
            }
        )

        if isLive {
            liveEPG = []
            Task {
                let programs = await store.fetchFullEPG(for: item, credentials: credentials)
                if currentItem.id == item.id { liveEPG = programs }
            }
        }
        updateNowPlayingInfo()
    }

    private func switchItem(_ next: StreamItem) {
        saveProgress(force: true)
        catchUpStartOverURL = nil
        loadAndPlay(next, initialStartOverride: nil)
        scheduleHUDHide()
    }

    private func togglePlayPause() {
        if player.isPlaying {
            player.pause()
            saveProgress(force: true)
        } else {
            player.play()
        }
        pipController?.invalidatePlaybackState()
        updateNowPlayingInfo()
        scheduleHUDHide()
    }

    private func seek(by deltaSeconds: Double) {
        triggerHaptic(.light)
        let base = pendingSeekTarget ?? seekInFlightTarget ?? currentSeconds
        var target = max(0, base + deltaSeconds)
        if durationSeconds > 4 {
            target = min(target, durationSeconds - 3)
        }
        pendingSeekTarget = target
        currentSeconds = target

        // Coalesce rapid skip taps over 400ms into a single HTTP Range seek so Xtream VOD streams never stall or reset to 0:00
        seekCommitTask?.cancel()
        seekCommitTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if let committed = pendingSeekTarget {
                pendingSeekTarget = nil
                seekAbsolute(to: committed)
            }
        }

        let side = deltaSeconds >= 0 ? 1 : -1
        let step = Int(abs(deltaSeconds))
        withAnimation(.easeOut(duration: 0.15)) {
            if skipRippleSide == side {
                skipRippleSeconds += step
            } else {
                skipRippleSide = side
                skipRippleSeconds = step
            }
        }
        skipFeedbackTask?.cancel()
        skipFeedbackTask = Task {
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                skipRippleSide = 0
                skipRippleSeconds = 0
            }
        }
    }

    private func handleHold2x(pressing: Bool) {
        hold2xTask?.cancel()
        guard !isLive, isPlaying else {
            if isHolding2x {
                isHolding2x = false
                player.rate = Float(playbackSpeed)
            }
            return
        }
        if pressing {
            hold2xTask = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, !isLive, isPlaying else { return }
                triggerHaptic(.medium)
                withAnimation(.easeOut(duration: 0.15)) {
                    isHolding2x = true
                }
                player.rate = 2.0
            }
        } else if isHolding2x {
            triggerHaptic(.light)
            withAnimation(.easeOut(duration: 0.15)) {
                isHolding2x = false
            }
            player.rate = Float(playbackSpeed)
        }
    }

    private func setWatchLayout(_ layout: IOSWatchLayout) {
        if pipStartTask != nil {
            pipStartTask?.cancel()
            pipStartTask = nil
            suppressLatePiPStart = true
        }
        if watchLayout != layout {
            watchLayout = layout
            isShelfExpanded = false
            showHUD = true
            scheduleHUDHide()
        }
        applyWatchOrientation()
    }

    private func applyWatchOrientation() {
        guard scenePhase == .active, let scene = playerScene else { return }
        let layout = watchLayout
        let orientation = scene.effectiveGeometry.interfaceOrientation
        let landscape = layout == .landscapeFullscreen
        let mask: UIInterfaceOrientationMask = landscape ? .landscape : .portrait
        IOSWatchOrientationDelegate.set(mask, for: scene, session: session.id)
        guard landscape ? !orientation.isLandscape : orientation != .portrait else { return }
        requestOrientation(mask, in: scene) {
            if layout == .landscapeFullscreen && watchLayout == layout && !scene.effectiveGeometry.interfaceOrientation.isLandscape {
                setWatchLayout(.portraitFullscreen)
            }
        }
    }

    private func requestOrientation(_ orientation: UIInterfaceOrientationMask, in scene: UIWindowScene, onFailure: (() -> Void)? = nil) {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
            logger.notice("Player orientation request denied: \(error.localizedDescription, privacy: .public)")
            DispatchQueue.main.async { onFailure?() }
        }
    }

    private func expandPortrait() {
        guard !isScreenLocked else { return }
        restoreVideo(to: .portraitFullscreen)
    }

    private func selectWatchItem(_ item: StreamItem) {
        guard item.id != currentItem.id else { return }
        isShelfExpanded = false
        if isPiPActive {
            pipNextItem = item
            restoreVideo(to: .inline)
        } else {
            switchItem(item)
        }
    }

    private func installPiPController(_ controller: (any VLCPictureInPictureWindowControlling)?) {
        guard pipController !== controller else { return }
        pipController?.stateChangeEventHandler = nil
        if isPiPActive {
            pipController?.stopPictureInPicture()
            pictureInPictureChanged(started: false)
        }
        pipController = controller
        if let controller {
            let id = ObjectIdentifier(controller)
            controller.stateChangeEventHandler = { started in
                DispatchQueue.main.async {
                    guard let pipController, ObjectIdentifier(pipController) == id else { return }
                    pictureInPictureChanged(started: started)
                }
            }
        }
    }

    private func startPictureInPicture() {
        guard !isPiPActive, pipStartTask == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported(), let pipController else {
            showPiPUnavailable()
            return
        }
        pipUnavailable = false
        suppressLatePiPStart = false
        pipStartTask = Task {
            // VLCKit reports successful starts and stops but does not expose a start-error callback.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            showPiPUnavailable()
        }
        pipController.startPictureInPicture()
    }

    private func restoreVideo(to layout: IOSWatchLayout) {
        if isPiPActive, let pipController {
            pipReturnLayout = layout
            pipController.stopPictureInPicture()
        } else {
            setWatchLayout(layout)
        }
    }

    private func pictureInPictureChanged(started: Bool) {
        if started {
            if suppressLatePiPStart {
                suppressLatePiPStart = false
                pipController?.stopPictureInPicture()
                return
            }
            pipStartTask?.cancel()
            pipStartTask = nil
            pipUnavailable = false
            isPiPActive = true
            setWatchLayout(.inline)
        } else if isPiPActive {
            isPiPActive = false
            setWatchLayout(pipReturnLayout)
            pipReturnLayout = .inline
            if let next = pipNextItem {
                pipNextItem = nil
                switchItem(next)
            }
        } else if pipStartTask != nil {
            showPiPUnavailable()
        }
    }

    private func showPiPUnavailable() {
        pipUnavailable = true
        setWatchLayout(.inline)
    }

    private func seekAbsolute(to seconds: Double) {
        let clamped = max(0, durationSeconds > 4 ? min(seconds, durationSeconds - 3) : seconds)
        seekInFlightTarget = clamped
        seekGraceUntil = .now + .seconds(5)
        if player.isSeekable {
            player.time = VLCTime(int: Int32(clamping: Int64(clamped * 1000)))
        } else if durationSeconds > 0 {
            player.position = min(max(clamped / durationSeconds, 0), 0.995)
        }
        currentSeconds = clamped
        pipController?.invalidatePlaybackState()
        updateNowPlayingInfo()
    }

    private func toggleHUD() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if isShelfExpanded {
                isShelfExpanded = false
            } else {
                showHUD.toggle()
            }
        }
        if showHUD {
            scheduleHUDHide()
        } else {
            hudHideTask?.cancel()
        }
    }

    private func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func scheduleAutoReconnect() {
        guard reconnectTask == nil || reconnectFailed else { return }
        reconnectTask?.cancel()
        if reconnectAttempt < StreamReconnectPolicy.maxAttempts {
            reconnectAttempt += 1
            let attempt = reconnectAttempt
            reconnectFailed = false
            reconnectMessage = L10n.format("Reconnecting ({1}/{2})…", "\(attempt)", "\(StreamReconnectPolicy.maxAttempts)", language: lang)
            let delay = StreamReconnectPolicy.delaySeconds(forAttempt: attempt)
            reconnectTask = Task {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                reconnectTask = nil
                let resumeAnchor = seekInFlightTarget ?? pendingSeekTarget ?? currentSeconds
                loadAndPlay(currentItem, initialStartOverride: isLive ? nil : resumeAnchor, silentReconnect: true)
            }
        } else {
            // Phase B: Automatic Sibling-Feed Failover before surfacing stream error
            let activeID = activeVariantItem?.id ?? currentItem.id
            failedVariantIDs.insert(activeID)
            let resumeAnchor = seekInFlightTarget ?? pendingSeekTarget ?? currentSeconds
            Task { @MainActor in
                let variants = await store.resolveStackedVariants(for: currentItem, in: session.section)
                if let backup = variants.first(where: { !failedVariantIDs.contains($0.item.id) }) {
                    activeVariantItem = backup.item
                    reconnectAttempt = 0
                    reconnectFailed = false
                    reconnectMessage = L10n.format("Switching to {1} backup…", backup.qualityLabel, language: lang)
                    loadAndPlay(currentItem, initialStartOverride: isLive ? nil : resumeAnchor, silentReconnect: true)
                    return
                }
                reconnectTask = nil
                reconnectFailed = true
                reconnectMessage = t("Stream interrupted")
            }
        }
    }

    private func lockScreen() {
        triggerHaptic(.medium)
        hudHideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            isShelfExpanded = false
            showHUD = false
            isScreenLocked = true
            showUnlockButton = true
        }
        scheduleUnlockButtonHide()
    }

    private func revealUnlockButton() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showUnlockButton = true
        }
        scheduleUnlockButtonHide()
    }

    private func scheduleUnlockButtonHide() {
        unlockHideTask?.cancel()
        unlockHideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, isScreenLocked else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showUnlockButton = false
            }
        }
    }

    private func unlockScreen() {
        triggerHaptic(.light)
        unlockHideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            isScreenLocked = false
            showUnlockButton = false
            showHUD = true
        }
        scheduleHUDHide()
    }

    private func jumpToChapter(_ chapter: MediaChapter) {
        triggerHaptic(.light)
        seekAbsolute(to: chapter.startSeconds)
        scheduleHUDHide()
    }

    private func refreshChaptersIfNeeded() {
        guard !isLive, detectedChapters.isEmpty, chapterCheckAttempts < 5 else { return }
        chapterCheckAttempts += 1
        let titleIndex = player.currentTitleIndex >= 0 ? player.currentTitleIndex : 0
        let rawChapters = player.chapterDescriptions(ofTitle: titleIndex)
        guard !rawChapters.isEmpty else { return }
        detectedChapters = rawChapters.compactMap { chapter in
            let startMs = chapter.timeOffset.value?.intValue ?? 0
            let durMs = chapter.durationTime.value?.intValue ?? 0
            let start = Double(startMs) / 1000.0
            let end = start + Double(max(0, durMs)) / 1000.0
            guard end > start else { return nil }
            return MediaChapter(name: chapter.name ?? "", startSeconds: start, endSeconds: end)
        }
    }

    private func scheduleHUDHide() {
        hudHideTask?.cancel()
        let timeout = appSettings.hudAutoHideSeconds
        guard timeout > 0, showHUD, isPlaying, !isScreenLocked else { return }
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled, isPlaying, !isScreenLocked, !isScrubbing, !isShelfExpanded,
                  !showTracksSheet, !showOptionsSheet, !showInfoSheet, !showChaptersSheet,
                  !showExternalSubtitlesSheet, !showSendToTVSheet else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showHUD = false
            }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            var sleepTickAccumulator = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { break }

                let playing = player.isPlaying
                if playing != isPlaying {
                    isPlaying = playing
                    pipController?.invalidatePlaybackState()
                    updateNowPlayingInfo()
                }
                let inSeekGrace = seekGraceUntil.map { ContinuousClock.now < $0 } ?? false
                if playing {
                    isLoadingStream = false
                    if player.hasVideoOut && (!didSyncIOSVideoGeometry || player.videoSize != lastObservedIOSVideoSize) {
                        OzVLCPlayerConfig.syncVideoOutputGeometry(
                            player: player,
                            aspectRatio: aspectMode,
                            drawableView: iosDrawableView
                        )
                        didSyncIOSVideoGeometry = true
                        lastObservedIOSVideoSize = player.videoSize
                    }
                    if reconnectAttempt > 0 || reconnectFailed || reconnectMessage != nil {
                        reconnectAttempt = 0
                        reconnectFailed = false
                        reconnectMessage = nil
                    }
                } else if !isScrubbing && pendingSeekTarget == nil && !inSeekGrace && !hasEndedCurrent && !reconnectFailed && player.state != .paused {
                    let isNaturalVODEnd = !isLive && durationSeconds > 0 && currentSeconds + 15 >= durationSeconds
                    if player.state == .error || (player.state == .stopped && !isNaturalVODEnd && !isLoadingStream) {
                        scheduleAutoReconnect()
                    }
                }

                let rawDuration = Double(player.media?.length.intValue ?? 0) / 1000.0
                if rawDuration > 0 { durationSeconds = rawDuration }

                let rawTime = Double(player.time.intValue) / 1000.0
                if !isScrubbing && pendingSeekTarget == nil {
                    if inSeekGrace, let target = seekInFlightTarget {
                        if playing && rawTime > 0 && abs(rawTime - target) <= 15 {
                            currentSeconds = rawTime
                            seekInFlightTarget = nil
                            seekGraceUntil = nil
                        } else {
                            currentSeconds = target
                        }
                    } else if rawTime >= 0 {
                        seekInFlightTarget = nil
                        seekGraceUntil = nil
                        currentSeconds = rawTime
                    }
                }
                if isLive {
                    liveEdge.recordSample(
                        uptimeSeconds: ProcessInfo.processInfo.systemUptime,
                        isPlaying: playing,
                        isPaused: player.state == .paused,
                        mediaTimeSeconds: rawTime > 0 ? rawTime : nil
                    )
                }

                // Fallback resume if VLC didn't honor `:start-time` on this container/server
                if !appliedResumeSeek && !isLive && playing && durationSeconds > 60 {
                    appliedResumeSeek = true
                    if let target = seekInFlightTarget, target > 10, rawTime + 10 < target {
                        seekAbsolute(to: target)
                    }
                }

                // Apply preferred audio & subtitle languages once tracks populate (avoid reading VLC tracks on every tick)
                if !appliedInitialTrackPrefs && playing {
                    let audio = player.audioTracks
                    let subs = player.textTracks
                    if !audio.isEmpty || !subs.isEmpty {
                        appliedInitialTrackPrefs = true
                        let audioNames = audio.map(\.trackName)
                        let subNames = subs.map(\.trackName)
                        if appSettings.preferredAudioLanguage != "system",
                           let idx = TrackLanguageMatcher.matchingIndex(in: audioNames, languageCode: appSettings.preferredAudioLanguage) {
                            audio[idx].isSelectedExclusively = true
                        }
                        if appSettings.preferredSubtitleLanguage == "off" {
                            subs.forEach { $0.isSelected = false }
                        } else if appSettings.preferredSubtitleLanguage != "system",
                                  let idx = TrackLanguageMatcher.matchingIndex(in: subNames, languageCode: appSettings.preferredSubtitleLanguage) {
                            subs[idx].isSelectedExclusively = true
                        }
                        audioTrackNames = audioNames
                        selectedAudioIndex = audio.firstIndex(where: \.isSelected)
                        subtitleTrackNames = subNames
                        selectedSubtitleIndex = subs.firstIndex(where: \.isSelected)
                    }
                }

                if !isLive && playing && detectedChapters.isEmpty && chapterCheckAttempts < 5 {
                    refreshChaptersIfNeeded()
                }

                // Periodic progress persistence
                if !isLive && playing && Date().timeIntervalSince(lastProgressSaveAt) >= 30 {
                    saveProgress(force: false)
                }

                // Handle VOD end & auto-play next episode cleanly at EOF (no intrusive credits popup)
                let state = player.state
                if !isLive && durationSeconds > 30 && (state == .stopping || (state == .stopped && currentSeconds > durationSeconds - 5)) {
                    hasEndedCurrent = true
                }
                if hasEndedCurrent,
                   appSettings.autoPlayNextEpisode,
                   session.section == .series,
                   let nextEp = neighbors.next {
                    switchItem(nextEp)
                }

                // Sleep timer countdown (ticks every 1s = 2 poll cycles)
                sleepTickAccumulator += 1
                if sleepTickAccumulator >= 2 {
                    sleepTickAccumulator = 0
                    if let remaining = sleepTimerRemainingSeconds {
                        if remaining <= 1 {
                            sleepTimerRemainingSeconds = nil
                            player.pause()
                            dismiss()
                        } else {
                            sleepTimerRemainingSeconds = remaining - 1
                        }
                    }
                }
            }
        }
    }

    private func refreshTracks() {
        let audio = player.audioTracks
        let subs = player.textTracks
        audioTrackNames = audio.map(\.trackName)
        selectedAudioIndex = audio.firstIndex(where: \.isSelected)
        subtitleTrackNames = subs.map(\.trackName)
        selectedSubtitleIndex = subs.firstIndex(where: \.isSelected)
    }

    private func saveProgress(force: Bool) {
        guard !isLive, durationSeconds > 30, (force || currentSeconds > 2) else { return }
        lastProgressSaveAt = Date()
        userStore.updatePlaybackProgress(
            section: session.section,
            item: historyTitle,
            episode: session.section == .series ? currentItem : nil,
            positionSeconds: currentSeconds,
            durationSeconds: durationSeconds,
            nextEpisode: neighbors.next,
            nextSeasonNumber: session.seasonNumber,
            playbackURL: urlProvider(currentItem),
            shouldSyncTopShelf: force,
            expectedProviderScopeKey: session.originProviderScopeKey,
            playbackURLProvider: { target, sec in
                store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
            }
        )
    }

    @ViewBuilder
    private var externalSubtitlesSheet: some View {
        ExternalSubtitleSheet(
            initialQuery: primaryEntity.name,
            imdbID: mediaInfo?.imdbID
        ) { localURL, _ in
            _ = player.addPlaybackSlave(localURL, type: .subtitle, enforce: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                refreshTracks()
            }
        }
    }

    @ViewBuilder
    private var sendToTVSheet: some View {
        // Always prefer a remote stream URL for Apple TV handoff so offline local `file://` downloads still play on TV
        let remoteURL = store.playbackURL(
            for: currentItem,
            section: session.section,
            server: credentials.server,
            username: credentials.username,
            password: credentials.password
        )
        let candidateURL = [remoteURL, urlProvider(currentItem), currentItem.directSource]
            .compactMap { $0 }
            .first { !$0.isFileURL }

        if let handoffURL = candidateURL {
            SendToAppleTVSheet(
                payload: HandoffPlaybackPayload(
                    item: currentItem,
                    section: session.section,
                    playbackURLString: handoffURL.absoluteString,
                    positionSeconds: isLive ? 0 : currentSeconds,
                    senderName: UIDevice.current.name,
                    seriesTitle: session.parentSeries?.name,
                    seasonNumber: session.seasonNumber.flatMap(Int.init),
                    episodeNumber: currentItem.episodeNumber,
                    sentAt: .now,
                    seriesItem: session.parentSeries
                ),
                onSent: {
                    saveProgress(force: true)
                    player.pause()
                }
            )
        } else {
            NavigationStack {
                ContentUnavailableView(
                    t("Unable to Send to Apple TV"),
                    systemImage: "appletv.fill",
                    description: Text(t("Connect your provider to hand off locally downloaded streams to Apple TV."))
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(t("Done")) { showSendToTVSheet = false }
                    }
                }
            }
        }
    }

    private func scrobbleTrakt(action: TraktScrobbler.Action) {
        guard !isLive else { return }
        let config = TraktConfigStore.load()
        guard config.isReady else { return }
        let pct = durationSeconds > 10 ? (currentSeconds / durationSeconds) * 100.0 : 0
        let title = primaryEntity.name
        let imdb = mediaInfo?.imdbID
        let isEpisode = session.section == .series
        let season = session.seasonNumber.flatMap(Int.init)
        let epNum = currentItem.episodeNumber
        Task.detached(priority: .utility) {
            await TraktScrobbler.scrobble(
                action: action,
                title: title,
                imdbID: imdb,
                isEpisode: isEpisode,
                season: season,
                episode: epNum,
                progressPercent: pct,
                config: config
            )
        }
    }

    private func loadInfo() async {
        guard !isLive else { return }
        mediaInfo = nil
        isLoadingInfo = true
        let info = await store.fetchMediaInfo(
            item: primaryEntity,
            section: session.section,
            seriesDetails: nil,
            server: credentials.server,
            username: credentials.username,
            password: credentials.password
        )
        guard !Task.isCancelled else { return }
        mediaInfo = info
        isLoadingInfo = false
    }

    private func configureAudioSession() {
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .moviePlayback)
        try? audioSession.setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = !isLive
        center.skipBackwardCommand.isEnabled = !isLive
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: appSettings.skipStepSeconds)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: appSettings.skipStepSeconds)]

        center.playCommand.addTarget { _ in
            Task { @MainActor in player.play() }
            return .success
        }
        center.pauseCommand.addTarget { _ in
            Task { @MainActor in player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in togglePlayPause() }
            return .success
        }
        center.skipForwardCommand.addTarget { _ in
            Task { @MainActor in seek(by: Double(appSettings.skipStepSeconds)) }
            return .success
        }
        center.skipBackwardCommand.addTarget { _ in
            Task { @MainActor in seek(by: -Double(appSettings.skipStepSeconds)) }
            return .success
        }
    }

    private func clearRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.skipForwardCommand.removeTarget(nil)
        center.skipBackwardCommand.removeTarget(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateNowPlayingInfo() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentItem.name,
            MPNowPlayingInfoPropertyIsLiveStream: isLive,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? (isLive ? 1.0 : playbackSpeed) : 0.0
        ]
        if let parent = session.parentSeries, parent.name != currentItem.name {
            info[MPMediaItemPropertyArtist] = parent.name
        }
        if !isLive && durationSeconds > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = durationSeconds
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentSeconds
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
