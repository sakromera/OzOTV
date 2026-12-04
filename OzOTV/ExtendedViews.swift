import SwiftUI
import UIKit
import VLCKit
#if os(iOS)
import UniformTypeIdentifiers
#endif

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

    @MainActor
    static func sampleDiagnostics(from player: VLCMediaPlayer, hardwareDecoding: Bool) -> StreamDiagnosticsSnapshot {
        guard let media = player.media else { return .empty }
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

        let aTrack = media.audioTracks.first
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
            decoderMode: hardwareDecoding ? "HW" : "SW"
        )
    }
}

// MARK: - Stream Diagnostics HUD ("Stats for Nerds")

struct StreamDiagnosticsOverlay: View {
    let player: VLCMediaPlayer
    let hardwareDecoding: Bool
    @State private var snapshot: StreamDiagnosticsSnapshot = .empty

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(.cyan)
                Text("Stream Diagnostics")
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
            statRow("Dropped / Late", "\(snapshot.droppedFrames) / \(snapshot.lateFrames)")
        }
        .font(.system(.caption2, design: .monospaced))
        .padding(12)
        .frame(width: 260, alignment: .leading)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
        .allowsHitTesting(false)
        .task {
            while !Task.isCancelled {
                snapshot = OzVLCPlayerConfig.sampleDiagnostics(from: player, hardwareDecoding: hardwareDecoding)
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
    let onAttachSubtitle: (URL, String) -> Void

    @Environment(\.dismiss) private var dismiss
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

    var body: some View {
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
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
                        dismiss()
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
            dismiss()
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
            dismiss()
        } catch {
            statusMessage = "Could not load subtitle URL: \(error.localizedDescription)"
        }
    }
}

// MARK: - Full TV Guide Grid (EPG Timeline + Catch-Up TV + Program Reminders)

