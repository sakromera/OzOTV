import AVFoundation
import Combine
import ImageIO
import os
import SwiftUI
import UIKit
import VLCKit
#if os(iOS)
import UniformTypeIdentifiers
#endif

// MARK: - Saved Provider Management

struct SavedProvidersPanel: View {
    @Environment(\.appLanguage) private var lang
    @Binding var draft: SavedProviderDraft?
    @Binding var saving: Bool
    let active: ProviderCredentials
    let syncEnabled: Bool
    let isDemoMode: Bool
    var onPickPlaylist: (() -> Void)? = nil
    var onDemo: (() -> Void)? = nil
    let onRemove: (SavedProviderProfile, Bool) -> Void
    let onSubmit: (SavedProviderRequest, Bool) async -> SavedProviderIssue?

    @State private var profiles: [SavedProviderProfile] = []
    @State private var syncOnConnect: Bool?
    @State private var issue: SavedProviderIssue?
    @State private var pending: Action?

    private enum Action {
        case submit(SavedProviderRequest)
        case remove(SavedProviderProfile)
        case demo
    }

    private var selectedID: String? {
        active.isComplete ? SavedProviderProfile.profileID(for: active) : nil
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("A provider is your TV service login or playlist link. OzOTV uses it to load channels, movies, and shows."))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let editor = Binding($draft) {
                form(editor)
            } else {
                list
                if let onDemo {
                    Button(t(isDemoMode ? "Exit Demo" : "Try Demo Streams")) {
                        if selectedID == nil && !isDemoMode {
                            onDemo()
                        } else {
                            pending = .demo
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if draft?.original == nil || draft?.original?.id == selectedID {
                Toggle(
                    t("Sync across devices"),
                    isOn: Binding(get: { syncOnConnect ?? syncEnabled }, set: { syncOnConnect = $0 })
                )
                Text(t("Sync changes take effect the next time you connect to a provider."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let issue {
                Text(t(issue.rawValue)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if saving { ProgressView(t("Connecting…")) }
        }
        .disabled(saving)
        .onAppear(perform: reload)
        .onChange(of: draft) { _, _ in issue = nil }
        .onChange(of: active) { _, _ in reload() }
        .onChange(of: syncEnabled) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in
            if syncEnabled { reload() }
        }
        .alert(
            t("Confirm provider change"),
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { action in
            Button(t("Cancel"), role: .cancel) {}
            switch action {
            case .remove:
                Button(t("Remove"), role: .destructive) { perform(action) }
            case .submit(let request):
                Button(t(buttonTitle(for: request))) { perform(action) }
            case .demo:
                Button(t(isDemoMode ? "Exit Demo" : "Try Demo Streams")) { perform(action) }
            }
        } message: { action in
            Text(confirmation(for: action))
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            if profiles.isEmpty {
                Text(t("No providers saved yet. Add the login or playlist link from your TV service."))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(t("Saved Providers")).font(.headline)
                ForEach(profiles) { profile in
                    let isActive = profile.id == selectedID && !isDemoMode
                    let label = label(for: profile)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(profile.name).font(.headline)
                        Text(label).font(.footnote).foregroundStyle(.secondary)
                        if isActive { Text(t("Active")).font(.footnote).bold() }
                        HStack {
                            if !isActive {
                                Button(t("Use")) { submit(.use(profile)) }
                                    .accessibilityLabel(L10n.format("Use {1}", profile.name, language: lang) + ", " + label)
                            }
                            Button(t("Edit")) {
                                issue = nil
                                draft = SavedProviderDraft(editing: profile)
                            }
                            .accessibilityLabel(L10n.format("Edit {1}", profile.name, language: lang) + ", " + label)
                            Button(t("Remove"), role: .destructive) { pending = .remove(profile) }
                                .accessibilityLabel(L10n.format("Remove {1}", profile.name, language: lang) + ", " + label)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            Button(t("Add Provider")) {
                issue = nil
                draft = SavedProviderDraft()
            }
            .buttonStyle(.borderedProminent)
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func form(_ editor: Binding<SavedProviderDraft>) -> some View {
        let value = editor.wrappedValue
        let isM3U = value.credentials.sourceType == .m3u
        let validation = value.issue(in: profiles)
        let request = SavedProviderRequest.save(value)
        return VStack(alignment: .leading, spacing: 12) {
            Text(t(value.original == nil ? "Add Provider" : "Edit Provider")).font(.headline)
            Text(t(value.original == nil
                   ? "Adding saves the connection and makes it active."
                   : "Editing replaces this saved connection. If it is selected, OzOTV reconnects using the new details."))
                .fixedSize(horizontal: false, vertical: true)

            Picker(t("Provider Type"), selection: editor.credentials.sourceType) {
                Text("Xtream Codes").tag(ProviderSourceType.xtream)
                Text("M3U / M3U8 Playlist").tag(ProviderSourceType.m3u)
            }
            TextField(t("Display name (optional)"), text: editor.name)
            TextField(
                t(isM3U ? "M3U Playlist URL (https://example.com/playlist.m3u)" : "Server URL (https://example.com:8080)"),
                text: editor.credentials.server
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            if !isM3U {
                TextField(t("Username"), text: editor.credentials.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(t("Password"), text: editor.credentials.password)
            } else if let onPickPlaylist {
                Button(t("Import Local .m3u / .m3u8 File"), action: onPickPlaylist)
                    .buttonStyle(.bordered)
            }
            TextField(t("Optional XMLTV EPG URL (.xml / .xml.gz)"), text: editor.credentials.xmltvURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Picker(t("EPG Time Shift"), selection: editor.credentials.epgOffsetMinutes) {
                ForEach(EPGOffsetFormatter.standardMinuteOptions, id: \.self) { minutes in
                    Text(EPGOffsetFormatter.label(forMinutes: minutes)).tag(minutes)
                }
            }

            if let validation {
                Text(t(validation.rawValue)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(t("Cancel")) {
                    draft = nil
                    issue = nil
                }
                .buttonStyle(.bordered)
                Button(t(buttonTitle(for: request))) { submit(request) }
                    .buttonStyle(.borderedProminent)
                    .disabled(validation != nil)
            }
        }
        #if os(iOS)
        .textFieldStyle(.roundedBorder)
        #endif
    }

    private func reload() {
        profiles = SavedProvidersStore.load(includeICloud: syncEnabled)
    }

    private func label(for profile: SavedProviderProfile) -> String {
        let label = profile.connectionLabel
        let matches = profiles.filter { $0.name == profile.name && $0.connectionLabel == label }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == profile.id }) else { return label }
        return "\(label) · \(index + 1)"
    }

    private func clearsCache(for profile: SavedProviderProfile) -> Bool {
        let connection = profile.id == selectedID ? active : profile.credentials
        let cacheKey = ProviderScopeKey.cacheAccountKey(from: connection)
        return !profiles.contains { $0.id != profile.id && ProviderScopeKey.cacheAccountKey(from: $0.credentials) == cacheKey }
    }

    private func buttonTitle(for request: SavedProviderRequest) -> String {
        switch request {
        case .use: "Use"
        case .save(let value): value.original == nil ? "Save & Connect" : "Save Changes"
        }
    }

    private func submit(_ request: SavedProviderRequest) {
        issue = nil
        if case .save(let value) = request {
            if let problem = value.issue(in: profiles) {
                issue = problem
                return
            }
            if value.original != nil {
                pending = .submit(request)
                return
            }
        }
        if selectedID != nil || isDemoMode || (!profiles.isEmpty && (syncOnConnect ?? syncEnabled) != syncEnabled) {
            pending = .submit(request)
        } else {
            perform(.submit(request))
        }
    }

    private func confirmation(for action: Action) -> String {
        switch action {
        case .remove(let profile):
            var message = L10n.format(
                "Remove {1}? This deletes its saved connection, favourites, and watch history for all profiles.",
                profile.name, language: lang
            ) + "\n" + label(for: profile)
            message += "\n" + t(clearsCache(for: profile)
                ? "Its cached library will be deleted."
                : "The cached library is shared with another saved provider and will be kept.")
            if syncEnabled {
                message += "\n" + t("It also removes this provider’s synced lists, category settings, recent channels, and episode alerts from iCloud.")
            }
            if profile.id == selectedID {
                message += "\n" + t(isDemoMode
                    ? "Demo Streams will stay active. You will need to choose a provider to leave demo mode."
                    : "OzOTV will disconnect. You can choose another provider or try Demo Streams.")
            }
            return message
        case .demo:
            return t(isDemoMode
                ? "Exit demo mode and return to the selected provider, if there is one?"
                : "Use Demo Streams instead? Your saved provider will stay in the list.")
        case .submit(let request):
            let message: String
            if case .save(let value) = request, let original = value.original {
                message = L10n.format("Replace the saved details for {1}?", original.name, language: lang)
                    + "\n" + label(for: original) + "\n"
                    + t(request.appliesToSelection(active)
                        ? "OzOTV will connect with the new details."
                        : "The active provider will not change.")
            } else {
                let effect: String
                switch request {
                case .save: effect = L10n.format("Save {1} and make it the active provider?", request.name, language: lang)
                case .use(let profile): effect = L10n.format("Make {1} the active provider?", request.name, language: lang) + "\n" + label(for: profile)
                }
                message = effect
            }
            if request.appliesToSelection(active), let syncOnConnect, syncOnConnect != syncEnabled {
                return message + "\n" + t(syncOnConnect
                    ? "Provider sync with iCloud will turn on."
                    : "Provider sync with iCloud will turn off on this device.")
            }
            return message
        }
    }

    private func perform(_ action: Action) {
        issue = nil
        switch action {
        case .remove(let profile):
            do throws(SavedProviderIssue) {
                profiles = try SavedProvidersStore.remove(profile, syncToICloud: syncEnabled)
                onRemove(profile, clearsCache(for: profile))
            } catch {
                issue = error
                reload()
            }
        case .submit(let request):
            saving = true
            Task {
                issue = await onSubmit(request, syncOnConnect ?? syncEnabled)
                saving = false
                if issue == nil {
                    draft = nil
                    syncOnConnect = nil
                }
                reload()
            }
        case .demo:
            onDemo?()
        }
    }
}

// MARK: - Shared VLCKit Media Option & Diagnostics Helper

enum OzVLCPlayerConfig {
    /// Applies consistent subtitle styling, broadcast deinterlacing, audio loudness, and decoder options.
    @MainActor
    static func applyMediaOptions(
        to media: VLCMedia,
        settings: AppSettings,
        isLive: Bool,
        useLowData: Bool
    ) {
        if !settings.hardwareDecoding {
            media.addOption(":avcodec-hw=none")
        }
        media.addOption(":freetype-rel-fontsize=\(settings.subtitleFreetypeRelFontSize)")
        media.addOption(":freetype-color=\(settings.subtitleFreetypeColorRGB)")
        media.addOption(":freetype-background-opacity=\(max(0, min(settings.subtitleBackgroundOpacity, 255)))")

        if isLive {
            switch settings.deinterlaceMode {
            case "on":
                media.addOption(":deinterlace=1")
                media.addOption(":deinterlace-mode=yadif2x")
            case "off":
                media.addOption(":deinterlace=0")
            default:
                media.addOption(":deinterlace=-1")
            }
        }

        if settings.audioNormalization {
            media.addOption(":audio-filter=normvol")
            media.addOption(":norm-buff-size=20")
            media.addOption(":norm-max-level=2.0")
        }

        if useLowData {
            media.addOption(":adaptive-logic=lowest")
            media.addOption(":adaptive-maxheight=480")
            media.addOption(":adaptive-maxwidth=854")
        }
    }

    @MainActor
    static func applyRuntimeSettings(to player: VLCMediaPlayer, settings: AppSettings, isLive: Bool) {
        if let audio = player.audio {
            let clamped = Int32(max(100, min(settings.audioBoostPercent, 200)))
            if audio.volume != clamped {
                audio.volume = clamped
            }
        }
        if isLive {
            switch settings.deinterlaceMode {
            case "on":
                player.setDeinterlace(.on, withFilter: "yadif2x")
            case "off":
                player.setDeinterlace(.off, withFilter: "")
            default:
                player.setDeinterlace(.auto, withFilter: "yadif2x")
            }
        }
    }

    /// Deterministically synchronizes VLCKit's video output (`vout`) viewport and aspect ratio once video frames begin rendering.
    @MainActor
    static func syncVideoOutputGeometry(
        player: VLCMediaPlayer,
        aspectRatio: String,
        drawableView: UIView? = nil
    ) {
        if let view = drawableView, view.bounds.width > 1 && view.bounds.height > 1 {
            for sub in view.subviews {
                sub.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                if sub.frame != view.bounds {
                    sub.frame = view.bounds
                    sub.setNeedsLayout()
                }
            }
        }
        let hasMountedSubview = drawableView.map { !$0.subviews.isEmpty } ?? true
        guard hasMountedSubview, player.hasVideoOut else { return }
        // scaleFactor == 0 + videoFitMode == .smaller/.larger instructs VLCKit 4.0 vout to fit the full drawable viewport
        player.scaleFactor = 0
        player.setCropRatioWithNumerator(0, denominator: 0)
        if aspectRatio == "crop16:9" {
            player.videoAspectRatio = nil
            player.videoFitMode = .larger
        } else {
            player.videoFitMode = .smaller
            player.videoAspectRatio = aspectRatio == "default" ? nil : aspectRatio
        }
    }

    /// Reads `media.statistics` only while `player.state == .playing` so VLCKit 4.0's unchecked C stats copy
    /// does not surface uninitialized memory before the input module publishes real counters.
    @MainActor
    static func liveStatsSample(from player: VLCMediaPlayer) -> LiveStreamStallWatchdog.StatsSample? {
        guard player.state == .playing, let media = player.media else { return nil }
        let stats = media.statistics
        return LiveStreamStallWatchdog.StatsSample(
            displayedPictures: UInt64(max(0, stats.displayedPictures)),
            playedAudioBuffers: UInt64(max(0, stats.playedAudioBuffers)),
            demuxReadBytes: UInt64(max(0, stats.demuxReadBytes))
        )
    }

    private nonisolated final class UncheckedBox<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    #if DEBUG
    private final class OffMainDeinitSentinel: NSObject {
        nonisolated deinit {
            assert(!Thread.isMainThread, "Retired VLCMediaPlayer was deallocated on the main thread")
        }
    }
    private nonisolated(unsafe) static var offMainDeinitSentinelKey: UInt8 = 0
    #endif

    private nonisolated(unsafe) static var eventsHandlerKey: UInt8 = 0

    /// Always create players here. When a player is deallocated, VLCKit frees the object that receives libvlc's events
    /// before it shuts libvlc down, so a late event crashes. Associated objects are released only after that shutdown,
    /// which keeps the receiver alive long enough. It holds the player weakly, so late events do nothing.
    @MainActor
    static func makePlayer() -> VLCMediaPlayer {
        let player = VLCMediaPlayer()
        let handler = class_getInstanceVariable(VLCMediaPlayer.self, "_eventsHandler").flatMap { object_getIvar(player, $0) }
        assert(handler != nil, "VLCKit no longer has _eventsHandler; check whether this workaround is still needed")
        objc_setAssociatedObject(player, &eventsHandlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        return player
    }

    private nonisolated static let retirementQueue = DispatchQueue(label: "com.ozotv.vlc.retire", qos: .utility)
    private nonisolated static let retirementGroup = DispatchGroup()
    private nonisolated static let pendingRetirementsLock = OSAllocatedUnfairLock(initialState: 0)

    private nonisolated static func adjustPendingRetirements(_ delta: Int) {
        pendingRetirementsLock.withLock { count in
            count = max(0, count + delta)
        }
    }

    nonisolated static var hasPendingRetirements: Bool {
        pendingRetirementsLock.withLock { $0 > 0 }
    }

    /// Stops and releases a `VLCMediaPlayer` on a serialized background queue so `libvlc_media_player_destroy()`
    /// never blocks `@MainActor` while VLCKit's `VLCVideoUIView` waits on `dispatch_sync(main)`.
    @MainActor
    static func retirePlayer(_ player: VLCMediaPlayer) {
        player.delegate = nil
        #if DEBUG
        objc_setAssociatedObject(player, &offMainDeinitSentinelKey, OffMainDeinitSentinel(), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        #endif
        let drawableBox = UncheckedBox<AnyObject?>(player.drawable as AnyObject?)
        let playerBox = UncheckedBox<VLCMediaPlayer?>(player)
        adjustPendingRetirements(1)
        retirementGroup.enter()
        retirementQueue.async {
            if let owned = playerBox.value {
                // `drawable = nil` uses dispatch_sync on VLCKit's internal queue, draining any
                // queued async `play()` before calling `stop()`. Avoid touching `media = nil`
                // off-main since libvlc_media_player_destroy releases `_media` safely.
                owned.drawable = nil
                owned.stop()
            }
            releaseOnceStopped(playerBox, drawable: drawableBox)
        }
    }

    /// `stop()` returns at once, but libvlc's threads keep sending events until the stream has closed. Releasing the player
    /// before then can leave one of those threads to deallocate it, and VLCKit aborts.
    private nonisolated static func releaseOnceStopped(
        _ playerBox: UncheckedBox<VLCMediaPlayer?>,
        drawable: UncheckedBox<AnyObject?>? = nil,
        idleChecks: Int = 0
    ) {
        retirementQueue.asyncAfter(deadline: .now() + .milliseconds(50)) {
            let state = playerBox.value?.state
            guard state == .stopped || state == .error || state == nil else {
                releaseOnceStopped(playerBox, drawable: drawable)
                return
            }
            // A second look covers a stream that was closed before libvlc had reported it as opening.
            guard idleChecks > 0 else {
                releaseOnceStopped(playerBox, drawable: drawable, idleChecks: 1)
                return
            }
            adjustPendingRetirements(-1)
            retirementGroup.leave()
            // The connection is closed, but the last event may still be finishing.
            retirementQueue.asyncAfter(deadline: .now() + 1) {
                playerBox.value = nil
                // Last, so the video view is always released on the main thread.
                DispatchQueue.main.async {
                    drawable?.value = nil
                }
            }
        }
    }

    /// Fallback used by `OzVLCPlayerBox.deinit` if SwiftUI drops the box without running `onDisappear`.
    nonisolated static func retirePlayerFromDeinit(_ player: VLCMediaPlayer) {
        let playerBox = UncheckedBox<VLCMediaPlayer?>(player)
        adjustPendingRetirements(1)
        retirementGroup.enter()
        retirementQueue.async {
            if let owned = playerBox.value {
                owned.delegate = nil
                owned.drawable = nil
                owned.stop()
            }
            releaseOnceStopped(playerBox)
        }
    }

    /// Waits (bounded) for any in-flight off-main player teardowns to finish closing sockets before opening
    /// a new live stream.
    @MainActor
    static func awaitPendingRetirements(timeoutSeconds: Double = PreviewHandoffPolicy.maxRetirementWaitSeconds) async {
        guard hasPendingRetirements, timeoutSeconds > 0 else { return }
        await Task.detached(priority: .userInitiated) {
            _ = retirementGroup.wait(timeout: .now() + timeoutSeconds)
        }.value
    }

    @MainActor
    static func sampleDiagnostics(from player: VLCMediaPlayer, hardwareDecoding: Bool) -> StreamDiagnosticsSnapshot {
        guard player.state == .playing, let media = player.media else { return .empty }
        let stats = media.statistics
        let size = player.videoSize

        let vTrack = media.videoTracks.first
        let width = Int(vTrack?.video?.width ?? UInt32(max(0, size.width)))
        let height = Int(vTrack?.video?.height ?? UInt32(max(0, size.height)))
        let res = (width > 0 && height > 0) ? "\(width)×\(height)" : "—"
        let vCodec = vTrack.map { StreamDiagnosticsFormatter.fourCCName($0.fourcc != 0 ? $0.fourcc : $0.codec) } ?? "—"
        let fps = vTrack?.video.map {
            StreamDiagnosticsFormatter.formatFPS(num: $0.frameRate, den: $0.frameRateDenominator)
        } ?? "—"

        let rawRate = stats.demuxBitrate > 0 ? stats.demuxBitrate : stats.inputBitrate
        let bitrate = StreamDiagnosticsFormatter.formatBitrate(megabytesPerSecond: rawRate)

        let selectedTrack = player.audioTracks.enumerated().first { $0.element.isSelected }
        let aTrack = selectedTrack?.element
        let aCodec = aTrack.map { StreamDiagnosticsFormatter.fourCCName($0.fourcc != 0 ? $0.fourcc : $0.codec) } ?? "—"
        let aCh = aTrack?.audio.map { StreamDiagnosticsFormatter.formatChannels(Int($0.channelsNumber)) } ?? "—"
        let audioInfo = aCodec == "—" ? "—" : "\(aCodec) · \(aCh)"

        return StreamDiagnosticsSnapshot(
            resolution: res,
            videoCodec: vCodec,
            fps: fps,
            bitrate: bitrate,
            audioInfo: audioInfo,
            droppedFrames: Int(stats.lostPictures),
            lateFrames: Int(stats.latePictures),
            decoderMode: hardwareDecoding ? "HW" : "SW",
            playedAudioBuffers: stats.playedAudioBuffers,
            lostAudioBuffers: stats.lostAudioBuffers,
            selectedAudioTrack: selectedTrack.map { $0.element.trackName.isEmpty ? "#\($0.offset + 1)" : $0.element.trackName }
        )
    }
}

// MARK: - VLCKit 4.0 Event Bridge & Single-Allocation Player Owner

@MainActor
final class OzVLCPlayerDelegateProxy: NSObject, VLCMediaPlayerDelegate {
    nonisolated let generation: UInt64
    private(set) var lastState: VLCMediaPlayerState = .nothingSpecial
    private(set) var isBuffering: Bool = false

    var onStateChanged: (@MainActor (VLCMediaPlayerState, UInt64) -> Void)?
    var onBufferingChanged: (@MainActor (Float, UInt64) -> Void)?

    init(generation: UInt64 = 1) {
        self.generation = generation
        super.init()
    }

    nonisolated func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastState = newState
            if newState == .stopped || newState == .error || newState == .paused {
                self.isBuffering = false
            }
            self.onStateChanged?(newState, gen)
        }
    }

    nonisolated func mediaPlayerBufferingChanged(_ progress: Float) {
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isBuffering = progress < 0.999
            self.onBufferingChanged?(progress, gen)
        }
    }
}

@MainActor
final class OzVLCPlayerBox: ObservableObject {
    private(set) var player: VLCMediaPlayer
    private(set) var delegateProxy: OzVLCPlayerDelegateProxy
    private(set) var generation: UInt64 = 1
    private nonisolated(unsafe) var playedPlayerForDeinit: VLCMediaPlayer?

    var isBuffering: Bool { delegateProxy.isBuffering }
    var lastState: VLCMediaPlayerState { delegateProxy.lastState }

    init() {
        let created = OzVLCPlayerConfig.makePlayer()
        let proxy = OzVLCPlayerDelegateProxy(generation: 1)
        created.delegate = proxy
        self.player = created
        self.delegateProxy = proxy
    }

    @discardableResult
    func beginNewSession() -> UInt64 {
        generation &+= 1
        let previousStateHandler = delegateProxy.onStateChanged
        let previousBufferingHandler = delegateProxy.onBufferingChanged
        delegateProxy.onStateChanged = nil
        delegateProxy.onBufferingChanged = nil
        let freshProxy = OzVLCPlayerDelegateProxy(generation: generation)
        freshProxy.onStateChanged = previousStateHandler
        freshProxy.onBufferingChanged = previousBufferingHandler
        player.delegate = freshProxy
        delegateProxy = freshProxy
        return generation
    }

    func markPlaybackStarted() {
        playedPlayerForDeinit = player
    }

    /// Detaches any played `VLCMediaPlayer` and swaps in a fresh idle player, returning the detached
    /// player so callers (such as iOS PiP teardown) can retire that exact instance asynchronously without
    /// risking retiring a replacement session.
    func detachForRetirement() -> VLCMediaPlayer? {
        generation &+= 1
        delegateProxy.onStateChanged = nil
        delegateProxy.onBufferingChanged = nil

        if playedPlayerForDeinit != nil || player.media != nil {
            let outgoing = player
            playedPlayerForDeinit = nil
            let freshPlayer = OzVLCPlayerConfig.makePlayer()
            let freshProxy = OzVLCPlayerDelegateProxy(generation: generation)
            freshPlayer.delegate = freshProxy
            self.player = freshPlayer
            self.delegateProxy = freshProxy
            return outgoing
        } else {
            let freshProxy = OzVLCPlayerDelegateProxy(generation: generation)
            player.delegate = freshProxy
            delegateProxy = freshProxy
            return nil
        }
    }

    /// Transfers any played `VLCMediaPlayer` to the serialized off-main retirement queue and swaps in
    /// a fresh, never-played player so re-appearing views work cleanly and SwiftUI never deallocates
    /// an active player on `@MainActor`.
    func retireAndReset() {
        if let outgoing = detachForRetirement() {
            OzVLCPlayerConfig.retirePlayer(outgoing)
        }
    }

    nonisolated deinit {
        if let leaked = playedPlayerForDeinit {
            OzVLCPlayerConfig.retirePlayerFromDeinit(leaked)
        }
    }
}

// MARK: - Auto-Resizing VLCKit Drawable Container (eliminates initial 0x0 / partial-frame race)

final class OzVLCAutoLayoutView: UIView {
    var onVideoSubviewAttachedOrResized: (() -> Void)?
    private var lastReportedBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        subview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if bounds.width > 1 && bounds.height > 1 {
            subview.frame = bounds
            subview.setNeedsLayout()
        }
        let callback = onVideoSubviewAttachedOrResized
        DispatchQueue.main.async {
            callback?()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1 && bounds.height > 1 else { return }
        for sub in subviews {
            sub.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if sub.frame != bounds {
                sub.frame = bounds
                sub.setNeedsLayout()
            }
        }
        if bounds.size != lastReportedBoundsSize {
            lastReportedBoundsSize = bounds.size
            let callback = onVideoSubviewAttachedOrResized
            DispatchQueue.main.async {
                callback?()
            }
        }
    }
}

// MARK: - Stream Diagnostics HUD ("Stats for Nerds")

struct StreamDiagnosticsOverlay: View {
    let playerBox: OzVLCPlayerBox
    let hardwareDecoding: Bool
    var playbackDoctor: PlaybackDoctorTiming? = nil
    @Environment(\.appLanguage) private var lang
    @State private var snapshot: StreamDiagnosticsSnapshot = .empty
    @State private var audioOutput = "—"

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(.cyan)
                Text(L10n.t("Stream Diagnostics", language: lang))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                Text(snapshot.decoderMode)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.cyan, in: Capsule())
            }
            Divider().overlay(Color.white.opacity(0.18))
            statRow("Video", "\(snapshot.resolution) · \(snapshot.videoCodec)")
            statRow("Frame Rate", snapshot.fps)
            statRow("Bitrate", snapshot.bitrate)
            statRow("Audio", snapshot.audioInfo)
            if let playbackDoctor {
                statRow(L10n.t("Audio Track", language: lang), snapshot.selectedAudioTrack ?? "—")
                statRow(L10n.t("Audio Output", language: lang), audioOutput)
                statRow(L10n.t("Audio Played / Lost", language: lang), "\(snapshot.playedAudioBuffers) / \(snapshot.lostAudioBuffers)")
                statRow(L10n.t("First Picture", language: lang), playbackDoctor.firstPictureMilliseconds.map { "≈ \($0.formatted()) ms" } ?? "—")
                statRow(L10n.t("Reconnects", language: lang), playbackDoctor.reconnects.formatted())
                if snapshot.lostAudioBuffers > 0 {
                    Text(L10n.t("Audio dropped. Try another audio track or output.", language: lang))
                        .foregroundStyle(.yellow)
                        #if os(tvOS)
                        .font(.system(size: 20))
                        #else
                        .font(.caption2)
                        #endif
                }
            }
            statRow("Dropped / Late", "\(snapshot.droppedFrames) / \(snapshot.lateFrames)")
        }
        #if os(tvOS)
        .font(playbackDoctor == nil ? .system(.caption2, design: .monospaced) : .system(size: 22, design: .monospaced))
        .padding(12)
        .frame(width: playbackDoctor == nil ? 260 : 510, alignment: .leading)
        #else
        .font(.system(.caption2, design: .monospaced))
        .padding(10)
        .frame(maxWidth: 280, alignment: .leading)
        #endif
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
        .allowsHitTesting(false)
        .task {
            while !Task.isCancelled {
                snapshot = OzVLCPlayerConfig.sampleDiagnostics(from: playerBox.player, hardwareDecoding: hardwareDecoding)
                if playbackDoctor != nil {
                    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { output in
                        switch output.portType {
                        case .HDMI: "HDMI"
                        case .airPlay: "AirPlay"
                        case .builtInSpeaker: L10n.t("TV Speakers", language: lang)
                        default: output.portType.rawValue
                        }
                    }
                    audioOutput = outputs.isEmpty ? "—" : outputs.joined(separator: ", ")
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text(value).foregroundStyle(.white).lineLimit(1)
        }
    }
}

// MARK: - External Subtitle Search & Side-Loading Sheet

struct ExternalSubtitleSheet: View {
    let initialQuery: String
    let imdbID: String?
    var onClose: (() -> Void)? = nil
    let onAttachSubtitle: (URL, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @State private var query: String = ""
    @State private var languageCode: String = "all"
    @State private var results: [ExternalSubtitleResult] = []
    @State private var isSearching = false
    @State private var isDownloadingID: String?
    @State private var directURLText: String = ""
    @State private var statusMessage: String?
    #if os(iOS)
    @State private var showFileImporter = false
    #endif

    private let languages: [(code: String, label: String)] = [
        ("all", "All"), ("en", "English"), ("ar", "Arabic"),
        ("fr", "French"), ("es", "Spanish"), ("de", "German"), ("tr", "Turkish")
    ]

    private func closeSheet() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    var body: some View {
        #if os(tvOS)
        OzTVModalShell(
            style: .inspector(width: 700),
            title: "External Subtitles",
            subtitle: "OpenSubtitles & Direct URL",
            onClose: { closeSheet() }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SEARCH OPENSUBTITLES")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(theme.accent)

                        TextField("Movie or Series title", text: $query)
                            .font(.system(size: 24, weight: .medium))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(languages, id: \.code) { item in
                                    let active = languageCode == item.code
                                    Button {
                                        languageCode = item.code
                                    } label: {
                                        Text(item.label)
                                            .font(.system(size: 19, weight: .bold, design: .rounded))
                                            .foregroundStyle(active ? .black : .white.opacity(0.88))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(active ? theme.accent : Color.white.opacity(0.10), in: Capsule())
                                    }
                                    .buttonStyle(OzPillButtonStyle())
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        Button {
                            Task { await performSearch() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                Text(isSearching ? "Searching…" : "Search Subtitles")
                                if isSearching {
                                    Spacer()
                                    ProgressView().tint(.black)
                                }
                            }
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 16)
                            .background(theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.02))
                        .disabled(isSearching)
                    }

                    if !results.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("RESULTS (\(results.count))")
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .tracking(1.1)
                                .foregroundStyle(theme.accent)

                            ForEach(results) { sub in
                                Button {
                                    Task { await downloadAndAttach(sub) }
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(sub.title)
                                                .font(.system(size: 23, weight: .semibold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text("\(sub.language) · .\(sub.format.uppercased())")
                                                .font(.system(size: 18, weight: .medium, design: .rounded))
                                                .foregroundStyle(.white.opacity(0.58))
                                        }
                                        Spacer()
                                        if isDownloadingID == sub.id {
                                            ProgressView().tint(theme.accent)
                                        } else {
                                            Image(systemName: "arrow.down.circle.fill")
                                                .font(.system(size: 25))
                                                .foregroundStyle(theme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.015, fillOnFocus: true))
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("DIRECT URL (.SRT / .VTT)")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .tracking(1.1)
                            .foregroundStyle(.white.opacity(0.65))

                        TextField("https://example.com/subtitles.srt", text: $directURLText)
                            .font(.system(size: 23))
                            .autocorrectionDisabled()

                        Button {
                            Task { await loadDirectURL() }
                        } label: {
                            Label("Load Subtitle URL", systemImage: "link")
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.02, fillOnFocus: true))
                        .disabled(directURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 19, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .task {
            if query.isEmpty {
                query = MediaInfoParser.cleanTitleForLookup(initialQuery)
            }
            await performSearch()
        }
        #else
        NavigationStack {
            List {
                Section("Search OpenSubtitles") {
                    TextField("Movie or Series title", text: $query)
                    Picker("Language", selection: $languageCode) {
                        ForEach(languages, id: \.code) { lang in
                            Text(lang.label).tag(lang.code)
                        }
                    }
                    Button {
                        Task { await performSearch() }
                    } label: {
                        HStack {
                            Label("Search Subtitles", systemImage: "magnifyingglass")
                            if isSearching { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isSearching)
                }

                if !results.isEmpty {
                    Section("Results (\(results.count))") {
                        ForEach(results) { sub in
                            Button {
                                Task { await downloadAndAttach(sub) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(sub.title).font(.subheadline).lineLimit(2)
                                        Text("\(sub.language) · .\(sub.format.uppercased())")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isDownloadingID == sub.id {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                            .foregroundStyle(.cyan)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Load by Direct URL (.srt / .vtt)") {
                    TextField("https://example.com/subtitles.srt", text: $directURLText)
                        .autocorrectionDisabled()
                    Button {
                        Task { await loadDirectURL() }
                    } label: {
                        Label("Load Subtitle URL", systemImage: "link")
                    }
                    .disabled(directURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    #if os(iOS)
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Choose Local .srt / .vtt File", systemImage: "folder")
                    }
                    #endif
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("External Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { closeSheet() }
                }
            }
            #if os(iOS)
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [UTType.plainText, UTType.data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let picked = urls.first {
                    let accessed = picked.startAccessingSecurityScopedResource()
                    defer { if accessed { picked.stopAccessingSecurityScopedResource() } }
                    let ext = picked.pathExtension.isEmpty ? "srt" : picked.pathExtension
                    let tempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("ozotv-local-\(UUID().uuidString).\(ext)")
                    if (try? Data(contentsOf: picked).write(to: tempURL)) != nil {
                        onAttachSubtitle(tempURL, picked.lastPathComponent)
                        closeSheet()
                    } else {
                        statusMessage = "Could not read selected subtitle file."
                    }
                }
            }
            #endif
            .task {
                if query.isEmpty {
                    query = MediaInfoParser.cleanTitleForLookup(initialQuery)
                }
                await performSearch()
            }
        }
        #endif
    }

    private func performSearch() async {
        isSearching = true
        statusMessage = nil
        defer { isSearching = false }
        let found = await SubtitleSearchService.search(query: query, imdbID: imdbID, languageCode: languageCode)
        results = found
        if found.isEmpty {
            statusMessage = "No subtitles found. Try another language or paste a direct .srt/.vtt URL."
        }
    }

    private func downloadAndAttach(_ sub: ExternalSubtitleResult) async {
        isDownloadingID = sub.id
        statusMessage = nil
        defer { isDownloadingID = nil }
        do {
            let localURL = try await SubtitleSearchService.downloadToTempFile(from: sub.downloadURL, preferredExtension: sub.format)
            onAttachSubtitle(localURL, "\(sub.language) (\(sub.title))")
            closeSheet()
        } catch {
            statusMessage = "Failed to download subtitle: \(error.localizedDescription)"
        }
    }

    private func loadDirectURL() async {
        let trimmed = directURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            statusMessage = "Enter a valid HTTP/HTTPS subtitle URL."
            return
        }
        statusMessage = "Downloading subtitle…"
        do {
            let ext = url.pathExtension.isEmpty ? "srt" : url.pathExtension
            let localURL = try await SubtitleSearchService.downloadToTempFile(from: url, preferredExtension: ext)
            onAttachSubtitle(localURL, url.lastPathComponent)
            closeSheet()
        } catch {
            statusMessage = "Could not load subtitle URL: \(error.localizedDescription)"
        }
    }
}

// MARK: - Full TV Guide & Catch-Up (Opaque Broadcast Split-Pane on tvOS + Timeline on iOS)

struct TVGuideView: View {
    let store: IPTVStore
    let userLibrary: UserLibraryStore
    let credentials: ProviderCredentials
    let onPlayChannel: (StreamItem, URL?) -> Void
    let onPlayCatchUp: (StreamItem, EPGProgram, URL) -> Void
    #if os(tvOS)
    var onPlayMatchReplay: ((StreamItem, EPGProgram, URL) -> Void)? = nil
    #endif

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    @State private var epgByChannel: [String: [EPGProgram]] = [:]
    @State private var loadingRequests: [String: UUID] = [:]
    @State private var selectedProgramContext: ProgramSelection?
    @State private var timeline = TVGuideTimeline(anchor: .now, hoursBack: 3, hoursAhead: 9, slotMinutes: 30)
    @State private var scrollToNowToken = 0
    @State private var overridingChannel: StreamItem?
    #if os(tvOS)
    private static let tvPageSize = 100
    @State private var selectedFilter = "all"
    @State private var matchday = MatchdaySchedule()
    @State private var matchdayReady = false
    @State private var matchRevision = 0
    @State private var selectedChannelID: String?
    @State private var showCatchUpTab = false
    @State private var visibleChannelCount = tvPageSize
    @FocusState private var focusedChannelRowID: String?
    #else
    @State private var selectedFilter = "favourites"
    #endif

    private struct ProgramSelection: Identifiable {
        let id = UUID()
        let channel: StreamItem
        let program: EPGProgram
    }

    private let baseDark = Color(red: 0.035, green: 0.045, blue: 0.075)

    #if !os(tvOS)
    private let pointsPerMinute: CGFloat = 4.2
    private let channelColumnWidth: CGFloat = 148
    private let rowHeight: CGFloat = 64
    private let rulerHeight: CGFloat = 32
    private let logoSize: CGFloat = 28
    private var titleFont: Font { .caption.weight(.semibold) }
    private var detailFont: Font { .caption2 }

    private var nowSlotIndex: Int {
        let now = Date()
        return timeline.slotDates.lastIndex(where: { $0 <= now }) ?? 0
    }

    private var totalTimelineWidth: CGFloat {
        CGFloat(timeline.totalMinutes) * pointsPerMinute
    }
    #endif

    private var cleanAllLive: [StreamItem] {
        store.liveAllowedChannels(
            hiddenCategoryKeys: userLibrary.hiddenCategoryKeys,
            kidsMode: userLibrary.activeProfile.isKids
        )
    }

    private var filteredChannels: [StreamItem] {
        filteredChannels(from: cleanAllLive)
    }

    private func guideRows(_ channels: [StreamItem], mobileLimit: Int) -> [StreamItem] {
        #if os(tvOS)
        channels
        #else
        Array(channels.prefix(mobileLimit))
        #endif
    }

    private func filteredChannels(from allLive: [StreamItem]) -> [StreamItem] {
        if selectedFilter == "favourites" {
            let favIDs = Set(userLibrary.favourites.filter { $0.section == .live }.map { $0.item.id })
            let favs = allLive.filter { favIDs.contains($0.id) }
            #if os(tvOS)
            return favs
            #else
            if !favs.isEmpty { return favs }
            // Prefer channels that carry an EPG ID or Catch-Up metadata first so the default view has rich schedules
            let withEPGHint = allLive.filter { ($0.epgChannelID?.isEmpty == false) || $0.supportsCatchUp }
            return guideRows(withEPGHint.isEmpty ? allLive : withEPGHint, mobileLimit: 80)
            #endif
        }
        if selectedFilter == "catchup" {
            return guideRows(allLive.filter(\.supportsCatchUp), mobileLimit: 80)
        }
        if selectedFilter.hasPrefix("custom:") {
            let listID = String(selectedFilter.dropFirst("custom:".count))
            if let list = userLibrary.customChannelLists.first(where: { $0.id == listID }) {
                return CustomChannelListManager.resolveItems(for: list, allLiveItems: allLive)
            }
        }
        if selectedFilter == "all" {
            #if os(tvOS)
            return allLive
            #else
            let withEPGHint = allLive.filter { ($0.epgChannelID?.isEmpty == false) || $0.supportsCatchUp }
            let rest = allLive.filter { ($0.epgChannelID?.isEmpty != false) && !$0.supportsCatchUp }
            return guideRows(withEPGHint + rest, mobileLimit: 100)
            #endif
        }
        return guideRows(allLive.filter { $0.categoryID == selectedFilter }, mobileLimit: 100)
    }

    var body: some View {
        #if os(tvOS)
        tvOSGuideBody
            .onAppear {
                store.ensureSmartEPGReady(
                    credentials: credentials,
                    preferredLanguages: userLibrary.tasteProfile.contentLanguages,
                    forPresentedGuide: true
                )
                if selectedChannelID == nil {
                    selectedChannelID = filteredChannels.first?.id
                }
            }
            .onChange(of: selectedFilter) { _, _ in
                showCatchUpTab = false
                selectedChannelID = filteredChannels.first?.id
            }
            .onChange(of: store.lastLibrarySyncDate) { _, savedAt in
                epgByChannel = [:]
                loadingRequests = [:]
                if savedAt != nil {
                    store.ensureSmartEPGReady(
                        credentials: credentials,
                        preferredLanguages: userLibrary.tasteProfile.contentLanguages,
                        forPresentedGuide: true
                    )
                }
            }
            .fullScreenCover(item: $overridingChannel, onDismiss: {
                store.ensureSmartEPGReady(
                    credentials: credentials,
                    preferredLanguages: userLibrary.tasteProfile.contentLanguages,
                    forPresentedGuide: true
                )
            }) { target in
                EPGChannelOverrideSheet(
                    channel: target,
                    store: store,
                    credentials: credentials,
                    onApplied: {
                        epgByChannel[target.id] = nil
                        matchRevision &+= 1
                    }
                )
                .environment(\.appLanguage, lang)
                .environment(\.ozTheme, theme)
            }
            .onExitCommand {
                dismiss()
            }
        #else
        iOSGuideBody
            .onAppear {
                store.ensureSmartEPGReady(
                    credentials: credentials,
                    preferredLanguages: userLibrary.tasteProfile.contentLanguages
                )
            }
            .onChange(of: store.xmltvPrograms.count) { _, _ in
                syncLinkedXMLTVIntoVisibleChannels()
            }
            .onChange(of: store.linkedEPGChannelByStreamID.count) { _, _ in
                syncLinkedXMLTVIntoVisibleChannels()
            }
            .sheet(item: $overridingChannel) { target in
                EPGChannelOverrideSheet(
                    channel: target,
                    store: store,
                    onApplied: {
                        epgByChannel[target.id] = store.xmltvPrograms(for: target) ?? []
                    }
                )
                .environment(\.appLanguage, lang)
                .environment(\.ozTheme, theme)
            }
        #endif
    }

    private func syncLinkedXMLTVIntoVisibleChannels() {
        #if os(tvOS)
        let targetChannels = filteredChannels.prefix(visibleChannelCount)
        #else
        let targetChannels = filteredChannels
        #endif
        for ch in targetChannels {
            if let matched = store.xmltvPrograms(for: ch), !matched.isEmpty {
                epgByChannel[ch.id] = matched
            }
        }
    }

    #if os(tvOS)
    private var tvOSGuideBody: some View {
        let allLive = cleanAllLive
        let channels = filteredChannels(from: allLive)
        let visibleChannels = Array(channels.prefix(visibleChannelCount))
        let selected = visibleChannels.first { $0.id == selectedChannelID } ?? visibleChannels.first
        return ZStack {
            // 100% opaque backdrop so the underlying screen never bleeds through
            baseDark.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                // Top Header + Filter Pills
                HStack(spacing: 18) {
                    Button {
                        dismiss()
                    } label: {
                        Label(L10n.t("Close", language: lang), systemImage: "xmark")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())

                    HStack(spacing: 12) {
                        Image(systemName: "calendar.day.timeline.left")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(theme.accent)
                        Text(L10n.t("TV Guide", language: lang))
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    if store.isLoadingXMLTV {
                        HStack(spacing: 8) {
                            ProgressView().tint(theme.accent)
                            Text("Syncing Guide…")
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }

                    Spacer()

                    if selectedFilter != "matchday" {
                        Text("\(channels.count) \(L10n.t("Channels", language: lang))")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                }
                .padding(.horizontal, 54)
                .padding(.top, 30)
                .focusSection()

                filterStrip(hasCatchUp: allLive.contains(where: \.supportsCatchUp))
                    .focusSection()

                if selectedFilter == "matchday" {
                    matchdayPane(channels: allLive)
                        .padding(.horizontal, 54)
                } else if channels.isEmpty {
                    ContentUnavailableView(
                        "No Channels in This View",
                        systemImage: "tv.slash",
                        description: Text("Switch category filters above to browse live channels.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(alignment: .top, spacing: 30) {
                        // Left Column: Clean Channel List with Inline "On Now" Progress
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 14) {
                                ForEach(visibleChannels) { channel in
                                    tvChannelListRow(channel, isSelected: channel.id == selected?.id)
                                }
                                if visibleChannels.count < channels.count {
                                    Button {
                                        visibleChannelCount = min(channels.count, visibleChannelCount + Self.tvPageSize)
                                    } label: {
                                        Label(
                                            L10n.format("Show more channels ({1} of {2})", visibleChannels.count.formatted(), channels.count.formatted(), language: lang),
                                            systemImage: "plus.circle"
                                        )
                                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 16, verticalPadding: 8))
                                }
                            }
                            .padding(.vertical, 12)
                            .padding(.horizontal, 8)
                        }
                        .frame(width: 620)
                        .focusSection()
                        .onChange(of: selectedFilter) { _, _ in
                            visibleChannelCount = Self.tvPageSize
                        }
                        .onChange(of: focusedChannelRowID) { _, newID in
                            if let newID, newID != selectedChannelID {
                                showCatchUpTab = false
                                selectedChannelID = newID
                            }
                            if let newID,
                               visibleChannelCount < channels.count,
                               let idx = visibleChannels.firstIndex(where: { $0.id == newID }),
                               idx >= visibleChannels.count - 12 {
                                visibleChannelCount = min(channels.count, visibleChannelCount + Self.tvPageSize)
                            }
                        }

                        // Right Column: Focused Channel Schedule & Catch-Up Inspector
                        if let channel = selected {
                            tvChannelScheduleInspector(channel)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .focusSection()
                                .task(id: "\(channel.id)-\(store.lastLibrarySyncDate?.timeIntervalSince1970 ?? 0)-\(matchRevision)") {
                                    await loadEPGIfNeeded(for: channel)
                                }
                        }
                    }
                    .padding(.horizontal, 48)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    private func matchdayPane(channels: [StreamItem]) -> some View {
        let scheduleKey = "\(store.epgLastSyncedAt?.timeIntervalSince1970 ?? 0)|\(store.xmltvPrograms.count)|\(matchRevision)"
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 22) {
                Text(L10n.t("Matchday", language: lang))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                if !matchdayReady || (matchday.isEmpty && store.isLoadingXMLTV) {
                    ProgressView()
                } else if matchday.isEmpty {
                    ContentUnavailableView(L10n.t("No sports listings available", language: lang), systemImage: "sportscourt")
                }
                matchdayEvents(matchday.live, title: "Live Matches", isLive: true)
                matchdayEvents(matchday.upcoming, title: "Upcoming Matches", isLive: false)
                matchdayReplays
            }
            .padding(.vertical, 16)
        }
        .task(id: scheduleKey) {
            matchdayReady = false
            while !Task.isCancelled {
                let snapshots = channels.compactMap { channel -> MatchdaySchedule.ChannelSchedule? in
                    let cached = epgByChannel[channel.id] ?? []
                    var programmes = store.xmltvPrograms(for: channel) ?? cached
                    let now = Date()
                    var seenStarts = Set(programmes.map(\.start))
                    programmes.append(contentsOf: cached.filter {
                        $0.end <= now && CatchUpURLBuilder.isEligible($0, for: channel, now: now)
                            && seenStarts.insert($0.start).inserted
                    })
                    guard !programmes.isEmpty else { return nil }
                    return MatchdaySchedule.ChannelSchedule(channel: channel, programmes: programmes)
                }
                let build = Task.detached(priority: .utility) { MatchdaySchedule.build(from: snapshots) }
                let updated = await withTaskCancellationHandler {
                    await build.value
                } onCancel: {
                    build.cancel()
                }
                guard !Task.isCancelled else { return }
                matchday = updated
                matchdayReady = true
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    @ViewBuilder
    private var matchdayReplays: some View {
        let replays = matchday.replays.filter {
            CatchUpURLBuilder.buildURL(for: $0.channel, program: $0.programme, credentials: credentials) != nil
        }
        if !replays.isEmpty, let onPlayMatchReplay {
            Text(L10n.t("Spoiler-Free Replays", language: lang))
                .font(.system(size: 30, weight: .bold, design: .rounded))
            ForEach(replays) { feed in
                if let url = CatchUpURLBuilder.buildURL(for: feed.channel, program: feed.programme, credentials: credentials) {
                    Button {
                        onPlayMatchReplay(feed.channel, feed.programme, url)
                    } label: {
                        Label(feed.programme.start.formatted(date: .abbreviated, time: .shortened), systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary))
                    .accessibilityHint(L10n.t("Watch Replay", language: lang))
                }
            }
        }
    }

    @ViewBuilder
    private func matchdayEvents(_ events: [MatchdaySchedule.Event], title: String, isLive: Bool) -> some View {
        if !events.isEmpty {
            Text(L10n.t(title, language: lang))
                .font(.system(size: 30, weight: .bold, design: .rounded))
            ForEach(events) { event in
                VStack(alignment: .leading, spacing: 10) {
                    Text(event.title)
                        .font(.system(size: 27, weight: .bold))
                        .lineLimit(2)
                    Text(event.kickoff.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                    if isLive {
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(event.feeds) { feed in
                                    Button(feed.channel.name) {
                                        dismiss()
                                        onPlayChannel(feed.channel, nil)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary))
                                }
                            }
                            .padding(4)
                        }
                        .focusSection()
                    } else if let feed = event.feeds.first {
                        let reminded = userLibrary.hasReminder(for: feed.programme.id)
                        Button {
                            let url = store.playbackURL(for: feed.channel, section: .live, server: credentials.server, username: credentials.username, password: credentials.password)
                            userLibrary.toggleReminder(for: feed.programme, channel: feed.channel, streamURL: url)
                        } label: {
                            Label(L10n.t(reminded ? "Cancel Reminder" : "Remind Me", language: lang), systemImage: reminded ? "bell.slash" : "bell")
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func tvChannelListRow(_ channel: StreamItem, isSelected: Bool) -> some View {
        let currentProgram = store.currentProgram(for: channel)
            ?? epgByChannel[channel.id].flatMap { EPGNowNext.resolve(from: $0, at: .now).current }
        return Button {
            let url = store.playbackURL(
                for: channel,
                section: .live,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
            dismiss()
            onPlayChannel(channel, url)
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                    OzResilientImage(urls: [channel.artwork], contentMode: .fit) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 28))
                            .foregroundStyle(theme.accent)
                    }
                    .padding(7)
                }
                .frame(width: 78, height: 54)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(channel.name)
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if channel.supportsCatchUp {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(theme.accent)
                        }
                    }

                    if let current = currentProgram {
                        Text(current.title)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .lineLimit(1)
                        ProgressView(value: current.progress(at: .now) ?? 0.5)
                            .tint(theme.accent)
                    } else if loadingRequests[channel.id] != nil {
                        Text("Checking schedule…")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                    } else if let cat = store.categoryName(for: channel, in: .live) {
                        Text(cat)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.54))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? theme.accent.opacity(0.18) : Color.white.opacity(0.07))
            )
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.02, fillOnFocus: true))
        .focused($focusedChannelRowID, equals: channel.id)
        .contextMenu {
            Button {
                overridingChannel = channel
            } label: {
                Label("Match EPG Channel…", systemImage: "wand.and.stars")
            }
        }
    }

    private func tvChannelScheduleInspector(_ channel: StreamItem) -> some View {
        let now = Date()
        let fallback = epgByChannel[channel.id].flatMap { attempted in
            attempted.isEmpty ? store.xmltvPrograms(for: channel, allowingPublicFallback: true) : attempted
        }
        let rawPrograms = store.xmltvPrograms(for: channel) ?? fallback ?? []
        let allPrograms = rawPrograms.sorted { $0.start < $1.start }
        let liveAndUpcoming = allPrograms.filter { $0.end > now }
        func archive(_ programs: [EPGProgram]) -> [EPGProgram] {
            programs.filter { $0.end <= now && CatchUpURLBuilder.isEligible($0, for: channel, now: now) }
                .sorted { $0.start > $1.start }
        }
        let primaryArchive = archive(allPrograms)
        let catchUpPrograms = primaryArchive.isEmpty ? archive(epgByChannel[channel.id] ?? []) : primaryArchive
        let displayedPrograms = showCatchUpTab && !catchUpPrograms.isEmpty ? catchUpPrograms : liveAndUpcoming
        let isLoading = (store.isLoadingXMLTV || loadingRequests[channel.id] != nil) && displayedPrograms.isEmpty
        let isFav = userLibrary.isFavourite(channel, in: .live)

        return VStack(alignment: .leading, spacing: 20) {
            // Selected Channel Header Card
            HStack(spacing: 22) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                    OzResilientImage(urls: [channel.artwork], contentMode: .fit) {
                        Image(systemName: "tv.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(theme.accent)
                    }
                    .padding(12)
                }
                .frame(width: 124, height: 84)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if let cat = store.categoryName(for: channel, in: .live) {
                            Text(cat.uppercased())
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(theme.accent, in: Capsule())
                                .lineLimit(1)
                        }
                        if channel.supportsCatchUp {
                            Label("Catch-Up", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Text(channel.name)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Spacer(minLength: 16)

                Button {
                    let url = store.playbackURL(
                        for: channel,
                        section: .live,
                        server: credentials.server,
                        username: credentials.username,
                        password: credentials.password
                    )
                    dismiss()
                    onPlayChannel(channel, url)
                } label: {
                    Label(L10n.t("Watch Fullscreen", language: lang), systemImage: "play.fill")
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(theme.accent, in: Capsule())
                }
                .buttonStyle(OzPillButtonStyle())

                Button {
                    overridingChannel = channel
                } label: {
                    Label("Match EPG", systemImage: "wand.and.stars")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.11), in: Capsule())
                }
                .buttonStyle(OzPillButtonStyle())

                Button {
                    userLibrary.toggleFavourite(channel, in: .live) { item, sec in
                        store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                    }
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(isFav ? .pink : .white)
                        .frame(width: 50, height: 50)
                        .background(Color.white.opacity(0.11), in: Circle())
                }
                .buttonStyle(OzPillButtonStyle())
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            )

            if !catchUpPrograms.isEmpty {
                HStack(spacing: 14) {
                    Button {
                        showCatchUpTab = false
                    } label: {
                        Text("Live & Upcoming (\(liveAndUpcoming.count))")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(!showCatchUpTab ? .black : .white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(!showCatchUpTab ? theme.accent : Color.white.opacity(0.10)))
                    }
                    .buttonStyle(OzPillButtonStyle())

                    Button {
                        showCatchUpTab = true
                    } label: {
                        Label("Catch-Up Replay (\(catchUpPrograms.count))", systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(showCatchUpTab ? .black : .white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(showCatchUpTab ? theme.accent : Color.white.opacity(0.10)))
                    }
                    .buttonStyle(OzPillButtonStyle())
                    Spacer()
                }
            }

            if isLoading {
                VStack(spacing: 16) {
                    ProgressView().tint(theme.accent)
                    Text("Loading broadcast schedule…")
                        .font(.system(size: 28, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayedPrograms.isEmpty {
                VStack(spacing: 18) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Text(L10n.t("No schedule available", language: lang))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(L10n.t("You can still watch this channel live.", language: lang))
                        .font(.system(size: 25, weight: .regular))
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 680)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 14) {
                        ForEach(displayedPrograms) { prog in
                            let airing = prog.start <= now && prog.end > now
                            let isFuture = prog.start > now
                            let hasAlert = userLibrary.hasReminder(for: prog.id)
                            let catchUpURL = (prog.end <= now && CatchUpURLBuilder.isEligible(prog, for: channel, now: now))
                                ? CatchUpURLBuilder.buildURL(for: channel, program: prog, credentials: credentials)
                                : nil
                            let liveChannelURL = store.playbackURL(
                                for: channel,
                                section: .live,
                                server: credentials.server,
                                username: credentials.username,
                                password: credentials.password
                            )
                            Button {
                                if let catchUpURL {
                                    dismiss()
                                    onPlayCatchUp(channel, prog, catchUpURL)
                                } else if isFuture {
                                    userLibrary.toggleReminder(for: prog, channel: channel, streamURL: liveChannelURL)
                                } else {
                                    dismiss()
                                    onPlayChannel(channel, liveChannelURL)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 12) {
                                        if airing {
                                            Text(prog.isLiveBroadcast ? "LIVE" : "ON NOW")
                                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 3)
                                                .background(Color.green, in: Capsule())
                                        } else if catchUpURL != nil {
                                            Label("REPLAY", systemImage: "clock.arrow.circlepath")
                                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 3)
                                                .background(theme.accent, in: Capsule())
                                        }
                                        if let cat = prog.category, !cat.isEmpty {
                                            Text(cat.uppercased())
                                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                                .foregroundStyle(theme.accent)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 2)
                                                .background(theme.accent.opacity(0.16), in: Capsule())
                                        }
                                        Text("\(prog.start.formatted(date: .omitted, time: .shortened)) – \(prog.end.formatted(date: .omitted, time: .shortened))")
                                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.white.opacity(0.75))
                                        Spacer()
                                        if airing || catchUpURL != nil {
                                            Image(systemName: "play.circle.fill")
                                                .font(.system(size: 32, weight: .bold))
                                                .foregroundStyle(airing ? .green : theme.accent)
                                        } else if isFuture {
                                            Label(hasAlert ? "Alert Set" : "Alert at Start", systemImage: hasAlert ? "bell.fill" : "bell")
                                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                                .foregroundStyle(hasAlert ? .black : .white.opacity(0.85))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 5)
                                                .background(hasAlert ? Color.yellow : Color.white.opacity(0.10), in: Capsule())
                                        }
                                    }

                                    Text(prog.title)
                                        .font(.system(size: 29, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)

                                    if let sub = prog.subtitle, !sub.isEmpty {
                                        Text(sub)
                                            .font(.system(size: 23, weight: .semibold))
                                            .foregroundStyle(theme.accent.opacity(0.92))
                                            .lineLimit(1)
                                    }

                                    if !prog.description.isEmpty {
                                        Text(prog.description)
                                            .font(.system(size: 23))
                                            .foregroundStyle(.white.opacity(0.68))
                                            .lineLimit(2)
                                    }

                                    if airing, let p = prog.progress(at: now) {
                                        ProgressView(value: p)
                                            .tint(theme.accent)
                                    }
                                }
                                .padding(20)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(airing ? theme.accent.opacity(0.16) : Color.white.opacity(0.06))
                                )
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.02, fillOnFocus: true))
                            .contextMenu {
                                Button {
                                    dismiss()
                                    onPlayChannel(channel, liveChannelURL)
                                } label: {
                                    Label("Watch Channel Live", systemImage: "play.fill")
                                }
                                if airing, now.timeIntervalSince(prog.start) >= 120,
                                   CatchUpURLBuilder.isEligible(prog, for: channel, now: now),
                                   let startOverURL = CatchUpURLBuilder.buildURL(for: channel, program: prog, credentials: credentials) {
                                    Button {
                                        dismiss()
                                        onPlayCatchUp(channel, prog, startOverURL)
                                    } label: {
                                        Label(L10n.t("Start Over", language: lang), systemImage: "arrow.counterclockwise")
                                    }
                                }
                                if isFuture {
                                    Button {
                                        userLibrary.toggleReminder(for: prog, channel: channel, streamURL: liveChannelURL)
                                    } label: {
                                        Label(hasAlert ? "Cancel Kickoff Alert" : "Alert When Starting", systemImage: hasAlert ? "bell.slash" : "bell.fill")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }
            }
        }
    }
    #endif

    #if !os(tvOS)
    private var iOSGuideBody: some View {
        NavigationStack {
            ZStack {
                baseDark.ignoresSafeArea()

                VStack(spacing: 0) {
                    filterStrip(hasCatchUp: cleanAllLive.contains(where: \.supportsCatchUp))
                        .padding(.vertical, 8)
                    Divider().overlay(Color.white.opacity(0.12))

                    if filteredChannels.isEmpty {
                        ContentUnavailableView(
                            "No Channels in This View",
                            systemImage: "tv.slash",
                            description: Text("Try switching categories or adding favourite live channels.")
                        )
                    } else {
                        ScrollView(.vertical) {
                            HStack(alignment: .top, spacing: 0) {
                                LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                                    Section {
                                        ForEach(filteredChannels) { channel in
                                            channelHeaderCell(channel)
                                                .task(id: channel.id) {
                                                    await loadEPGIfNeeded(for: channel)
                                                }
                                        }
                                    } header: {
                                        Text("Channel")
                                            .font(detailFont.weight(.bold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 12)
                                            .frame(width: channelColumnWidth, height: rulerHeight, alignment: .leading)
                                            .background(Color(red: 0.07, green: 0.09, blue: 0.14))
                                    }
                                }
                                .frame(width: channelColumnWidth)

                                ScrollViewReader { hProxy in
                                    ScrollView(.horizontal) {
                                        VStack(alignment: .leading, spacing: 0) {
                                            HStack(spacing: 0) {
                                                ForEach(Array(timeline.slotDates.enumerated()), id: \.offset) { idx, _ in
                                                    Color.clear
                                                        .frame(width: CGFloat(timeline.slotMinutes) * pointsPerMinute, height: 1)
                                                        .id("slot-\(idx)")
                                                }
                                            }
                                            LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                                                Section {
                                                    ForEach(filteredChannels) { channel in
                                                        timelineRow(channel)
                                                    }
                                                } header: {
                                                    timeRulerTrack
                                                }
                                            }
                                        }
                                        .frame(width: totalTimelineWidth, alignment: .leading)
                                    }
                                    .onAppear {
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                            hProxy.scrollTo("slot-\(nowSlotIndex)", anchor: .leading)
                                        }
                                    }
                                    .onChange(of: scrollToNowToken) { _, _ in
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            hProxy.scrollTo("slot-\(nowSlotIndex)", anchor: .leading)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("TV Guide & Catch-Up")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        timeline = TVGuideTimeline(anchor: .now, hoursBack: 3, hoursAhead: 9, slotMinutes: 30)
                        scrollToNowToken += 1
                    } label: {
                        Label("Now", systemImage: "clock")
                    }
                }
            }
            .sheet(item: $selectedProgramContext) { ctx in
                programActionSheet(channel: ctx.channel, program: ctx.program)
            }
        }
    }
    #endif

    private func filterStrip(hasCatchUp: Bool) -> some View {
        #if os(tvOS)
        let categories = store.liveVisibleCategories(
            pinnedCategoryKeys: userLibrary.pinnedCategoryKeys,
            hiddenCategoryKeys: userLibrary.hiddenCategoryKeys,
            includeHidden: false,
            kidsMode: userLibrary.activeProfile.isKids
        )
        #else
        let categories = Array((store.categories[.live] ?? []).prefix(25))
        #endif
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                filterChip(id: "favourites", title: "Favourites", icon: "star.fill")
                filterChip(id: "all", title: "All Channels", icon: "tv")
                #if os(tvOS)
                filterChip(id: "matchday", title: L10n.t("Matchday", language: lang), icon: "sportscourt")
                #endif
                if hasCatchUp {
                    filterChip(id: "catchup", title: "Catch-Up Ready", icon: "clock.arrow.circlepath")
                }
                ForEach(userLibrary.customChannelLists) { list in
                    filterChip(id: "custom:\(list.id)", title: list.name, icon: "list.bullet")
                }
                ForEach(categories) { cat in
                    if !HiddenCategories.contains(userLibrary.hiddenCategoryKeys, section: .live, categoryID: cat.id) {
                        filterChip(id: cat.id, title: cat.name, icon: nil)
                    }
                }
            }
            #if os(tvOS)
            .padding(.horizontal, 54)
            .padding(.vertical, 6)
            #else
            .padding(.horizontal, 16)
            #endif
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollClipDisabled()
    }

    private func filterChip(id: String, title: String, icon: String?) -> some View {
        let active = selectedFilter == id
        return Button {
            selectedFilter = id
        } label: {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            #if os(tvOS)
            .font(.system(size: 23, weight: .bold, design: .rounded))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(active ? theme.accent : Color.white.opacity(0.10), in: Capsule())
            .foregroundStyle(active ? .black : .white)
            #else
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? Color.cyan : Color.white.opacity(0.12), in: Capsule())
            .foregroundStyle(active ? .black : .primary)
            #endif
        }
        #if os(tvOS)
        .buttonStyle(OzPillButtonStyle())
        #else
        .buttonStyle(.plain)
        #endif
    }

    #if !os(tvOS)
    private var timeRulerTrack: some View {
        let nowX = CGFloat(timeline.xOffset(for: .now, pointsPerMinute: Double(pointsPerMinute)))
        return ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(Array(timeline.slotDates.enumerated()), id: \.offset) { idx, slot in
                    Text(slot.formatted(date: .omitted, time: .shortened))
                        .font(detailFont.weight(.semibold))
                        .foregroundStyle(idx == nowSlotIndex ? .cyan : .secondary)
                        .frame(width: CGFloat(timeline.slotMinutes) * pointsPerMinute, alignment: .leading)
                        .padding(.leading, 6)
                }
            }
            Rectangle()
                .fill(Color.red)
                .frame(width: 2, height: rulerHeight)
                .offset(x: nowX)
        }
        .frame(width: totalTimelineWidth, height: rulerHeight, alignment: .leading)
        .background(Color(red: 0.07, green: 0.09, blue: 0.14))
    }

    private func channelHeaderCell(_ channel: StreamItem) -> some View {
        Button {
            let url = store.playbackURL(
                for: channel,
                section: .live,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
            dismiss()
            onPlayChannel(channel, url)
        } label: {
            HStack(spacing: 10) {
                if let logo = channel.artwork {
                    OzResilientImage(urls: [logo], contentMode: .fit) {
                        Image(systemName: "tv")
                            .font(detailFont)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: logoSize, height: logoSize)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name)
                        .font(titleFont)
                        .lineLimit(2)
                    if channel.supportsCatchUp {
                        Label("Catch-Up", systemImage: "clock.arrow.circlepath")
                            .font(detailFont)
                            .foregroundStyle(.cyan)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: channelColumnWidth, height: rowHeight, alignment: .leading)
            .background(Color.white.opacity(0.06))
        }
        .buttonStyle(.plain)
        .frame(width: channelColumnWidth, height: rowHeight)
        .clipped()
        .contextMenu {
            Button {
                overridingChannel = channel
            } label: {
                Label("Match EPG Channel…", systemImage: "wand.and.stars")
            }
        }
    }

    private func timelineRow(_ channel: StreamItem) -> some View {
        let effectivePrograms = epgByChannel[channel.id] ?? store.xmltvPrograms(for: channel) ?? []
        let programs = timeline.visiblePrograms(from: effectivePrograms)
        let nowX = CGFloat(timeline.xOffset(for: .now, pointsPerMinute: Double(pointsPerMinute)))

        return ZStack(alignment: .leading) {
            if programs.isEmpty {
                HStack(spacing: 6) {
                    if loadingRequests[channel.id] != nil {
                        ProgressView().controlSize(.mini)
                        Text("Loading guide…").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("Tap channel on left to watch live")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 12)
            } else {
                ForEach(programs) { prog in
                    if let frame = timeline.clampedFrame(for: prog, pointsPerMinute: Double(pointsPerMinute)) {
                        programCell(channel: channel, program: prog, width: CGFloat(frame.width))
                            .offset(x: CGFloat(frame.x))
                    }
                }
            }
            Rectangle()
                .fill(Color.red.opacity(0.85))
                .frame(width: 2, height: rowHeight)
                .offset(x: nowX)
                .allowsHitTesting(false)
        }
        .frame(width: totalTimelineWidth, height: rowHeight, alignment: .leading)
        .background(Color.white.opacity(0.03))
    }

    private func programCell(channel: StreamItem, program: EPGProgram, width: CGFloat) -> some View {
        let now = Date()
        let isAiring = program.start <= now && program.end > now
        let isPast = program.end <= now
        let canCatchUp = CatchUpURLBuilder.isEligible(program, for: channel, now: now)
        let hasRem = userLibrary.hasReminder(for: program.id)

        return Button {
            selectedProgramContext = ProgramSelection(channel: channel, program: program)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if isAiring {
                        Circle().fill(.red).frame(width: 8, height: 8)
                    } else if canCatchUp && isPast {
                        Image(systemName: "clock.arrow.circlepath").font(detailFont).foregroundStyle(.cyan)
                    } else if hasRem {
                        Image(systemName: "bell.fill").font(detailFont).foregroundStyle(.yellow)
                    }
                    Text(program.title)
                        .font(titleFont)
                        .lineLimit(1)
                }
                Text("\(program.start.formatted(date: .omitted, time: .shortened)) – \(program.end.formatted(date: .omitted, time: .shortened))")
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: max(width - 2, 26), height: rowHeight - 6, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isAiring ? Color.cyan.opacity(0.24) : (isPast ? Color.white.opacity(0.05) : Color.white.opacity(0.10)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isAiring ? Color.cyan.opacity(0.75) : Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func programActionSheet(channel: StreamItem, program: EPGProgram) -> some View {
        let now = Date()
        let isAiring = program.start <= now && program.end > now
        let isFuture = program.start > now
        let canCatchUp = CatchUpURLBuilder.isEligible(program, for: channel, now: now)
        let catchUpURL = canCatchUp ? CatchUpURLBuilder.buildURL(for: channel, program: program, credentials: credentials) : nil
        let isReminded = userLibrary.hasReminder(for: program.id)

        return NavigationStack {
            List {
                Section(channel.name) {
                    Text(program.title).font(.headline)
                    Text("\(program.start.formatted(date: .abbreviated, time: .shortened)) – \(program.end.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !program.description.isEmpty {
                        Text(program.description).font(.body)
                    }
                }
                Section {
                    if isAiring {
                        Button {
                            let url = store.playbackURL(
                                for: channel,
                                section: .live,
                                server: credentials.server,
                                username: credentials.username,
                                password: credentials.password
                            )
                            selectedProgramContext = nil
                            dismiss()
                            onPlayChannel(channel, url)
                        } label: {
                            Label("Watch Live Now", systemImage: "play.fill")
                        }
                    }
                    if let catchUpURL {
                        Button {
                            selectedProgramContext = nil
                            dismiss()
                            onPlayCatchUp(channel, program, catchUpURL)
                        } label: {
                            Label("Play Catch-Up Replay", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    if isFuture {
                        Button {
                            let url = store.playbackURL(
                                for: channel,
                                section: .live,
                                server: credentials.server,
                                username: credentials.username,
                                password: credentials.password
                            )
                            userLibrary.toggleReminder(for: program, channel: channel, streamURL: url)
                        } label: {
                            Label(
                                isReminded ? "Cancel Program Reminder" : "Remind Me (5 min before)",
                                systemImage: isReminded ? "bell.slash" : "bell.badge.fill"
                            )
                        }
                    }
                }
            }
            .navigationTitle("Program Details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { selectedProgramContext = nil }
                }
            }
        }
    }
    #endif

    private func loadEPGIfNeeded(for channel: StreamItem) async {
        if let existing = epgByChannel[channel.id], !existing.isEmpty { return }
        #if os(tvOS)
        let includeArchive = channel.supportsCatchUp
        #else
        guard loadingRequests[channel.id] == nil else { return }
        let includeArchive = false
        #endif
        let requestID = UUID()
        loadingRequests[channel.id] = requestID
        defer { if loadingRequests[channel.id] == requestID { loadingRequests[channel.id] = nil } }
        let programs = await store.fetchFullEPG(for: channel, credentials: credentials, includeArchive: includeArchive)
        guard !Task.isCancelled, loadingRequests[channel.id] == requestID else { return }
        epgByChannel[channel.id] = programs
    }
}

// MARK: - Manual EPG Channel Override Sheet

struct EPGChannelOverrideSheet: View {
    let channel: StreamItem
    let store: IPTVStore
    var credentials: ProviderCredentials? = nil
    var onApplied: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang
    @State private var searchText: String = ""
    @State private var siblingCount: Int = 1

    private var currentOverrideID: String? {
        #if os(tvOS)
        credentials.flatMap { store.tvGuideOptions(for: $0).manualChannelIDs[channel.id] }
        #else
        let catName = store.categoryName(for: channel, in: .live)
        return ManualEPGOverrideStore.resolveOverride(for: channel, categoryName: catName, in: store.manualEPGOverrides)
        #endif
    }

    private var channelOffsetMinutes: Int {
        store.channelOffsetMinutes(for: channel)
    }

    private var candidateDescriptors: [XMLTVChannelDescriptor] {
        let all = store.xmltvChannelDescriptors
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(all.prefix(120))
        }
        let queryTokens = trimmed
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        let matches = all.compactMap { desc -> (XMLTVChannelDescriptor, Int)? in
            let primary = (desc.displayNames.first ?? desc.id).lowercased()
            let haystack = (desc.displayNames + [desc.id]).joined(separator: " ").lowercased()
            if primary == trimmed.lowercased() {
                return (desc, 100)
            }
            if primary.hasPrefix(trimmed.lowercased()) {
                return (desc, 85)
            }
            if haystack.contains(trimmed.lowercased()) {
                return (desc, 70)
            }
            if !queryTokens.isEmpty && queryTokens.allSatisfy({ haystack.contains($0) }) {
                return (desc, 55)
            }
            return nil
        }
        return Array(matches.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return (lhs.0.displayNames.first ?? lhs.0.id) < (rhs.0.displayNames.first ?? rhs.0.id)
        }.prefix(120).map(\.0))
    }

    var body: some View {
        #if os(tvOS)
        OzTVModalShell(
            style: .inspector(width: 800),
            title: "Match EPG Schedule",
            subtitle: channel.name,
            onClose: { dismiss() },
            trailingHeader: {
                if currentOverrideID != nil {
                    Button {
                        store.setManualEPGOverride(for: channel, epgChannelID: nil, credentials: credentials)
                        onApplied()
                        dismiss()
                    } label: {
                        Label(L10n.t("Use Provider Match", language: lang), systemImage: "arrow.counterclockwise")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Label("Time Shift: \(EPGOffsetFormatter.label(forMinutes: channelOffsetMinutes))", systemImage: "clock.badge.checkmark")
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                    Button {
                        store.setChannelEPGOffset(for: channel, minutes: max(-720, channelOffsetMinutes - 30))
                        onApplied()
                    } label: {
                        Text("−30m")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())

                    Button {
                        store.setChannelEPGOffset(for: channel, minutes: min(720, channelOffsetMinutes + 30))
                        onApplied()
                    } label: {
                        Text("+30m")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())

                    if channelOffsetMinutes != 0 {
                        Button {
                            store.setChannelEPGOffset(for: channel, minutes: 0)
                            onApplied()
                        } label: {
                            Text("0m")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(theme.accent, in: Capsule())
                        }
                        .buttonStyle(OzPillButtonStyle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 21))
                        .foregroundStyle(.white.opacity(0.60))
                    TextField("Search EPG channels (e.g. beIN Sports 1, Sky Sports)…", text: $searchText)
                        .font(.system(size: 23))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if candidateDescriptors.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "calendar.badge.exclamationmark")
                            .font(.system(size: 42))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(store.xmltvChannelDescriptors.isEmpty
                             ? "Loading Regional EPG Pack in the background…"
                             : "No EPG channels matched \"\(searchText)\"")
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            let effectiveDelta = store.effectiveEPGOffsetMinutes(for: channel)
                            let queryDate = effectiveDelta == 0 ? Date.now : Date.now.addingTimeInterval(TimeInterval(-effectiveDelta * 60))
                            ForEach(candidateDescriptors, id: \.id) { desc in
                                let primaryName = desc.displayNames.first ?? desc.id
                                let key = desc.id.lowercased()
                                let rawCurrent = EPGNowNext.resolve(from: store.xmltvPrograms[key] ?? [], at: queryDate).current
                                let liveNow = effectiveDelta == 0 ? rawCurrent : rawCurrent?.shifted(byMinutes: effectiveDelta)
                                let isSelected = currentOverrideID?.lowercased() == key

                                Button {
                                    store.setManualEPGOverride(for: channel, epgChannelID: desc.id, credentials: credentials)
                                    onApplied()
                                    dismiss()
                                } label: {
                                    HStack(spacing: 14) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 8) {
                                                Text(primaryName)
                                                    .font(.system(size: 23, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(desc.id)
                                                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(.white.opacity(0.48))
                                                    .lineLimit(1)
                                            }
                                            if let liveNow {
                                                Text("ON NOW: \(liveNow.title)")
                                                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(theme.accent)
                                                    .lineLimit(1)
                                            } else {
                                                let count = store.xmltvPrograms[key]?.count ?? 0
                                                Text("\(count) scheduled programs")
                                                    .font(.system(size: 18, weight: .medium, design: .rounded))
                                                    .foregroundStyle(.white.opacity(0.50))
                                            }
                                        }
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 25))
                                                .foregroundStyle(theme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(isSelected ? theme.accent.opacity(0.20) : Color.white.opacity(0.07))
                                    )
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.01, fillOnFocus: true))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .onAppear {
            let fp = ChannelFingerprint.build(rawName: channel.name)
            if !fp.coreKey.isEmpty {
                searchText = fp.coreKey
            }
        }
        #else
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Match EPG Schedule")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        HStack(spacing: 8) {
                            Text(channel.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                            if siblingCount > 1 {
                                Text("· Syncs \(siblingCount) streams")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.62))
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer()
                    if currentOverrideID != nil {
                        Button {
                            store.setManualEPGOverride(for: channel, epgChannelID: nil)
                            onApplied()
                            dismiss()
                        } label: {
                            Label("Auto", systemImage: "arrow.counterclockwise")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                // Per-Channel Time-Shift Offset Bar (-30m / +30m / Reset)
                HStack(spacing: 12) {
                    Label("Time Shift: \(EPGOffsetFormatter.label(forMinutes: channelOffsetMinutes))", systemImage: "clock.badge.checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                    Button {
                        store.setChannelEPGOffset(for: channel, minutes: max(-720, channelOffsetMinutes - 30))
                        onApplied()
                    } label: {
                        Text("−30m")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.setChannelEPGOffset(for: channel, minutes: min(720, channelOffsetMinutes + 30))
                        onApplied()
                    } label: {
                        Text("+30m")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if channelOffsetMinutes != 0 {
                        Button {
                            store.setChannelEPGOffset(for: channel, minutes: 0)
                            onApplied()
                        } label: {
                            Text("0m")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(theme.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.60))
                    TextField("Search EPG channels (e.g. beIN Sports 1, Sky Sports, MBC)…", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                )

                if candidateDescriptors.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "calendar.badge.exclamationmark")
                            .font(.system(size: 42))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(store.xmltvChannelDescriptors.isEmpty
                             ? "Loading Regional EPG Pack in the background…"
                             : "No EPG channels matched \"\(searchText)\"")
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            let effectiveDelta = store.effectiveEPGOffsetMinutes(for: channel)
                            let queryDate = effectiveDelta == 0 ? Date.now : Date.now.addingTimeInterval(TimeInterval(-effectiveDelta * 60))
                            ForEach(candidateDescriptors, id: \.id) { desc in
                                let primaryName = desc.displayNames.first ?? desc.id
                                let key = desc.id.lowercased()
                                let rawCurrent = EPGNowNext.resolve(from: store.xmltvPrograms[key] ?? [], at: queryDate).current
                                let liveNow = effectiveDelta == 0 ? rawCurrent : rawCurrent?.shifted(byMinutes: effectiveDelta)
                                let isSelected = currentOverrideID?.lowercased() == key

                                Button {
                                    store.setManualEPGOverride(for: channel, epgChannelID: desc.id)
                                    onApplied()
                                    dismiss()
                                } label: {
                                    HStack(spacing: 16) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                Text(primaryName)
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(desc.id)
                                                    .font(.caption.monospaced())
                                                    .foregroundStyle(.white.opacity(0.48))
                                                    .lineLimit(1)
                                            }
                                            if let liveNow {
                                                Text("ON NOW: \(liveNow.title)")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(theme.accent)
                                                    .lineLimit(1)
                                            } else {
                                                let count = store.xmltvPrograms[key]?.count ?? 0
                                                Text("\(count) scheduled programs")
                                                    .font(.caption)
                                                    .foregroundStyle(.white.opacity(0.50))
                                            }
                                        }
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(theme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(isSelected ? theme.accent.opacity(0.20) : Color.white.opacity(0.07))
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .padding(22)
        }
        .onAppear {
            let fp = ChannelFingerprint.build(rawName: channel.name)
            if !fp.coreKey.isEmpty {
                searchText = fp.coreKey
            }
            siblingCount = store.siblingChannels(for: channel).count
        }
        #endif
    }
}

// MARK: - Regional EPG Packs & Coverage Manager Sheet

struct EPGRegionalPacksSheet: View {
    let store: IPTVStore
    let credentials: ProviderCredentials
    let preferredLanguages: [String]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang

    private var realLiveCount: Int {
        store.realLiveChannelCount > 0 ? store.realLiveChannelCount : (store.items[.live]?.count ?? 0)
    }

    private var matchedLiveCount: Int {
        store.linkedEPGChannelByStreamID.count
    }

    var body: some View {
        #if os(tvOS)
        let selectedIDs = store.tvGuideOptions(for: credentials).publicPackIDs
        OzTVModalShell(
            style: .fullScreen,
            title: L10n.t("Guide Sources", language: lang),
            subtitle: L10n.t("Optional public feeds fill gaps without replacing your main guide.", language: lang),
            onClose: { dismiss() },
            trailingHeader: {
                Button {
                    store.ensureSmartEPGReady(
                        credentials: credentials,
                        preferredLanguages: preferredLanguages,
                        forceRefresh: true
                    )
                } label: {
                    Label(L10n.t(store.isLoadingXMLTV ? "Refreshing…" : "Refresh Now", language: lang), systemImage: "arrow.clockwise")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(theme.accent, in: Capsule())
                }
                .disabled(store.isLoadingXMLTV)
                .buttonStyle(OzPillButtonStyle())
            }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if let synced = store.epgLastSyncedAt {
                    Text("\(matchedLiveCount) / \(realLiveCount) · \(synced.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 19, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                        .padding(.horizontal, 54)
                }

                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)],
                        spacing: 14
                    ) {
                        ForEach(PublicEPGPackCatalog.allPacks) { pack in
                            let selected = selectedIDs.contains(pack.id)
                            Button {
                                var updated = store.tvGuideOptions(for: credentials).publicPackIDs
                                if updated.contains(pack.id) {
                                    updated.remove(pack.id)
                                } else {
                                    updated.insert(pack.id)
                                }
                                store.setSelectedEPGPackIDs(updated, credentials: credentials, preferredLanguages: preferredLanguages)
                            } label: {
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(pack.title)
                                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(pack.url.host ?? "XMLTV Pack")
                                            .font(.system(size: 17, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.white.opacity(0.48))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if selected {
                                        Text(L10n.t("On", language: lang))
                                            .font(.system(size: 17, weight: .bold, design: .rounded))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(theme.accent, in: Capsule())
                                    }
                                }
                                .padding(18)
                                .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(selected ? theme.accent.opacity(0.16) : Color.white.opacity(0.06))
                                )
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.015, fillOnFocus: true))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 12)
                }
            }
        }
        #else
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Smart EPG & Regional Packs")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("\(matchedLiveCount) / \(realLiveCount) linked · \(store.xmltvChannelDescriptors.count) cached")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.accent)
                    }
                    Spacer()
                    Button {
                        store.ensureSmartEPGReady(
                            credentials: credentials,
                            preferredLanguages: preferredLanguages,
                            forceRefresh: true
                        )
                    } label: {
                        Label(store.isLoadingXMLTV ? "Syncing…" : "Refresh", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(theme.accent, in: Capsule())
                    }
                    .disabled(store.isLoadingXMLTV)
                    .buttonStyle(.plain)

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                if let synced = store.epgLastSyncedAt {
                    Text("Last updated \(synced.formatted(date: .abbreviated, time: .shortened)) · Synced via iCloud")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.58))
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        let isAuto = store.selectedEPGPackIDs.isEmpty
                        Button {
                            store.setSelectedEPGPackIDs([], credentials: credentials, preferredLanguages: preferredLanguages)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Automatic (Recommended)")
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(.white)
                                    Text("Picks regional & sports packs from your Live categories and Taste languages")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                                Spacer()
                                if isAuto {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .padding(16)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(isAuto ? theme.accent.opacity(0.20) : Color.white.opacity(0.07))
                            )
                        }
                        .buttonStyle(.plain)

                        ForEach(PublicEPGPackCatalog.allPacks) { pack in
                            let selected = store.selectedEPGPackIDs.contains(pack.id)
                            let activeInAuto = isAuto && store.activeEPGPackNames.contains(pack.title)
                            Button {
                                var updated = store.selectedEPGPackIDs
                                if isAuto {
                                    let currentAuto = PublicEPGPackCatalog.recommendedPacks(
                                        liveCategories: store.categories[.live] ?? [],
                                        sampleLiveItems: Array((store.items[.live] ?? []).prefix(250)),
                                        preferredLanguages: preferredLanguages
                                    )
                                    updated = Set(currentAuto.map(\.id))
                                }
                                if updated.contains(pack.id) {
                                    updated.remove(pack.id)
                                } else {
                                    updated.insert(pack.id)
                                }
                                store.setSelectedEPGPackIDs(updated, credentials: credentials, preferredLanguages: preferredLanguages)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(pack.title)
                                            .font(.headline.weight(.semibold))
                                            .foregroundStyle(.white)
                                        Text(pack.url.host ?? "XMLTV Pack")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.white.opacity(0.45))
                                    }
                                    Spacer()
                                    if selected || activeInAuto {
                                        Text(isAuto ? "Auto" : "Active")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(theme.accent, in: Capsule())
                                    }
                                }
                                .padding(16)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill((selected || activeInAuto) ? theme.accent.opacity(0.16) : Color.white.opacity(0.06))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(22)
        }
        #endif
    }
}

// MARK: - Custom Channel Lists Manager View

struct CustomChannelListsView: View {
    let store: IPTVStore
    let userLibrary: UserLibraryStore
    let credentials: ProviderCredentials
    let onPlayChannel: (StreamItem, URL?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @State private var newListName = ""
    @State private var managingListID: String?
    @State private var channelSearch = ""

    private var allLive: [StreamItem] { store.items[.live] ?? [] }

    var body: some View {
        #if os(tvOS)
        ZStack {
            OzTVModalShell(
                style: .fullScreen,
                title: "Custom Channel Lists",
                subtitle: "\(userLibrary.customChannelLists.count) lists",
                onClose: {
                    if managingListID != nil {
                        managingListID = nil
                    } else {
                        dismiss()
                    }
                }
            ) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 14) {
                            TextField("New list name (e.g. Match Day, News, Kids)", text: $newListName)
                                .font(.system(size: 24))
                                .frame(maxWidth: 560)
                            Button {
                                let trimmed = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                _ = userLibrary.createCustomChannelList(name: trimmed)
                                newListName = ""
                            } label: {
                                Label("Add List", systemImage: "plus")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(theme.accent, in: Capsule())
                            }
                            .buttonStyle(OzPillButtonStyle())
                            .disabled(newListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if userLibrary.customChannelLists.isEmpty {
                            Text("Create custom folders to organize and reorder your favourite live channels.")
                                .font(.system(size: 23, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.62))
                                .padding(.top, 12)
                        } else {
                            ForEach(userLibrary.customChannelLists) { list in
                                let resolved = CustomChannelListManager.resolveItems(for: list, allLiveItems: allLive)
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack(spacing: 12) {
                                        Text("\(list.name) (\(resolved.count))")
                                            .font(.system(size: 25, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                        Spacer()
                                        Button {
                                            channelSearch = ""
                                            managingListID = list.id
                                        } label: {
                                            Label("Add Channels", systemImage: "plus.circle")
                                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 14)
                                                .padding(.vertical, 7)
                                                .background(Color.white.opacity(0.12), in: Capsule())
                                        }
                                        .buttonStyle(OzPillButtonStyle())

                                        Button(role: .destructive) {
                                            userLibrary.deleteCustomChannelList(id: list.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 21, weight: .semibold))
                                                .foregroundStyle(.orange)
                                                .frame(width: 38, height: 38)
                                                .background(Color.orange.opacity(0.14), in: Circle())
                                        }
                                        .buttonStyle(OzPillButtonStyle())
                                    }

                                    ForEach(Array(resolved.enumerated()), id: \.element.id) { idx, channel in
                                        HStack(spacing: 12) {
                                            Button {
                                                let url = store.playbackURL(
                                                    for: channel,
                                                    section: .live,
                                                    server: credentials.server,
                                                    username: credentials.username,
                                                    password: credentials.password
                                                )
                                                dismiss()
                                                onPlayChannel(channel, url)
                                            } label: {
                                                HStack {
                                                    Text("\(idx + 1). \(channel.name)")
                                                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                                                        .foregroundStyle(.white)
                                                        .lineLimit(1)
                                                    Spacer()
                                                }
                                                .padding(.horizontal, 16)
                                                .padding(.vertical, 10)
                                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            }
                                            .buttonStyle(OzCardButtonStyle(cornerRadius: 12, focusScale: 1.01, fillOnFocus: true))

                                            if idx > 0 {
                                                Button {
                                                    userLibrary.moveChannel(inList: list.id, from: idx, to: idx - 1)
                                                } label: {
                                                    Image(systemName: "arrow.up")
                                                        .font(.system(size: 19, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 38, height: 38)
                                                        .background(Color.white.opacity(0.10), in: Circle())
                                                }
                                                .buttonStyle(OzPillButtonStyle())
                                            }
                                            if idx < resolved.count - 1 {
                                                Button {
                                                    userLibrary.moveChannel(inList: list.id, from: idx, to: idx + 1)
                                                } label: {
                                                    Image(systemName: "arrow.down")
                                                        .font(.system(size: 19, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 38, height: 38)
                                                        .background(Color.white.opacity(0.10), in: Circle())
                                                }
                                                .buttonStyle(OzPillButtonStyle())
                                            }
                                            Button(role: .destructive) {
                                                userLibrary.toggleChannel(channel.id, inList: list.id)
                                            } label: {
                                                Image(systemName: "minus.circle")
                                                    .font(.system(size: 21, weight: .semibold))
                                                    .foregroundStyle(.orange)
                                                    .frame(width: 38, height: 38)
                                                    .background(Color.orange.opacity(0.12), in: Circle())
                                            }
                                            .buttonStyle(OzPillButtonStyle())
                                        }
                                    }
                                }
                                .padding(20)
                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                    }
                    .padding(.horizontal, 54)
                    .padding(.vertical, 14)
                }
            }

            if managingListID != nil {
                tvAddChannelsInspector
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        #else
        NavigationStack {
            List {
                Section("Create Custom List") {
                    HStack {
                        TextField("e.g., Match Day, News, Kids", text: $newListName)
                        Button("Add") {
                            let trimmed = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            _ = userLibrary.createCustomChannelList(name: trimmed)
                            newListName = ""
                        }
                        .disabled(newListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if userLibrary.customChannelLists.isEmpty {
                    Section {
                        Text("Create custom folders to organize and reorder your favourite live channels.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(userLibrary.customChannelLists) { list in
                        let resolved = CustomChannelListManager.resolveItems(for: list, allLiveItems: allLive)
                        Section {
                            ForEach(Array(resolved.enumerated()), id: \.element.id) { idx, channel in
                                HStack {
                                    Button {
                                        let url = store.playbackURL(
                                            for: channel,
                                            section: .live,
                                            server: credentials.server,
                                            username: credentials.username,
                                            password: credentials.password
                                        )
                                        dismiss()
                                        onPlayChannel(channel, url)
                                    } label: {
                                        Text("\(idx + 1). \(channel.name)")
                                    }
                                    Spacer()
                                    if idx > 0 {
                                        Button {
                                            userLibrary.moveChannel(inList: list.id, from: idx, to: idx - 1)
                                        } label: {
                                            Image(systemName: "arrow.up")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    if idx < resolved.count - 1 {
                                        Button {
                                            userLibrary.moveChannel(inList: list.id, from: idx, to: idx + 1)
                                        } label: {
                                            Image(systemName: "arrow.down")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    Button(role: .destructive) {
                                        userLibrary.toggleChannel(channel.id, inList: list.id)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            Button {
                                managingListID = list.id
                            } label: {
                                Label("Add Channels to \"\(list.name)\"", systemImage: "plus.circle")
                            }
                            Button(role: .destructive) {
                                userLibrary.deleteCustomChannelList(id: list.id)
                            } label: {
                                Label("Delete List", systemImage: "trash")
                            }
                        } header: {
                            Text("\(list.name) (\(resolved.count))")
                        }
                    }
                }
            }
            .navigationTitle("Custom Channel Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { managingListID != nil },
                set: { if !$0 { managingListID = nil } }
            )) {
                addChannelsSheet
            }
        }
        #endif
    }

    #if os(tvOS)
    private var tvAddChannelsInspector: some View {
        let listID = managingListID ?? ""
        let currentIDs = Set(userLibrary.customChannelLists.first(where: { $0.id == listID })?.channelIDs ?? [])
        let filtered: [StreamItem] = {
            let q = channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return Array(allLive.prefix(120)) }
            return Array(allLive.filter { $0.name.lowercased().contains(q) }.prefix(120))
        }()
        return OzTVModalShell(
            style: .inspector(width: 700),
            title: "Add Channels",
            subtitle: "\(currentIDs.count) selected",
            onClose: { managingListID = nil }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Search Live Channels", text: $channelSearch)
                    .font(.system(size: 23))

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            let selected = currentIDs.contains(item.id)
                            Button {
                                userLibrary.toggleChannel(item.id, inList: listID)
                            } label: {
                                HStack {
                                    Text(item.name)
                                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 24))
                                            .foregroundStyle(theme.accent)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(selected ? theme.accent.opacity(0.18) : Color.white.opacity(0.07))
                                )
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 12, focusScale: 1.01, fillOnFocus: true))
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
    #else
    private var addChannelsSheet: some View {
        let listID = managingListID ?? ""
        let currentIDs = Set(userLibrary.customChannelLists.first(where: { $0.id == listID })?.channelIDs ?? [])
        let filtered: [StreamItem] = {
            let q = channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return Array(allLive.prefix(120)) }
            return Array(allLive.filter { $0.name.lowercased().contains(q) }.prefix(120))
        }()
        return NavigationStack {
            List(filtered) { item in
                Button {
                    userLibrary.toggleChannel(item.id, inList: listID)
                } label: {
                    HStack {
                        Text(item.name)
                        Spacer()
                        if currentIDs.contains(item.id) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.cyan)
                        }
                    }
                }
            }
            .searchable(text: $channelSearch, prompt: "Search Live Channels")
            .navigationTitle("Add Channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { managingListID = nil }
                }
            }
        }
    }
    #endif
}

// MARK: - Multi-User & Kids Profiles Sheet

struct UserProfilesSheet: View {
    let userLibrary: UserLibraryStore
    let parentalPIN: String
    var onPersonalizeProfile: (() -> Void)? = nil
    let onProfileSwitched: (UserProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var newProfileName = ""
    @State private var newProfileIsKids = false
    @State private var pinChallengeTarget: UserProfile?
    @State private var pinEntry = ""
    @State private var pinError: String?
    @State private var newlyCreatedProfile: UserProfile?
    #if os(tvOS)
    @State private var profilePendingRemoval: UserProfile?
    @FocusState private var focusedProfileID: String?
    @FocusState private var focusedAddNameField: Bool
    private var canRemoveProfile: Bool { !userLibrary.activeProfile.isKids || parentalPIN.isEmpty }
    #endif

    var body: some View {
        #if os(tvOS)
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()

            VStack(spacing: 28) {
                // Header bar
                HStack(spacing: 20) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                    Spacer()

                    Text("Who's Watching?")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    Spacer()

                    HStack(spacing: 14) {
                        if let onPersonalizeProfile {
                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    onPersonalizeProfile()
                                }
                            } label: {
                                Label("\(userLibrary.activeProfile.name)'s Taste", systemImage: "wand.and.stars")
                                    .font(.system(size: 26, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))
                        }

                        Button {
                            focusedAddNameField = true
                        } label: {
                            Label("Add Profile", systemImage: "person.badge.plus")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))
                    }
                }
                .padding(.horizontal, 56)
                .padding(.top, 36)
                .focusSection()

                // Horizontal profiles row (single clean ScrollView, never nested inside another ScrollView)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 34) {
                        ForEach(userLibrary.profiles) { profile in
                            let isActive = profile.id == userLibrary.activeProfile.id
                            VStack(spacing: 14) {
                                Button {
                                    attemptSwitch(to: profile)
                                } label: {
                                    VStack(spacing: 14) {
                                        ZStack {
                                            Circle()
                                                .fill(
                                                    LinearGradient(
                                                        colors: profile.isKids
                                                            ? [Color.orange.opacity(0.85), Color.yellow.opacity(0.45)]
                                                            : [Color.cyan.opacity(0.85), Color.blue.opacity(0.45)],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 148, height: 148)
                                            Image(systemName: profile.avatarSymbol)
                                                .font(.system(size: 62, weight: .semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .overlay(
                                            Circle()
                                                .strokeBorder(isActive ? Color.white : Color.clear, lineWidth: 5)
                                        )

                                        Text(profile.name)
                                            .font(.system(size: 32, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(profile.isKids ? "Kids · \(profile.maxRating)" : (isActive ? "Active" : "Full Access"))
                                            .font(.system(size: 23, weight: .semibold))
                                            .foregroundStyle(isActive ? .cyan : .white.opacity(0.65))
                                    }
                                    .frame(width: 210)
                                    .padding(20)
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 24, focusScale: 1.06, fillOnFocus: true))
                                .focused($focusedProfileID, equals: profile.id)

                                .contextMenu {
                                    if canRemoveProfile && profile.id != UserProfile.defaultID {
                                        Button(role: .destructive) {
                                            profilePendingRemoval = profile
                                        } label: {
                                            Label(L10n.format("Remove Profile: {1}", profile.name, language: lang), systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 56)
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
                .focusSection()

                if canRemoveProfile && userLibrary.profiles.contains(where: { $0.id != UserProfile.defaultID }) {
                    Text(L10n.t("Hold Select on a profile to remove it.", language: lang))
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 56)
                }

                // Dedicated Create Profile bar
                VStack(alignment: .leading, spacing: 18) {
                    Text("Create New Profile")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    HStack(spacing: 20) {
                        TextField("Profile Name (e.g., Kids, Sarah)", text: $newProfileName)
                            .frame(maxWidth: 500)
                            .focused($focusedAddNameField)

                        Button {
                            newProfileIsKids.toggle()
                        } label: {
                            Label(
                                newProfileIsKids ? "Kids Mode: ON (PG)" : "Kids Mode: OFF",
                                systemImage: newProfileIsKids ? "checkmark.circle.fill" : "figure.and.child.holdinghands"
                            )
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(newProfileIsKids ? .black : .white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 14)
                            .background(
                                newProfileIsKids ? Color.orange : Color.white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))

                        Button {
                            let created = userLibrary.addProfile(name: newProfileName, isKids: newProfileIsKids)
                            newProfileName = ""
                            newProfileIsKids = false
                            userLibrary.switchProfile(to: created)
                            onProfileSwitched(created)
                            if onPersonalizeProfile != nil {
                                newlyCreatedProfile = created
                            } else {
                                dismiss()
                            }
                        } label: {
                            Label("Create Profile", systemImage: "person.badge.plus")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 26)
                                .padding(.vertical, 14)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 14, focusScale: 1.05))
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 56)
                .focusSection()

                Spacer(minLength: 16)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                focusedProfileID = userLibrary.activeProfile.id
            }
        }
        .onExitCommand { dismiss() }
        .alert(
            L10n.format("Remove Profile: {1}", profilePendingRemoval?.name ?? "", language: lang),
            isPresented: Binding(
                get: { profilePendingRemoval != nil },
                set: { if !$0 { profilePendingRemoval = nil } }
            ),
            presenting: profilePendingRemoval
        ) { profile in
            Button(L10n.t("Keep Profile", language: lang), role: .cancel) {}
            Button(L10n.t("Remove", language: lang), role: .destructive) {
                guard canRemoveProfile else { return }
                let wasActive = profile.id == userLibrary.activeProfile.id
                userLibrary.deleteProfile(profile)
                if wasActive { onProfileSwitched(userLibrary.activeProfile) }
                focusedProfileID = userLibrary.activeProfile.id
            }
            .disabled(!canRemoveProfile)
        } message: { profile in
            Text(L10n.format("{1} will no longer be available in the profile picker.", profile.name, language: lang))
        }
        .alert("Personalize \(newlyCreatedProfile?.name ?? "Profile")?", isPresented: Binding(
            get: { newlyCreatedProfile != nil },
            set: { if !$0 { newlyCreatedProfile = nil } }
        )) {
            Button("Set Up Taste Now") {
                newlyCreatedProfile = nil
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onPersonalizeProfile?()
                }
            }
            Button("Later", role: .cancel) {
                newlyCreatedProfile = nil
                dismiss()
            }
        } message: {
            Text("Set up languages, genres, moods, and quality preferences just for \(newlyCreatedProfile?.name ?? "this profile").")
        }
        .alert("Enter Parental PIN", isPresented: Binding(
            get: { pinChallengeTarget != nil },
            set: { if !$0 { pinChallengeTarget = nil; pinEntry = ""; pinError = nil } }
        )) {
            SecureField("4-digit PIN", text: $pinEntry)
            Button("Unlock") {
                if pinEntry == parentalPIN, let target = pinChallengeTarget {
                    userLibrary.switchProfile(to: target)
                    onProfileSwitched(target)
                    pinChallengeTarget = nil
                    pinEntry = ""
                    pinError = nil
                    dismiss()
                } else {
                    pinError = "Incorrect PIN"
                    pinEntry = ""
                }
            }
            Button("Cancel", role: .cancel) {
                pinChallengeTarget = nil
                pinEntry = ""
                pinError = nil
            }
        } message: {
            Text(pinError ?? "PIN required to leave Kids Mode.")
        }
        #else
        NavigationStack {
            List {
                Section("Who's Watching?") {
                    ForEach(userLibrary.profiles) { profile in
                        let isActive = profile.id == userLibrary.activeProfile.id
                        HStack {
                            Button {
                                attemptSwitch(to: profile)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: profile.avatarSymbol)
                                        .font(.title2)
                                        .foregroundStyle(profile.isKids ? .orange : .cyan)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name).font(.headline)
                                        Text(profile.isKids ? "Kids Profile · Rated \(profile.maxRating)" : "Full Access")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isActive {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.cyan)
                                    }
                                }
                            }
                            if profile.id != UserProfile.defaultID {
                                Button(role: .destructive) {
                                    userLibrary.deleteProfile(profile)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                if let onPersonalizeProfile {
                    Section {
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onPersonalizeProfile()
                            }
                        } label: {
                            Label("Personalize \(userLibrary.activeProfile.name)'s Taste", systemImage: "wand.and.stars")
                        }
                    }
                }

                Section("Add Profile") {
                    TextField("Profile Name (e.g., Kids, Sarah)", text: $newProfileName)
                    Toggle("Kids Profile (Restricts to PG & below)", isOn: $newProfileIsKids)
                    Button {
                        let created = userLibrary.addProfile(name: newProfileName, isKids: newProfileIsKids)
                        newProfileName = ""
                        newProfileIsKids = false
                        userLibrary.switchProfile(to: created)
                        onProfileSwitched(created)
                        if onPersonalizeProfile != nil {
                            newlyCreatedProfile = created
                        } else {
                            dismiss()
                        }
                    } label: {
                        Label("Create Profile", systemImage: "person.badge.plus")
                    }
                }
            }
            .navigationTitle("Profiles")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Personalize \(newlyCreatedProfile?.name ?? "Profile")?", isPresented: Binding(
                get: { newlyCreatedProfile != nil },
                set: { if !$0 { newlyCreatedProfile = nil } }
            )) {
                Button("Set Up Taste Now") {
                    newlyCreatedProfile = nil
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        onPersonalizeProfile?()
                    }
                }
                Button("Later", role: .cancel) {
                    newlyCreatedProfile = nil
                    dismiss()
                }
            } message: {
                Text("Set up languages, genres, moods, and quality preferences just for \(newlyCreatedProfile?.name ?? "this profile").")
            }
            .sheet(item: $pinChallengeTarget) { target in
                NavigationStack {
                    Form {
                        Section("Enter 4-Digit Parental PIN to Leave Kids Profile") {
                            SecureField("PIN", text: $pinEntry)
                            if let pinError {
                                Text(pinError).foregroundStyle(.red).font(.caption)
                            }
                            Button("Unlock & Switch") {
                                if pinEntry == parentalPIN {
                                    userLibrary.switchProfile(to: target)
                                    onProfileSwitched(target)
                                    pinChallengeTarget = nil
                                    dismiss()
                                } else {
                                    pinError = "Incorrect PIN."
                                    pinEntry = ""
                                }
                            }
                        }
                    }
                    .navigationTitle("Parental PIN")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { pinChallengeTarget = nil }
                        }
                    }
                }
            }
        }
        #endif
    }

    private func attemptSwitch(to target: UserProfile) {
        if userLibrary.activeProfile.isKids && !target.isKids && parentalPIN.count == 4 {
            pinEntry = ""
            pinError = nil
            pinChallengeTarget = target
            return
        }
        userLibrary.switchProfile(to: target)
        onProfileSwitched(target)
        dismiss()
    }
}

// MARK: - Send to Apple TV Handoff Sheet (iOS -> Apple TV over Bonjour)

struct SendToAppleTVSheet: View {
    let payload: HandoffPlaybackPayload
    var sharedSync: NearbyProviderSync? = nil
    let onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sync = NearbyProviderSync()
    @State private var sendingPeerName: String?
    @State private var handoffStatus: String?

    private var availablePeers: [NearbyProviderSync.Peer] {
        var seen: Set<String> = []
        var merged: [NearbyProviderSync.Peer] = []
        for peer in (sharedSync?.companionTVPeers ?? []) + sync.discoveredPeers {
            if seen.insert(peer.name).inserted {
                merged.append(peer)
            }
        }
        return merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Nearby Apple TVs on Wi-Fi") {
                    if availablePeers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching for Apple TV running OzOTV on your Wi-Fi…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        ForEach(availablePeers) { peer in
                            Button {
                                sendingPeerName = peer.name
                                handoffStatus = "Sending to \(peer.name)…"
                                let sender = sharedSync ?? sync
                                sender.sendHandoff(payload, to: peer) { ok in
                                    sendingPeerName = nil
                                    if ok {
                                        onSent()
                                        dismiss()
                                    } else {
                                        handoffStatus = "Could not send to \(peer.name)."
                                    }
                                }
                            } label: {
                                HStack {
                                    Label(peer.name, systemImage: "appletv.fill")
                                    Spacer()
                                    if sendingPeerName == peer.name {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "paperplane.fill").foregroundStyle(.cyan)
                                    }
                                }
                            }
                        }
                    }
                }

                if let status = handoffStatus {
                    Section {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Send to Apple TV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { sync.startBrowsing() }
            .onDisappear { sync.stopBrowsing() }
        }
    }
}

// MARK: - Trakt.tv Optional Integration Sheet

struct TraktSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ozTheme) private var theme
    @State private var config: TraktConfig = TraktConfigStore.load()

    var body: some View {
        #if os(tvOS)
        OzTVModalShell(
            style: .dialog(width: 740),
            title: "Trakt.tv Sync",
            subtitle: "Auto-Scrobble",
            onClose: { dismiss() }
        ) {
            VStack(alignment: .leading, spacing: 16) {
                Toggle(isOn: $config.enabled) {
                    Text("Enable Auto-Scrobble")
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .tint(theme.accent)

                TextField("Trakt Client ID", text: $config.clientID)
                    .font(.system(size: 23))
                    .autocorrectionDisabled()

                SecureField("OAuth Access Token", text: $config.accessToken)
                    .font(.system(size: 23))

                Text("Scrobbles movie and episode playback start, pause, and completion using your personal Trakt API token.")
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))

                HStack(spacing: 14) {
                    Spacer()
                    Button {
                        TraktConfigStore.save(config)
                        dismiss()
                    } label: {
                        Text("Save")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 11)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(OzPillButtonStyle())
                }
                .padding(.top, 4)
            }
        }
        #else
        NavigationStack {
            Form {
                Section("Trakt.tv Scrobbling") {
                    Toggle("Enable Auto-Scrobble", isOn: $config.enabled)
                    TextField("Trakt Client ID", text: $config.clientID)
                        .autocorrectionDisabled()
                    SecureField("OAuth Access Token", text: $config.accessToken)
                }
                Section {
                    Text("When enabled, OzOTV scrobbles movie and episode playback start/pause/finish to your Trakt.tv account using your personal API token.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Trakt.tv Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        TraktConfigStore.save(config)
                        dismiss()
                    }
                }
            }
        }
        #endif
    }
}

// MARK: - Resilient Multi-URL Image, Cancellation-Safe Cache & IMDb Poster Rescue (Shared tvOS & iOS)

@MainActor
final class OzArtworkCache {
    static let shared = OzArtworkCache()

    private let imageCache = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let posterMapFileURL: URL
    private var resolvedIMDbPosterByKey: [String: String] = [:]
    private var negativeIMDbTitleKeys: Set<String> = []
    private var failedURLs: Set<String> = []
    private var activeDownloads = 0
    private var activeIMDbLookups = 0

    private init() {
        imageCache.countLimit = 450
        imageCache.totalCostLimit = 72 * 1024 * 1024

        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let artworkDiskCacheDir = cachesDir.appendingPathComponent("ozotv-artwork-urlcache-v1", isDirectory: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 10
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 150 * 1024 * 1024,
            directory: artworkDiskCacheDir
        )
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) OzOTV/3.0"
        ]
        session = URLSession(configuration: config)

        posterMapFileURL = cachesDir.appendingPathComponent("ozotv-imdb-posters-v1.json")
        if let data = try? Data(contentsOf: posterMapFileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            resolvedIMDbPosterByKey = decoded
        }
    }

    private func normalizedLookupKey(for rawTitle: String?) -> (key: String, cleanTitle: String, year: String?)? {
        guard let rawTitle else { return nil }
        let clean = MediaInfoParser.cleanTitleForLookup(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return nil }
        let year = TopShelfEntry.inferReleaseYear(from: rawTitle).map(String.init)
        return ("\(clean.lowercased())|\(year ?? "")", clean, year)
    }

    private static func tierKey(for urlString: String, maxPixelSize: Int) -> NSString {
        let tier = maxPixelSize > 720 ? "lg" : "sm"
        return "\(tier)::\(urlString)" as NSString
    }

    private nonisolated static func bitmapByteCost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(4096, cg.bytesPerRow * cg.height)
        }
        return max(4096, Int(image.size.width * image.size.height * 4))
    }

    /// Downsamples & force-decodes image bytes off the main thread via ImageIO so Core Animation never stalls on 2K/4K JPEGs.
    private nonisolated static func decodeDownsampledImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let src = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(128, maxPixelSize)
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary),
               cg.width >= 8, cg.height >= 8 {
                let img = UIImage(cgImage: cg)
                return img.preparingForDisplay() ?? img
            }
        }
        guard let fallback = UIImage(data: data), fallback.size.width >= 8, fallback.size.height >= 8 else { return nil }
        return fallback.preparingForDisplay() ?? fallback
    }

    func cachedImageForAnyTier(url: URL) -> UIImage? {
        let candidates = [TopShelfEntry.headBoardSafeImageURL(url), url].compactMap { $0 }
        for candidate in candidates {
            if let img = imageCache.object(forKey: Self.tierKey(for: candidate.absoluteString, maxPixelSize: 520)) {
                return img
            }
            if let img = imageCache.object(forKey: Self.tierKey(for: candidate.absoluteString, maxPixelSize: 1280)) {
                return img
            }
        }
        return nil
    }

    func cachedImage(
        urls: [URL],
        fallbackTitle: String? = nil,
        allowIMDbRescue: Bool = false,
        maxPixelSize: Int = 520
    ) -> UIImage? {
        for url in urls {
            if let upgraded = TopShelfEntry.headBoardSafeImageURL(url),
               let img = imageCache.object(forKey: Self.tierKey(for: upgraded.absoluteString, maxPixelSize: maxPixelSize)) {
                return img
            }
            if let img = imageCache.object(forKey: Self.tierKey(for: url.absoluteString, maxPixelSize: maxPixelSize)) {
                return img
            }
        }
        if allowIMDbRescue,
           let info = normalizedLookupKey(for: fallbackTitle),
           let rescuedURL = resolvedIMDbPosterByKey[info.key],
           let img = imageCache.object(forKey: Self.tierKey(for: rescuedURL, maxPixelSize: maxPixelSize)) {
            return img
        }
        return nil
    }

    func loadImage(
        urls: [URL],
        fallbackTitle: String? = nil,
        allowIMDbRescue: Bool = false,
        maxPixelSize: Int = 520
    ) async -> (image: UIImage?, wasCancelled: Bool) {
        if let hit = cachedImage(urls: urls, fallbackTitle: fallbackTitle, allowIMDbRescue: allowIMDbRescue, maxPixelSize: maxPixelSize) {
            return (hit, false)
        }

        // 1. Try all supplied candidate URLs (preferring HTTPS CDN upgrade first)
        var expanded: [URL] = []
        var seen: Set<String> = []
        for url in urls {
            if let httpsURL = TopShelfEntry.headBoardSafeImageURL(url), seen.insert(httpsURL.absoluteString).inserted {
                expanded.append(httpsURL)
            }
            if seen.insert(url.absoluteString).inserted {
                expanded.append(url)
            }
        }

        for candidate in expanded {
            if Task.isCancelled { return (nil, true) }
            let result = await downloadSingleImage(from: candidate, maxPixelSize: maxPixelSize)
            if result.wasCancelled { return (nil, true) }
            if let img = result.image { return (img, false) }
        }

        // 2. Automatic IMDb Poster Rescue when provider stream_icon/backdrop is missing or dead (404)
        guard allowIMDbRescue,
              let lookup = normalizedLookupKey(for: fallbackTitle),
              !negativeIMDbTitleKeys.contains(lookup.key) else {
            return (nil, Task.isCancelled)
        }

        if let cachedURLStr = resolvedIMDbPosterByKey[lookup.key], let cachedURL = URL(string: cachedURLStr) {
            let result = await downloadSingleImage(from: cachedURL, maxPixelSize: maxPixelSize)
            return result
        }

        if let rescuedURL = await fetchIMDbPosterURL(cleanTitle: lookup.cleanTitle, preferredYear: lookup.year) {
            if Task.isCancelled { return (nil, true) }
            resolvedIMDbPosterByKey[lookup.key] = rescuedURL.absoluteString
            persistPosterMap()
            return await downloadSingleImage(from: rescuedURL, maxPixelSize: maxPixelSize)
        } else {
            if !Task.isCancelled {
                negativeIMDbTitleKeys.insert(lookup.key)
            }
            return (nil, Task.isCancelled)
        }
    }

    struct PrewarmRequest: Sendable {
        let urls: [URL]
        let fallbackTitle: String?
        let allowIMDbRescue: Bool
        let maxPixelSize: Int

        init(urls: [URL?], fallbackTitle: String? = nil, allowIMDbRescue: Bool = false, maxPixelSize: Int = 520) {
            var seen = Set<String>()
            var valid: [URL] = []
            for candidate in urls.compactMap({ $0 }) {
                let scheme = candidate.scheme?.lowercased() ?? ""
                guard scheme == "http" || scheme == "https" || scheme == "file" else { continue }
                if scheme != "file", (candidate.host ?? "").isEmpty { continue }
                if seen.insert(candidate.absoluteString).inserted {
                    valid.append(candidate)
                }
            }
            self.urls = valid
            self.fallbackTitle = fallbackTitle
            self.allowIMDbRescue = allowIMDbRescue
            self.maxPixelSize = maxPixelSize
        }

        var hasCandidates: Bool {
            !urls.isEmpty || (allowIMDbRescue && !(fallbackTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func prewarm(
        requests: [PrewarmRequest],
        timeout: Duration = .milliseconds(3500),
        onProgress: @MainActor @escaping (Int, Int) -> Void
    ) async {
        let actionable = requests.filter(\.hasCandidates)
        let total = actionable.count
        guard total > 0 else {
            onProgress(1, 1)
            return
        }
        onProgress(0, total)

        await withTaskGroup(of: Bool.self) { group in
            for req in actionable {
                group.addTask {
                    _ = await self.loadImage(
                        urls: req.urls,
                        fallbackTitle: req.fallbackTitle,
                        allowIMDbRescue: req.allowIMDbRescue,
                        maxPixelSize: req.maxPixelSize
                    )
                    return true
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }

            var completed = 0
            for await finishedImage in group {
                if !finishedImage {
                    // Safety cap reached: cancel remaining stragglers cleanly without poisoning failedURLs
                    group.cancelAll()
                    break
                }
                completed += 1
                onProgress(completed, total)
                if completed >= total {
                    group.cancelAll()
                    break
                }
            }
        }
    }

    private func downloadSingleImage(from url: URL, maxPixelSize: Int) async -> (image: UIImage?, wasCancelled: Bool) {
        let key = url.absoluteString
        let cacheKey = Self.tierKey(for: key, maxPixelSize: maxPixelSize)
        if let existing = imageCache.object(forKey: cacheKey) {
            return (existing, false)
        }
        if url.isFileURL {
            let path = url.path
            let loaded: UIImage? = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
                return Self.decodeDownsampledImage(from: data, maxPixelSize: maxPixelSize)
            }.value
            if let loaded {
                imageCache.setObject(loaded, forKey: cacheKey, cost: Self.bitmapByteCost(of: loaded))
                return (loaded, false)
            }
            return (nil, false)
        }
        if failedURLs.contains(key) {
            return (nil, false)
        }

        // Fast-path disk cache hits off the main thread before waiting on network download slots so warm launches decode in milliseconds
        if let urlCache = session.configuration.urlCache {
            let request = URLRequest(url: url)
            let decoded: UIImage? = await Task.detached(priority: .utility) {
                guard let cachedResp = urlCache.cachedResponse(for: request),
                      cachedResp.data.count >= 128 else { return nil }
                return Self.decodeDownsampledImage(from: cachedResp.data, maxPixelSize: maxPixelSize)
            }.value
            if let decoded {
                imageCache.setObject(decoded, forKey: cacheKey, cost: Self.bitmapByteCost(of: decoded))
                return (decoded, false)
            }
        }

        while activeDownloads >= 12 {
            if Task.isCancelled { return (nil, true) }
            try? await Task.sleep(for: .milliseconds(35))
        }
        activeDownloads += 1
        defer { activeDownloads = max(0, activeDownloads - 1) }

        do {
            let (data, response) = try await session.data(from: url)
            if Task.isCancelled { return (nil, true) }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                failedURLs.insert(key)
                return (nil, false)
            }
            guard data.count >= 128 else {
                failedURLs.insert(key)
                return (nil, false)
            }
            let decoded: UIImage? = await Task.detached(priority: .utility) {
                Self.decodeDownsampledImage(from: data, maxPixelSize: maxPixelSize)
            }.value
            if let decoded {
                imageCache.setObject(decoded, forKey: cacheKey, cost: Self.bitmapByteCost(of: decoded))
                return (decoded, false)
            }
            failedURLs.insert(key)
            return (nil, false)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                // Never poison failedURLs on SwiftUI scroll/re-render cancellation
                return (nil, true)
            }
            failedURLs.insert(key)
            return (nil, false)
        }
    }

    private func fetchIMDbPosterURL(cleanTitle: String, preferredYear: String?) async -> URL? {
        while activeIMDbLookups >= 3 {
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(60))
        }
        activeIMDbLookups += 1
        defer { activeIMDbLookups = max(0, activeIMDbLookups - 1) }

        return await TopShelfArtworkResolver.shared.rescuePosterURL(
            title: cleanTitle,
            isSeries: false,
            releaseYear: preferredYear.flatMap { Int($0.prefix(4)) },
            session: session
        )
    }

    private func persistPosterMap() {
        if resolvedIMDbPosterByKey.count > 1200 {
            resolvedIMDbPosterByKey = Dictionary(uniqueKeysWithValues: resolvedIMDbPosterByKey.prefix(900).map { ($0.key, $0.value) })
        }
        let snapshot = resolvedIMDbPosterByKey
        let fileURL = posterMapFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }
}

struct OzResilientImage<Placeholder: View>: View {
    let urls: [URL]
    var contentMode: ContentMode = .fill
    var fallbackTitle: String? = nil
    var allowIMDbRescue: Bool = false
    var maxPixelSize: Int = 520
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var isLoading = false

    private var hasCandidates: Bool {
        !urls.isEmpty || (allowIMDbRescue && !(fallbackTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    init(
        urls: [URL?],
        contentMode: ContentMode = .fill,
        fallbackTitle: String? = nil,
        allowIMDbRescue: Bool = false,
        maxPixelSize: Int = 520,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        var seen = Set<String>()
        var valid: [URL] = []
        for candidate in urls.compactMap({ $0 }) {
            let scheme = candidate.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" || scheme == "file" else { continue }
            if scheme != "file", (candidate.host ?? "").isEmpty { continue }
            if seen.insert(candidate.absoluteString).inserted {
                valid.append(candidate)
            }
        }
        self.urls = valid
        self.contentMode = contentMode
        self.fallbackTitle = fallbackTitle
        self.allowIMDbRescue = allowIMDbRescue
        self.maxPixelSize = maxPixelSize
        self.placeholder = placeholder
    }

    private var taskKey: String {
        "\(urls.map(\.absoluteString).joined(separator: "|"))::\(allowIMDbRescue ? (fallbackTitle ?? "") : "")::\(maxPixelSize > 720 ? "lg" : "sm")"
    }

    var body: some View {
        let displayImage = loadedImage ?? OzArtworkCache.shared.cachedImage(
            urls: urls,
            fallbackTitle: fallbackTitle,
            allowIMDbRescue: allowIMDbRescue,
            maxPixelSize: maxPixelSize
        )
        ZStack {
            if let displayImage {
                if contentMode == .fill {
                    // Constrain fill images to their container's proposed bounds so landscape artwork never widens portrait grid cells
                    Color.clear
                        .overlay {
                            Image(uiImage: displayImage)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                        .transition(.opacity)
                } else {
                    Image(uiImage: displayImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .transition(.opacity)
                }
            } else if isLoading {
                OzShimmerCard(cornerRadius: 0)
            } else {
                placeholder()
            }
        }
        .task(id: taskKey) {
            if let hit = OzArtworkCache.shared.cachedImage(
                urls: urls,
                fallbackTitle: fallbackTitle,
                allowIMDbRescue: allowIMDbRescue,
                maxPixelSize: maxPixelSize
            ) {
                loadedImage = hit
                isLoading = false
                return
            }
            loadedImage = nil
            guard hasCandidates else {
                isLoading = false
                return
            }
            isLoading = true
            let result = await OzArtworkCache.shared.loadImage(
                urls: urls,
                fallbackTitle: fallbackTitle,
                allowIMDbRescue: allowIMDbRescue,
                maxPixelSize: maxPixelSize
            )
            if !result.wasCancelled {
                loadedImage = result.image
                isLoading = false
            }
        }
    }
}

struct OzShimmerCard: View {
    var cornerRadius: CGFloat = 14
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.white.opacity(pulse ? 0.13 : 0.05))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            )
            .animation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true), value: pulse)
            .onAppear { pulse = true }
    }
}