struct TVGuideView: View {
    let store: IPTVStore
    let userLibrary: UserLibraryStore
    let credentials: ProviderCredentials
    let onPlayChannel: (StreamItem, URL?) -> Void
    let onPlayCatchUp: (StreamItem, EPGProgram, URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter: String = "favourites"
    @State private var epgByChannel: [String: [EPGProgram]] = [:]
    @State private var loadingIDs: Set<String> = []
    @State private var selectedProgramContext: ProgramSelection?
    @State private var timeline = TVGuideTimeline(anchor: .now, hoursBack: 3, hoursAhead: 9, slotMinutes: 30)
    @State private var scrollToNowToken = 0

    private struct ProgramSelection: Identifiable {
        let id = UUID()
        let channel: StreamItem
        let program: EPGProgram
    }

    #if os(tvOS)
    private let pointsPerMinute: CGFloat = 8.0
    private let channelColumnWidth: CGFloat = 340
    private let rowHeight: CGFloat = 104
    private let rulerHeight: CGFloat = 42
    private let logoSize: CGFloat = 44
    private var titleFont: Font { .system(size: 21, weight: .semibold, design: .rounded) }
    private var detailFont: Font { .system(size: 16, weight: .medium, design: .rounded) }
    #else
    private let pointsPerMinute: CGFloat = 4.2
    private let channelColumnWidth: CGFloat = 148
    private let rowHeight: CGFloat = 64
    private let rulerHeight: CGFloat = 32
    private let logoSize: CGFloat = 28
    private var titleFont: Font { .caption.weight(.semibold) }
    private var detailFont: Font { .caption2 }
    #endif

    private var nowSlotIndex: Int {
        let now = Date()
        return timeline.slotDates.lastIndex(where: { $0 <= now }) ?? 0
    }

    private var filteredChannels: [StreamItem] {
        let allLive = store.items[.live] ?? []
        if selectedFilter == "favourites" {
            let favIDs = Set(userLibrary.favourites.filter { $0.section == .live }.map { $0.item.id })
            let favs = allLive.filter { favIDs.contains($0.id) }
            return favs.isEmpty ? Array(allLive.prefix(40)) : favs
        }
        if selectedFilter == "catchup" {
            return Array(allLive.filter { $0.supportsCatchUp }.prefix(60))
        }
        if selectedFilter.hasPrefix("custom:") {
            let listID = String(selectedFilter.dropFirst("custom:".count))
            if let list = userLibrary.customChannelLists.first(where: { $0.id == listID }) {
                return CustomChannelListManager.resolveItems(for: list, allLiveItems: allLive)
            }
        }
        if selectedFilter == "all" {
            return Array(allLive.prefix(60))
        }
        return Array(allLive.filter { $0.categoryID == selectedFilter }.prefix(60))
    }

    private var totalTimelineWidth: CGFloat {
        CGFloat(timeline.totalMinutes) * pointsPerMinute
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterStrip
                    .padding(.vertical, 8)
                Divider()

                if filteredChannels.isEmpty {
                    ContentUnavailableView(
                        "No Channels in This View",
                        systemImage: "tv.slash",
                        description: Text("Try switching categories or adding favourite live channels.")
                    )
                } else {
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            // Sticky left channel column (never scrolls horizontally off-screen)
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

                            // Synchronized horizontal EPG timeline with sticky time ruler & auto-scroll to Now
                            ScrollViewReader { hProxy in
                                ScrollView(.horizontal) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        // Non-pinned anchor track guarantees ScrollViewReader.scrollTo works reliably on iOS & tvOS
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

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(id: "favourites", title: "Favourites", icon: "star.fill")
                filterChip(id: "all", title: "All Channels", icon: "tv")
                if (store.items[.live] ?? []).contains(where: { $0.supportsCatchUp }) {
                    filterChip(id: "catchup", title: "Catch-Up Ready", icon: "clock.arrow.circlepath")
                }
                ForEach(userLibrary.customChannelLists) { list in
                    filterChip(id: "custom:\(list.id)", title: list.name, icon: "list.bullet")
                }
                ForEach((store.categories[.live] ?? []).prefix(25)) { cat in
                    filterChip(id: cat.id, title: cat.name, icon: nil)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func filterChip(id: String, title: String, icon: String?) -> some View {
        let active = selectedFilter == id
        return Button {
            selectedFilter = id
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            .font(.caption.weight(.semibold))
            #if os(iOS)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? Color.cyan : Color.white.opacity(0.12), in: Capsule())
            .foregroundStyle(active ? .black : .primary)
            #else
            .foregroundStyle(active ? .cyan : .primary)
            #endif
        }
        #if os(tvOS)
        .buttonStyle(.bordered)
        #else
        .buttonStyle(.plain)
        #endif
    }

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
                    AsyncImage(url: logo) { phase in
                        if case .success(let img) = phase {
                            img.resizable().scaledToFit()
                        } else {
                            Image(systemName: "tv")
                                .font(detailFont)
                                .foregroundStyle(.secondary)
                        }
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
        #if os(tvOS)
        .buttonStyle(.bordered)
        #else
        .buttonStyle(.plain)
        #endif
        .frame(width: channelColumnWidth, height: rowHeight)
        .clipped()
    }

    private func timelineRow(_ channel: StreamItem) -> some View {
        let programs = timeline.visiblePrograms(from: epgByChannel[channel.id] ?? [])
        let nowX = CGFloat(timeline.xOffset(for: .now, pointsPerMinute: Double(pointsPerMinute)))

        return ZStack(alignment: .leading) {
            if programs.isEmpty {
                HStack(spacing: 6) {
                    if loadingIDs.contains(channel.id) {
                        ProgressView().controlSize(.mini)
                        Text("Loading guide…").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("No EPG schedule available — select channel to watch live")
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
        #if os(tvOS)
        .buttonStyle(.card)
        #else
        .buttonStyle(.plain)
        #endif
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
                    #if os(iOS)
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
                    #endif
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

    private func loadEPGIfNeeded(for channel: StreamItem) async {
        guard epgByChannel[channel.id] == nil, !loadingIDs.contains(channel.id) else { return }
        loadingIDs.insert(channel.id)
        defer { loadingIDs.remove(channel.id) }
        let programs = await store.fetchFullEPG(for: channel, credentials: credentials)
        epgByChannel[channel.id] = programs
    }
}

// MARK: - Multi-View / Split Screen (2-4 Live Channels Simultaneously)

private struct MultiViewVideoCanvas: UIViewRepresentable {
    let player: VLCMediaPlayer

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        player.drawable = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if player.drawable as? UIView !== uiView {
            player.drawable = uiView
        }
    }
}

struct MultiViewScreen: View {
    let store: IPTVStore
    let userLibrary: UserLibraryStore
    let credentials: ProviderCredentials
    let initialChannels: [StreamItem]
    let onExpandChannel: (StreamItem, URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var layout: MultiViewLayout = .sideBySide
    @State private var slots: [StreamItem?] = [nil, nil, nil, nil]
    @State private var runningSlotURLs: [URL?] = [nil, nil, nil, nil]
    @State private var players: [VLCMediaPlayer] = [VLCMediaPlayer(), VLCMediaPlayer(), VLCMediaPlayer(), VLCMediaPlayer()]
    @State private var activeAudioSlot: Int = 0
    @State private var pickingSlotIndex: Int?
    @State private var channelSearchText: String = ""
    @State private var showChrome: Bool = true
    @State private var chromeHideTask: Task<Void, Never>?

    private var allLive: [StreamItem] { store.items[.live] ?? [] }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                let isPortrait = geo.size.height > geo.size.width
                gridBody(isPortrait: isPortrait)
                    .padding(4)
                    .frame(width: geo.size.width, height: geo.size.height)
            }

            #if os(tvOS)
            if !showChrome {
                // Keep a focusable target when chrome hides so Siri Remote swipe/click/PlayPause immediately reveals controls
                Button {
                    revealChrome()
                } label: {
                    Color.clear.frame(width: 1, height: 1)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onPlayPauseCommand {
                    revealChrome()
                }
            }
            #endif

            if showChrome {
                VStack(spacing: 6) {
                    topBar
                    if let maxConn = store.accountInfo?.maxConnections, maxConn <= 1 {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            Text("Your provider reports 1 max connection — playing multiple feeds at once may buffer or disconnect.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.bottom, 8)
                .background(
                    LinearGradient(
                        colors: [.black.opacity(0.82), .black.opacity(0.45), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: showChrome)
        .onAppear {
            var seeded = initialChannels
            if seeded.isEmpty {
                let favLive = userLibrary.favourites.filter { $0.section == .live }.map { $0.item }
                seeded = Array((favLive.isEmpty ? allLive : favLive).prefix(4))
            }
            for i in 0..<min(seeded.count, 4) {
                slots[i] = seeded[i]
            }
            if seeded.count >= 4 {
                layout = .quad
            } else if seeded.count == 3 {
                layout = .mainPlusTwo
            } else {
                layout = .sideBySide
            }
            startActivePlayers()
            scheduleChromeHide()
        }
        .onDisappear {
            chromeHideTask?.cancel()
            stopAllPlayers()
        }
        #if os(tvOS)
        .onMoveCommand { _ in
            revealChrome()
        }
        .onExitCommand {
            if !showChrome {
                revealChrome()
            } else {
                chromeHideTask?.cancel()
                stopAllPlayers()
                dismiss()
            }
        }
        #endif
        .onChange(of: layout) { _, _ in
            startActivePlayers()
            revealChrome()
        }
        .onChange(of: activeAudioSlot) { _, _ in
            updateAudioFocus()
            revealChrome()
        }
        .onChange(of: pickingSlotIndex) { _, idx in
            if idx != nil {
                chromeHideTask?.cancel()
                showChrome = true
            } else {
                scheduleChromeHide()
            }
        }
        .sheet(isPresented: Binding(
            get: { pickingSlotIndex != nil },
            set: { if !$0 { pickingSlotIndex = nil } }
        )) {
            channelPickerSheet
        }
    }

    private func revealChrome() {
        showChrome = true
        scheduleChromeHide()
    }

    private func scheduleChromeHide() {
        chromeHideTask?.cancel()
        chromeHideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, pickingSlotIndex == nil else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showChrome = false
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                stopAllPlayers()
                dismiss()
            } label: {
                Label("Close", systemImage: "xmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)

            Text("Multi-View")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)

            Spacer()

            ForEach(MultiViewLayout.allCases) { option in
                Button {
                    layout = option
                } label: {
                    Text(option.rawValue)
                        .font(.caption.weight(.semibold))
                        #if os(iOS)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(layout == option ? Color.cyan : Color.white.opacity(0.14), in: Capsule())
                        .foregroundStyle(layout == option ? .black : .white)
                        #else
                        .foregroundStyle(layout == option ? .cyan : .white)
                        #endif
                }
                #if os(tvOS)
                .buttonStyle(.bordered)
                #else
                .buttonStyle(.plain)
                #endif
            }

            if let activeItem = slots[activeAudioSlot],
               let url = resolveURL(for: activeItem) {
                Button {
                    stopAllPlayers()
                    dismiss()
                    onExpandChannel(activeItem, url)
                } label: {
                    Label("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func gridBody(isPortrait: Bool) -> some View {
        switch layout {
        case .sideBySide:
            if isPortrait {
                VStack(spacing: 8) {
                    tileView(index: 0)
                    tileView(index: 1)
                }
            } else {
                HStack(spacing: 8) {
                    tileView(index: 0)
                    tileView(index: 1)
                }
            }
        case .mainPlusTwo:
            if isPortrait {
                VStack(spacing: 8) {
                    tileView(index: 0)
                        .frame(maxHeight: .infinity)
                    HStack(spacing: 8) {
                        tileView(index: 1)
                        tileView(index: 2)
                    }
                    .frame(maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 8) {
                    tileView(index: 0)
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 8) {
                        tileView(index: 1)
                        tileView(index: 2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        case .quad:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    tileView(index: 0)
                    tileView(index: 1)
                }
                HStack(spacing: 8) {
                    tileView(index: 2)
                    tileView(index: 3)
                }
            }
        }
    }

    private func tileView(index: Int) -> some View {
        let isFocused = activeAudioSlot == index
        let channel = slots[index]
        return ZStack(alignment: .bottomLeading) {
            MultiViewVideoCanvas(player: players[index])
                .clipShape(RoundedRectangle(cornerRadius: showChrome ? 12 : 4, style: .continuous))
                #if os(iOS)
                .contentShape(Rectangle())
                .onTapGesture {
                    if activeAudioSlot == index {
                        showChrome.toggle()
                        if showChrome { scheduleChromeHide() }
                    } else {
                        activeAudioSlot = index
                        revealChrome()
                    }
                }
                #endif

            if showChrome {
                HStack(spacing: 8) {
                    Button {
                        activeAudioSlot = index
                        revealChrome()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isFocused ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .foregroundStyle(isFocused ? .cyan : .white.opacity(0.65))
                            Text(channel?.name ?? "Empty Slot \(index + 1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        #if os(iOS)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.72), in: Capsule())
                        #endif
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif

                    Spacer()

                    Button {
                        pickingSlotIndex = index
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            #if os(iOS)
                            .padding(7)
                            .background(.black.opacity(0.72), in: Circle())
                            #endif
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
                .padding(10)
                .transition(.opacity)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: showChrome ? 12 : 4, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.cyan.opacity(showChrome ? 1.0 : 0.45) : Color.white.opacity(showChrome ? 0.2 : 0.06),
                    lineWidth: isFocused ? (showChrome ? 2.5 : 1.5) : 1
                )
        )
    }

    private var channelPickerSheet: some View {
        let filtered: [StreamItem] = {
            let q = channelSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return Array(allLive.prefix(100)) }
            return Array(allLive.filter { $0.name.lowercased().contains(q) }.prefix(100))
        }()
        return NavigationStack {
            List(filtered) { item in
                Button {
                    if let idx = pickingSlotIndex {
                        slots[idx] = item
                        startPlayer(at: idx)
                    }
                    pickingSlotIndex = nil
                } label: {
                    Text(item.name)
                }
            }
            .searchable(text: $channelSearchText, prompt: "Search Live Channels")
            .navigationTitle("Choose Channel")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { pickingSlotIndex = nil }
                }
            }
        }
    }

    private func resolveURL(for item: StreamItem) -> URL? {
        store.playbackURL(
            for: item,
            section: .live,
            server: credentials.server,
            username: credentials.username,
            password: credentials.password
        )
    }

    private func startActivePlayers() {
        for idx in 0..<4 {
            if idx < layout.slotCount {
                startPlayer(at: idx, forceRestart: false)
            } else {
                players[idx].stop()
                players[idx].media = nil
                runningSlotURLs[idx] = nil
            }
        }
        if activeAudioSlot >= layout.slotCount {
            activeAudioSlot = 0
        }
        updateAudioFocus()
    }

    private func startPlayer(at index: Int, forceRestart: Bool = true) {
        let player = players[index]
        guard let item = slots[index], let url = resolveURL(for: item) else {
            player.stop()
            player.media = nil
            runningSlotURLs[index] = nil
            return
        }
        if !forceRestart && runningSlotURLs[index] == url && player.media != nil {
            updateAudioFocus()
            return
        }
        player.stop()
        guard let media = VLCMedia(url: url) else { return }
        media.addOption(":network-caching=1500")
        media.addOption(":live-caching=1500")
        player.media = media
        runningSlotURLs[index] = url
        player.play()
        updateAudioFocus()
    }

    private func updateAudioFocus() {
        for idx in 0..<4 {
            players[idx].audio?.isMuted = (idx != activeAudioSlot)
        }
    }

    private func stopAllPlayers() {
        for idx in 0..<players.count {
            players[idx].stop()
            players[idx].media = nil
            runningSlotURLs[idx] = nil
        }
    }
}

// MARK: - Custom Channel Lists Manager View

struct CustomChannelListsView: View {
    let store: IPTVStore
    let userLibrary: UserLibraryStore
    let credentials: ProviderCredentials
    let onPlayChannel: (StreamItem, URL?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newListName = ""
    @State private var managingListID: String?
    @State private var channelSearch = ""

    private var allLive: [StreamItem] { store.items[.live] ?? [] }

    var body: some View {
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
    }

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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { managingListID = nil }
                }
            }
        }
    }
}

// MARK: - Multi-User & Kids Profiles Sheet

struct UserProfilesSheet: View {
    let userLibrary: UserLibraryStore
    let parentalPIN: String
    let onProfileSwitched: (UserProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newProfileName = ""
    @State private var newProfileIsKids = false
    @State private var pinChallengeTarget: UserProfile?
    @State private var pinEntry = ""
    @State private var pinError: String?

    var body: some View {
        NavigationStack {
            Group {
            #if os(tvOS)
            ScrollView {
                VStack(spacing: 36) {
                    Text("Who's Watching?")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.top, 24)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 36) {
                            ForEach(userLibrary.profiles) { profile in
                            let isActive = profile.id == userLibrary.activeProfile.id
                            VStack(spacing: 14) {
                                Button {
                                    attemptSwitch(to: profile)
                                } label: {
                                    VStack(spacing: 16) {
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
                                                .frame(width: 150, height: 150)
                                            Image(systemName: profile.avatarSymbol)
                                                .font(.system(size: 64, weight: .semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .overlay(
                                            Circle()
                                                .strokeBorder(isActive ? Color.white : Color.clear, lineWidth: 5)
                                        )

                                        Text(profile.name)
                                            .font(.system(size: 26, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                        Text(profile.isKids ? "Kids · \(profile.maxRating)" : (isActive ? "Active" : "Full Access"))
                                            .font(.system(size: 18, weight: .medium))
                                            .foregroundStyle(isActive ? .cyan : .secondary)
                                    }
                                    .padding(22)
                                }
                                .buttonStyle(.card)

                                if profile.id != UserProfile.defaultID {
                                    Button(role: .destructive) {
                                        userLibrary.deleteProfile(profile)
                                    } label: {
                                        Label("Remove", systemImage: "trash")
                                            .font(.system(size: 18, weight: .semibold))
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            }
                        }
                        .padding(.horizontal, 40)
                        .padding(.vertical, 10)
                    }

                    VStack(alignment: .leading, spacing: 18) {
                        Text("Add Profile")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                        HStack(spacing: 20) {
                            TextField("Profile Name (e.g., Kids, Sarah)", text: $newProfileName)
                                .frame(maxWidth: 460)
                            Toggle("Kids Mode (PG)", isOn: $newProfileIsKids)
                                .frame(maxWidth: 300)
                            Button {
                                let created = userLibrary.addProfile(name: newProfileName, isKids: newProfileIsKids)
                                newProfileName = ""
                                newProfileIsKids = false
                                attemptSwitch(to: created)
                            } label: {
                                Label("Create Profile", systemImage: "person.badge.plus")
                                    .font(.system(size: 22, weight: .bold))
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(28)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 60)
                }
                .padding(.bottom, 40)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #else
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

                Section("Add Profile") {
                    TextField("Profile Name (e.g., Kids, Sarah)", text: $newProfileName)
                    Toggle("Kids Profile (Restricts to PG & below)", isOn: $newProfileIsKids)
                    Button {
                        let created = userLibrary.addProfile(name: newProfileName, isKids: newProfileIsKids)
                        newProfileName = ""
                        newProfileIsKids = false
                        attemptSwitch(to: created)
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
            #endif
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
    let onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sync = NearbyProviderSync()
    @State private var sendingPeerName: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Nearby Apple TVs on Wi-Fi") {
                    if sync.discoveredPeers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching for Apple TV running OzOTV on your Wi-Fi…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        ForEach(sync.discoveredPeers) { peer in
                            Button {
                                sendingPeerName = peer.name
                                sync.sendHandoff(payload, to: peer) { ok in
                                    sendingPeerName = nil
                                    if ok {
                                        onSent()
                                        dismiss()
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

                if let status = sync.statusMessage {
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
    @State private var config: TraktConfig = TraktConfigStore.load()

    var body: some View {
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
    }
}

// MARK: - Resilient Multi-URL Image & Shimmer Skeletons (Shared tvOS & iOS)

struct OzResilientImage<Placeholder: View>: View {
    let urls: [URL]
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var candidateIndex = 0

    init(
        urls: [URL?],
        contentMode: ContentMode = .fill,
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
        self.placeholder = placeholder
    }

    private var activeURL: URL? {
        guard urls.indices.contains(candidateIndex) else { return nil }
        return urls[candidateIndex]
    }

    var body: some View {
        ZStack {
            if let activeURL {
                AsyncImage(url: activeURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    case .failure:
                        placeholder()
                            .onAppear {
                                if candidateIndex + 1 < urls.count {
                                    candidateIndex += 1
                                }
                            }
                    case .empty:
                        placeholder()
                    @unknown default:
                        placeholder()
                    }
                }
                .id(activeURL)
            } else {
                placeholder()
            }
        }
        .onChange(of: urls) { _, _ in
            candidateIndex = 0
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

