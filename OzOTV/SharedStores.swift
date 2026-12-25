import SwiftUI
import UIKit
import Observation
import Network
#if os(tvOS)
import TVServices
#endif
#if os(iOS)
@preconcurrency import UserNotifications
@preconcurrency import CoreSpotlight
import UniformTypeIdentifiers
#endif

struct AppLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppLanguage = .english
}

enum OzAccentTheme: String {
    case cyan, crimson, amber, emerald

    var accent: Color {
        switch self {
        case .cyan: return .cyan
        case .crimson: return Color(red: 0.96, green: 0.28, blue: 0.32)
        case .amber: return Color(red: 0.96, green: 0.72, blue: 0.22)
        case .emerald: return Color(red: 0.18, green: 0.84, blue: 0.48)
        }
    }

    var primaryIdle: Color {
        switch self {
        case .cyan: return Color(red: 0.08, green: 0.40, blue: 0.48).opacity(0.92)
        case .crimson: return Color(red: 0.56, green: 0.12, blue: 0.16).opacity(0.92)
        case .amber: return Color(red: 0.56, green: 0.38, blue: 0.08).opacity(0.92)
        case .emerald: return Color(red: 0.08, green: 0.44, blue: 0.26).opacity(0.92)
        }
    }

    var primaryFocused: Color {
        switch self {
        case .cyan: return Color(red: 0.11, green: 0.56, blue: 0.67)
        case .crimson: return Color(red: 0.76, green: 0.17, blue: 0.22)
        case .amber: return Color(red: 0.74, green: 0.52, blue: 0.12)
        case .emerald: return Color(red: 0.12, green: 0.60, blue: 0.35)
        }
    }

    var primaryPressed: Color {
        switch self {
        case .cyan: return Color(red: 0.08, green: 0.45, blue: 0.55)
        case .crimson: return Color(red: 0.62, green: 0.13, blue: 0.18)
        case .amber: return Color(red: 0.60, green: 0.42, blue: 0.09)
        case .emerald: return Color(red: 0.09, green: 0.48, blue: 0.28)
        }
    }
}

struct OzAccentThemeKey: EnvironmentKey {
    static let defaultValue: OzAccentTheme = .cyan
}

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageEnvironmentKey.self] }
        set { self[AppLanguageEnvironmentKey.self] = newValue }
    }

    var ozTheme: OzAccentTheme {
        get { self[OzAccentThemeKey.self] }
        set { self[OzAccentThemeKey.self] = newValue }
    }
}

extension LibrarySection {
    func localizedName(in language: AppLanguage) -> String {
        L10n.t(rawValue, language: language)
    }
}

@MainActor
@Observable
final class IPTVStore {
    var items: [LibrarySection: [StreamItem]] = [:]
    var categories: [LibrarySection: [ProviderCategory]] = [:]
    var categoryPreviews: [LibrarySection: [String: CategoryPreviewSummary]] = [:]
    var isLoading = false
    var hasError = false
    var isDemoMode = false
    var message: String?
    var lastLibrarySyncDate: Date?
    var accountInfo: XtreamAccountInfo?
    var xmltvPrograms: [String: [EPGProgram]] = [:]
    var xmltvChannelDescriptors: [XMLTVChannelDescriptor] = []
    var linkedEPGChannelByStreamID: [String: String] = [:]
    var manualEPGOverrides: [String: String] = ManualEPGOverrideStore.load()
    var channelEPGOffsets: [String: Int] = ManualEPGOverrideStore.loadOffsets()
    var selectedEPGPackIDs: Set<String> = PublicEPGPackSelectionStore.loadSelectedIDs()
    var providerEPGOffsetMinutes: Int = 0
    var activeEPGPackNames: [String] = []
    var epgLastSyncedAt: Date?
    var realLiveChannelCount: Int = 0
    var isLoadingXMLTV = false
    private var tvGuideOptionsByProvider: [String: TVGuideOptions] = [:]
    @ObservationIgnored private var tvGuideSourceSignature: String?
    private var tvGuideManualChannelIDs: [String: String] = [:]
    private var preferNativeEPGOverPublic = false
    @ObservationIgnored private var parsedEPGFeed = ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
    @ObservationIgnored private var iptvOrgAliases: [String: String] = ChannelLogoCatalog.loadCachedAliasMap() ?? [:]
    @ObservationIgnored private var epgPackSignatureLoaded: String?
    @ObservationIgnored private var epgLinkTask: Task<Void, Never>?
    @ObservationIgnored private var guideOwnsEPGLink = false
    @ObservationIgnored private var cachedPrimaryEPGIndex: [IndexedLiveChannel] = []
    @ObservationIgnored private var cachedVODMovieLookup: [String: StreamItem] = [:]
    @ObservationIgnored private var cachedVODLookupStamp: Date?
    @ObservationIgnored private var loadedAccountKey: String?
    @ObservationIgnored private var embeddedEPGURL: URL?
    @ObservationIgnored private var fullEPGCache: [String: (fetchedAt: Date, programs: [EPGProgram])] = [:]
    @ObservationIgnored private(set) var mediaInfoCache: [String: MediaInfoDetails] = [:]
    @ObservationIgnored private var mediaInfoLoadTask: Task<Void, Never>?
    @ObservationIgnored private var mediaInfoSaveTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundEnrichTask: Task<Void, Never>?
    @ObservationIgnored private var liveLogoIndex: [String: String] = [:]
    @ObservationIgnored private var liveLogoLoadTask: Task<Void, Never>?
    @ObservationIgnored private var xmltvLoadTask: Task<Void, Never>?
    @ObservationIgnored private var guideOwnsXMLTVLoad = false
    @ObservationIgnored private var xmltvGeneration: Int = 0
    @ObservationIgnored private var activeEPGRequests = 0
    @ObservationIgnored private(set) var catalogGeneration: Int = 0
    #if os(tvOS)
    @ObservationIgnored private let episodeRequests = ProviderEpisodeRequests()
    #endif

    init() {
        // Hydrate persisted MediaInfo cache (country, genre, director, cast, releaseYear) off the main thread
        let initialGen = catalogGeneration
        mediaInfoLoadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                MediaInfoDiskCache.load()
            }.value
            guard let self, self.catalogGeneration == initialGen, !loaded.isEmpty else { return }
            var merged = loaded
            for (k, v) in self.mediaInfoCache { merged[k] = v }
            self.mediaInfoCache = merged
        }
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
                let updatedOverrides = ManualEPGOverrideStore.load()
                let updatedOffsets = ManualEPGOverrideStore.loadOffsets()
                let updatedPacks = PublicEPGPackSelectionStore.loadSelectedIDs()
                let overridesChanged = updatedOverrides != self.manualEPGOverrides
                self.manualEPGOverrides = updatedOverrides
                self.channelEPGOffsets = updatedOffsets
                self.selectedEPGPackIDs = updatedPacks
                if overridesChanged {
                    self.relinkLiveEPGInBackground()
                }
            }
        }
    }

    func awaitMediaInfoHydration() async {
        await mediaInfoLoadTask?.value
    }

    func applySyncedEPGConfig(_ config: SyncedEPGConfig) {
        let overridesChanged = config.manualOverrides != manualEPGOverrides
        manualEPGOverrides = config.manualOverrides
        channelEPGOffsets = config.channelOffsets
        selectedEPGPackIDs = Set(config.selectedPackIDs)
        if overridesChanged {
            relinkLiveEPGInBackground()
        }
    }

    func clearLibrary(clearDiskCache: Bool = false) {
        catalogGeneration &+= 1
        isLoading = false
        items = [:]
        categories = [:]
        categoryPreviews = [:]
        lastLibrarySyncDate = nil
        loadedAccountKey = nil
        accountInfo = nil
        embeddedEPGURL = nil
        clearSmartEPGData()
        backgroundEnrichTask?.cancel()
        mediaInfoSaveTask?.cancel()
        mediaInfoLoadTask?.cancel()
        liveLogoLoadTask?.cancel()
        liveLogoLoadTask = nil
        mediaInfoCache = [:]
        MediaInfoDiskCache.clear()
        invalidateV2Caches()
        isDemoMode = false
        hasError = false
        message = nil
        if clearDiskCache {
            LibraryCacheStore.clear()
        }
    }

    struct StagedCatalogLoad: Sendable {
        let accountKey: String
        let items: [LibrarySection: [StreamItem]]
        let categories: [LibrarySection: [ProviderCategory]]
        let previews: [LibrarySection: [String: CategoryPreviewSummary]]
        let savedAt: Date
        let isDemoMode: Bool
        let embeddedEPGURL: URL?
        let message: String?
        let fromCache: Bool
    }

    /// Fetches (or loads from valid per-provider disk cache when offline/fresh) a target provider's catalog
    /// WITHOUT mutating any active store state, so failures or cancellations roll back cleanly.
    func stageConnect(
        credentials: ProviderCredentials,
        forceRefresh: Bool = true,
        refreshIntervalHours: Int = 24,
        lowDataActive: Bool = false,
        requirePlayableCatalog: Bool = false
    ) async throws -> StagedCatalogLoad {
        let clean = credentials.normalized
        guard clean.isComplete else {
            throw URLError(.badURL)
        }
        let accountKey = ProviderScopeKey.cacheAccountKey(from: clean)

        func loadCachedFallback() async -> StagedCatalogLoad? {
            await Task.detached(priority: .userInitiated) {
                guard let snapshot = LibraryCacheStore.load(for: clean) else { return nil }
                let cachedItems: [LibrarySection: [StreamItem]] = [
                    .live: snapshot.live,
                    .movies: snapshot.movies,
                    .series: snapshot.series
                ]
                let cachedCategories: [LibrarySection: [ProviderCategory]] = [
                    .live: snapshot.liveCategories,
                    .movies: snapshot.movieCategories,
                    .series: snapshot.seriesCategories
                ]
                let total = cachedItems.values.reduce(0) { $0 + $1.count }
                guard total > 0 else { return nil }
                let previews = cachedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                return StagedCatalogLoad(
                    accountKey: accountKey,
                    items: cachedItems,
                    categories: cachedCategories,
                    previews: previews,
                    savedAt: snapshot.savedAt,
                    isDemoMode: false,
                    embeddedEPGURL: snapshot.embeddedEPGURL,
                    message: "Offline · loaded \(total) cached titles",
                    fromCache: true
                )
            }.value
        }

        if !forceRefresh, let cached = await loadCachedFallback(),
           (lowDataActive || LibraryCacheStore.isFresh(savedAt: cached.savedAt, refreshIntervalHours: refreshIntervalHours)) {
            return cached
        }

        if clean.isM3U {
            let trimmed = clean.server
            do {
                let playlistText: String
                if trimmed.hasPrefix("#EXTM3U") {
                    playlistText = trimmed
                } else if let url = URL(string: trimmed) {
                    if url.isFileURL {
                        playlistText = try String(contentsOf: url, encoding: .utf8)
                    } else {
                        var req = URLRequest(url: url, timeoutInterval: 30)
                        req.setValue("OzOTV/1.1", forHTTPHeaderField: "User-Agent")
                        let (data, response) = try await URLSession.shared.data(for: req)
                        try ProviderHTTPStatusError.validate(response, reportStatus: true)
                        playlistText = String(data: data, encoding: .utf8)
                            ?? String(data: data, encoding: .isoLatin1)
                            ?? ""
                    }
                } else {
                    throw URLError(.badURL)
                }
                try Task.checkCancellation()
                // Reject non-playlist responses (e.g. 200 OK HTML login/error pages) so they roll back instead of committing empty catalogs.
                let hasM3UMarker = playlistText.contains("#EXTM3U") || playlistText.contains("#EXTINF:")
                guard hasM3UMarker else {
                    throw URLError(.cannotParseResponse)
                }
                let parsed = await Task.detached(priority: .userInitiated) {
                    let res = M3UParser.parse(playlistText)
                    let loadedItems: [LibrarySection: [StreamItem]] = [
                        .live: res.live,
                        .movies: res.movies,
                        .series: res.series
                    ]
                    let loadedCats: [LibrarySection: [ProviderCategory]] = [
                        .live: res.liveCategories,
                        .movies: res.movieCategories,
                        .series: res.seriesCategories
                    ]
                    let previews = loadedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                    return (res, loadedItems, loadedCats, previews)
                }.value
                try Task.checkCancellation()
                let total = parsed.0.totalCount
                guard total > 0 || !requirePlayableCatalog else { throw URLError(.cannotParseResponse) }
                return StagedCatalogLoad(
                    accountKey: accountKey,
                    items: parsed.1,
                    categories: parsed.2,
                    previews: parsed.3,
                    savedAt: Date(),
                    isDemoMode: false,
                    embeddedEPGURL: parsed.0.embeddedEPGURL,
                    message: total > 0 ? "M3U Loaded · \(total) titles" : "Playlist loaded, but no playable streams were found.",
                    fromCache: false
                )
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                    throw CancellationError()
                }
                // Allow switching back to a previously cached provider while offline; otherwise propagate so caller rolls back.
                if ProviderHTTPStatusError.permitsCatalogCache(after: error, allowEmptyCatalog: requirePlayableCatalog),
                   let cached = await loadCachedFallback() {
                    return cached
                }
                throw error
            }
        } else {
            guard let base = URL(string: clean.server) else {
                throw URLError(.badURL)
            }
            do {
                async let live = fetch(base: base, username: clean.username, password: clean.password, action: "get_live_streams", reportHTTPStatus: true)
                async let movies = fetch(base: base, username: clean.username, password: clean.password, action: "get_vod_streams", reportHTTPStatus: true)
                async let series = fetch(base: base, username: clean.username, password: clean.password, action: "get_series", reportHTTPStatus: true)
                async let liveCategories = fetchCategories(base: base, username: clean.username, password: clean.password, action: "get_live_categories", reportHTTPStatus: true)
                async let movieCategories = fetchCategories(base: base, username: clean.username, password: clean.password, action: "get_vod_categories", reportHTTPStatus: true)
                async let seriesCategories = fetchCategories(base: base, username: clean.username, password: clean.password, action: "get_series_categories", reportHTTPStatus: true)
                let (liveItems, movieItems, seriesItems, liveCats, movieCats, seriesCats) = try await (
                    live, movies, series, liveCategories, movieCategories, seriesCategories
                )
                try Task.checkCancellation()
                let loadedItems: [LibrarySection: [StreamItem]] = [
                    .live: liveItems,
                    .movies: movieItems,
                    .series: seriesItems
                ]
                let loadedCategories: [LibrarySection: [ProviderCategory]] = [
                    .live: liveCats,
                    .movies: movieCats,
                    .series: seriesCats
                ]
                let builtPreviews = await Task.detached(priority: .userInitiated) {
                    loadedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                }.value
                try Task.checkCancellation()
                let total = loadedItems.values.reduce(0) { $0 + $1.count }
                guard total > 0 || !requirePlayableCatalog else { throw URLError(.cannotParseResponse) }
                return StagedCatalogLoad(
                    accountKey: accountKey,
                    items: loadedItems,
                    categories: loadedCategories,
                    previews: builtPreviews,
                    savedAt: Date(),
                    isDemoMode: false,
                    embeddedEPGURL: nil,
                    message: total > 0 ? "Connected · \(total) titles loaded" : "Connected, but this account has no titles.",
                    fromCache: false
                )
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                    throw CancellationError()
                }
                if ProviderHTTPStatusError.permitsCatalogCache(after: error, allowEmptyCatalog: requirePlayableCatalog),
                   let cached = await loadCachedFallback() {
                    return cached
                }
                throw error
            }
        }
    }

    /// Atomically commits a verified `StagedCatalogLoad` after clearing all old-provider EPG, metadata, and discovery caches.
    /// Returns the count of old direct stream-ID EPG overrides/offsets stripped.
    @discardableResult
    func commitStagedCatalog(
        _ staged: StagedCatalogLoad,
        credentials: ProviderCredentials,
        lowDataActive: Bool = false,
        stripDirectEPGOverrides: Bool = true
    ) -> Int {
        catalogGeneration &+= 1
        clearSmartEPGData()
        backgroundEnrichTask?.cancel()
        mediaInfoSaveTask?.cancel()
        mediaInfoLoadTask?.cancel()
        liveLogoLoadTask?.cancel()
        liveLogoLoadTask = nil
        accountInfo = nil
        mediaInfoCache = [:]
        MediaInfoDiskCache.clear()
        invalidateV2Caches()

        let epgCloud: NSUbiquitousKeyValueStore? = ProviderCredentialsStore.isICloudSyncEnabled() ? .default : nil
        let strippedEPGOverrides = stripDirectEPGOverrides ? ManualEPGOverrideStore.stripProviderDirectKeys(cloud: epgCloud) : 0
        manualEPGOverrides = ManualEPGOverrideStore.load(cloud: epgCloud)
        channelEPGOffsets = ManualEPGOverrideStore.loadOffsets(cloud: epgCloud)

        items = staged.items
        categories = staged.categories
        categoryPreviews = staged.previews
        embeddedEPGURL = staged.embeddedEPGURL
        lastLibrarySyncDate = staged.savedAt
        loadedAccountKey = staged.accountKey
        isDemoMode = staged.isDemoMode
        hasError = false
        isLoading = false
        message = staged.message

        let total = staged.items.values.reduce(0) { $0 + $1.count }
        if !staged.fromCache && !staged.isDemoMode && total > 0 {
            let snapshot = CachedLibrarySnapshot(
                accountKey: staged.accountKey,
                savedAt: staged.savedAt,
                live: staged.items[.live] ?? [],
                movies: staged.items[.movies] ?? [],
                series: staged.items[.series] ?? [],
                liveCategories: staged.categories[.live] ?? [],
                movieCategories: staged.categories[.movies] ?? [],
                seriesCategories: staged.categories[.series] ?? [],
                embeddedEPGURL: staged.embeddedEPGURL
            )
            Task.detached(priority: .utility) {
                LibraryCacheStore.save(snapshot)
            }
        }

        if !lowDataActive && !staged.isDemoMode {
            let clean = credentials.normalized
            enrichLiveArtworkIfNeeded()
            if !clean.isM3U, let base = URL(string: clean.server) {
                Task { [weak self] in
                    await self?.fetchAccountInfo(base: base, username: clean.username, password: clean.password)
                }
            }
            #if os(iOS)
            ensureSmartEPGReady(credentials: clean, initialDelaySeconds: clean.isM3U ? 0 : 1.5)
            #endif
        }

        return strippedEPGOverrides
    }

    func loadDemoCatalog() {
        catalogGeneration &+= 1
        embeddedEPGURL = nil
        clearSmartEPGData()
        backgroundEnrichTask?.cancel()
        mediaInfoSaveTask?.cancel()
        mediaInfoLoadTask?.cancel()
        liveLogoLoadTask?.cancel()
        liveLogoLoadTask = nil
        accountInfo = nil
        mediaInfoCache = [:]
        invalidateV2Caches()

        isLoading = false
        hasError = false
        isDemoMode = true
        loadedAccountKey = ProviderScopeKey.demo
        let demoItems: [LibrarySection: [StreamItem]] = [
            .live: DemoCatalog.liveItems,
            .movies: DemoCatalog.movieItems,
            .series: DemoCatalog.seriesItems
        ]
        let demoCategories: [LibrarySection: [ProviderCategory]] = [
            .live: DemoCatalog.liveCategories,
            .movies: DemoCatalog.movieCategories,
            .series: DemoCatalog.seriesCategories
        ]
        items = demoItems
        categories = demoCategories
        categoryPreviews = demoItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
        lastLibrarySyncDate = .now
        let total = demoItems.values.reduce(0) { $0 + $1.count }
        message = "Demo Mode · \(total) sample streams"
    }

    func loadUITestCatalog() {
        catalogGeneration &+= 1
        embeddedEPGURL = nil
        clearSmartEPGData()
        backgroundEnrichTask?.cancel()
        mediaInfoSaveTask?.cancel()
        mediaInfoLoadTask?.cancel()
        liveLogoLoadTask?.cancel()
        liveLogoLoadTask = nil
        accountInfo = nil
        mediaInfoCache = [:]
        invalidateV2Caches()

        isLoading = false
        hasError = false
        isDemoMode = true
        loadedAccountKey = "uitest"
        let testItems: [LibrarySection: [StreamItem]] = [
            .live: UITestCatalog.liveItems,
            .movies: UITestCatalog.movieItems,
            .series: UITestCatalog.seriesItems
        ]
        let testCategories: [LibrarySection: [ProviderCategory]] = [
            .live: UITestCatalog.liveCategories,
            .movies: UITestCatalog.movieCategories,
            .series: UITestCatalog.seriesCategories
        ]
        items = testItems
        categories = testCategories
        categoryPreviews = testItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
        lastLibrarySyncDate = .now
        let total = testItems.values.reduce(0) { $0 + $1.count }
        message = "\(UITestCatalog.providerName) · \(total) streams"
    }

    func connect(
        credentials: ProviderCredentials,
        forceRefresh: Bool = false,
        refreshIntervalHours: Int = 24,
        lowDataActive: Bool = false
    ) async {
        let clean = credentials.normalized
        if clean.isM3U {
            await connectM3U(
                source: clean.server,
                xmltvURLString: clean.xmltvURL,
                epgOffsetMinutes: clean.epgOffsetMinutes,
                forceRefresh: forceRefresh,
                refreshIntervalHours: refreshIntervalHours,
                lowDataActive: lowDataActive
            )
        } else {
            #if os(iOS)
            let expectedGen = catalogGeneration
            #endif
            await connect(
                server: clean.server,
                username: clean.username,
                password: clean.password,
                forceRefresh: forceRefresh,
                refreshIntervalHours: refreshIntervalHours,
                lowDataActive: lowDataActive
            )
            #if os(iOS)
            guard catalogGeneration == expectedGen else { return }
            if !lowDataActive {
                ensureSmartEPGReady(credentials: clean, forceRefresh: forceRefresh, initialDelaySeconds: forceRefresh ? 0 : 1.5)
            }
            #endif
        }
    }

    func connectM3U(
        source: String,
        xmltvURLString: String = "",
        epgOffsetMinutes: Int = 0,
        forceRefresh: Bool = false,
        refreshIntervalHours: Int = 24,
        lowDataActive: Bool = false
    ) async {
        isDemoMode = false
        accountInfo = nil
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hasError = true
            message = "Enter a valid M3U playlist URL."
            return
        }
        let playlistCredentials = ProviderCredentials(server: trimmed, username: "", password: "", sourceType: .m3u)
        let accountKey = ProviderScopeKey.cacheAccountKey(from: playlistCredentials)
        let loadGen = catalogGeneration
        #if os(iOS)
        let guideCredentials = ProviderCredentials(
            server: trimmed, username: "", password: "", sourceType: .m3u,
            xmltvURL: xmltvURLString, epgOffsetMinutes: epgOffsetMinutes
        )
        #endif

        if !forceRefresh {
            if loadedAccountKey == accountKey && !items.isEmpty {
                if lowDataActive {
                    hasError = false
                    return
                }
                if let lastSync = lastLibrarySyncDate,
                   LibraryCacheStore.isFresh(savedAt: lastSync, refreshIntervalHours: refreshIntervalHours) {
                    hasError = false
                    return
                }
            }
            if loadedAccountKey != accountKey || items.isEmpty {
                isLoading = true
                let loadedCache: (
                    snapshot: CachedLibrarySnapshot,
                    items: [LibrarySection: [StreamItem]],
                    categories: [LibrarySection: [ProviderCategory]],
                    previews: [LibrarySection: [String: CategoryPreviewSummary]]
                )? = await Task.detached(priority: .userInitiated) {
                    guard let snapshot = LibraryCacheStore.load(for: playlistCredentials) else { return nil }
                    let cachedItems: [LibrarySection: [StreamItem]] = [
                        .live: snapshot.live,
                        .movies: snapshot.movies,
                        .series: snapshot.series
                    ]
                    let cachedCategories: [LibrarySection: [ProviderCategory]] = [
                        .live: snapshot.liveCategories,
                        .movies: snapshot.movieCategories,
                        .series: snapshot.seriesCategories
                    ]
                    let cachedPreviews = cachedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                    return (snapshot, cachedItems, cachedCategories, cachedPreviews)
                }.value

                guard catalogGeneration == loadGen else { return }
                if let loadedCache {
                    items = loadedCache.items
                    categories = loadedCache.categories
                    categoryPreviews = loadedCache.previews
                    embeddedEPGURL = loadedCache.snapshot.embeddedEPGURL
                    lastLibrarySyncDate = loadedCache.snapshot.savedAt
                    loadedAccountKey = accountKey
                    hasError = false
                    let total = loadedCache.items.values.reduce(0) { $0 + $1.count }
                    message = total > 0 ? "Cached M3U · \(total) titles loaded" : nil
                    #if os(iOS)
                    if !lowDataActive { ensureSmartEPGReady(credentials: guideCredentials) }
                    #endif
                    if total > 0 && (lowDataActive || LibraryCacheStore.isFresh(savedAt: loadedCache.snapshot.savedAt, refreshIntervalHours: refreshIntervalHours)) {
                        isLoading = false
                        return
                    }
                }
            }
        }

        isLoading = true
        hasError = false
        message = nil
        defer { if catalogGeneration == loadGen { isLoading = false } }

        do {
            let playlistText: String
            if trimmed.hasPrefix("#EXTM3U") {
                playlistText = trimmed
            } else if let url = URL(string: trimmed) {
                if url.isFileURL {
                    playlistText = try String(contentsOf: url, encoding: .utf8)
                } else {
                    var req = URLRequest(url: url, timeoutInterval: 30)
                    req.setValue("OzOTV/1.1", forHTTPHeaderField: "User-Agent")
                    let (data, response) = try await URLSession.shared.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw URLError(.badServerResponse)
                    }
                    playlistText = String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .isoLatin1)
                        ?? ""
                }
            } else {
                throw URLError(.badURL)
            }

            let parsed = await Task.detached(priority: .userInitiated) {
                let res = M3UParser.parse(playlistText)
                let loadedItems: [LibrarySection: [StreamItem]] = [
                    .live: res.live,
                    .movies: res.movies,
                    .series: res.series
                ]
                let loadedCats: [LibrarySection: [ProviderCategory]] = [
                    .live: res.liveCategories,
                    .movies: res.movieCategories,
                    .series: res.seriesCategories
                ]
                let previews = loadedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                return (res, loadedItems, loadedCats, previews)
            }.value

            guard catalogGeneration == loadGen else { return }
            let now = Date()
            items = parsed.1
            categories = parsed.2
            categoryPreviews = parsed.3
            embeddedEPGURL = parsed.0.embeddedEPGURL
            lastLibrarySyncDate = now
            loadedAccountKey = accountKey
            let total = parsed.0.totalCount
            message = total > 0 ? "M3U Loaded · \(total) titles" : "Playlist loaded, but no playable streams were found."

            if !lowDataActive {
                enrichLiveArtworkIfNeeded()
                #if os(iOS)
                ensureSmartEPGReady(credentials: guideCredentials, forceRefresh: forceRefresh)
                #endif
            }
            if total > 0 {
                let snapshot = CachedLibrarySnapshot(
                    accountKey: accountKey,
                    savedAt: now,
                    live: parsed.0.live,
                    movies: parsed.0.movies,
                    series: parsed.0.series,
                    liveCategories: parsed.0.liveCategories,
                    movieCategories: parsed.0.movieCategories,
                    seriesCategories: parsed.0.seriesCategories,
                    embeddedEPGURL: parsed.0.embeddedEPGURL
                )
                Task.detached(priority: .utility) {
                    LibraryCacheStore.save(snapshot)
                }
            }
        } catch {
            guard catalogGeneration == loadGen, !Task.isCancelled,
                  !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            hasError = true
            message = error.localizedDescription
        }
    }

    func cancelGuideEPGLoad() {
        if guideOwnsXMLTVLoad { cancelSmartEPGLoad() }
        if guideOwnsEPGLink, epgLinkTask != nil {
            epgLinkTask?.cancel()
            epgLinkTask = nil
            guideOwnsEPGLink = false
            linkedEPGChannelByStreamID = [:]
        }
    }

    private func cancelSmartEPGLoad() {
        xmltvLoadTask?.cancel()
        xmltvLoadTask = nil
        guideOwnsXMLTVLoad = false
        xmltvGeneration &+= 1
        isLoadingXMLTV = false
    }

    private func clearSmartEPGData() {
        cancelSmartEPGLoad()
        epgLinkTask?.cancel()
        epgLinkTask = nil
        guideOwnsEPGLink = false
        parsedEPGFeed = ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
        xmltvPrograms = [:]
        xmltvChannelDescriptors = []
        linkedEPGChannelByStreamID = [:]
        epgPackSignatureLoaded = nil
        epgLastSyncedAt = nil
        realLiveChannelCount = 0
        activeEPGPackNames = []
        fullEPGCache = [:]
        cachedPrimaryEPGIndex = []
        cachedVODMovieLookup = [:]
        cachedVODLookupStamp = nil
        tvGuideSourceSignature = nil
        tvGuideManualChannelIDs = [:]
        preferNativeEPGOverPublic = false
    }

    func tvGuideOptions(for credentials: ProviderCredentials) -> TVGuideOptions {
        guard credentials.isComplete else { return TVGuideOptions() }
        let id = SavedProviderProfile.profileID(for: credentials)
        return tvGuideOptionsByProvider[id] ?? TVGuideOptions.load(providerID: id)
    }

    func isTVGuideEnabled(for credentials: ProviderCredentials) -> Bool {
        isDemoMode || tvGuideOptions(for: credentials).isEnabled
    }

    func setTVGuideEnabled(_ enabled: Bool, credentials: ProviderCredentials) {
        var options = tvGuideOptions(for: credentials)
        options.isEnabled = enabled
        updateTVGuideOptions(options, credentials: credentials)
    }

    private func updateTVGuideOptions(_ options: TVGuideOptions, credentials: ProviderCredentials) {
        let previous = tvGuideOptions(for: credentials)
        guard credentials.isComplete, !isDemoMode, options != previous else { return }
        let id = SavedProviderProfile.profileID(for: credentials)
        options.save(providerID: id)
        tvGuideOptionsByProvider[id] = options
        if hasCatalog(for: credentials) {
            if previous.isEnabled != options.isEnabled || previous.publicPackIDs != options.publicPackIDs {
                clearSmartEPGData()
            } else {
                tvGuideManualChannelIDs = options.manualChannelIDs
            }
        }
    }

    private func guideWindowPlan(manualMatches: [String: String]) -> (offsets: [String: Set<Int>], ids: Set<String>) {
        var offsets: [String: Set<Int>] = [:]
        var ids: Set<String> = []
        for item in items[.live] ?? [] {
            let minutes = channelOffsetMinutes(for: item)
            for candidate in [item.epgChannelID, manualMatches[item.id]] {
                if let id = candidate?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty {
                    ids.insert(id)
                    if minutes != 0 { offsets[id, default: []].insert(minutes) }
                }
            }
        }
        return (offsets, ids)
    }

    func ensureSmartEPGReady(
        credentials: ProviderCredentials,
        preferredLanguages: [String] = [],
        forceRefresh: Bool = false,
        initialDelaySeconds: Double = 0,
        forPresentedGuide: Bool = false
    ) {
        guard !isDemoMode, !(items[.live]?.isEmpty ?? true) else { return }
        let clean = credentials.normalized
        providerEPGOffsetMinutes = clean.epgOffsetMinutes
        let scheduleShift = -Double(clean.epgOffsetMinutes) * 60
        #if os(tvOS)
        guard hasCatalog(for: clean) else { return }
        let options = tvGuideOptions(for: clean)
        let windowPlan = guideWindowPlan(manualMatches: options.manualChannelIDs)
        #else
        let windowPlan = guideWindowPlan(manualMatches: manualEPGOverrides)
        #endif
        let windowOffsets = windowPlan.offsets
        let offsetSignature = ([String(clean.epgOffsetMinutes)] + windowOffsets.keys.sorted().map { id in
            "\(id):\(windowOffsets[id]?.sorted().map(String.init).joined(separator: ",") ?? "")"
        }).joined(separator: "\n")
        #if os(tvOS)
        let sources = options.sources(for: clean, embeddedURL: embeddedEPGURL)
        let chosenPacks = options.isEnabled ? options.selectedPacks : []
        let signature = TVGuideOptions.cacheSignature(
            providerID: SavedProviderProfile.profileID(for: clean), sources: sources, offsetSignature: offsetSignature
        )
        if tvGuideSourceSignature != signature {
            clearSmartEPGData()
            tvGuideSourceSignature = signature
        }
        tvGuideManualChannelIDs = options.manualChannelIDs
        preferNativeEPGOverPublic = !clean.isM3U && clean.xmltvURL.isEmpty
        let preserveSourcePriority = true
        #else
        guard isTVGuideEnabled(for: clean) else { return }
        let liveCats = categories[.live] ?? []
        let liveSample = Array((items[.live] ?? []).prefix(250))

        let configuredGuide = clean.isM3U && clean.xmltvURL.isEmpty && hasCatalog(for: clean)
            ? (embeddedEPGURL?.absoluteString ?? "")
            : clean.xmltvURL
        // Build ordered EPG feed URLs: Custom/embedded XMLTV -> Provider xmltv.php -> Regional Public Packs
        var feedURLs = PublicEPGPackCatalog.parseCustomURLs(from: configuredGuide)
        if let xtreamURL = EPGChannelMatcher.xtreamXMLTVURL(for: clean), !feedURLs.contains(xtreamURL) {
            feedURLs.append(xtreamURL)
        }
        let chosenPacks = PublicEPGPackCatalog.effectivePacks(
            liveCategories: liveCats,
            sampleLiveItems: liveSample,
            preferredLanguages: preferredLanguages,
            selectedPackIDs: selectedEPGPackIDs
        )
        for pack in chosenPacks where !feedURLs.contains(pack.url) {
            feedURLs.append(pack.url)
        }
        let accountKey = LibraryCacheStore.accountKey(server: clean.server, username: clean.isM3U ? "m3u" : clean.username)
        let signature = "\(accountKey)|\(chosenPacks.map(\.id).joined(separator: ","))|\(configuredGuide)|\(offsetSignature)"
        let sources = feedURLs.map { TVGuideOptions.Source(url: $0, isSupplemental: false) }
        let preserveSourcePriority = false
        #endif

        guard !sources.isEmpty else { return }
        activeEPGPackNames = chosenPacks.map(\.title)

        if !forceRefresh, epgPackSignatureLoaded == signature, !parsedEPGFeed.isEmpty,
           !parsedEPGFeed.hasExpiredWindow(at: Date.now.addingTimeInterval(scheduleShift), for: windowPlan.ids),
           let syncedAt = epgLastSyncedAt, Date.now.timeIntervalSince(syncedAt) < SmartEPGDiskCache.ttlSeconds {
            if linkedEPGChannelByStreamID.isEmpty {
                relinkLiveEPGInBackground(forPresentedGuide: forPresentedGuide)
            }
            return
        }

        if forceRefresh {
            cancelSmartEPGLoad()
        }
        guard !isLoadingXMLTV else { return }
        xmltvLoadTask?.cancel()
        xmltvGeneration &+= 1
        let expectedXMLTVGen = xmltvGeneration
        isLoadingXMLTV = true
        guideOwnsXMLTVLoad = forPresentedGuide

        xmltvLoadTask = Task { [weak self] in
            defer {
                Task { @MainActor in
                    guard let self, self.xmltvGeneration == expectedXMLTVGen else { return }
                    self.isLoadingXMLTV = false
                    self.xmltvLoadTask = nil
                    self.guideOwnsXMLTVLoad = false
                }
            }

            if initialDelaySeconds > 0 {
                try? await Task.sleep(for: .milliseconds(Int(initialDelaySeconds * 1000)))
                guard !Task.isCancelled else { return }
            }

            // Off-main-thread Cold-Launch Disk Cache Hit (zero main-thread JSON decode stall)
            if !forceRefresh {
                let diskHit = await Task.detached(priority: .utility) {
                    SmartEPGDiskCache.loadWithMetadata(
                        expectedSignature: signature, scheduleReference: Date.now.addingTimeInterval(scheduleShift),
                        guideChannelIDs: windowPlan.ids
                    )
                }.value
                guard !Task.isCancelled else { return }
                if let diskHit, let self {
                    self.epgPackSignatureLoaded = signature
                    self.epgLastSyncedAt = diskHit.savedAt
                    self.applyParsedEPGFeed(diskHit.feed, forPresentedGuide: forPresentedGuide)
                    return
                }
            }

            #if !os(tvOS)
            async let aliasFetch = ChannelLogoCatalog.fetchOrLoadAliasMap()
            #endif
            var collectedFeeds: [ParsedXMLTVFeed] = []

            for source in sources {
                if Task.isCancelled { return }
                var req = URLRequest(url: source.url, timeoutInterval: 25)
                req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
                guard let (downloadedURL, response) = try? await URLSession.shared.download(for: req),
                      (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
                    continue
                }
                let stagedURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ozotv-epg-dl-\(UUID().uuidString).tmp")
                do {
                    try FileManager.default.moveItem(at: downloadedURL, to: stagedURL)
                } catch {
                    continue
                }
                let fileSize = (try? FileManager.default.attributesOfItem(atPath: stagedURL.path)[.size] as? Int) ?? 0
                guard fileSize >= 64, fileSize <= 120_000_000 else {
                    try? FileManager.default.removeItem(at: stagedURL)
                    continue
                }
                let parse = Task.detached(priority: .background) {
                    defer { try? FileManager.default.removeItem(at: stagedURL) }
                    return XMLTVParser.parseFeed(
                        fromFile: stagedURL,
                        maxProgramsPerChannel: XMLTVParser.guideProgrammeLimit,
                        now: Date.now.addingTimeInterval(scheduleShift),
                        channelOffsets: windowOffsets
                    )
                }
                var singleFeed = await withTaskCancellationHandler {
                    await parse.value
                } onCancel: {
                    parse.cancel()
                }
                await Task.yield()
                guard !Task.isCancelled else { return }
                if !singleFeed.isEmpty {
                    if source.isSupplemental {
                        singleFeed.supplementalChannelIDs = Set(singleFeed.programsByChannelID.keys)
                    }
                    collectedFeeds.append(singleFeed)
                    if sources.count > 1, collectedFeeds.count == 1, let self {
                        self.applyParsedEPGFeed(singleFeed, forPresentedGuide: forPresentedGuide)
                    }
                }
            }

            guard !Task.isCancelled, let self else { return }
            #if !os(tvOS)
            let aliases = await aliasFetch
            guard !Task.isCancelled else { return }
            if !aliases.isEmpty {
                self.iptvOrgAliases = aliases
            }
            #endif
            guard !collectedFeeds.isEmpty else { return }

            let savedDate = Date()
            let cacheable = !preserveSourcePriority || collectedFeeds.count == sources.count
            let merged = await Task.detached(priority: .background) {
                let combined = SmartEPGLinker.mergeFeeds(collectedFeeds, preserveSourcePriority: preserveSourcePriority)
                if cacheable {
                    SmartEPGDiskCache.save(
                        feed: combined, signature: signature, now: savedDate,
                        scheduleReference: savedDate.addingTimeInterval(scheduleShift)
                    )
                }
                return combined
            }.value
            guard !Task.isCancelled else { return }
            self.epgPackSignatureLoaded = cacheable ? signature : nil
            self.epgLastSyncedAt = savedDate
            self.applyParsedEPGFeed(merged, forPresentedGuide: forPresentedGuide)
        }
    }

    private func applyParsedEPGFeed(_ feed: ParsedXMLTVFeed, forPresentedGuide: Bool) {
        parsedEPGFeed = feed
        xmltvPrograms = feed.programsByChannelID
        xmltvChannelDescriptors = feed.channels
        relinkLiveEPGInBackground(forPresentedGuide: forPresentedGuide)
    }

    func relinkLiveEPGInBackground(forPresentedGuide: Bool = false) {
        let liveStreams = items[.live] ?? []
        let liveCats = categories[.live] ?? []
        let moviesSnapshot = items[.movies] ?? []
        let movieCatsSnapshot = categories[.movies] ?? []
        let syncStamp = lastLibrarySyncDate
        let needVODRebuild = syncStamp != cachedVODLookupStamp || (cachedVODMovieLookup.isEmpty && !moviesSnapshot.isEmpty)
        let existingVOD = cachedVODMovieLookup
        let feed = parsedEPGFeed
        #if os(tvOS)
        let overrides = tvGuideManualChannelIDs
        let preferNative = preferNativeEPGOverPublic
        #else
        let overrides = manualEPGOverrides
        let aliases = iptvOrgAliases
        #endif
        guard !liveStreams.isEmpty, !feed.isEmpty else { return }

        epgLinkTask?.cancel()
        guideOwnsEPGLink = forPresentedGuide
        epgLinkTask = Task { [weak self] in
            let computed = await Task.detached(priority: .utility) {
                let realCount = liveStreams.reduce(into: 0) { acc, s in
                    if !LiveChannelCleaner.isSeparatorOrPlaceholder(s.name) { acc += 1 }
                }
                #if os(tvOS)
                let map = SmartEPGLinker.linkExactChannels(liveStreams, in: feed, manualOverrides: overrides)
                #else
                let map = SmartEPGLinker.linkCatalog(
                    streams: liveStreams,
                    categories: liveCats,
                    feed: feed,
                    iptvOrgAliases: aliases,
                    manualOverrides: overrides
                )
                #endif
                var icons: [String: URL] = [:]
                for ch in feed.channels {
                    if let raw = ch.iconURLString, let url = StreamItem.parseArtworkURL(raw) {
                        icons[ch.id] = url
                    }
                }
                var updatedLive: [StreamItem]? = nil
                if !icons.isEmpty {
                    var copy = liveStreams
                    var changed = false
                    for i in copy.indices where copy[i].artwork == nil {
                        if let epgID = map[copy[i].id], let iconURL = icons[epgID] {
                            copy[i].artwork = iconURL
                            changed = true
                        }
                    }
                    if changed { updatedLive = copy }
                }

                let effectiveLive = updatedLive ?? liveStreams
                #if os(tvOS)
                let indexedLive = effectiveLive.filter { stream in
                    guard let id = map[stream.id] else { return false }
                    return !preferNative || !feed.needsNativeScheduleCheck(channelID: id, manualOverride: overrides[stream.id])
                }
                let indexOverrides: [String: String] = [:]
                #else
                let indexedLive = effectiveLive
                let indexOverrides = overrides
                #endif
                let primaries = LiveEPGDiscoveryEngine.buildPrimaryEPGIndex(
                    liveItems: indexedLive,
                    liveCategories: liveCats,
                    linkedByStreamID: map,
                    manualOverrides: indexOverrides
                )
                let vodMap = needVODRebuild
                    ? LiveEPGDiscoveryEngine.buildVODMovieLookup(
                        movies: moviesSnapshot,
                        movieCategories: movieCatsSnapshot,
                        hiddenCategoryKeys: [],
                        kidsMode: false
                    )
                    : existingVOD
                return (realCount: realCount, links: map, enrichedLive: updatedLive, primaries: primaries, vodMap: vodMap)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.epgLinkTask = nil
            self.guideOwnsEPGLink = false
            self.realLiveChannelCount = computed.realCount
            self.linkedEPGChannelByStreamID = computed.links
            if let enrichedLive = computed.enrichedLive {
                self.itemsByIDCache.removeValue(forKey: .live)
                self.itemsByCategoryCache.removeValue(forKey: .live)
                self.savedCatalogLookup = nil
                self.liveAllowedChannelsCache = nil
                self.liveVisibleCategoriesCache = nil
                self.items[.live] = enrichedLive
            }
            self.cachedPrimaryEPGIndex = computed.primaries
            if needVODRebuild {
                self.cachedVODMovieLookup = computed.vodMap
                self.cachedVODLookupStamp = syncStamp
            }
        }
    }

    func siblingChannels(for channel: StreamItem) -> [StreamItem] {
        let catMap = Dictionary(uniqueKeysWithValues: (categories[.live] ?? []).map { ($0.id, $0.name) })
        let catName = channel.categoryID.flatMap { catMap[$0] }
        let baseFP = ChannelFingerprint.build(rawName: channel.name, categoryName: catName)
        guard !baseFP.compactKey.isEmpty else { return [channel] }
        let targetKey = "grp:\(baseFP.compactKey)|\(baseFP.numbers.joined(separator: ","))|\(baseFP.region ?? "")|\(baseFP.timeshift ?? "")|\(baseFP.audioLang ?? "")"
        let anchorWord = baseFP.tokens.first(where: { $0.count >= 3 && !$0.allSatisfy(\.isNumber) }) ?? ""
        return (items[.live] ?? []).filter { candidate in
            if candidate.id == channel.id { return true }
            if !anchorWord.isEmpty && !candidate.name.localizedCaseInsensitiveContains(anchorWord) && !MediaInfoParser.containsArabic(candidate.name) {
                return false
            }
            let candCat = candidate.categoryID.flatMap { catMap[$0] }
            return ManualEPGOverrideStore.siblingGroupKey(for: candidate, categoryName: candCat) == targetKey
        }
    }

    func channelOffsetMinutes(for channel: StreamItem) -> Int {
        guard !channelEPGOffsets.isEmpty else { return 0 }
        if let direct = channelEPGOffsets[channel.id] { return direct }
        guard channelEPGOffsets.keys.contains(where: { $0.hasPrefix("grp:") }) else { return 0 }
        let catName = categoryName(for: channel, in: .live)
        return ManualEPGOverrideStore.resolveOffset(for: channel, categoryName: catName, in: channelEPGOffsets)
    }

    func effectiveEPGOffsetMinutes(for channel: StreamItem) -> Int {
        providerEPGOffsetMinutes + channelOffsetMinutes(for: channel)
    }

    func setChannelEPGOffset(for channel: StreamItem, minutes: Int) {
        let catName = categoryName(for: channel, in: .live)
        let sibKey = ManualEPGOverrideStore.siblingGroupKey(for: channel, categoryName: catName)
        channelEPGOffsets = ManualEPGOverrideStore.setChannelOffset(
            streamID: channel.id,
            siblingKey: sibKey,
            minutes: minutes
        )
    }

    func setSelectedEPGPackIDs(
        _ ids: Set<String>,
        credentials: ProviderCredentials,
        preferredLanguages: [String] = []
    ) {
        #if os(tvOS)
        var options = tvGuideOptions(for: credentials)
        options.publicPackIDs = ids
        updateTVGuideOptions(options, credentials: credentials)
        #else
        selectedEPGPackIDs = ids
        PublicEPGPackSelectionStore.saveSelectedIDs(ids)
        ensureSmartEPGReady(
            credentials: credentials,
            preferredLanguages: preferredLanguages,
            forceRefresh: true
        )
        #endif
    }

    func setManualEPGOverride(for channel: StreamItem, epgChannelID: String?, credentials: ProviderCredentials? = nil) {
        let normalized = epgChannelID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        #if os(tvOS)
        guard let credentials, hasCatalog(for: credentials), isTVGuideEnabled(for: credentials) else { return }
        var options = tvGuideOptions(for: credentials)
        options.manualChannelIDs[channel.id] = normalized
        updateTVGuideOptions(options, credentials: credentials)
        fullEPGCache.removeValue(forKey: channel.streamID ?? channel.id)
        relinkLiveEPGInBackground(forPresentedGuide: true)
        #else
        let catName = categoryName(for: channel, in: .live)
        let sibKey = ManualEPGOverrideStore.siblingGroupKey(for: channel, categoryName: catName)
        manualEPGOverrides = ManualEPGOverrideStore.setOverride(
            streamID: channel.id,
            siblingKey: sibKey,
            epgChannelID: normalized
        )
        let siblings = siblingChannels(for: channel)
        if let normalized, !normalized.isEmpty {
            for sib in siblings {
                linkedEPGChannelByStreamID[sib.id] = normalized
                let ck = sib.streamID ?? sib.id
                fullEPGCache.removeValue(forKey: ck)
            }
            relinkLiveEPGInBackground()
        } else {
            for sib in siblings {
                linkedEPGChannelByStreamID.removeValue(forKey: sib.id)
                let ck = sib.streamID ?? sib.id
                fullEPGCache.removeValue(forKey: ck)
            }
            relinkLiveEPGInBackground()
        }
        #endif
    }

    func connect(
        server: String,
        username: String,
        password: String,
        forceRefresh: Bool = false,
        refreshIntervalHours: Int = 24,
        lowDataActive: Bool = false
    ) async {
        // Auto-detect M3U playlist URL passed through legacy signature
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && password.isEmpty
            && (trimmedServer.lowercased().hasSuffix(".m3u") || trimmedServer.lowercased().hasSuffix(".m3u8") || trimmedServer.hasPrefix("#EXTM3U")) {
            await connectM3U(
                source: trimmedServer,
                forceRefresh: forceRefresh,
                refreshIntervalHours: refreshIntervalHours,
                lowDataActive: lowDataActive
            )
            return
        }
        isDemoMode = false
        guard let base = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            hasError = true
            message = "Enter a valid server URL."
            return
        }
        let xtreamCredentials = ProviderCredentials(server: server, username: username, password: password, sourceType: .xtream)
        let accountKey = ProviderScopeKey.cacheAccountKey(from: xtreamCredentials)
        let loadGen = catalogGeneration

        if !forceRefresh {
            if loadedAccountKey == accountKey && !items.isEmpty {
                if lowDataActive {
                    hasError = false
                    return
                }
                if let lastSync = lastLibrarySyncDate,
                   LibraryCacheStore.isFresh(savedAt: lastSync, refreshIntervalHours: refreshIntervalHours) {
                    hasError = false
                    return
                }
            }

            if loadedAccountKey != accountKey || items.isEmpty {
                isLoading = true
                let loadedCache: (
                    snapshot: CachedLibrarySnapshot,
                    items: [LibrarySection: [StreamItem]],
                    categories: [LibrarySection: [ProviderCategory]],
                    previews: [LibrarySection: [String: CategoryPreviewSummary]]
                )? = await Task.detached(priority: .userInitiated) {
                    guard let snapshot = LibraryCacheStore.load(for: xtreamCredentials) else { return nil }
                    let cachedItems: [LibrarySection: [StreamItem]] = [
                        .live: snapshot.live,
                        .movies: snapshot.movies,
                        .series: snapshot.series
                    ]
                    let cachedCategories: [LibrarySection: [ProviderCategory]] = [
                        .live: snapshot.liveCategories,
                        .movies: snapshot.movieCategories,
                        .series: snapshot.seriesCategories
                    ]
                    let cachedPreviews = cachedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
                    return (snapshot, cachedItems, cachedCategories, cachedPreviews)
                }.value

                guard catalogGeneration == loadGen else { return }
                if let loadedCache {
                    items = loadedCache.items
                    categories = loadedCache.categories
                    categoryPreviews = loadedCache.previews
                    lastLibrarySyncDate = loadedCache.snapshot.savedAt
                    loadedAccountKey = accountKey
                    hasError = false
                    let total = loadedCache.items.values.reduce(0) { $0 + $1.count }
                    message = total > 0 ? "Cached · \(total) titles loaded" : nil
                    if !lowDataActive {
                        enrichLiveArtworkIfNeeded()
                    }

                    if total > 0 && (lowDataActive || LibraryCacheStore.isFresh(savedAt: loadedCache.snapshot.savedAt, refreshIntervalHours: refreshIntervalHours)) {
                        isLoading = false
                        return
                    }
                }
            }
        }

        isLoading = true
        hasError = false
        message = nil
        defer { if catalogGeneration == loadGen { isLoading = false } }

        do {
            async let live = fetch(base: base, username: username, password: password, action: "get_live_streams")
            async let movies = fetch(base: base, username: username, password: password, action: "get_vod_streams")
            async let series = fetch(base: base, username: username, password: password, action: "get_series")
            async let liveCategories = fetchCategories(base: base, username: username, password: password, action: "get_live_categories")
            async let movieCategories = fetchCategories(base: base, username: username, password: password, action: "get_vod_categories")
            async let seriesCategories = fetchCategories(base: base, username: username, password: password, action: "get_series_categories")
            let (liveItems, movieItems, seriesItems, liveCats, movieCats, seriesCats) = try await (
                live, movies, series, liveCategories, movieCategories, seriesCategories
            )
            let loadedItems: [LibrarySection: [StreamItem]] = [
                .live: liveItems,
                .movies: movieItems,
                .series: seriesItems
            ]
            let loadedCategories: [LibrarySection: [ProviderCategory]] = [
                .live: liveCats,
                .movies: movieCats,
                .series: seriesCats
            ]
            let builtPreviews = await Task.detached(priority: .userInitiated) {
                loadedItems.mapValues { CategoryPreviewBuilder.build(from: $0) }
            }.value
            guard catalogGeneration == loadGen else { return }
            let now = Date()
            items = loadedItems
            categories = loadedCategories
            categoryPreviews = builtPreviews
            lastLibrarySyncDate = now
            loadedAccountKey = accountKey
            let total = loadedItems.values.reduce(0) { $0 + $1.count }
            message = total > 0 ? "Connected · \(total) titles loaded" : "Connected, but this account has no titles."
            if !lowDataActive {
                enrichLiveArtworkIfNeeded()
            }
            Task { [weak self] in
                await self?.fetchAccountInfo(base: base, username: username, password: password)
            }
            if total > 0 {
                let snapshot = CachedLibrarySnapshot(
                    accountKey: accountKey,
                    savedAt: now,
                    live: liveItems,
                    movies: movieItems,
                    series: seriesItems,
                    liveCategories: liveCats,
                    movieCategories: movieCats,
                    seriesCategories: seriesCats
                )
                Task.detached(priority: .utility) {
                    LibraryCacheStore.save(snapshot)
                }
            }
        } catch {
            guard catalogGeneration == loadGen, !Task.isCancelled,
                  !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            hasError = true
            message = error.localizedDescription
        }
    }

    private func enrichLiveArtworkIfNeeded() {
        guard !(items[.live]?.isEmpty ?? true) else { return }
        if !liveLogoIndex.isEmpty {
            applyLiveLogoIndex(liveLogoIndex)
            return
        }
        guard liveLogoLoadTask == nil else { return }
        liveLogoLoadTask = Task { [weak self] in
            let index = await ChannelLogoCatalog.fetchOrLoadIndex()
            guard let self else { return }
            self.liveLogoLoadTask = nil
            guard !index.isEmpty else { return }
            self.liveLogoIndex = index
            self.applyLiveLogoIndex(index)
        }
    }

    private func applyLiveLogoIndex(_ index: [String: String]) {
        guard let liveItems = items[.live], !liveItems.isEmpty else { return }
        let expectedGen = catalogGeneration
        let categoryNameMap = Dictionary(
            uniqueKeysWithValues: (categories[.live] ?? []).map { ($0.id, $0.name) }
        )
        Task { [weak self] in
            let result: (enriched: [StreamItem], previews: [String: CategoryPreviewSummary], didChange: Bool) = await Task.detached(priority: .utility) {
                var didChange = false
                let enriched: [StreamItem] = liveItems.map { item in
                    var updated = item
                    if let matched = ChannelLogoCatalog.lookup(name: item.name, in: index),
                       updated.artwork != matched {
                        updated.artwork = matched
                        didChange = true
                    }
                    return updated
                }
                guard didChange else { return (enriched, [:], false) }
                let previews = CategoryPreviewBuilder.build(
                    from: enriched,
                    categoryNames: categoryNameMap,
                    logoIndex: index
                )
                return (enriched, previews, true)
            }.value
            guard let self, self.catalogGeneration == expectedGen, result.didChange else { return }
            self.itemsByIDCache.removeValue(forKey: .live)
            self.itemsByCategoryCache.removeValue(forKey: .live)
            self.liveAllowedChannelsCache = nil
            self.liveVisibleCategoriesCache = nil
            self.items[.live] = result.enriched
            self.categoryPreviews[.live] = result.previews
        }
    }

    private func fetch(base: URL, username: String, password: String, action: String, reportHTTPStatus: Bool = false) async throws -> [StreamItem] {
        let data = try await fetchData(base: base, username: username, password: password, action: action, reportHTTPStatus: reportHTTPStatus)
        return try JSONDecoder().decode([StreamItem].self, from: data)
    }

    private func fetchCategories(base: URL, username: String, password: String, action: String, reportHTTPStatus: Bool = false) async throws -> [ProviderCategory] {
        let data = try await fetchData(base: base, username: username, password: password, action: action, reportHTTPStatus: reportHTTPStatus)
        return try ProviderCategory.distinctIDs(JSONDecoder().decode([ProviderCategory].self, from: data))
    }

    private func fetchData(
        base: URL,
        username: String,
        password: String,
        action: String,
        additionalQueryItems: [URLQueryItem] = [],
        reportHTTPStatus: Bool = false
    ) async throws -> Data {
        guard var components = URLComponents(url: base.appendingPathComponent("player_api.php"), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "action", value: action)
        ] + additionalQueryItems
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        try ProviderHTTPStatusError.validate(response, reportStatus: reportHTTPStatus)
        return data
    }

    func fetchSeriesDetails(seriesID: String, server: String, username: String, password: String) async throws -> SeriesDetails {
        if isDemoMode, let demo = UITestCatalog.seriesDetails(for: seriesID) ?? DemoCatalog.seriesDetails(for: seriesID) {
            return demo
        }
        guard let base = URL(string: server) else { throw URLError(.badURL) }
        func request(reportStatus: Bool) async throws -> SeriesDetails {
            let data = try await fetchData(
                base: base,
                username: username,
                password: password,
                action: "get_series_info",
                additionalQueryItems: [URLQueryItem(name: "series_id", value: seriesID)],
                reportHTTPStatus: reportStatus
            )
            return try JSONDecoder().decode(SeriesDetails.self, from: data)
        }
        #if os(tvOS)
        let scope = ProviderScopeKey.make(from: ProviderCredentials(server: server, username: username, password: password))
        return try await episodeRequests.load(scope: scope, seriesID: seriesID, generation: catalogGeneration) {
            try await request(reportStatus: true)
        }
        #else
        return try await request(reportStatus: false)
        #endif
    }

    @discardableResult
    private func fetchAccountInfo(base: URL, username: String, password: String) async -> XtreamAccountInfo? {
        let expectedGen = catalogGeneration
        guard var components = URLComponents(url: base.appendingPathComponent("player_api.php"), resolvingAgainstBaseURL: false) else {
            return nil
        }

        components.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password)
        ]
        guard let url = components.url else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 12)
        if let (data, response) = try? await URLSession.shared.data(for: request),
           !Task.isCancelled, catalogGeneration == expectedGen,
           (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
           let info = XtreamAccountInfo.decode(from: data) {
            accountInfo = info
            return info
        }
        return nil
    }

    private func applyOffset(_ programs: [EPGProgram], for item: StreamItem?) -> [EPGProgram] {
        let delta = item.map { effectiveEPGOffsetMinutes(for: $0) } ?? providerEPGOffsetMinutes
        guard delta != 0 else { return programs }
        return programs.map { $0.shifted(byMinutes: delta) }
    }

    private func rawXMLTVPrograms(for item: StreamItem, allowingPublicFallback: Bool = false) -> [EPGProgram]? {
        guard !xmltvPrograms.isEmpty else { return nil }
        #if os(tvOS)
        let manual = tvGuideManualChannelIDs[item.id]
        guard let id = SmartEPGLinker.exactChannelID(for: item, in: xmltvPrograms, manualOverride: manual) else { return nil }
        if !allowingPublicFallback, preferNativeEPGOverPublic,
           parsedEPGFeed.needsNativeScheduleCheck(channelID: id, manualOverride: manual) {
            return nil
        }
        return parsedEPGFeed.programmes(channelID: id, offsetMinutes: channelOffsetMinutes(for: item))
        #else
        let linkedID: String?
        if manualEPGOverrides.isEmpty {
            linkedID = linkedEPGChannelByStreamID[item.id]
        } else if let direct = manualEPGOverrides[item.id], !direct.isEmpty {
            linkedID = direct
        } else {
            let catName = categoryName(for: item, in: .live)
            linkedID = ManualEPGOverrideStore.resolveOverride(for: item, categoryName: catName, in: manualEPGOverrides)
                ?? linkedEPGChannelByStreamID[item.id]
        }
        if let linkedID {
            guard let matched = parsedEPGFeed.programmes(channelID: linkedID, offsetMinutes: channelOffsetMinutes(for: item)),
                  !matched.isEmpty else { return nil }
            return matched
        }
        // Once SmartEPGLinker has indexed the catalog, unlinked streams have no match — skip fallback regexes on UI scroll
        guard linkedEPGChannelByStreamID.isEmpty else { return nil }
        return EPGChannelMatcher.matchPrograms(for: item, in: xmltvPrograms, linkedChannelID: nil)
        #endif
    }

    func xmltvPrograms(for item: StreamItem, allowingPublicFallback: Bool = false) -> [EPGProgram]? {
        guard let matched = rawXMLTVPrograms(for: item, allowingPublicFallback: allowingPublicFallback) else { return nil }
        return applyOffset(matched, for: item)
    }

    /// Zero-allocation current-program lookup for Live TV grids/shelves — shifts the query timestamp instead of copying every program array.
    func currentProgram(for item: StreamItem, at date: Date = .now) -> EPGProgram? {
        guard let matched = rawXMLTVPrograms(for: item) else { return nil }
        let delta = effectiveEPGOffsetMinutes(for: item)
        let queryDate = delta == 0 ? date : date.addingTimeInterval(TimeInterval(-delta * 60))
        guard let found = EPGNowNext.resolve(from: matched, at: queryDate).current else { return nil }
        return delta == 0 ? found : found.shifted(byMinutes: delta)
    }

    /// O(1) lookup against the background-built VOD movie title index (never scans catalog on main thread).
    func matchingVODMovie(for program: EPGProgram, hiddenCategoryKeys: Set<String> = [], kidsMode: Bool = false) -> StreamItem? {
        guard !cachedVODMovieLookup.isEmpty,
              let hit = LiveEPGDiscoveryEngine.matchingVODMovie(for: program, in: cachedVODMovieLookup) else {
            return nil
        }
        if let cid = hit.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .movies, categoryID: cid) {
            return nil
        }
        if kidsMode {
            let catLower = categoryName(for: hit, in: .movies)?.lowercased() ?? ""
            if !RecommendationEngine.isKidsCategory("\(catLower) \(hit.name.lowercased())") { return nil }
        }
        return hit
    }

    func searchLivePrograms(
        query: String,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        limit: Int = 24
    ) -> [LiveBroadcastMatch] {
        makeLiveProgrammeSearch(query: query, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, limit: limit)()
    }

    func makeLiveProgrammeSearch(
        query: String,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        limit: Int
    ) -> @Sendable () -> [LiveBroadcastMatch] {
        let primaries = cachedPrimaryEPGIndex
        let vod = cachedVODMovieLookup
        let programmes = xmltvPrograms
        let shifted = parsedEPGFeed.shiftedProgrammes
        let providerOffset = providerEPGOffsetMinutes
        let offsets = channelEPGOffsets
        return {
            LiveEPGDiscoveryEngine.searchPrograms(
                query: query,
                primaries: primaries,
                vodLookup: vod,
                xmltvPrograms: programmes,
                shiftedProgrammes: shifted,
                providerOffsetMinutes: providerOffset,
                channelOffsets: offsets,
                hiddenCategoryKeys: hiddenCategoryKeys,
                kidsMode: kidsMode,
                limit: limit
            )
        }
    }

    private func demoEPGPrograms(for streamID: String) -> [EPGProgram] {
        let cal = Calendar.current
        let now = Date()
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: now)
        let hourStart = cal.date(from: comps) ?? now
        let titles = [
            "Open Cinema Replay",
            "Live Multi-Track Broadcast",
            "Blender Documentary Hour",
            "Evening Feature Showcase",
            "Late Night Shorts"
        ]
        return (-1...3).map { offset in
            let start = hourStart.addingTimeInterval(Double(offset) * 3600)
            let end = start.addingTimeInterval(3600)
            let label = titles[(offset + 1) % titles.count]
            return EPGProgram(
                id: "demo-epg-\(streamID)-\(offset)",
                title: label,
                description: "Sample schedule entry for Demo Mode.",
                start: start,
                end: end
            )
        }
    }

    private func acquireEPGSlot() async -> Bool {
        while activeEPGRequests >= 3 {
            do {
                try await Task.sleep(for: .milliseconds(80))
            } catch {
                return false
            }
        }
        guard !Task.isCancelled else { return false }
        activeEPGRequests += 1
        return true
    }

    private func releaseEPGSlot() {
        activeEPGRequests = max(0, activeEPGRequests - 1)
    }

    func fetchFullEPG(for item: StreamItem, credentials: ProviderCredentials, includeArchive: Bool = false) async -> [EPGProgram] {
        if isDemoMode {
            return demoEPGPrograms(for: item.streamID ?? item.id)
        }
        let clean = credentials.normalized
        #if os(tvOS)
        guard isTVGuideEnabled(for: clean), hasCatalog(for: clean) else { return [] }
        #endif
        providerEPGOffsetMinutes = credentials.epgOffsetMinutes
        let xmltv = xmltvPrograms(for: item)
        if let xmltv {
            let now = Date.now
            if !includeArchive || xmltv.contains(where: { $0.end <= now && CatchUpURLBuilder.isEligible($0, for: item, now: now) }) {
                return xmltv
            }
        }
        #if os(tvOS)
        if xmltv == nil && !clean.xmltvURL.isEmpty { return [] }
        let fallback = xmltv ?? xmltvPrograms(for: item, allowingPublicFallback: true)
        #else
        let fallback = xmltv
        #endif
        let cacheKey = item.streamID ?? item.id
        if let cached = fullEPGCache[cacheKey] {
            let ttl: TimeInterval = cached.programs.isEmpty ? 20 : 300
            if Date.now.timeIntervalSince(cached.fetchedAt) < ttl {
                return cached.programs.isEmpty ? (fallback ?? []) : applyOffset(cached.programs, for: item)
            }
        }
        guard !clean.isM3U,
              let streamID = item.streamID, !streamID.isEmpty,
              let base = URL(string: clean.server) else {
            return fallback ?? applyOffset(fullEPGCache[cacheKey]?.programs ?? [], for: item)
        }

        let expectedGen = catalogGeneration
        guard await acquireEPGSlot() else { return [] }
        defer { releaseEPGSlot() }
        guard !Task.isCancelled, catalogGeneration == expectedGen else { return [] }

        // get_simple_data_table returns past (catch-up) + future programs on Xtream servers
        if let data = try? await fetchData(
            base: base,
            username: clean.username,
            password: clean.password,
            action: "get_simple_data_table",
            additionalQueryItems: [URLQueryItem(name: "stream_id", value: streamID)]
        ) {
            guard !Task.isCancelled, catalogGeneration == expectedGen else { return [] }
            let programs = EPGParser.decodeShortEPG(from: data)
            if !programs.isEmpty {
                fullEPGCache[cacheKey] = (.now, programs)
                return applyOffset(programs, for: item)
            }
        }

        guard !Task.isCancelled, catalogGeneration == expectedGen else { return [] }
        if let data = try? await fetchData(
            base: base,
            username: clean.username,
            password: clean.password,
            action: "get_short_epg",
            additionalQueryItems: [
                URLQueryItem(name: "stream_id", value: streamID),
                URLQueryItem(name: "limit", value: "24")
            ]
        ) {
            guard !Task.isCancelled, catalogGeneration == expectedGen else { return [] }
            let programs = EPGParser.decodeShortEPG(from: data)
            fullEPGCache[cacheKey] = (.now, programs)
            return programs.isEmpty ? (fallback ?? []) : applyOffset(programs, for: item)
        }
        guard catalogGeneration == expectedGen else { return [] }
        return fallback ?? applyOffset(fullEPGCache[cacheKey]?.programs ?? [], for: item)
    }

    func fetchMediaInfo(
        item: StreamItem,
        section: LibrarySection,
        seriesDetails: SeriesDetails?,
        server: String,
        username: String,
        password: String
    ) async -> MediaInfoDetails {
        let expectedGen = catalogGeneration
        let cacheKey = "\(section.id)-\(item.id)"
        let episodeMetadata = seriesDetails?.info.map {
            MediaInfoDetails.fromSeriesMetadata($0, fallbackTitle: item.name, fallbackArtwork: item.artwork)
        }
        #if os(tvOS)
        let episodeProviderID = section == .series ? episodeMetadata?.imdbID : nil
        if let providerID = episodeProviderID,
           let cached = mediaInfoCache[cacheKey], cached.imdbID != providerID {
            mediaInfoCache.removeValue(forKey: cacheKey)
        }
        #else
        let episodeProviderID: String? = nil
        #endif
        if let cached = mediaInfoCache[cacheKey] {
            #if os(tvOS)
            if section == .series, !cached.sources.contains("Provider"), let episodeMetadata {
                let enriched = MediaInfoParser.merge(primary: cached, fallback: episodeMetadata)
                mediaInfoCache[cacheKey] = enriched
                scheduleMediaInfoDiskSave()
                return enriched
            }
            #endif
            return cached
        }
        if isDemoMode {
            if let demoMovie = UITestCatalog.movieDetails(for: item.id) ?? DemoCatalog.movieDetails(for: item.id) {
                mediaInfoCache[cacheKey] = demoMovie
                return demoMovie
            }
            if section == .series, let meta = (seriesDetails ?? UITestCatalog.seriesDetails(for: item.id) ?? DemoCatalog.seriesDetails(for: item.id))?.info {
                let info = MediaInfoDetails.fromSeriesMetadata(meta, fallbackTitle: item.name, fallbackArtwork: item.artwork)
                mediaInfoCache[cacheKey] = info
                return info
            }
        }

        var merged = MediaInfoDetails(
            title: item.name,
            plot: nil,
            cast: nil,
            director: nil,
            genre: nil,
            releaseYear: nil,
            rating: nil,
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: nil,
            artwork: item.artwork,
            imdbID: nil,
            parentsGuide: nil,
            sources: []
        )

        if section == .series {
            if let episodeMetadata {
                merged = episodeMetadata
            }
            #if !os(tvOS)
            if episodeMetadata == nil, let fetched = try? await fetchSeriesDetails(
                seriesID: item.streamID ?? item.id,
                server: server,
                username: username,
                password: password
            ) {
                merged = MediaInfoDetails.fromSeriesMetadata(fetched.info, fallbackTitle: item.name, fallbackArtwork: item.artwork)
            }
            #endif
        } else if section == .movies, let streamID = item.streamID, let base = URL(string: server) {
            if let data = try? await fetchData(
                base: base,
                username: username,
                password: password,
                action: "get_vod_info",
                additionalQueryItems: [URLQueryItem(name: "vod_id", value: streamID)]
            ), let vodInfo = MediaInfoParser.decodeVODInfo(from: data, fallbackTitle: item.name, fallbackArtwork: item.artwork) {
                merged = MediaInfoParser.merge(primary: vodInfo, fallback: merged)
            }
        }

        // Enrich with IMDb rating, cast, Parents Guide, and Wikipedia synopsis (no API key required)
        let catalogIsEnglish = MediaInfoParser.containsLatinLetters(TopShelfEntry.cleanDisplayTitle(item.name))
            && !MediaInfoParser.containsArabic(TopShelfEntry.cleanDisplayTitle(item.name))
        let expectedYear = merged.releaseYear ?? TopShelfEntry.inferReleaseYear(from: item.name).map(String.init)
        var lookupCandidates = MediaInfoParser.lookupTitleCandidates(
            catalogTitle: item.name,
            originalName: merged.originalTitle,
            providerName: merged.title
        )
        var canonicalIMDbTitle: String?

        if !lookupCandidates.isEmpty {
            let needsHTTPSArtwork = TopShelfEntry.headBoardSafeImageURL(merged.artwork) == nil
            if merged.imdbID == nil || merged.cast == nil || merged.releaseYear == nil || needsHTTPSArtwork {
                for candidate in lookupCandidates {
                    if let imdbInfo = await fetchIMDbSuggestion(query: candidate, preferredYear: expectedYear) {
                        canonicalIMDbTitle = imdbInfo.title
                        merged = MediaInfoParser.merge(primary: merged, fallback: imdbInfo)
                        break
                    }
                }
            }
            if let canonicalIMDbTitle,
               !lookupCandidates.contains(where: { $0.caseInsensitiveCompare(canonicalIMDbTitle) == .orderedSame }) {
                lookupCandidates.insert(canonicalIMDbTitle, at: 0)
            }
            if section == .movies || section == .series {
                let mediaType = section == .series ? "show" : "movie"
                var richInfo: MediaInfoDetails?
                for candidate in lookupCandidates {
                    if let hit = await fetchScreenwiseDetails(
                        query: candidate,
                        mediaType: mediaType,
                        preferredIMDbID: merged.imdbID,
                        requireIMDbIDMatch: episodeProviderID != nil
                    ) {
                        richInfo = hit
                        break
                    }
                }
                if let richInfo {
                    // Prefer IMDb rating/votes & Parents Guide while keeping provider cast/duration;
                    // if catalog title was English but provider plot was Arabic, prefer the English synopsis.
                    let existingPlotIsArabic = merged.plot.map(MediaInfoParser.containsArabic) ?? false
                    merged = MediaInfoParser.merge(primary: merged, fallback: richInfo)
                    if catalogIsEnglish && existingPlotIsArabic, let englishPlot = richInfo.plot, !MediaInfoParser.containsArabic(englishPlot) {
                        merged.plot = englishPlot
                    }
                    if let imdbScore = richInfo.rating {
                        merged.rating = imdbScore
                    }
                    if let votes = richInfo.imdbVotes {
                        merged.imdbVotes = votes
                    }
                    if let rt = richInfo.rottenTomatoesScore {
                        merged.rottenTomatoesScore = rt
                    }
                }
            }
            let needsEnglishPlot = catalogIsEnglish && (merged.plot.map(MediaInfoParser.containsArabic) ?? false)
            if merged.plot == nil || needsEnglishPlot {
                if let primaryQuery = lookupCandidates.first,
                   let wikiInfo = await fetchWikipediaSummary(query: primaryQuery) {
                    if needsEnglishPlot, let englishPlot = wikiInfo.plot, !MediaInfoParser.containsArabic(englishPlot) {
                        merged.plot = englishPlot
                    } else {
                        merged = MediaInfoParser.merge(primary: merged, fallback: wikiInfo)
                    }
                }
            }
        }

        guard catalogGeneration == expectedGen else { return merged }
        mediaInfoCache[cacheKey] = merged
        scheduleMediaInfoDiskSave()
        return merged
    }

    private func scheduleMediaInfoDiskSave() {
        mediaInfoSaveTask?.cancel()
        mediaInfoSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.mediaInfoCache
            await Task.detached(priority: .utility) {
                MediaInfoDiskCache.save(snapshot)
            }.value
        }
    }

    /// Gently enriches up to `limit` uncached top Movies/Series in the background so country, genre,
    /// director, cast, and IMDb metadata build up persistently without blocking UI or hammering servers.
    func enrichTopCandidatesInBackground(
        items: [(section: LibrarySection, item: StreamItem)],
        credentials: ProviderCredentials,
        lowDataActive: Bool = false,
        limit: Int = 18
    ) {
        guard !lowDataActive, !isDemoMode, credentials.isComplete, !credentials.isM3U else { return }
        let uncached = items.filter { entry in
            entry.section != .live && mediaInfoCache["\(entry.section.id)-\(entry.item.id)"] == nil
        }.prefix(limit)
        guard !uncached.isEmpty else { return }

        backgroundEnrichTask?.cancel()
        let batch = Array(uncached)
        let server = credentials.server
        let username = credentials.username
        let password = credentials.password
        backgroundEnrichTask = Task(priority: .background) { [weak self] in
            // Wait until initial launch UI settles before doing low-priority background metadata enrichment
            try? await Task.sleep(for: .seconds(10))
            for entry in batch {
                guard !Task.isCancelled, let self else { return }
                _ = await self.fetchMediaInfo(
                    item: entry.item,
                    section: entry.section,
                    seriesDetails: nil,
                    server: server,
                    username: username,
                    password: password
                )
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }

    private func fetchScreenwiseDetails(
        query: String,
        mediaType: String,
        preferredIMDbID: String?,
        requireIMDbIDMatch: Bool
    ) async -> MediaInfoDetails? {
        var components = URLComponents(string: "https://screenwiseapp.com/api/v1/media/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: mediaType)
        ]
        guard let searchURL = components?.url else { return nil }
        var searchRequest = URLRequest(url: searchURL)
        searchRequest.timeoutInterval = 8
        guard let (searchData, searchResp) = try? await URLSession.shared.data(for: searchRequest),
              let http = searchResp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let hit = MediaInfoParser.decodeScreenwiseSearch(
                from: searchData,
                preferredIMDbID: preferredIMDbID,
                preferredType: mediaType,
                requireIMDbIDMatch: requireIMDbIDMatch
              ),
              let encodedSlug = hit.slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let detailURL = URL(string: "https://screenwiseapp.com/api/v1/media/\(encodedSlug)") else {
            return nil
        }
        var detailRequest = URLRequest(url: detailURL)
        detailRequest.timeoutInterval = 8
        guard let (detailData, detailResp) = try? await URLSession.shared.data(for: detailRequest),
              let detailHTTP = detailResp as? HTTPURLResponse, (200..<300).contains(detailHTTP.statusCode) else {
            return nil
        }
        return MediaInfoParser.decodeScreenwiseDetail(
            from: detailData,
            watchFor: hit.watchFor,
            fallbackTitle: query
        )
    }

    private func fetchIMDbSuggestion(query: String, preferredYear: String? = nil) async -> MediaInfoDetails? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://v3.sg.media-imdb.com/suggestion/x/\(encoded).json") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        return MediaInfoParser.decodeIMDbSuggestion(from: data, fallbackTitle: query, preferredYear: preferredYear)
    }

    private func fetchWikipediaSummary(query: String) async -> MediaInfoDetails? {
        let hasArabic = query.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        let host = hasArabic ? "ar.wikipedia.org" : "en.wikipedia.org"
        var searchComponents = URLComponents(string: "https://\(host)/w/api.php")
        searchComponents?.queryItems = [
            URLQueryItem(name: "action", value: "opensearch"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "namespace", value: "0"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let searchURL = searchComponents?.url else { return nil }
        var searchRequest = URLRequest(url: searchURL)
        searchRequest.timeoutInterval = 8
        guard let (searchData, _) = try? await URLSession.shared.data(for: searchRequest),
              let json = try? JSONSerialization.jsonObject(with: searchData) as? [Any],
              let titles = json.count > 1 ? (json[1] as? [String]) : nil,
              let bestTitle = titles.first,
              let encodedTitle = bestTitle.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let summaryURL = URL(string: "https://\(host)/api/rest_v1/page/summary/\(encodedTitle)") else {
            return nil
        }
        var summaryRequest = URLRequest(url: summaryURL)
        summaryRequest.timeoutInterval = 8
        guard let (summaryData, response) = try? await URLSession.shared.data(for: summaryRequest),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        return MediaInfoParser.decodeWikipediaSummary(from: summaryData, fallbackTitle: query)
    }

    nonisolated static func resolveURL(for item: StreamItem, section: LibrarySection, server: String, username: String, password: String) -> URL? {
        if let directSource = item.directSource {
            return directSource
        }
        guard let id = item.streamID, let base = URL(string: server) else { return nil }
        let folder: String
        let ext: String
        switch section {
        case .live:
            folder = "live"
            ext = item.containerExtension ?? "ts"
        case .movies:
            folder = "movie"
            ext = item.containerExtension ?? "mp4"
        case .series:
            folder = "series"
            ext = item.containerExtension ?? "mp4"
        }
        return base.appendingPathComponent(folder)
            .appendingPathComponent(username)
            .appendingPathComponent(password)
            .appendingPathComponent("\(id).\(ext)")
    }

    func playbackURL(for item: StreamItem, section: LibrarySection, server: String, username: String, password: String) -> URL? {
        Self.resolveURL(for: item, section: section, server: server, username: username, password: password)
    }

    func lowDataVariant(for item: StreamItem, in section: LibrarySection) -> LowDataVariantMatcher.Match? {
        guard section == .live || section == .movies else { return nil }
        return LowDataVariantMatcher.preferredLowDataVariant(for: item, in: items[section] ?? [])
    }

    // MARK: OzOTV 2.0 — One Title, One Card & Smart Visual Hubs

    var discoveryRevision: Int = 0
    @ObservationIgnored private var dedupCache: [String: [StackedStreamGroup]] = [:]
    @ObservationIgnored private var variantIndexBySection: [LibrarySection: [String: [StreamVariant]]] = [:]
    @ObservationIgnored private var categoryNameBySection: [LibrarySection: [String: String]] = [:]
    @ObservationIgnored private var itemsByIDCache: [LibrarySection: [String: StreamItem]] = [:]
    @ObservationIgnored private var savedCatalogLookup: ProviderCatalogReconciler.CatalogLookup?
    @ObservationIgnored private var itemsByCategoryCache: [LibrarySection: [String: [StreamItem]]] = [:]
    @ObservationIgnored private var smartHubsCache: [String: [SmartHubMatch]] = [:]
    @ObservationIgnored private var topTenCache: [String: [TopTenEntry]] = [:]
    @ObservationIgnored private var editorialShelvesCache: [String: [EditorialShelf]] = [:]
    @ObservationIgnored private var moreLikeThisCache: [String: [StreamItem]] = [:]
    @ObservationIgnored private var hiddenCanonicalsCache: (signature: String, keys: Set<String>)?
    @ObservationIgnored private var storefrontFolderCache: (key: StorefrontFolderKey, items: [StreamItem])?
    @ObservationIgnored private var liveAllowedChannelsCache: (key: LiveAllowedChannelsKey, items: [StreamItem], ids: Set<String>)?
    @ObservationIgnored private var liveVisibleCategoriesCache: (key: LiveVisibleCategoriesKey, categories: [ProviderCategory])?
    @ObservationIgnored private var freshReleasesCache: [FreshReleasesKey: [StreamItem]] = [:]
    @ObservationIgnored private var inFlightDiscoveryKeys: Set<String> = []
    @ObservationIgnored private var discoveryEpoch: Int = 0
    @ObservationIgnored private var v2CacheStamp: Date?

    private func invalidateV2Caches() {
        dedupCache = [:]
        variantIndexBySection = [:]
        categoryNameBySection = [:]
        itemsByIDCache = [:]
        savedCatalogLookup = nil
        itemsByCategoryCache = [:]
        smartHubsCache = [:]
        topTenCache = [:]
        editorialShelvesCache = [:]
        moreLikeThisCache = [:]
        hiddenCanonicalsCache = nil
        storefrontFolderCache = nil
        liveAllowedChannelsCache = nil
        liveVisibleCategoriesCache = nil
        freshReleasesCache = [:]
        inFlightDiscoveryKeys = []
        discoveryEpoch += 1
        v2CacheStamp = nil
    }

    private func ensureV2CachesFresh() {
        if v2CacheStamp != lastLibrarySyncDate {
            dedupCache = [:]
            variantIndexBySection = [:]
            categoryNameBySection = [:]
            itemsByIDCache = [:]
            savedCatalogLookup = nil
            itemsByCategoryCache = [:]
            smartHubsCache = [:]
            topTenCache = [:]
            editorialShelvesCache = [:]
            moreLikeThisCache = [:]
            hiddenCanonicalsCache = nil
            storefrontFolderCache = nil
            liveAllowedChannelsCache = nil
            liveVisibleCategoriesCache = nil
            freshReleasesCache = [:]
            inFlightDiscoveryKeys = []
            discoveryEpoch += 1
            v2CacheStamp = lastLibrarySyncDate
        }
    }

    /// O(1) cached item lookup by ID so focus handlers & Home shelves never scan 40k items on `@MainActor`.
    func item(withID id: String, in section: LibrarySection) -> StreamItem? {
        ensureV2CachesFresh()
        if let map = itemsByIDCache[section] {
            return map[id]
        }
        let raw = items[section] ?? []
        var map: [String: StreamItem] = [:]
        map.reserveCapacity(raw.count)
        for entry in raw {
            if map[entry.id] == nil { map[entry.id] = entry }
            if let sid = entry.streamID, map[sid] == nil { map[sid] = entry }
        }
        itemsByIDCache[section] = map
        return map[id]
    }

    /// Defense-in-depth catalog lookup so a stale/old-provider `StreamItem` can never reach the player.
    func catalogItem(matching candidate: StreamItem, in section: LibrarySection) -> StreamItem? {
        if let byID = item(withID: candidate.id, in: section) {
            return byID
        }
        if let sid = candidate.streamID, let byStream = item(withID: sid, in: section) {
            return byStream
        }
        guard let url = candidate.directSource?.absoluteString else { return nil }
        return catalogLookupForSavedItems().byUniqueDirectURL[section]?[url]
    }

    func catalogLookupForSavedItems() -> ProviderCatalogReconciler.CatalogLookup {
        ensureV2CachesFresh()
        if let savedCatalogLookup { return savedCatalogLookup }
        let lookup = ProviderCatalogReconciler.buildLookup(from: items)
        savedCatalogLookup = lookup
        return lookup
    }

    func containsCatalogItem(_ candidate: StreamItem, in section: LibrarySection) -> Bool {
        catalogItem(matching: candidate, in: section) != nil
    }

    func isSavedItemAvailable(_ item: StreamItem, in section: LibrarySection, downloads: DownloadManager, playableItem: StreamItem? = nil) -> Bool {
        containsCatalogItem(item, in: section)
            || downloads.localMediaURL(section: section, itemID: (playableItem ?? item).id) != nil
    }

    func hasCatalog(for credentials: ProviderCredentials) -> Bool {
        isDemoMode
            ? loadedAccountKey == ProviderScopeKey.demo
            : credentials.isComplete && loadedAccountKey == ProviderScopeKey.cacheAccountKey(from: credentials)
    }

    /// O(1) cached category-bucket lookup so opening/previewing folders never filters 40k items on `@MainActor`.
    func items(in section: LibrarySection, categoryID: String) -> [StreamItem] {
        ensureV2CachesFresh()
        if let buckets = itemsByCategoryCache[section] {
            return buckets[categoryID] ?? []
        }
        let raw = items[section] ?? []
        var buckets: [String: [StreamItem]] = [:]
        for entry in raw {
            guard let cid = entry.categoryID else { continue }
            buckets[cid, default: []].append(entry)
        }
        itemsByCategoryCache[section] = buckets
        return buckets[categoryID] ?? []
    }

    func stackedGroups(in section: LibrarySection, categoryID: String? = nil) -> [StackedStreamGroup] {
        ensureV2CachesFresh()
        let cacheKey = "\(section.id)::\(categoryID ?? "*")"
        if let cached = dedupCache[cacheKey] {
            return cached
        }
        let filtered = categoryID.map { items(in: section, categoryID: $0) } ?? (items[section] ?? [])
        let groups = TitleDeduplicator.deduplicate(filtered)
        dedupCache[cacheKey] = groups
        if categoryID == nil {
            var index: [String: [StreamVariant]] = [:]
            index.reserveCapacity(groups.count)
            for group in groups {
                index[group.canonicalKey] = group.variants
            }
            variantIndexBySection[section] = index
        }
        return groups
    }

    /// Cached O(1) lookup of hidden canonical keys so `@MainActor` folder/Home views never rescan 40k items.
    private func cachedHiddenCanonicalKeys(for tasteProfile: TasteProfile) -> Set<String> {
        ensureV2CachesFresh()
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        guard !hiddenIDs.isEmpty else { return [] }
        let sig = "\(tasteProfile.watchedItemIDs.count)|\(tasteProfile.dismissedItemIDs.count)|\(tasteProfile.dislikedItemIDs.count)|\(tasteProfile.watchedItemIDs.last ?? "")|\(tasteProfile.dismissedItemIDs.last ?? "")"
        if let hit = hiddenCanonicalsCache, hit.signature == sig {
            return hit.keys
        }
        let built = OzStorefrontEngine.hiddenCanonicalKeys(
            for: [.movies, .series],
            items: items,
            tasteProfile: tasteProfile
        )
        hiddenCanonicalsCache = (sig, built)
        return built
    }

    /// Synchronously removes a newly watched/dismissed title (and its 4K/FHD duplicate copies) from all live discovery caches
    /// so UI shelves reflect the hide on the exact next frame without waiting for a background rescan.
    func pruneHiddenItem(_ item: StreamItem, in section: LibrarySection) {
        guard section != .live else { return }
        let entryID = "\(section.id)-\(item.id)"
        let canonical = "\(section.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"
        if var existing = hiddenCanonicalsCache {
            existing.keys.insert(canonical)
            hiddenCanonicalsCache = existing
        }
        func matchesHidden(_ sec: LibrarySection, _ candidate: StreamItem) -> Bool {
            if sec != section { return false }
            if "\(sec.id)-\(candidate.id)" == entryID { return true }
            return "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: candidate.name))" == canonical
        }
        if !topTenCache.isEmpty {
            for (k, list) in topTenCache {
                let pruned = list.filter { !matchesHidden($0.section, $0.item) }
                    .enumerated()
                    .map { idx, entry in TopTenEntry(rank: idx + 1, section: entry.section, item: entry.item) }
                topTenCache[k] = pruned
            }
        }
        if !editorialShelvesCache.isEmpty {
            for (k, shelves) in editorialShelvesCache {
                editorialShelvesCache[k] = shelves.map { shelf in
                    EditorialShelf(
                        id: shelf.id,
                        title: shelf.title,
                        subtitle: shelf.subtitle,
                        icon: shelf.icon,
                        items: shelf.items.filter { !matchesHidden($0.section, $0.item) }
                    )
                }
            }
        }
        if !smartHubsCache.isEmpty {
            for (k, hubs) in smartHubsCache {
                smartHubsCache[k] = hubs.map { hub in
                    SmartHubMatch(hub: hub.hub, items: hub.items.filter { !matchesHidden($0.section, $0.item) })
                }
            }
        }
        moreLikeThisCache = [:]
        discoveryRevision &+= 1
    }

    /// Zero-regex unwatched filter for already-deduplicated `StackedStreamGroup`s using cached `group.canonicalKey`.
    func filteredUnwatchedGroups(
        _ groups: [StackedStreamGroup],
        in section: LibrarySection,
        tasteProfile: TasteProfile
    ) -> [StreamItem] {
        guard section != .live else { return groups.map(\.primary) }
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        guard !hiddenIDs.isEmpty else { return groups.map(\.primary) }
        let hiddenCanonicals = cachedHiddenCanonicalKeys(for: tasteProfile)
        var out: [StreamItem] = []
        out.reserveCapacity(groups.count)
        for group in groups {
            if hiddenIDs.contains("\(section.id)-\(group.primary.id)") { continue }
            if !hiddenCanonicals.isEmpty, hiddenCanonicals.contains("\(section.id)-\(group.canonicalKey)") {
                continue
            }
            out.append(group.primary)
        }
        return out
    }

    private struct StorefrontFolderKey: Equatable {
        let section: LibrarySection
        let categoryID: String
        let order: CategorySortOrder
        let hiddenIDs: Set<String>
        let revision: Int
    }

    private struct LiveAllowedChannelsKey: Equatable {
        let hiddenCategoryKeys: Set<String>
        let kidsMode: Bool
        let revision: Int
    }

    private struct LiveVisibleCategoriesKey: Equatable {
        let pinnedCategoryKeys: Set<String>
        let hiddenCategoryKeys: Set<String>
        let includeHidden: Bool
        let kidsMode: Bool
        let revision: Int
    }

    /// Cached filtered Live TV channel list so switching tabs or moving focus never re-scans tens of thousands of channels on `@MainActor`.
    func liveAllowedChannels(hiddenCategoryKeys: Set<String>, kidsMode: Bool) -> [StreamItem] {
        ensureV2CachesFresh()
        let key = LiveAllowedChannelsKey(hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, revision: discoveryRevision)
        if let cached = liveAllowedChannelsCache, cached.key == key { return cached.items }
        let built = LiveBroadcastDeskEngine.allChannels(
            items[.live] ?? [],
            liveCategories: categories[.live] ?? [],
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode
        )
        liveAllowedChannelsCache = (key, built, Set(built.map(\.id)))
        return built
    }

    func liveAllowedChannelIDs(hiddenCategoryKeys: Set<String>, kidsMode: Bool) -> Set<String> {
        _ = liveAllowedChannels(hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
        return liveAllowedChannelsCache?.ids ?? []
    }

    func liveVisibleCategories(
        pinnedCategoryKeys: Set<String>,
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool,
        kidsMode: Bool
    ) -> [ProviderCategory] {
        ensureV2CachesFresh()
        let key = LiveVisibleCategoriesKey(
            pinnedCategoryKeys: pinnedCategoryKeys,
            hiddenCategoryKeys: hiddenCategoryKeys,
            includeHidden: includeHidden,
            kidsMode: kidsMode,
            revision: discoveryRevision
        )
        if let cached = liveVisibleCategoriesCache, cached.key == key { return cached.categories }
        let built = LiveBroadcastDeskEngine.visibleCategories(
            from: categories[.live] ?? [],
            allLive: items[.live] ?? [],
            pinnedCategoryKeys: pinnedCategoryKeys,
            hiddenCategoryKeys: hiddenCategoryKeys,
            includeHidden: includeHidden,
            kidsMode: kidsMode
        )
        liveVisibleCategoriesCache = (key, built)
        return built
    }

    private struct FreshReleasesKey: Hashable {
        let section: LibrarySection
        let hiddenCategoryKeys: Set<String>
        let kidsMode: Bool
        let limit: Int
        let revision: Int
    }

    func freshReleases(
        in section: LibrarySection,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        limit: Int = 16
    ) -> [StreamItem] {
        ensureV2CachesFresh()
        let key = FreshReleasesKey(
            section: section,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode,
            limit: limit,
            revision: discoveryRevision
        )
        if let cached = freshReleasesCache[key] { return cached }
        let built = HomeFreshReleases.items(
            in: section,
            from: items[section] ?? [],
            categories: categories[section] ?? [],
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode,
            limit: limit
        )
        freshReleasesCache[key] = built
        return built
    }

    func storefrontFolderItems(section: LibrarySection, categoryID: String, order: CategorySortOrder, tasteProfile: TasteProfile) -> [StreamItem] {
        ensureV2CachesFresh()
        let key = StorefrontFolderKey(
            section: section, categoryID: categoryID, order: order,
            hiddenIDs: tasteProfile.hiddenVODEntryIDs, revision: discoveryRevision
        )
        if let cached = storefrontFolderCache, cached.key == key { return cached.items }
        let groups = stackedGroups(in: section, categoryID: categoryID)
        let items = order.sort(filteredUnwatchedGroups(groups, in: section, tasteProfile: tasteProfile))
        storefrontFolderCache = (key, items)
        return items
    }

    /// Filters out watched, dismissed, and disliked Movies/Series (and their 4K/FHD duplicate copies) for folder browsing.
    func filteredUnwatched(
        _ list: [StreamItem],
        in section: LibrarySection,
        tasteProfile: TasteProfile
    ) -> [StreamItem] {
        guard section != .live else { return list }
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        guard !hiddenIDs.isEmpty else { return list }
        let hiddenCanonicals = cachedHiddenCanonicalKeys(for: tasteProfile)
        return list.filter { item in
            if hiddenIDs.contains("\(section.id)-\(item.id)") { return false }
            if !hiddenCanonicals.isEmpty,
               hiddenCanonicals.contains("\(section.id)-\(TitleDeduplicator.canonicalKey(for: item.name))") {
                return false
            }
            return true
        }
    }

    /// Non-blocking sibling-quality lookup for `PlayerView` so clicking Play never runs a 40k-item dedup on `@MainActor`.
    func resolveStackedVariants(for item: StreamItem, in section: LibrarySection) async -> [StreamVariant] {
        ensureV2CachesFresh()
        let key = TitleDeduplicator.canonicalKey(for: item.name)
        let desc = TitleDeduplicator.qualityDescriptor(for: item.name)
        let fallback = [StreamVariant(item: item, qualityLabel: desc.label, qualityRank: desc.rank)]
        if let index = variantIndexBySection[section] {
            return index[key] ?? fallback
        }
        let raw = items[section] ?? []
        let epoch = discoveryEpoch
        let built: (groups: [StackedStreamGroup], index: [String: [StreamVariant]]) = await Task.detached(priority: .utility) {
            let groups = TitleDeduplicator.deduplicate(raw)
            var idx: [String: [StreamVariant]] = [:]
            idx.reserveCapacity(groups.count)
            for g in groups { idx[g.canonicalKey] = g.variants }
            return (groups, idx)
        }.value
        if discoveryEpoch == epoch {
            dedupCache["\(section.id)::*"] = built.groups
            variantIndexBySection[section] = built.index
        }
        return built.index[key] ?? fallback
    }

    /// O(1) lookup for UI badges during focus scrolling without triggering a full-catalog dedup pass.
    func cachedVariantCount(for item: StreamItem, in section: LibrarySection) -> Int {
        ensureV2CachesFresh()
        let key = TitleDeduplicator.canonicalKey(for: item.name)
        if let index = variantIndexBySection[section], let found = index[key] {
            return found.count
        }
        return 1
    }

    /// Returns ordered candidate artwork URLs for a stream, including backdrop, cached IMDb info, and deduplicated siblings.
    func bestArtworkURLs(for item: StreamItem, in section: LibrarySection, preferBackdrop: Bool = false) -> [URL] {
        ensureV2CachesFresh()
        var candidates: [URL?] = []
        let cachedInfo = mediaInfoCache["\(section.id)-\(item.id)"]
        if preferBackdrop {
            candidates.append(contentsOf: [cachedInfo?.backdropURL, item.backdrop, cachedInfo?.artwork, item.artwork])
        } else {
            candidates.append(contentsOf: [item.artwork, cachedInfo?.artwork, item.backdrop, cachedInfo?.backdropURL])
        }
        if section != .live {
            let key = TitleDeduplicator.canonicalKey(for: item.name)
            if let variants = variantIndexBySection[section]?[key] {
                for v in variants {
                    candidates.append(preferBackdrop ? v.item.backdrop : v.item.artwork)
                    candidates.append(preferBackdrop ? v.item.artwork : v.item.backdrop)
                }
            }
        }
        var seen: Set<String> = []
        var result: [URL] = []
        for url in candidates.compactMap({ $0 }) {
            if seen.insert(url.absoluteString).inserted {
                result.append(url)
            }
        }
        return result
    }

    private func tasteCacheSignature(_ t: TasteProfile) -> String {
        "\(t.updatedAt.timeIntervalSince1970)|\(t.contentLanguages.joined(separator: ","))|\(t.preferredCountries.joined(separator: ","))|\(t.genres.joined(separator: ","))|\(t.excludedGenres.joined(separator: ","))|\(t.preferredEra)|\(t.minRating)|\(t.boostedCategoryKeys.count)|\(t.excludedCategoryKeys.count)|\(t.dismissedItemIDs.count)|\(t.watchedItemIDs.count)|\(t.dislikedItemIDs.count)"
    }

    private func topTenCacheKey(
        sections: [LibrarySection],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile
    ) -> String {
        let secKey = sections.map(\.id).joined(separator: ",")
        return "\(secKey)|\(kidsMode ? 1 : 0)|\(tasteCacheSignature(tasteProfile))|\(hiddenCategoryKeys.sorted().joined(separator: ","))"
    }

    private func editorialCacheKey(
        sections: [LibrarySection],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile
    ) -> String {
        let secKey = sections.map(\.id).joined(separator: ",")
        return "\(secKey)|\(kidsMode ? 1 : 0)|\(tasteCacheSignature(tasteProfile))|\(hiddenCategoryKeys.sorted().joined(separator: ","))"
    }

    private func smartHubsCacheKey(
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile
    ) -> String {
        "\(kidsMode ? 1 : 0)|\(tasteCacheSignature(tasteProfile))|\(hiddenCategoryKeys.sorted().joined(separator: ","))"
    }

    func smartHubs(
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default,
        allowSynchronousBuild: Bool = false
    ) -> [SmartHubMatch] {
        _ = discoveryRevision
        ensureV2CachesFresh()
        let cacheKey = smartHubsCacheKey(hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        if let cached = smartHubsCache[cacheKey] {
            return cached
        }
        guard !items.values.allSatisfy(\.isEmpty) else { return [] }
        if allowSynchronousBuild {
            let built = SmartHubCatalog.buildMatches(
                items: items,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                kidsMode: kidsMode,
                tasteProfile: tasteProfile
            )
            smartHubsCache[cacheKey] = built
            return built
        }
        let flightKey = "hubs|\(cacheKey)"
        if inFlightDiscoveryKeys.insert(flightKey).inserted {
            let itemsSnap = items
            let catsSnap = categories
            let epoch = discoveryEpoch
            let slowDelay = UITestLaunchConfig.slowDiscover
            Task { [weak self] in
                if slowDelay { try? await Task.sleep(for: .milliseconds(1200)) }
                let built = await Task.detached(priority: .userInitiated) {
                    SmartHubCatalog.buildMatches(
                        items: itemsSnap,
                        categories: catsSnap,
                        hiddenCategoryKeys: hiddenCategoryKeys,
                        kidsMode: kidsMode,
                        tasteProfile: tasteProfile
                    )
                }.value
                guard let self, self.discoveryEpoch == epoch else { return }
                self.smartHubsCache[cacheKey] = built
                self.inFlightDiscoveryKeys.remove(flightKey)
                self.discoveryRevision += 1
            }
        }
        return []
    }

    func topTen(
        sections: [LibrarySection] = [.movies, .series],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default
    ) -> [TopTenEntry] {
        _ = discoveryRevision
        ensureV2CachesFresh()
        let cacheKey = topTenCacheKey(sections: sections, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        if let cached = topTenCache[cacheKey] {
            return cached
        }
        guard sections.contains(where: { !(items[$0] ?? []).isEmpty }) else { return [] }
        let flightKey = "top10|\(cacheKey)"
        if inFlightDiscoveryKeys.insert(flightKey).inserted {
            let itemsSnap = items
            let catsSnap = categories
            let epoch = discoveryEpoch
            let slowDelay = UITestLaunchConfig.slowDiscover
            Task { [weak self] in
                if slowDelay { try? await Task.sleep(for: .milliseconds(1200)) }
                let built = await Task.detached(priority: .userInitiated) {
                    OzStorefrontEngine.buildTopTen(
                        sections: sections,
                        items: itemsSnap,
                        categories: catsSnap,
                        hiddenCategoryKeys: hiddenCategoryKeys,
                        kidsMode: kidsMode,
                        tasteProfile: tasteProfile
                    )
                }.value
                guard let self, self.discoveryEpoch == epoch else { return }
                self.topTenCache[cacheKey] = built
                self.inFlightDiscoveryKeys.remove(flightKey)
                self.discoveryRevision += 1
            }
        }
        return []
    }

    func editorialShelves(
        sections: [LibrarySection] = [.movies, .series],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default
    ) -> [EditorialShelf] {
        _ = discoveryRevision
        ensureV2CachesFresh()
        let cacheKey = editorialCacheKey(sections: sections, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        if let cached = editorialShelvesCache[cacheKey] {
            return cached
        }
        guard sections.contains(where: { !(items[$0] ?? []).isEmpty }) else { return [] }
        let flightKey = "ed|\(cacheKey)"
        if inFlightDiscoveryKeys.insert(flightKey).inserted {
            let itemsSnap = items
            let catsSnap = categories
            let epoch = discoveryEpoch
            let slowDelay = UITestLaunchConfig.slowDiscover
            Task { [weak self] in
                if slowDelay { try? await Task.sleep(for: .milliseconds(1200)) }
                let built = await Task.detached(priority: .userInitiated) {
                    OzStorefrontEngine.buildEditorialShelves(
                        sections: sections,
                        items: itemsSnap,
                        categories: catsSnap,
                        hiddenCategoryKeys: hiddenCategoryKeys,
                        kidsMode: kidsMode,
                        tasteProfile: tasteProfile
                    )
                }.value
                guard let self, self.discoveryEpoch == epoch else { return }
                self.editorialShelvesCache[cacheKey] = built
                self.inFlightDiscoveryKeys.remove(flightKey)
                self.discoveryRevision += 1
            }
        }
        return []
    }

    func isDiscoveryLoading(
        sections: [LibrarySection] = [.movies, .series],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default
    ) -> Bool {
        _ = discoveryRevision
        ensureV2CachesFresh()
        if isLoading { return true }
        let hasVOD = sections.contains(where: { !(items[$0] ?? []).isEmpty })
        let hasAnyItems = !items.values.allSatisfy(\.isEmpty)
        let tKey = topTenCacheKey(sections: sections, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        let eKey = editorialCacheKey(sections: sections, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        let hKey = smartHubsCacheKey(hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        let vodLoading = hasVOD && (topTenCache[tKey] == nil || editorialShelvesCache[eKey] == nil)
        let hubsLoading = hasAnyItems && smartHubsCache[hKey] == nil
        return vodLoading || hubsLoading
    }

    /// Warms Discover shelves off the main thread only when Smart Recommendations is enabled.
    func prewarmDiscovery(
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile
    ) {
        guard !UITestLaunchConfig.slowDiscover else { return }
        _ = topTen(sections: [.movies, .series], hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        _ = smartHubs(hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
        _ = editorialShelves(sections: [.movies, .series], hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode, tasteProfile: tasteProfile)
    }

    /// Cached "More Like This" lookup so Movie/Series Details don't re-scan the catalog on every focus tick.
    func moreLikeThis(
        for anchor: StreamItem,
        section: LibrarySection,
        anchorInfo: MediaInfoDetails? = nil,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default,
        limit: Int = 14
    ) -> [StreamItem] {
        ensureV2CachesFresh()
        let infoSig = "\(anchorInfo?.genre ?? "")|\(anchorInfo?.director ?? "")|\(anchorInfo?.releaseYear ?? "")"
        let hiddenSig = "\(tasteProfile.watchedItemIDs.count)|\(tasteProfile.dismissedItemIDs.count)|\(tasteProfile.dislikedItemIDs.count)|\(tasteProfile.updatedAt.timeIntervalSince1970)"
        let cacheKey = "\(section.id)|\(anchor.id)|\(kidsMode ? 1 : 0)|\(limit)|\(infoSig)|\(hiddenSig)|\(hiddenCategoryKeys.count)"
        if let cached = moreLikeThisCache[cacheKey] {
            return cached
        }
        let built = OzStorefrontEngine.moreLikeThis(
            for: anchor,
            section: section,
            anchorInfo: anchorInfo,
            items: items[section] ?? [],
            categories: categories[section] ?? [],
            mediaInfoCache: mediaInfoCache,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode,
            tasteProfile: tasteProfile,
            limit: limit
        )
        if moreLikeThisCache.count > 40 {
            moreLikeThisCache = [:]
        }
        moreLikeThisCache[cacheKey] = built
        return built
    }

    func categoryName(for item: StreamItem, in section: LibrarySection) -> String? {
        guard let cid = item.categoryID else { return nil }
        ensureV2CachesFresh()
        if let map = categoryNameBySection[section] {
            return map[cid]
        }
        guard let list = categories[section] else { return nil }
        let map = Dictionary(list.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        categoryNameBySection[section] = map
        return map[cid]
    }

    /// Fetches the actor/director's filmography via Wikipedia + TVMaze and intersects it against the full Movies & Series catalog off the main thread.
    func resolveRelatedTitles(
        for personName: String,
        excludingItemID: String?,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) async -> [(section: LibrarySection, item: StreamItem)] {
        let filmography = await PersonFilmographyResolver.shared.fetchFilmographyTitles(for: personName)
        let itemsSnapshot = items
        let catsSnapshot = categories
        let cacheSnapshot = mediaInfoCache
        return await Task.detached(priority: .userInitiated) {
            InSightEngine.relatedTitles(
                for: personName,
                excludingItemID: excludingItemID,
                items: itemsSnapshot,
                categories: catsSnapshot,
                mediaInfoCache: cacheSnapshot,
                filmographyTitles: filmography,
                hiddenCategoryKeys: hiddenCategoryKeys,
                kidsMode: kidsMode
            )
        }.value
    }

}

@MainActor
@Observable
final class UserLibraryStore {
    private static let historyKey = "ozotv.watchHistory.v1"
    private static let historyClearedAtKey = "ozotv.watchHistoryClearedAt.v1"
    private static let deletedHistoryIDsKey = "ozotv.deletedHistoryIDs.v1"
    private static let favouritesKey = "ozotv.favourites.v1"
    private static let favouritesUpdatedAtKey = "ozotv.favouritesUpdatedAt.v1"
    private static let watchLaterKey = "ozotv.watchLater.v1"
    private static let watchLaterUpdatedAtKey = "ozotv.watchLaterUpdatedAt.v1"
    private static let lastPlayedKey = "ozotv.lastPlayed.v1"
    private static let hiddenCategoriesKey = "ozotv.hiddenCategories.v1"
    private static let hiddenCategoriesUpdatedAtKey = "ozotv.hiddenCategoriesUpdatedAt.v1"
    private static let tasteProfileKey = "ozotv.tasteProfile.v1"
    private static let customChannelListsKey = "ozotv.customChannelLists.v1"
    private static let customChannelListsUpdatedAtKey = "ozotv.customChannelListsUpdatedAt.v1"
    private static let pinnedCategoriesKey = "ozotv.pinnedCategories.v1"
    private static let pinnedCategoriesUpdatedAtKey = "ozotv.pinnedCategoriesUpdatedAt.v1"
    private static let lastChannelRecallKey = "ozotv.lastChannelRecall.v1"
    private static let lastChannelRecallUpdatedAtKey = "ozotv.lastChannelRecallUpdatedAt.v1"
    private static let newEpisodeAlertsUpdatedAtKey = "ozotv.newEpisodeAlertsUpdatedAt.v1"

    private static let cloudHistoryKey = "ozotv.icloud.watchHistory.v1"
    private static let cloudFavouritesKey = "ozotv.icloud.favourites.v1"
    private static let cloudWatchLaterKey = "ozotv.icloud.watchLater.v1"
    private static let cloudHiddenCategoriesKey = "ozotv.icloud.hiddenCategories.v1"
    private static let cloudTasteProfileKey = "ozotv.icloud.tasteProfile.v1"
    private static let cloudCustomListsKey = "ozotv.icloud.customChannelLists.v1"
    private static let cloudPinnedCategoriesKey = "ozotv.icloud.pinnedCategories.v1"
    private static let cloudRecentLiveKey = "ozotv.icloud.recentLive.v1"
    private static let cloudNewEpisodeAlertsKey = "ozotv.icloud.newEpisodeAlerts.v1"

    var profiles: [UserProfile]
    var activeProfile: UserProfile
    var watchHistory: [WatchHistoryEntry]
    var favourites: [FavouriteEntry]
    var watchLater: [WatchLaterEntry]
    var lastPlayed: TopShelfEntry?
    var hiddenCategoryKeys: Set<String>
    var tasteProfile: TasteProfile
    var customChannelLists: [CustomChannelList]
    var pinnedCategoryKeys: Set<String>
    var lastChannelRecall: LastChannelRecall
    var programReminders: [ProgramReminder]
    var newEpisodeAlerts: [NewEpisodeAlert]
    var recommendations: RecommendationResult = .empty
    var isRefreshingRecommendations: Bool = false
    var syncMutationRevision: Int = 0
    var activeProviderScopeKey: String
    var pendingProviderSwitchSummary: ProviderSwitchSummary?
    var providerSwitchError: String?
    var isSwitchingProvider: Bool = false

    @ObservationIgnored private var knownSeriesEpisodeCounts: [String: Int]
    @ObservationIgnored private var seriesEpisodeChecks: [String: SeriesEpisodeCheck] = [:]
    @ObservationIgnored private var newEpisodeScanTask: Task<Void, Never>?
    @ObservationIgnored private var fetchEpisodesForReview: ((StreamItem) async -> SeriesDetails?)?
    @ObservationIgnored private var lastNewEpisodeScanByProfile: [String: Date] = [:]
    @ObservationIgnored private var historyClearedAt: Date?
    @ObservationIgnored private var deletedHistoryIDs: [String: Date]
    @ObservationIgnored private var favouritesUpdatedAt: Date
    @ObservationIgnored private var watchLaterUpdatedAt: Date
    @ObservationIgnored private var hiddenCategoriesUpdatedAt: Date
    @ObservationIgnored private var customListsUpdatedAt: Date
    @ObservationIgnored private var pinnedCategoriesUpdatedAt: Date
    @ObservationIgnored private var lastChannelRecallUpdatedAt: Date
    @ObservationIgnored private var newEpisodeAlertsUpdatedAt: Date
    @ObservationIgnored private var recommendationTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCheckpointHistory: [WatchHistoryEntry]?
    @ObservationIgnored private var topShelfGeneration: Int = 0
    @ObservationIgnored private var spotlightGeneration: Int = 0

    var continueWatching: [WatchHistoryEntry] {
        // Actively unfinished watch-history entries belong in Up Next even if an older/remote build recorded their ID
        // in `watchedItemIDs`; only explicit dismissals/dislikes suppress them.
        let suppressed = upNextSuppressedIDs
        return WatchHistory.continueWatching(from: watchHistory).filter { !suppressed.contains($0.id) }
    }

    private var upNextSuppressedIDs: Set<String> {
        Set(tasteProfile.dismissedItemIDs).union(tasteProfile.dislikedItemIDs)
    }

    private func takeHistoryForUpdate() -> [WatchHistoryEntry] {
        defer { pendingCheckpointHistory = nil }
        return pendingCheckpointHistory ?? watchHistory
    }

    var activeNewEpisodeAlerts: [NewEpisodeAlert] {
        // A finished series still announces new episodes, so `watchedItemIDs` must not suppress them here.
        let hidden = upNextSuppressedIDs
        return newEpisodeAlerts.filter {
            !hidden.contains("\(LibrarySection.series.id)-\($0.seriesID)")
                && $0.isVisible(with: historyEntry(for: $0.seriesID, in: .series))
        }
    }

    /// Unified Live Now list (Recently Played Live first, then Favourite Live, strictly deduplicated).
    func liveNowChannels(in store: IPTVStore, limit: Int = 14) -> [StreamItem] {
        let allowedIDs = store.liveAllowedChannelIDs(
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: activeProfile.isKids
        )
        var ordered: [StreamItem] = []
        var seen: Set<String> = []
        if let cur = lastChannelRecall.currentChannelID,
           allowedIDs.contains(cur),
           let ch = store.item(withID: cur, in: .live),
           seen.insert(cur).inserted {
            ordered.append(ch)
        }
        for id in lastChannelRecall.recentChannelIDs where ordered.count < limit {
            if allowedIDs.contains(id), let ch = store.item(withID: id, in: .live), seen.insert(id).inserted {
                ordered.append(ch)
            }
        }
        for fav in favouriteLiveChannels where ordered.count < limit {
            if let channel = store.catalogItem(matching: fav.item, in: .live),
               allowedIDs.contains(channel.id),
               seen.insert(channel.id).inserted {
                ordered.append(channel)
            }
        }
        return ordered
    }

    /// Unified My List for Movies & Series — consistent across Home, My Stuff, Top Shelf, and iOS.
    var myListVOD: [FavouriteEntry] {
        favourites.filter { $0.section != .live }
    }

    /// Bookmarked Live TV channels (surfaced in Live Now on Home/Top Shelf and Favourite Channels in My Stuff).
    var favouriteLiveChannels: [FavouriteEntry] {
        favourites.filter { $0.section == .live }
    }

    private func pruneStaleLastPlayed() {
        guard let last = lastPlayed else { return }
        let isLive = (last.isLive == true) || last.id.hasPrefix("\(LibrarySection.live.id)-")
        if !isLive && !continueWatching.contains(where: { $0.id == last.id }) {
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
        }
    }

    private func scopedKey(_ base: String) -> String {
        activeProfile.storagePrefix + base
    }

    private func providerCloudKey(_ base: String) -> String {
        ProviderScopeStorage.scopedKey(
            profilePrefix: activeProfile.storagePrefix,
            scopeKey: activeProviderScopeKey,
            base: base
        )
    }

    init() {
        if UITestLaunchConfig.isEnabled {
            profiles = [UserProfile.mainDefault]
            activeProfile = UserProfile.mainDefault
            activeProviderScopeKey = "uitest"
            watchHistory = UITestLaunchConfig.skipContinueWatching ? [] : UITestCatalog.seedWatchHistory
            historyClearedAt = nil
            deletedHistoryIDs = [:]
            favourites = UITestCatalog.seedFavourites
            favouritesUpdatedAt = .distantPast
            watchLater = []
            watchLaterUpdatedAt = .distantPast
            lastPlayed = nil
            hiddenCategoryKeys = []
            hiddenCategoriesUpdatedAt = .distantPast
            tasteProfile = .default
            customChannelLists = []
            customListsUpdatedAt = .distantPast
            pinnedCategoryKeys = []
            pinnedCategoriesUpdatedAt = .distantPast
            lastChannelRecall = LastChannelRecall()
            lastChannelRecallUpdatedAt = .distantPast
            programReminders = []
            knownSeriesEpisodeCounts = [:]
            seriesEpisodeChecks = [:]
            newEpisodeAlerts = []
            newEpisodeAlertsUpdatedAt = .distantPast
            return
        }
        let defaults = UserDefaults.standard
        let loadedProfiles = UserProfileStore.loadProfiles(defaults: defaults)
        let savedActiveID = UserProfileStore.activeProfileID(defaults: defaults)
        let resolvedActive = loadedProfiles.first(where: { $0.id == savedActiveID }) ?? loadedProfiles[0]
        profiles = loadedProfiles
        activeProfile = resolvedActive
        let savedCreds = ProviderCredentialsStore.load(defaults: defaults)
        let persistedScopeKey = ProviderScopeStorage.activeScopeKey(defaults: defaults)
        let savedScope = ProviderScopeKey.make(from: savedCreds)
        let profilePrefixes = loadedProfiles.map(\.storagePrefix)
        ProviderScopeStorage.migrateDefaultPortAlias(
            credentials: savedCreds, profilePrefixes: profilePrefixes, defaults: defaults,
            cloud: ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults) ? .default : nil
        )
        let initialScopeKey: String = {
            if !savedScope.isEmpty, persistedScopeKey == ProviderScopeKey.defaultPortAlias(from: savedCreds)?.scopeKey {
                ProviderScopeStorage.setActiveScopeKey(savedScope, defaults: defaults)
                return savedScope
            }
            // Prefer the last committed local scope so an iCloud credential change while the app was closed
            // is detected as a real provider switch at startup instead of leaking old provider ephemerals.
            if !persistedScopeKey.isEmpty { return persistedScopeKey }
            return savedScope
        }()
        // One-time idempotent migration for existing users: attach existing unscoped favourites & watch history
        // to the active provider without touching AppSettings, UserProfiles, or TasteProfile preferences.
        ProviderScopeStorage.migrateLegacyDataIfNeeded(
            activeScopeKey: initialScopeKey,
            profilePrefixes: profilePrefixes,
            defaults: defaults
        )
        activeProviderScopeKey = initialScopeKey

        let p = resolvedActive.storagePrefix
        let attachedHistory = ProviderScopeStorage.loadHistory(profilePrefix: p, scopeKey: initialScopeKey, defaults: defaults)
        watchHistory = attachedHistory.entries
        historyClearedAt = attachedHistory.clearedAt
        deletedHistoryIDs = attachedHistory.deletedIDs
        let attachedFavs = ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: initialScopeKey, defaults: defaults)
        favourites = attachedFavs.entries
        favouritesUpdatedAt = attachedFavs.updatedAt
        watchLater = Self.decode([WatchLaterEntry].self, forKey: p + Self.watchLaterKey, from: defaults) ?? []
        watchLaterUpdatedAt = (defaults.object(forKey: p + Self.watchLaterUpdatedAtKey) as? Date) ?? .distantPast
        lastPlayed = Self.decode(TopShelfEntry.self, forKey: p + Self.lastPlayedKey, from: defaults)
        hiddenCategoryKeys = Set(defaults.stringArray(forKey: p + Self.hiddenCategoriesKey) ?? [])
        hiddenCategoriesUpdatedAt = (defaults.object(forKey: p + Self.hiddenCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        tasteProfile = Self.decode(TasteProfile.self, forKey: p + Self.tasteProfileKey, from: defaults) ?? .default
        customChannelLists = Self.decode([CustomChannelList].self, forKey: p + Self.customChannelListsKey, from: defaults) ?? []
        customListsUpdatedAt = (defaults.object(forKey: p + Self.customChannelListsUpdatedAtKey) as? Date) ?? .distantPast
        pinnedCategoryKeys = Set(defaults.stringArray(forKey: p + Self.pinnedCategoriesKey) ?? [])
        pinnedCategoriesUpdatedAt = (defaults.object(forKey: p + Self.pinnedCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        lastChannelRecall = Self.decode(LastChannelRecall.self, forKey: p + Self.lastChannelRecallKey, from: defaults) ?? LastChannelRecall()
        lastChannelRecallUpdatedAt = (defaults.object(forKey: p + Self.lastChannelRecallUpdatedAtKey) as? Date) ?? .distantPast
        programReminders = ProgramReminderStore.load(defaults: defaults)
        knownSeriesEpisodeCounts = NewEpisodeRadarStore.loadKnownCounts(profilePrefix: p, defaults: defaults)
        seriesEpisodeChecks = NewEpisodeRadarStore.loadChecks(profilePrefix: p, defaults: defaults)
        newEpisodeAlerts = NewEpisodeRadarStore.loadAlerts(profilePrefix: p, defaults: defaults)
        newEpisodeAlertsUpdatedAt = (defaults.object(forKey: p + Self.newEpisodeAlertsUpdatedAtKey) as? Date) ?? .distantPast
        syncFromICloud()
        migrateWatchLaterIntoFavourites(syncCloud: false)
        syncCompletedHistoryIntoWatchedIDs()
    }

    /// One-time / sync-safe migration that merges legacy `watchLater` entries into unified `favourites` ("My List")
    /// with zero data loss so titles never live in two overlapping bookmark lists.
    private func migrateWatchLaterIntoFavourites(syncCloud: Bool) {
        guard !watchLater.isEmpty else { return }
        var merged = favourites
        var existingIDs = Set(merged.map(\.id))
        var added = false
        for saved in watchLater where existingIDs.insert(saved.id).inserted {
            merged.append(FavouriteEntry(section: saved.section, item: saved.item, addedAt: saved.addedAt))
            added = true
        }
        if added {
            merged.sort { $0.addedAt > $1.addedAt }
            favourites = merged
            favouritesUpdatedAt = .now
            saveFavourites(syncCloud: syncCloud)
        }
        watchLater = []
        watchLaterUpdatedAt = .now
        saveWatchLater(syncCloud: syncCloud)
    }

    /// Ensures any Movie already completed in `watchHistory` is also recorded in `tasteProfile.watchedItemIDs`
    /// so it stays hidden across charts, hubs, shelves, and category folders.
    private func syncCompletedHistoryIntoWatchedIDs() {
        var updated = tasteProfile
        var changed = false
        for entry in watchHistory where entry.section == .movies && entry.isCompleted {
            if !updated.watchedItemIDs.contains(entry.id) {
                updated.watchedItemIDs.append(entry.id)
                changed = true
            }
        }
        if updated.watchedItemIDs.count > 1000 {
            updated.watchedItemIDs = Array(updated.watchedItemIDs.suffix(1000))
            changed = true
        }
        if changed {
            updateTasteProfile(updated)
        }
    }

    // MARK: New Episode Radar

    func newEpisodeAlert(for seriesID: String) -> NewEpisodeAlert? {
        newEpisodeAlerts.first { $0.seriesID == seriesID && $0.isVisible(with: historyEntry(for: seriesID, in: .series)) }
    }

    /// Compares a freshly loaded episode list with what this profile has seen. New episodes of a finished series go back
    /// into Up Next; `isOpened` means the user is looking at the series page.
    func reviewSeriesEpisodes(series: StreamItem, details: SeriesDetails, isOpened: Bool) {
        let episodes = details.allEpisodes
        guard !episodes.isEmpty else { return }
        let entryID = "\(LibrarySection.series.id)-\(series.id)"
        let history = pendingCheckpointHistory ?? watchHistory
        let isSuppressed = upNextSuppressedIDs.contains(entryID)
        // The watched flag can outlive "Remove from History" on another device; the removal wins.
        let isMarkedWatched = tasteProfile.watchedItemIDs.contains(entryID) && deletedHistoryIDs[entryID] == nil
        let review = NewEpisodeRadarStore.review(
            entry: history.first { $0.id == entryID },
            isMarkedWatched: isMarkedWatched,
            allEpisodes: episodes,
            knownCount: knownSeriesEpisodeCounts[series.id],
            check: seriesEpisodeChecks[series.id],
            alert: newEpisodeAlerts.first { $0.seriesID == series.id }
        )

        var alerts = newEpisodeAlerts
        func raiseAlert(newCount: Int, queuedEpisodeID: String?) {
            knownSeriesEpisodeCounts[series.id] = episodes.count - newCount
            _ = NewEpisodeRadarStore.evaluate(
                seriesID: series.id,
                seriesName: series.name,
                fetchedEpisodeCount: episodes.count,
                queuedEpisodeID: queuedEpisodeID,
                knownCounts: &knownSeriesEpisodeCounts,
                alerts: &alerts
            )
        }

        switch review {
        case .finishedSeriesHasNew(let newEpisodes) where !isSuppressed:
            pendingCheckpointHistory = nil
            watchHistory = WatchHistory.queueingNewEpisodes(
                in: history,
                series: series,
                newEpisodes: newEpisodes,
                allEpisodes: episodes,
                isMarkedWatched: isMarkedWatched,
                notBefore: [historyClearedAt, deletedHistoryIDs[entryID]].compactMap { $0 }.max(),
                seasonForEpisode: { details.seasonNumber(containing: $0.id) }
            )
            deletedHistoryIDs.removeValue(forKey: entryID)
            if tasteProfile.watchedItemIDs.contains(entryID) {
                var updatedTaste = tasteProfile
                updatedTaste.watchedItemIDs.removeAll { $0 == entryID }
                updateTasteProfile(updatedTaste)
            }
            saveHistory(syncCloud: true)
            raiseAlert(newCount: newEpisodes.count, queuedEpisodeID: newEpisodes.first?.id)
        case .grew(let count, let queuedEpisodeID):
            // An episode already announced stays the pending one when more arrive.
            let entry = history.first { $0.id == entryID }
            let pendingID = newEpisodeAlerts.first { $0.seriesID == series.id && !$0.isResolved(by: entry) }?.episodeID
            raiseAlert(newCount: count, queuedEpisodeID: queuedEpisodeID ?? pendingID)
        case .upToDate, .finishedSeriesHasNew, .needsWatchedSnapshot:
            if review == .needsWatchedSnapshot, let index = history.firstIndex(where: { $0.id == entryID }) {
                var updated = history
                updated[index].markedWatchedEpisodeIDs = Set(episodes.map(\.id))
                pendingCheckpointHistory = nil
                watchHistory = updated
                saveHistory(syncCloud: true)
            }
            if let known = knownSeriesEpisodeCounts[series.id], episodes.count > known {
                alerts.removeAll { $0.seriesID == series.id }
            }
            knownSeriesEpisodeCounts[series.id] = max(knownSeriesEpisodeCounts[series.id] ?? 0, episodes.count)
        }

        if isOpened {
            // A new episode waiting in Up Next stays announced until it is played, marked watched or removed.
            let entry = historyEntry(for: series.id, in: .series)
            let isPending = alerts.contains { $0.seriesID == series.id && $0.episodeID != nil && !$0.isResolved(by: entry) }
            if !isPending {
                alerts.removeAll { $0.seriesID == series.id }
                knownSeriesEpisodeCounts[series.id] = max(knownSeriesEpisodeCounts[series.id] ?? 0, episodes.count)
            }
        }

        let now = Date.now
        seriesEpisodeChecks[series.id] = SeriesEpisodeCheck(attemptedAt: now, wasMarkedWatched: tasteProfile.watchedItemIDs.contains(entryID))
        let p = activeProfile.storagePrefix
        NewEpisodeRadarStore.saveChecks(seriesEpisodeChecks, profilePrefix: p)
        NewEpisodeRadarStore.saveKnownCounts(knownSeriesEpisodeCounts, profilePrefix: p)
        if alerts != newEpisodeAlerts {
            newEpisodeAlerts = alerts
            newEpisodeAlertsUpdatedAt = now
            saveNewEpisodeAlerts(syncCloud: true)
        }
    }

    private func clearNewEpisodeAlert(for seriesID: String) {
        guard let alert = newEpisodeAlerts.first(where: { $0.seriesID == seriesID }) else { return }
        // Remember these episodes as seen so the next scan doesn't announce them again.
        knownSeriesEpisodeCounts[seriesID] = max(knownSeriesEpisodeCounts[seriesID] ?? 0, alert.latestEpisodeCount)
        NewEpisodeRadarStore.saveKnownCounts(knownSeriesEpisodeCounts, profilePrefix: activeProfile.storagePrefix)
        newEpisodeAlerts.removeAll { $0.seriesID == seriesID }
        newEpisodeAlertsUpdatedAt = .now
        saveNewEpisodeAlerts(syncCloud: true)
    }

    func removeNewEpisodeFromUpNext(
        _ alert: NewEpisodeAlert,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        if let entry = historyEntry(for: alert.seriesID, in: .series) {
            hideFromContinueWatching(entry, playbackURLProvider: playbackURLProvider)
        } else {
            clearNewEpisodeAlert(for: alert.seriesID)
            syncTopShelf(playbackURLProvider: playbackURLProvider)
        }
    }

    func scanNewEpisodesIfNeeded(store: IPTVStore, credentials: ProviderCredentials, excludingSeriesID: String? = nil) {
        guard credentials.isComplete, !credentials.isM3U, !store.isDemoMode else { return }
        fetchEpisodesForReview = { series in
            try? await store.fetchSeriesDetails(
                seriesID: series.streamID ?? series.id,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
        }
        #if os(tvOS)
        let episodeScope = ProviderScopeKey.make(from: credentials)
        guard store.hasCatalog(for: credentials), ProviderEpisodeRequests.retryAt(for: episodeScope) == nil else { return }
        #endif
        let expectedProfileID = activeProfile.id
        if let lastScan = lastNewEpisodeScanByProfile[expectedProfileID],
           Date.now.timeIntervalSince(lastScan) < 7_200 {
            return
        }
        newEpisodeScanTask?.cancel()
        let seriesPrefix = "\(LibrarySection.series.id)-"
        let suppressed = upNextSuppressedIDs
        var candidates: [StreamItem] = []
        var seen: Set<String> = []
        func addCandidate(_ item: StreamItem) {
            guard item.id != excludingSeriesID, !suppressed.contains(seriesPrefix + item.id) else { return }
            if seen.insert(item.id).inserted { candidates.append(item) }
        }
        for h in watchHistory where h.section == .series { addCandidate(h.item) }
        for f in favourites where f.section == .series { addCandidate(f.item) }
        // Finished series can age out of the capped watch history but should still surface new episodes.
        for id in tasteProfile.watchedItemIDs.reversed() where id.hasPrefix(seriesPrefix) && deletedHistoryIDs[id] == nil {
            if let item = store.item(withID: String(id.dropFirst(seriesPrefix.count)), in: .series) { addCandidate(item) }
        }
        let toCheck = NewEpisodeRadarStore.scanBatch(candidateIDs: candidates.map(\.id), checks: seriesEpisodeChecks)
            .compactMap { id in candidates.first { $0.id == id } }
        guard !toCheck.isEmpty else { return }
        let scheduledAt = Date()
        lastNewEpisodeScanByProfile[expectedProfileID] = scheduledAt

        newEpisodeScanTask = Task(priority: .background) { [weak self] in
            #if os(tvOS)
            defer {
                if !Task.isCancelled, let self,
                   self.lastNewEpisodeScanByProfile[expectedProfileID] == scheduledAt,
                   ProviderEpisodeRequests.retryAt(for: episodeScope) != nil {
                    self.lastNewEpisodeScanByProfile.removeValue(forKey: expectedProfileID)
                }
            }
            #endif
            // Delay slightly so cold-launch UI stays 100% uncontended
            try? await Task.sleep(for: .seconds(4))
            let alertsBeforeScan = self?.newEpisodeAlerts
            defer {
                if !Task.isCancelled, let self, self.activeProfile.id == expectedProfileID {
                    NewEpisodeRadarStore.saveChecks(self.seriesEpisodeChecks, profilePrefix: self.activeProfile.storagePrefix)
                    if self.newEpisodeAlerts != alertsBeforeScan {
                        self.syncTopShelf(playbackURLProvider: {
                            store.playbackURL(for: $0, section: $1, server: credentials.server, username: credentials.username, password: credentials.password)
                        })
                    }
                }
            }
            for series in toCheck {
                guard !Task.isCancelled else { return }
                #if os(tvOS)
                guard ProviderEpisodeRequests.retryAt(for: episodeScope) == nil else { return }
                #endif
                // Record the attempt up front so a series that keeps failing can't block the rotation.
                self?.seriesEpisodeChecks[series.id, default: SeriesEpisodeCheck(attemptedAt: .now)].attemptedAt = .now
                #if os(tvOS)
                guard let current = store.catalogItem(matching: series, in: .series) else { continue }
                #else
                let current = series
                #endif
                if let details = try? await store.fetchSeriesDetails(
                    seriesID: current.streamID ?? current.id,
                    server: credentials.server,
                    username: credentials.username,
                    password: credentials.password
                ) {
                    guard !Task.isCancelled, let self, self.activeProfile.id == expectedProfileID else { return }
                    self.reviewSeriesEpisodes(series: current, details: details, isOpened: false)
                }
            }
        }
    }

    func effectiveMaxMovieRating(settings: AppSettings) -> String {
        if activeProfile.isKids {
            return activeProfile.maxRating
        }
        return settings.hasParentalPIN ? settings.maxMovieRating : "all"
    }

    func effectiveSettingsForProfile(_ settings: AppSettings) -> AppSettings {
        guard activeProfile.isKids else { return settings }
        var copy = settings
        copy.maxMovieRating = activeProfile.maxRating
        return copy
    }

    func switchProfile(to profile: UserProfile) {
        guard profiles.contains(where: { $0.id == profile.id }) else { return }
        newEpisodeScanTask?.cancel()
        pendingCheckpointHistory = nil
        activeProfile = profile
        UserProfileStore.setActiveProfileID(profile.id)
        let defaults = UserDefaults.standard
        let p = profile.storagePrefix
        let attachedHistory = ProviderScopeStorage.loadHistory(profilePrefix: p, scopeKey: activeProviderScopeKey, defaults: defaults)
        watchHistory = attachedHistory.entries
        historyClearedAt = attachedHistory.clearedAt
        deletedHistoryIDs = attachedHistory.deletedIDs
        let attachedFavs = ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: activeProviderScopeKey, defaults: defaults)
        favourites = attachedFavs.entries
        favouritesUpdatedAt = attachedFavs.updatedAt
        watchLater = Self.decode([WatchLaterEntry].self, forKey: p + Self.watchLaterKey, from: defaults) ?? []
        watchLaterUpdatedAt = (defaults.object(forKey: p + Self.watchLaterUpdatedAtKey) as? Date) ?? .distantPast
        lastPlayed = Self.decode(TopShelfEntry.self, forKey: p + Self.lastPlayedKey, from: defaults)
        hiddenCategoryKeys = Set(defaults.stringArray(forKey: p + Self.hiddenCategoriesKey) ?? [])
        hiddenCategoriesUpdatedAt = (defaults.object(forKey: p + Self.hiddenCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        tasteProfile = Self.decode(TasteProfile.self, forKey: p + Self.tasteProfileKey, from: defaults) ?? .default
        customChannelLists = Self.decode([CustomChannelList].self, forKey: p + Self.customChannelListsKey, from: defaults) ?? []
        customListsUpdatedAt = (defaults.object(forKey: p + Self.customChannelListsUpdatedAtKey) as? Date) ?? .distantPast
        pinnedCategoryKeys = Set(defaults.stringArray(forKey: p + Self.pinnedCategoriesKey) ?? [])
        pinnedCategoriesUpdatedAt = (defaults.object(forKey: p + Self.pinnedCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        lastChannelRecall = Self.decode(LastChannelRecall.self, forKey: p + Self.lastChannelRecallKey, from: defaults) ?? LastChannelRecall()
        lastChannelRecallUpdatedAt = (defaults.object(forKey: p + Self.lastChannelRecallUpdatedAtKey) as? Date) ?? .distantPast
        knownSeriesEpisodeCounts = NewEpisodeRadarStore.loadKnownCounts(profilePrefix: p, defaults: defaults)
        seriesEpisodeChecks = NewEpisodeRadarStore.loadChecks(profilePrefix: p, defaults: defaults)
        newEpisodeAlerts = NewEpisodeRadarStore.loadAlerts(profilePrefix: p, defaults: defaults)
        newEpisodeAlertsUpdatedAt = (defaults.object(forKey: p + Self.newEpisodeAlertsUpdatedAtKey) as? Date) ?? .distantPast
        syncFromICloud()
        migrateWatchLaterIntoFavourites(syncCloud: false)
        syncCompletedHistoryIntoWatchedIDs()
    }

    // MARK: Provider-Scoped Switch, Reconciliation & Deletion Purge

    /// Updates the active provider's saved items without deleting entries missing from this catalog.
    func reconcileActiveCatalog(store: IPTVStore, credentials: ProviderCredentials) {
        guard !activeProviderScopeKey.isEmpty,
              activeProviderScopeKey == ProviderScopeKey.make(from: credentials, isDemoMode: store.isDemoMode),
              store.hasCatalog(for: credentials),
              store.items.values.contains(where: { !$0.isEmpty }),
              !favourites.isEmpty || !watchHistory.isEmpty || pendingCheckpointHistory != nil else { return }
        let lookup = store.catalogLookupForSavedItems()
        let favResult = ProviderCatalogReconciler.reconcileFavourites(favourites, using: lookup)
        let histResult = ProviderCatalogReconciler.reconcileWatchHistory(takeHistoryForUpdate(), using: lookup, deletedIDs: deletedHistoryIDs)
        var changed = false
        if favResult.entries != favourites {
            favourites = favResult.entries
            saveFavourites(syncCloud: false)
            changed = true
        }
        if histResult.entries != watchHistory {
            watchHistory = histResult.entries
            saveHistory(syncCloud: false)
            changed = true
        }
        if changed {
            pruneStaleLastPlayed()
        }
    }

    /// Executes the explicit per-surface provider switch across ALL user profiles:
    /// - Keeps: AppSettings, UserProfiles, TasteProfile preferences, completed offline downloads (links stripped).
    /// - Attaches to provider: Favourites & Watch History (parked for old provider, restored & catalog-reconciled for new provider).
    /// - Clears: lastPlayed, New Episode Radar, Recent Live, Custom List channelIDs (list names kept), Hidden/Pinned Categories,
    ///   TasteProfile provider IDs, direct EPG overrides, Program Reminders, Recommendation Fatigue, active download jobs.
    /// - Recalculates: Recommendations, Top Shelf offers (stamped with new scopeKey), CoreSpotlight index.
    @discardableResult
    func switchProvider(
        toScopeKey newScopeKey: String,
        providerName: String,
        newCatalog: [LibrarySection: [StreamItem]],
        strippedDirectEPGCount: Int = 0,
        skipParkingOldProvider: Bool = false,
        downloadManager: DownloadManager,
        iptvStore: IPTVStore,
        credentials: ProviderCredentials,
        settings: AppSettings,
        showNotice: Bool = true,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) -> ProviderSwitchSummary {
        let oldScopeKey = activeProviderScopeKey
        let defaults = UserDefaults.standard
        let now = Date.now

        recommendationTask?.cancel()
        newEpisodeScanTask?.cancel()
        fetchEpisodesForReview = nil
        topShelfEnrichmentTask?.cancel()
        topShelfGeneration &+= 1
        lastNewEpisodeScanByProfile = [:]
        recommendations = .empty
        isRefreshingRecommendations = false

        // If user launched upgraded app while signed out and is now connecting, run pending one-time legacy migration.
        if !newScopeKey.isEmpty {
            if !iptvStore.isDemoMode, newScopeKey == ProviderScopeKey.make(from: credentials) {
                ProviderScopeStorage.migrateDefaultPortAlias(
                    credentials: credentials, profilePrefixes: profiles.map(\.storagePrefix), defaults: defaults,
                    cloud: ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults) ? .default : nil
                )
            }
            ProviderScopeStorage.migrateLegacyDataIfNeeded(
                activeScopeKey: newScopeKey,
                profilePrefixes: profiles.map(\.storagePrefix),
                defaults: defaults
            )
        }

        // Flush any periodic disk checkpoint that hadn't been committed to `@Observable watchHistory` yet
        let outgoingActiveHistory = takeHistoryForUpdate()

        var activeParkedFavs = 0
        var activeParkedHistory = 0
        var clearedCustomListChannels = 0
        var clearedHiddenCategories = 0
        var clearedPinnedCategories = 0
        var clearedRecentLive = 0
        var clearedNewEpisodeAlerts = 0
        var clearedTasteSignals = 0

        let lookup = newScopeKey.isEmpty ? nil : ProviderCatalogReconciler.buildLookup(from: newCatalog)

        for profile in profiles {
            let p = profile.storagePrefix
            let isCurrentProfile = (profile.id == activeProfile.id)

            // 1. Park old provider's attached Favourites & Watch History under oldScopeKey (unless that provider is being deleted)
            if !oldScopeKey.isEmpty && !skipParkingOldProvider {
                let oldFavs = isCurrentProfile
                    ? favourites
                    : ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: oldScopeKey, defaults: defaults).entries
                let oldFavUpdated = isCurrentProfile
                    ? favouritesUpdatedAt
                    : ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: oldScopeKey, defaults: defaults).updatedAt
                ProviderScopeStorage.saveFavourites(oldFavs, updatedAt: oldFavUpdated, profilePrefix: p, scopeKey: oldScopeKey, defaults: defaults)

                let oldHistSnap = isCurrentProfile
                    ? ProviderScopeStorage.AttachedHistorySnapshot(entries: outgoingActiveHistory, clearedAt: historyClearedAt, deletedIDs: deletedHistoryIDs)
                    : ProviderScopeStorage.loadHistory(profilePrefix: p, scopeKey: oldScopeKey, defaults: defaults)
                ProviderScopeStorage.saveHistory(
                    oldHistSnap.entries,
                    clearedAt: oldHistSnap.clearedAt,
                    deletedIDs: oldHistSnap.deletedIDs,
                    profilePrefix: p,
                    scopeKey: oldScopeKey,
                    defaults: defaults
                )
                if isCurrentProfile {
                    activeParkedFavs = oldFavs.count
                    activeParkedHistory = oldHistSnap.entries.count
                }
            }

            // 2. Load & catalog-reconcile attached Favourites & Watch History for newScopeKey
            var nextFavs = ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: newScopeKey, defaults: defaults)
            var nextHist = ProviderScopeStorage.loadHistory(profilePrefix: p, scopeKey: newScopeKey, defaults: defaults)
            if let lookup {
                let favRec = ProviderCatalogReconciler.reconcileFavourites(nextFavs.entries, using: lookup)
                if favRec.entries != nextFavs.entries {
                    nextFavs.entries = favRec.entries
                    ProviderScopeStorage.saveFavourites(nextFavs.entries, updatedAt: nextFavs.updatedAt, profilePrefix: p, scopeKey: newScopeKey, defaults: defaults)
                }
                let histRec = ProviderCatalogReconciler.reconcileWatchHistory(nextHist.entries, using: lookup, deletedIDs: nextHist.deletedIDs)
                if histRec.entries != nextHist.entries {
                    nextHist.entries = histRec.entries
                    ProviderScopeStorage.saveHistory(nextHist.entries, clearedAt: nextHist.clearedAt, deletedIDs: nextHist.deletedIDs, profilePrefix: p, scopeKey: newScopeKey, defaults: defaults)
                }
            }

            // 3. Clear provider-scoped ephemeral surfaces while preserving user preferences & list names
            defaults.removeObject(forKey: p + Self.lastPlayedKey)
            defaults.removeObject(forKey: p + Self.watchLaterKey)
            defaults.removeObject(forKey: p + Self.watchLaterUpdatedAtKey)

            let prevHidden = isCurrentProfile ? Array(hiddenCategoryKeys) : (defaults.stringArray(forKey: p + Self.hiddenCategoriesKey) ?? [])
            defaults.set([String](), forKey: p + Self.hiddenCategoriesKey)
            defaults.set(now, forKey: p + Self.hiddenCategoriesUpdatedAtKey)

            let prevPinned = isCurrentProfile ? Array(pinnedCategoryKeys) : (defaults.stringArray(forKey: p + Self.pinnedCategoriesKey) ?? [])
            defaults.set([String](), forKey: p + Self.pinnedCategoriesKey)
            defaults.set(now, forKey: p + Self.pinnedCategoriesUpdatedAtKey)

            let prevLists = isCurrentProfile
                ? customChannelLists
                : (Self.decode([CustomChannelList].self, forKey: p + Self.customChannelListsKey, from: defaults) ?? [])
            let listChannelsRemoved = prevLists.reduce(0) { $0 + $1.channelIDs.count }
            let cleanedLists = prevLists.map { list -> CustomChannelList in
                var copy = list
                copy.channelIDs = []
                copy.updatedAt = now
                return copy
            }
            Self.encode(cleanedLists, forKey: p + Self.customChannelListsKey, into: defaults)
            defaults.set(now, forKey: p + Self.customChannelListsUpdatedAtKey)

            let prevRecall = isCurrentProfile
                ? lastChannelRecall
                : (Self.decode(LastChannelRecall.self, forKey: p + Self.lastChannelRecallKey, from: defaults) ?? LastChannelRecall())
            let clearedRecall = LastChannelRecall()
            Self.encode(clearedRecall, forKey: p + Self.lastChannelRecallKey, into: defaults)
            defaults.set(now, forKey: p + Self.lastChannelRecallUpdatedAtKey)

            let prevAlerts = isCurrentProfile ? newEpisodeAlerts : NewEpisodeRadarStore.loadAlerts(profilePrefix: p, defaults: defaults)
            NewEpisodeRadarStore.clearAll(profilePrefix: p, defaults: defaults)
            defaults.set(now, forKey: p + Self.newEpisodeAlertsUpdatedAtKey)

            RecommendationFatigueStore.clearAll(profilePrefix: p, defaults: defaults)

            let prevTaste = isCurrentProfile
                ? tasteProfile
                : (Self.decode(TasteProfile.self, forKey: p + Self.tasteProfileKey, from: defaults) ?? .default)
            let tasteSignalCount = prevTaste.seedCategoryKeys.count
                + prevTaste.seedItemIDs.count
                + prevTaste.boostedCategoryKeys.count
                + prevTaste.excludedCategoryKeys.count
                + prevTaste.lovedItemIDs.count
                + prevTaste.dislikedItemIDs.count
                + prevTaste.dismissedItemIDs.count
                + prevTaste.downvotedCategoryKeys.count
                + prevTaste.watchedItemIDs.count
                + prevTaste.watchedCategoryKeys.count
            let cleanedTaste = prevTaste.clearingProviderScopedSignals(at: now)
            Self.encode(cleanedTaste, forKey: p + Self.tasteProfileKey, into: defaults)

            if isCurrentProfile {
                favourites = nextFavs.entries
                favouritesUpdatedAt = nextFavs.updatedAt
                watchHistory = nextHist.entries
                historyClearedAt = nextHist.clearedAt
                deletedHistoryIDs = nextHist.deletedIDs
                watchLater = []
                watchLaterUpdatedAt = now
                lastPlayed = nil
                hiddenCategoryKeys = []
                hiddenCategoriesUpdatedAt = now
                pinnedCategoryKeys = []
                pinnedCategoriesUpdatedAt = now
                customChannelLists = cleanedLists
                customListsUpdatedAt = now
                lastChannelRecall = clearedRecall
                lastChannelRecallUpdatedAt = now
                knownSeriesEpisodeCounts = [:]
                seriesEpisodeChecks = [:]
                newEpisodeAlerts = []
                newEpisodeAlertsUpdatedAt = now
                tasteProfile = cleanedTaste

                clearedCustomListChannels = listChannelsRemoved
                clearedHiddenCategories = prevHidden.count
                clearedPinnedCategories = prevPinned.count
                clearedRecentLive = prevRecall.recentChannelIDs.count
                clearedNewEpisodeAlerts = prevAlerts.count
                clearedTasteSignals = tasteSignalCount
            }
        }

        // 4. Cancel & clear Program Reminders (+ pending AND delivered iOS notifications)
        let cancelledReminders = programReminders.count
        #if os(iOS)
        let reminderNotifIDs = programReminders.map { "ozotv-reminder-\($0.id)" }
        if !reminderNotifIDs.isEmpty {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: reminderNotifIDs)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: reminderNotifIDs)
        }
        #endif
        programReminders = []
        ProgramReminderStore.clearAll(defaults: defaults)

        // 5. Downloads: cancel in-progress jobs holding old URLs; keep completed local files with old provider links stripped
        let cancelledDownloads = downloadManager.cancelAllActiveJobs()
        let keptDownloads = downloadManager.stripProviderLinksFromCompletedDownloads()
        downloadManager.activeProviderScopeKey = newScopeKey

        // 6. Commit active provider scope key
        activeProviderScopeKey = newScopeKey
        ProviderScopeStorage.setActiveScopeKey(newScopeKey, defaults: defaults)
        syncCompletedHistoryIntoWatchedIDs()

        // 7. Clear & recalculate Top Shelf (tvOS), Spotlight (iOS), and Recommendations
        #if os(tvOS)
        SharedTopShelfStore.clear()
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
        var unavailableSavedItemCount = 0
        if !newScopeKey.isEmpty {
            syncFromICloud(store: iptvStore, credentials: credentials)
            if let lookup {
                let favRec = ProviderCatalogReconciler.reconcileFavourites(favourites, using: lookup)
                if favRec.entries != favourites {
                    favourites = favRec.entries
                    saveFavourites(syncCloud: false)
                }
                let histRec = ProviderCatalogReconciler.reconcileWatchHistory(watchHistory, using: lookup, deletedIDs: deletedHistoryIDs)
                if histRec.entries != watchHistory {
                    watchHistory = histRec.entries
                    saveHistory(syncCloud: false)
                }
                unavailableSavedItemCount = favRec.unavailableCount + histRec.unavailableCount
            }
            let effectiveSettings = effectiveSettingsForProfile(settings)
            refreshRecommendations(store: iptvStore, settings: effectiveSettings)
            syncTopShelf(
                store: iptvStore,
                credentials: credentials,
                settings: effectiveSettings,
                playbackURLProvider: playbackURLProvider
            )
        }
        #if os(iOS)
        indexSpotlightItems(downloads: downloadManager.downloads)
        #endif

        let summary = ProviderSwitchSummary(
            targetProviderName: providerName,
            targetScopeKey: newScopeKey,
            profileID: activeProfile.id,
            restoredFavouritesCount: favourites.count,
            restoredHistoryCount: watchHistory.count,
            unavailableSavedItemCount: unavailableSavedItemCount,
            clearedCustomListChannelsCount: clearedCustomListChannels,
            clearedHiddenCategoriesCount: clearedHiddenCategories,
            clearedPinnedCategoriesCount: clearedPinnedCategories,
            clearedRecentLiveCount: clearedRecentLive,
            clearedNewEpisodeAlertsCount: clearedNewEpisodeAlerts,
            cancelledRemindersCount: cancelledReminders,
            cancelledActiveDownloadsCount: cancelledDownloads,
            keptLocalDownloadsCount: keptDownloads,
            clearedDirectEPGOverridesCount: strippedDirectEPGCount,
            clearedTasteSignalsCount: clearedTasteSignals,
            previousFavouritesParkedCount: activeParkedFavs,
            previousHistoryParkedCount: activeParkedHistory
        )
        #if os(tvOS)
        if oldScopeKey != newScopeKey {
            pendingProviderSwitchSummary = nil
        }
        #endif
        if showNotice && !newScopeKey.isEmpty && oldScopeKey != newScopeKey {
            pendingProviderSwitchSummary = summary
        }
        providerSwitchError = nil
        return summary
    }

    /// Permanently deletes all attached watch history & favourites for a deleted saved provider across every profile.
    func purgeDeletedProvider(
        credentials: ProviderCredentials,
        clearCachedLibrary: Bool,
        downloadManager: DownloadManager? = nil,
        playbackURLProvider: ((StreamItem, LibrarySection) -> URL?)? = nil
    ) {
        let scopeKey = ProviderScopeKey.make(from: credentials)
        guard !scopeKey.isEmpty else { return }
        let cacheKey = clearCachedLibrary ? ProviderScopeKey.cacheAccountKey(from: credentials) : nil
        ProviderScopeStorage.purgeProviderData(
            scopeKey: scopeKey,
            profilePrefixes: profiles.map(\.storagePrefix),
            cacheAccountKey: cacheKey,
            defaults: .standard,
            cloud: ProviderCredentialsStore.isICloudSyncEnabled() ? .default : nil
        )
        if let alias = ProviderScopeKey.defaultPortAlias(from: credentials) {
            ProviderScopeStorage.purgeProviderData(
                scopeKey: alias.scopeKey,
                profilePrefixes: profiles.map(\.storagePrefix),
                cacheAccountKey: clearCachedLibrary ? alias.cacheKey : nil,
                defaults: .standard,
                cloud: ProviderCredentialsStore.isICloudSyncEnabled() ? .default : nil
            )
        }
        if scopeKey == activeProviderScopeKey {
            watchHistory = []
            historyClearedAt = nil
            deletedHistoryIDs = [:]
            favourites = []
            favouritesUpdatedAt = .distantPast
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
            #if os(tvOS)
            SharedTopShelfStore.clear()
            TVTopShelfContentProvider.topShelfContentDidChange()
            #endif
            #if os(iOS)
            indexSpotlightItems(downloads: downloadManager?.downloads ?? [])
            #endif
            if let playbackURLProvider {
                syncTopShelf(playbackURLProvider: playbackURLProvider)
            }
        }
    }

    @discardableResult
    func addProfile(name: String, isKids: Bool, accentTheme: String = "cyan") -> UserProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = trimmed.isEmpty ? (isKids ? "Kids" : "Profile \(profiles.count + 1)") : trimmed
        let profile = UserProfile(
            id: isKids && !profiles.contains(where: { $0.id == "kids" }) ? "kids" : UUID().uuidString.lowercased(),
            name: cleanName,
            avatarSymbol: isKids ? "figure.and.child.holdinghands" : "person.crop.circle.fill",
            accentTheme: isKids ? "amber" : accentTheme,
            isKids: isKids,
            maxRating: isKids ? "PG" : "all"
        )
        profiles.append(profile)
        UserProfileStore.saveProfiles(profiles)
        syncMutationRevision &+= 1
        return profile
    }

    func deleteProfile(_ profile: UserProfile) {
        guard profile.id != UserProfile.defaultID else { return }
        profiles.removeAll { $0.id == profile.id }
        UserProfileStore.recordProfileDeletion(id: profile.id)
        UserProfileStore.saveProfiles(profiles)
        syncMutationRevision &+= 1
        if activeProfile.id == profile.id, let first = profiles.first {
            switchProfile(to: first)
        }
    }

    // MARK: Custom Channel Lists, Pinned Categories & Channel Zapping

    @discardableResult
    func createCustomChannelList(name: String) -> CustomChannelList {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = CustomChannelList(name: trimmed.isEmpty ? "My Channels" : trimmed)
        customChannelLists.append(list)
        saveCustomChannelLists(syncCloud: true)
        return list
    }

    func deleteCustomChannelList(id: String) {
        customChannelLists.removeAll { $0.id == id }
        saveCustomChannelLists(syncCloud: true)
    }

    func toggleChannel(_ channelID: String, inList listID: String) {
        if let list = customChannelLists.first(where: { $0.id == listID }), list.channelIDs.contains(channelID) {
            customChannelLists = CustomChannelListManager.removing(channelID: channelID, from: listID, in: customChannelLists)
        } else {
            customChannelLists = CustomChannelListManager.adding(channelID: channelID, to: listID, in: customChannelLists)
        }
        saveCustomChannelLists(syncCloud: true)
    }

    func moveChannel(inList listID: String, from sourceIndex: Int, to destinationIndex: Int) {
        customChannelLists = CustomChannelListManager.movingChannel(
            in: listID,
            from: sourceIndex,
            to: destinationIndex,
            in: customChannelLists
        )
        saveCustomChannelLists(syncCloud: true)
    }

    func isPinnedCategory(_ categoryID: String, in section: LibrarySection) -> Bool {
        pinnedCategoryKeys.contains(HiddenCategories.key(section: section, categoryID: categoryID))
    }

    func togglePinnedCategory(_ categoryID: String, in section: LibrarySection) {
        let key = HiddenCategories.key(section: section, categoryID: categoryID)
        if pinnedCategoryKeys.contains(key) {
            pinnedCategoryKeys.remove(key)
        } else {
            pinnedCategoryKeys.insert(key)
        }
        savePinnedCategories(syncCloud: true)
    }

    func moveFavourite(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex >= 0, sourceIndex < favourites.count else { return }
        let moved = favourites.remove(at: sourceIndex)
        let clamped = max(0, min(destinationIndex, favourites.count))
        favourites.insert(moved, at: clamped)
        favouritesUpdatedAt = .now
        saveFavourites(syncCloud: true)
    }

    func recordLiveChannelTune(_ channelID: String) {
        let now = Date.now
        lastChannelRecall.recordTune(to: channelID, at: now)
        lastChannelRecallUpdatedAt = now
        saveLastChannelRecall(syncCloud: true)
    }

    func removeRecentLiveChannel(_ channelID: String) {
        let now = Date.now
        lastChannelRecall.removeRecent(channelID, at: now)
        lastChannelRecallUpdatedAt = now
        saveLastChannelRecall(syncCloud: true)
        if lastPlayed?.id == "\(LibrarySection.live.id)-\(channelID)" {
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
        }
        syncTopShelf(playbackURLProvider: { item, section in
            IPTVStore.resolveURL(
                for: item,
                section: section,
                server: self.cachedCredentials.server,
                username: self.cachedCredentials.username,
                password: self.cachedCredentials.password
            )
        })
    }

    func previousLiveChannel(in liveItems: [StreamItem]) -> StreamItem? {
        guard let prevID = lastChannelRecall.previousChannelID else { return nil }
        return liveItems.first { $0.id == prevID || $0.streamID == prevID }
    }

    // MARK: Program Reminders (iOS Local Notifications)

    func hasReminder(for programID: String) -> Bool {
        programReminders.contains { $0.id == programID }
    }

    func toggleReminder(for program: EPGProgram, channel: StreamItem, streamURL: URL?) {
        if hasReminder(for: program.id) {
            cancelReminder(id: program.id)
            return
        }
        let reminder = ProgramReminder(
            id: program.id,
            channelID: channel.id,
            channelName: channel.name,
            programTitle: program.title,
            startDate: program.start,
            streamURLString: streamURL?.absoluteString
        )
        programReminders.append(reminder)
        programReminders.sort { $0.startDate < $1.startDate }
        ProgramReminderStore.save(programReminders)
        #if os(iOS)
        scheduleNotification(for: reminder)
        #endif
    }

    func cancelReminder(id: String) {
        programReminders.removeAll { $0.id == id }
        ProgramReminderStore.save(programReminders)
        #if os(iOS)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["ozotv-reminder-\(id)"])
        #endif
    }

    #if os(iOS)
    private func scheduleNotification(for reminder: ProgramReminder) {
        let expectedScope = activeProviderScopeKey
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            guard granted else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeProviderScopeKey == expectedScope,
                      self.programReminders.contains(where: { $0.id == reminder.id }) else { return }
                let fireDate = max(reminder.startDate.addingTimeInterval(-300), Date().addingTimeInterval(5))
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
                let content = UNMutableNotificationContent()
                content.title = reminder.channelName
                content.body = "\(reminder.programTitle) starts soon — tap to watch in OzOTV."
                content.sound = .default
                content.userInfo = [
                    "channelID": reminder.channelID,
                    "channelName": reminder.channelName,
                    "streamURL": reminder.streamURLString ?? "",
                    "providerScopeKey": expectedScope
                ]
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let request = UNNotificationRequest(identifier: "ozotv-reminder-\(reminder.id)", content: content, trigger: trigger)
                try? await center.add(request)
            }
        }
    }

    func indexSpotlightItems(downloads: [DownloadedMediaItem] = []) {
        spotlightGeneration &+= 1
        let expectedGen = spotlightGeneration
        let scope = activeProviderScopeKey
        let profileID = activeProfile.id
        var searchable: [CSSearchableItem] = []
        if !scope.isEmpty {
            for fav in favourites.prefix(40) {
                let attrs = CSSearchableItemAttributeSet(contentType: .movie)
                attrs.title = fav.item.name
                attrs.contentDescription = "OzOTV \(fav.section.rawValue) Favourite"
                attrs.keywords = ["OzOTV", "IPTV", fav.section.rawValue, fav.item.name]
                let item = CSSearchableItem(
                    uniqueIdentifier: "ozotv-fav::\(scope)::\(profileID)::\(fav.section.id)::\(fav.item.id)",
                    domainIdentifier: "com.sakromera.ozotv.favourites",
                    attributeSet: attrs
                )
                searchable.append(item)
            }
        }
        for dl in downloads.prefix(40) {
            let attrs = CSSearchableItemAttributeSet(contentType: .movie)
            attrs.title = dl.displayTitle
            attrs.contentDescription = "OzOTV Offline Download"
            attrs.keywords = ["OzOTV", "Offline", "Download", dl.displayTitle]
            let item = CSSearchableItem(
                uniqueIdentifier: "ozotv-dl::\(dl.id)",
                domainIdentifier: "com.sakromera.ozotv.downloads",
                attributeSet: attrs
            )
            searchable.append(item)
        }
        CSSearchableIndex.default().deleteSearchableItems(
            withDomainIdentifiers: ["com.sakromera.ozotv.favourites", "com.sakromera.ozotv.downloads"]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.spotlightGeneration == expectedGen, !searchable.isEmpty else { return }
                try? await CSSearchableIndex.default().indexSearchableItems(searchable)
            }
        }
    }
    #endif

    enum TasteReaction: String, Sendable {
        case loved
        case liked
        case notForMe
    }

    func updateTasteProfile(_ updated: TasteProfile) {
        var stamped = updated
        let now = Date.now
        if !updated.hasSameExplicitPreferences(as: tasteProfile)
            || (stamped.preferencesUpdatedAt == .distantPast && stamped.hasAnyPreferences) {
            stamped.preferencesUpdatedAt = now
        }
        stamped.updatedAt = now
        tasteProfile = stamped
        saveTasteProfile(syncCloud: true)
    }

    /// Records a post-watch or calibration reaction scoped to the active user profile.
    func recordTasteReaction(
        item: StreamItem,
        section: LibrarySection,
        reaction: TasteReaction,
        mediaInfo: MediaInfoDetails? = nil
    ) {
        var updated = tasteProfile
        let entryID = "\(section.id)-\(item.id)"
        let catKey = item.categoryID.map { "\(section.id)-\($0)" }

        switch reaction {
        case .loved:
            updated.dislikedItemIDs.removeAll { $0 == entryID }
            updated.dismissedItemIDs.removeAll { $0 == entryID }
            if !updated.lovedItemIDs.contains(entryID) {
                updated.lovedItemIDs.append(entryID)
                if updated.lovedItemIDs.count > 120 { updated.lovedItemIDs.removeFirst() }
            }
            if let catKey {
                updated.watchedCategoryKeys[catKey, default: 0] = min(updated.watchedCategoryKeys[catKey, default: 0] + 2, 10)
            }
            applyMediaInfoAffinities(mediaInfo, into: &updated)
        case .liked:
            updated.dislikedItemIDs.removeAll { $0 == entryID }
            if !updated.watchedItemIDs.contains(entryID) {
                updated.watchedItemIDs.append(entryID)
            }
            if let catKey {
                updated.watchedCategoryKeys[catKey, default: 0] = min(updated.watchedCategoryKeys[catKey, default: 0] + 1, 10)
            }
            applyMediaInfoAffinities(mediaInfo, into: &updated)
        case .notForMe:
            updated.lovedItemIDs.removeAll { $0 == entryID }
            if !updated.dislikedItemIDs.contains(entryID) {
                updated.dislikedItemIDs.append(entryID)
                if updated.dislikedItemIDs.count > 200 { updated.dislikedItemIDs.removeFirst() }
            }
            if !updated.dismissedItemIDs.contains(entryID) {
                updated.dismissedItemIDs.append(entryID)
            }
            if let catKey {
                updated.downvotedCategoryKeys[catKey, default: 0] += 1
            }
        }
        updateTasteProfile(updated)
        if reaction == .liked || reaction == .notForMe {
            pruneRecommendationsImmediately(for: item, in: section)
            cachedStore?.pruneHiddenItem(item, in: section)
        }
    }

    /// Enriches newly loved calibration titles in the background with IMDb directors, actors & genres for the active profile.
    func enrichLovedTitlesInBackground(
        items: [(section: LibrarySection, item: StreamItem)],
        store: IPTVStore,
        credentials: ProviderCredentials
    ) {
        let profileID = activeProfile.id
        let sample = Array(items.prefix(6))
        guard !sample.isEmpty else { return }
        Task { [weak self] in
            var directors: [String] = []
            var actors: [String] = []
            var inferredGenres: [String] = []
            for entry in sample {
                let info = await store.fetchMediaInfo(
                    item: entry.item,
                    section: entry.section,
                    seriesDetails: nil,
                    server: credentials.server,
                    username: credentials.username,
                    password: credentials.password
                )
                if let dir = MediaInfoParser.nonEmpty(info.director) {
                    directors.append(contentsOf: dir.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.prefix(2))
                }
                if let cast = MediaInfoParser.nonEmpty(info.cast) {
                    actors.append(contentsOf: cast.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.prefix(3))
                }
                if let genreStr = MediaInfoParser.nonEmpty(info.genre)?.lowercased() {
                    for opt in RecommendationEngine.genreOptions {
                        if RecommendationEngine.matchedGenre(in: genreStr, preferredGenres: [opt.id]) != nil {
                            inferredGenres.append(opt.id)
                        }
                    }
                }
            }
            await MainActor.run {
                guard let self, self.activeProfile.id == profileID else { return }
                var updated = self.tasteProfile
                var changed = false
                for d in directors where !d.isEmpty && !updated.likedDirectors.contains(d) {
                    updated.likedDirectors.append(d)
                    changed = true
                }
                for a in actors where !a.isEmpty && !updated.likedActors.contains(a) {
                    updated.likedActors.append(a)
                    changed = true
                }
                for g in inferredGenres where !updated.genres.contains(g) && !updated.excludedGenres.contains(g) {
                    updated.genres.append(g)
                    changed = true
                }
                if updated.likedDirectors.count > 24 { updated.likedDirectors = Array(updated.likedDirectors.suffix(24)) }
                if updated.likedActors.count > 36 { updated.likedActors = Array(updated.likedActors.suffix(36)) }
                if changed {
                    self.updateTasteProfile(updated)
                }
            }
        }
    }

    private func applyMediaInfoAffinities(_ info: MediaInfoDetails?, into profile: inout TasteProfile) {
        guard let info else { return }
        if let dir = MediaInfoParser.nonEmpty(info.director) {
            for d in dir.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).prefix(2)
            where !d.isEmpty && !profile.likedDirectors.contains(d) {
                profile.likedDirectors.append(d)
            }
        }
        if let cast = MediaInfoParser.nonEmpty(info.cast) {
            for a in cast.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).prefix(3)
            where !a.isEmpty && !profile.likedActors.contains(a) {
                profile.likedActors.append(a)
            }
        }
        if profile.likedDirectors.count > 24 { profile.likedDirectors = Array(profile.likedDirectors.suffix(24)) }
        if profile.likedActors.count > 36 { profile.likedActors = Array(profile.likedActors.suffix(36)) }
    }

    func dismissOnboardingBanner() {
        var updated = tasteProfile
        updated.dismissedOnboardingBanner = true
        updateTasteProfile(updated)
    }

    /// Synchronously prunes a hidden/watched title (and its 4K/FHD duplicate copies) from live recommendations
    /// so cards vanish on the exact next frame (`0 ms`) instead of waiting for a background full-catalog rescan.
    private func pruneRecommendationsImmediately(for item: StreamItem, in section: LibrarySection) {
        let entryID = "\(section.id)-\(item.id)"
        let canonical = TitleDeduplicator.canonicalKey(for: item.name)
        func shouldRemove(_ rec: RecommendationItem) -> Bool {
            if rec.id == entryID { return true }
            return rec.section == section && !canonical.isEmpty
                && TitleDeduplicator.canonicalKey(for: rec.item.name) == canonical
        }
        var updated = recommendations
        updated.pickedForYou.removeAll(where: shouldRemove)
        updated.becauseYouWatched.removeAll(where: shouldRemove)
        if updated != recommendations {
            recommendations = updated
        }
    }

    func dismissRecommendation(_ item: StreamItem, in section: LibrarySection, store: IPTVStore? = nil) {
        var updated = tasteProfile
        let entryID = "\(section.id)-\(item.id)"
        if !updated.dismissedItemIDs.contains(entryID) {
            updated.dismissedItemIDs.append(entryID)
            if updated.dismissedItemIDs.count > 200 {
                updated.dismissedItemIDs = Array(updated.dismissedItemIDs.suffix(200))
            }
        }
        updated.watchedItemIDs.removeAll { $0 == entryID }
        if let catID = item.categoryID {
            let key = "\(section.id)-\(catID)"
            updated.downvotedCategoryKeys[key, default: 0] += 1
        }
        updateTasteProfile(updated)
        pruneRecommendationsImmediately(for: item, in: section)
        (store ?? cachedStore)?.pruneHiddenItem(item, in: section)
        if (pendingCheckpointHistory ?? watchHistory).contains(where: { $0.id == entryID && !$0.hiddenFromContinueWatching }) {
            watchHistory = WatchHistory.hidingFromContinueWatching(in: takeHistoryForUpdate(), id: entryID)
            saveHistory(syncCloud: true)
        }
        if lastPlayed?.id == entryID {
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
        }
        if section == .series { clearNewEpisodeAlert(for: item.id) }
    }

    func markAlreadyWatched(
        _ item: StreamItem,
        in section: LibrarySection,
        store: IPTVStore? = nil,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        var updated = tasteProfile
        let entryID = "\(section.id)-\(item.id)"
        if !updated.watchedItemIDs.contains(entryID) {
            updated.watchedItemIDs.append(entryID)
            if updated.watchedItemIDs.count > 1000 {
                updated.watchedItemIDs = Array(updated.watchedItemIDs.suffix(1000))
            }
        }
        updated.dismissedItemIDs.removeAll { $0 == entryID }
        if let catID = item.categoryID {
            let key = "\(section.id)-\(catID)"
            updated.watchedCategoryKeys[key, default: 0] += 1
        }
        updateTasteProfile(updated)
        pruneRecommendationsImmediately(for: item, in: section)
        (store ?? cachedStore)?.pruneHiddenItem(item, in: section)

        // For Movies & Series, also mark as completed at the END of watch history so it leaves Continue Watching
        // without polluting the top of real watch history.
        if section == .movies || section == .series {
            deletedHistoryIDs.removeValue(forKey: entryID)
            watchHistory = WatchHistory.appendingAlreadyWatched(
                in: takeHistoryForUpdate(),
                section: section,
                item: item,
                clearedAt: historyClearedAt
            )
            saveHistory(syncCloud: true)
            if WatchLaterList.contains(watchLater, section: section, itemID: item.id) {
                watchLater = WatchLaterList.removing(in: watchLater, section: section, itemID: item.id)
                watchLaterUpdatedAt = .now
                saveWatchLater(syncCloud: true)
            }
            if lastPlayed?.id == entryID {
                lastPlayed = nil
                UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
            }
            if section == .series {
                clearNewEpisodeAlert(for: item.id)
                // Record which episodes "Already Watched" covers right away; if that fails, this series goes first in the next scan.
                seriesEpisodeChecks.removeValue(forKey: item.id)
                NewEpisodeRadarStore.saveChecks(seriesEpisodeChecks, profilePrefix: activeProfile.storagePrefix)
                let profileID = activeProfile.id
                let scopeKey = activeProviderScopeKey
                Task { [weak self, fetchEpisodesForReview] in
                    guard let details = await fetchEpisodesForReview?(item), let self,
                          self.activeProfile.id == profileID, self.activeProviderScopeKey == scopeKey else { return }
                    self.reviewSeriesEpisodes(series: item, details: details, isOpened: false)
                }
            }
            syncTopShelf(playbackURLProvider: playbackURLProvider)
        }
    }

    func resetDismissedRecommendations() {
        var updated = tasteProfile
        updated.dismissedItemIDs = []
        updated.downvotedCategoryKeys = [:]
        updateTasteProfile(updated)
    }

    func refreshRecommendations(
        store: IPTVStore,
        settings: AppSettings,
        force: Bool = false
    ) {
        cachedStore = store
        guard force || settings.showSmartRecommendations else {
            recommendationTask?.cancel()
            isRefreshingRecommendations = false
            return
        }
        let items = store.items
        let cats = store.categories
        guard !items.values.allSatisfy(\.isEmpty) else {
            recommendationTask?.cancel()
            isRefreshingRecommendations = false
            recommendations = .empty
            return
        }
        let profile = tasteProfile
        let history = watchHistory
        let favs = favourites
        let savedWatchLater = watchLater
        let hidden = hiddenCategoryKeys
        let familySafe = (settings.hasParentalPIN && settings.maxMovieRating != "all") || activeProfile.isKids
        let profilePrefix = activeProfile.storagePrefix
        let impressionCounts = RecommendationFatigueStore.loadCounts(profilePrefix: profilePrefix)

        store.prewarmDiscovery(
            hiddenCategoryKeys: hidden,
            kidsMode: activeProfile.isKids,
            tasteProfile: profile
        )

        recommendationTask?.cancel()
        isRefreshingRecommendations = true
        recommendationTask = Task { [weak self] in
            // Ensure disk-persisted MediaInfo cache has finished hydrating on cold launch before scoring
            await store.awaitMediaInfoHydration()
            guard !Task.isCancelled else { return }
            let cachedMediaInfo = store.mediaInfoCache
            let curated = await Task.detached(priority: .userInitiated) {
                RecommendationEngine.curate(
                    profile: profile,
                    watchHistory: history,
                    favourites: favs,
                    watchLater: savedWatchLater,
                    libraryItems: items,
                    categories: cats,
                    hiddenCategoryKeys: hidden,
                    restrictToFamilySafe: familySafe,
                    mediaInfoCache: cachedMediaInfo,
                    impressionCounts: impressionCounts
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.recommendations = curated
            self.isRefreshingRecommendations = false
            RecommendationFatigueStore.recordShown(
                ids: curated.pickedForYou.map(\.id),
                profilePrefix: profilePrefix
            )
            // Quietly enrich top uncached recommendations with provider/IMDb/Wikipedia metadata on disk
            let savedCreds = ProviderCredentialsStore.load()
            let topToEnrich = curated.pickedForYou.map { ($0.section, $0.item) }
            store.enrichTopCandidatesInBackground(
                items: topToEnrich,
                credentials: savedCreds,
                lowDataActive: settings.lowDataMode == "on"
            )
        }
    }

    func isCategoryHidden(_ categoryID: String, in section: LibrarySection) -> Bool {
        HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: categoryID)
    }

    func toggleCategoryHidden(_ categoryID: String, in section: LibrarySection) {
        hiddenCategoryKeys = HiddenCategories.toggling(in: hiddenCategoryKeys, section: section, categoryID: categoryID)
        hiddenCategoriesUpdatedAt = .now
        saveHiddenCategories(syncCloud: true)
    }

    func unhideAllCategories() {
        hiddenCategoryKeys = []
        hiddenCategoriesUpdatedAt = .now
        saveHiddenCategories(syncCloud: true)
    }

    func isFavourite(_ item: StreamItem, in section: LibrarySection) -> Bool {
        FavouriteList.contains(favourites, section: section, itemID: item.id)
    }

    func toggleFavourite(
        _ item: StreamItem,
        in section: LibrarySection,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        favourites = FavouriteList.toggling(in: favourites, section: section, item: item)
        RecommendationFatigueStore.clear(entryID: "\(section.id)-\(item.id)", profilePrefix: activeProfile.storagePrefix)
        favouritesUpdatedAt = .now
        saveFavourites(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func historyEntry(for itemID: String, in section: LibrarySection) -> WatchHistoryEntry? {
        let id = "\(section.id)-\(itemID)"
        return watchHistory.first { $0.id == id }
    }

    func recordPlaybackStart(
        section: LibrarySection,
        item: StreamItem,
        episode: StreamItem?,
        seasonNumber: String?,
        playbackURL: URL?,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        let entryID = "\(section.id)-\(item.id)"
        if section == .movies || section == .series {
            RecommendationFatigueStore.clear(entryID: entryID, profilePrefix: activeProfile.storagePrefix)
            // If user intentionally watches or rewatches a previously watched/dismissed/removed title, restore it to active Up Next tracking
            deletedHistoryIDs.removeValue(forKey: entryID)
            if tasteProfile.watchedItemIDs.contains(entryID) || tasteProfile.dismissedItemIDs.contains(entryID) {
                var updatedTaste = tasteProfile
                updatedTaste.watchedItemIDs.removeAll { $0 == entryID }
                updatedTaste.dismissedItemIDs.removeAll { $0 == entryID }
                updateTasteProfile(updatedTaste)
            }
            watchHistory = WatchHistory.recordingStart(
                in: takeHistoryForUpdate(),
                section: section,
                item: item,
                episode: episode,
                seasonNumber: seasonNumber
            )
            saveHistory()
            // Playing an older episode leaves the announced one pending.
            let announcedID = newEpisodeAlerts.first { $0.seriesID == item.id }?.episodeID
            if section == .series, announcedID == nil || announcedID == episode?.id {
                clearNewEpisodeAlert(for: item.id)
            }
        }

        let existingSnapshot = lastPlayed?.id == entryID ? lastPlayed?.snapshotJPEG : nil
        let savedEntry = historyEntry(for: item.id, in: section)
        let playPayload = TopShelfPlayPayload(
            action: .play,
            section: section,
            item: item,
            episode: section == .series ? episode : nil,
            seasonNumber: seasonNumber,
            resumeSeconds: savedEntry?.resumeSeconds ?? 0,
            providerScopeKey: activeProviderScopeKey
        )
        if let playURL = playPayload.makeURL() {
            let displayURL: URL? = switch section {
            case .series:
                TopShelfPlayPayload(action: .openSeries, section: .series, item: item, providerScopeKey: activeProviderScopeKey).makeURL()
            case .movies:
                TopShelfPlayPayload(action: .openMovie, section: .movies, item: item, providerScopeKey: activeProviderScopeKey).makeURL()
            case .live:
                nil
            }
            let contextTitle: String = switch section {
            case .live: "LIVE NOW"
            case .movies:
                if let sub = savedEntry?.subtitle, !sub.isEmpty {
                    "CONTINUE WATCHING · \(sub.uppercased())"
                } else {
                    "CONTINUE WATCHING · MOVIE"
                }
            case .series:
                if let sub = savedEntry?.subtitle, !sub.isEmpty {
                    "CONTINUE WATCHING · \(sub.uppercased())"
                } else {
                    "CONTINUE WATCHING · SERIES"
                }
            }
            let summary: String? = switch section {
            case .live: "Live Channel"
            case .movies, .series: savedEntry?.subtitle
            }
            let tags = TopShelfEntry.inferQualityTags(from: item.name)
            lastPlayed = TopShelfEntry(
                id: entryID,
                title: TopShelfEntry.cleanDisplayTitle(item.name),
                contextTitle: contextTitle,
                summary: summary,
                artworkURL: item.artwork ?? episode?.artwork,
                backdropURL: item.backdrop,
                previewVideoURL: TopShelfEntry.previewVideoURL(for: playbackURL, section: section),
                playURL: playURL,
                displayURL: displayURL,
                snapshotJPEG: existingSnapshot,
                durationSeconds: (savedEntry?.durationSeconds ?? 0) > 60 ? savedEntry?.durationSeconds : nil,
                releaseYear: TopShelfEntry.inferReleaseYear(from: item.name),
                ratingText: TopShelfEntry.formatRating(item.rating),
                statusText: section == .live ? "Live TV" : savedEntry?.subtitle,
                qualityTags: tags.isEmpty ? nil : tags,
                isLive: section == .live
            )
            saveLastPlayed()
        }

        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func updatePlaybackProgress(
        section: LibrarySection,
        item: StreamItem,
        episode: StreamItem?,
        positionSeconds: Double,
        durationSeconds: Double,
        nextEpisode: StreamItem?,
        nextSeasonNumber: String?,
        hasKnownSeriesQueue: Bool = true,
        playbackURL: URL?,
        shouldSyncTopShelf: Bool = false,
        expectedProviderScopeKey: String? = nil,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard section == .movies || section == .series else { return }
        guard !activeProviderScopeKey.isEmpty else { return }
        if let expected = expectedProviderScopeKey, expected != activeProviderScopeKey {
            return
        }
        let baseHistory = pendingCheckpointHistory ?? watchHistory
        let activePlayableID = (episode ?? item).id
        let nextHistory = WatchHistory.updatingProgress(
            in: baseHistory,
            section: section,
            itemID: item.id,
            episodeID: activePlayableID,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            nextEpisode: nextEpisode,
            nextSeasonNumber: nextSeasonNumber
        )
        let entryID = "\(section.id)-\(item.id)"
        let updatedEntry = nextHistory.first(where: { $0.id == entryID })
        let didComplete = updatedEntry?.isCompleted == true
        let didAdvanceToNextEpisode = section == .series
            && nextEpisode != nil
            && updatedEntry?.playableItem.id == nextEpisode?.id
            && updatedEntry?.playableItem.id != activePlayableID
            && updatedEntry?.isQueuedNextEpisode == true
        let shouldCommitObservable = shouldSyncTopShelf
            || didComplete
            || didAdvanceToNextEpisode
            || !watchHistory.contains(where: { $0.id == entryID })

        // During active playback, write periodic checkpoints to UserDefaults quietly without mutating `@Observable watchHistory`
        // so `ContentView.currentPage` doesn't re-diff `PlayerView` every 10s. Commit to `@Observable` on pause/exit/completion.
        if shouldCommitObservable {
            pendingCheckpointHistory = nil
            watchHistory = nextHistory
            saveHistory(syncCloud: shouldSyncTopShelf || didComplete || didAdvanceToNextEpisode)
        } else {
            pendingCheckpointHistory = nextHistory
            if !UITestLaunchConfig.isEnabled {
                ProviderScopeStorage.saveHistory(
                    nextHistory,
                    clearedAt: historyClearedAt,
                    deletedIDs: deletedHistoryIDs,
                    profilePrefix: activeProfile.storagePrefix,
                    scopeKey: activeProviderScopeKey
                )
            }
            return
        }

        if let updatedEntry, updatedEntry.isCompleted {
            if WatchLaterList.contains(watchLater, section: section, itemID: item.id) {
                watchLater = WatchLaterList.removing(in: watchLater, section: section, itemID: item.id)
                watchLaterUpdatedAt = .now
                saveWatchLater(syncCloud: true)
            }
            // Automatically mark finished movies (and finished series with a known queue and no remaining episode) as watched
            if section == .movies || (section == .series && hasKnownSeriesQueue && nextEpisode == nil) {
                if !tasteProfile.watchedItemIDs.contains(entryID) {
                    var updatedTaste = tasteProfile
                    updatedTaste.watchedItemIDs.append(entryID)
                    if updatedTaste.watchedItemIDs.count > 1000 {
                        updatedTaste.watchedItemIDs = Array(updatedTaste.watchedItemIDs.suffix(1000))
                    }
                    if let catID = item.categoryID {
                        updatedTaste.watchedCategoryKeys["\(section.id)-\(catID)", default: 0] += 1
                    }
                    updateTasteProfile(updatedTaste)
                    pruneRecommendationsImmediately(for: item, in: section)
                    cachedStore?.pruneHiddenItem(item, in: section)
                }
            }
        }

        if var currentLastPlayed = lastPlayed, currentLastPlayed.id == entryID,
           let updatedEntry = historyEntry(for: item.id, in: section) {
            if updatedEntry.isCompleted && (section == .movies || nextEpisode == nil) {
                lastPlayed = nil
                UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
            } else {
                let playPayload = TopShelfPlayPayload(
                    action: .play,
                    section: section,
                    item: updatedEntry.item,
                    episode: updatedEntry.episode,
                    seasonNumber: updatedEntry.seasonNumber,
                    resumeSeconds: updatedEntry.resumeSeconds,
                    providerScopeKey: activeProviderScopeKey
                )
                if let playURL = playPayload.makeURL() {
                    currentLastPlayed.playURL = playURL
                    currentLastPlayed.contextTitle = "CONTINUE WATCHING · \(updatedEntry.subtitle.uppercased())"
                    currentLastPlayed.statusText = updatedEntry.subtitle
                    if updatedEntry.durationSeconds > 60 {
                        currentLastPlayed.durationSeconds = updatedEntry.durationSeconds
                    }
                    if currentLastPlayed.summary == nil || currentLastPlayed.summary == updatedEntry.section.rawValue {
                        currentLastPlayed.summary = updatedEntry.subtitle
                    }
                    let updatedStreamURL = playbackURLProvider(updatedEntry.playableItem, section) ?? playbackURL
                    currentLastPlayed.previewVideoURL = TopShelfEntry.previewVideoURL(for: updatedStreamURL, section: section)
                    lastPlayed = currentLastPlayed
                    saveLastPlayed()
                }
            }
        }

        if shouldSyncTopShelf {
            syncTopShelf(playbackURLProvider: playbackURLProvider)
        }
    }

    func setEpisodeWatched(
        series: StreamItem,
        episode: StreamItem,
        seasonNumber: String?,
        watched: Bool,
        allEpisodes: [StreamItem],
        seasonForEpisode: (StreamItem) -> String? = { _ in nil },
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        setEpisodesWatched(
            series: series,
            episodes: [episode],
            seasonNumber: seasonNumber,
            watched: watched,
            allEpisodes: allEpisodes,
            seasonForEpisode: seasonForEpisode,
            playbackURLProvider: playbackURLProvider
        )
    }

    func setEpisodesWatched(
        series: StreamItem,
        episodes: [StreamItem],
        seasonNumber: String?,
        watched: Bool,
        allEpisodes: [StreamItem],
        seasonForEpisode: (StreamItem) -> String? = { _ in nil },
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard !episodes.isEmpty else { return }
        let entryID = "\(LibrarySection.series.id)-\(series.id)"
        deletedHistoryIDs.removeValue(forKey: entryID)
        let nextHistory = WatchHistory.settingEpisodesWatched(
            in: takeHistoryForUpdate(),
            series: series,
            episodes: episodes,
            seasonNumber: seasonNumber,
            watched: watched,
            allEpisodes: allEpisodes,
            seasonForEpisode: seasonForEpisode
        )
        watchHistory = nextHistory
        if let updatedEntry = nextHistory.first(where: { $0.id == entryID }) {
            let announcedID = newEpisodeAlerts.first { $0.seriesID == series.id }?.episodeID
            if updatedEntry.isCompleted || announcedID.map(updatedEntry.isEpisodeWatched) == true {
                clearNewEpisodeAlert(for: series.id)
            }
            if !updatedEntry.isCompleted {
                if tasteProfile.watchedItemIDs.contains(entryID) || tasteProfile.dismissedItemIDs.contains(entryID) {
                    var updatedTaste = tasteProfile
                    updatedTaste.watchedItemIDs.removeAll { $0 == entryID }
                    updatedTaste.dismissedItemIDs.removeAll { $0 == entryID }
                    updateTasteProfile(updatedTaste)
                }
            } else if watched && !allEpisodes.isEmpty && allEpisodes.allSatisfy({ updatedEntry.isEpisodeWatched($0.id) }) {
                if !tasteProfile.watchedItemIDs.contains(entryID) {
                    var updatedTaste = tasteProfile
                    updatedTaste.watchedItemIDs.append(entryID)
                    if updatedTaste.watchedItemIDs.count > 1000 {
                        updatedTaste.watchedItemIDs = Array(updatedTaste.watchedItemIDs.suffix(1000))
                    }
                    updateTasteProfile(updatedTaste)
                }
            }
        }
        saveHistory(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func hideFromContinueWatching(
        _ entry: WatchHistoryEntry,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        let announcedCount = newEpisodeAlerts.first { entry.section == .series && $0.seriesID == entry.item.id }?.latestEpisodeCount
        watchHistory = WatchHistory.hidingFromContinueWatching(
            in: takeHistoryForUpdate(),
            id: entry.id,
            episodeCount: announcedCount ?? (entry.section == .series ? knownSeriesEpisodeCounts[entry.item.id] : nil)
        )
        if entry.section == .series { clearNewEpisodeAlert(for: entry.item.id) }
        saveHistory()
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func removeFromHistory(
        _ entry: WatchHistoryEntry,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        watchHistory = WatchHistory.removing(in: takeHistoryForUpdate(), id: entry.id)
        deletedHistoryIDs[entry.id] = .now
        if deletedHistoryIDs.count > 200 {
            let trimmed = deletedHistoryIDs.sorted { $0.value > $1.value }.prefix(200)
            deletedHistoryIDs = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        if tasteProfile.watchedItemIDs.contains(entry.id) {
            var updatedTaste = tasteProfile
            updatedTaste.watchedItemIDs.removeAll { $0 == entry.id }
            updateTasteProfile(updatedTaste)
        }
        if lastPlayed?.id == entry.id {
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
        }
        if entry.section == .series { clearNewEpisodeAlert(for: entry.item.id) }
        saveHistory(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func clearHistory(playbackURLProvider: (StreamItem, LibrarySection) -> URL?) {
        let now = Date.now
        pendingCheckpointHistory = nil
        watchHistory = []
        deletedHistoryIDs = [:]
        lastPlayed = nil
        UserDefaults.standard.removeObject(forKey: scopedKey(Self.lastPlayedKey))
        if !newEpisodeAlerts.isEmpty {
            newEpisodeAlerts = []
            newEpisodeAlertsUpdatedAt = now
            saveNewEpisodeAlerts(syncCloud: true)
        }
        lastChannelRecall = LastChannelRecall()
        lastChannelRecallUpdatedAt = now
        saveLastChannelRecall(syncCloud: true)
        historyClearedAt = now
        saveHistory(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    @discardableResult
    func syncFromICloud(store: IPTVStore? = nil, credentials: ProviderCredentials? = nil) -> Bool {
        guard ProviderCredentialsStore.isICloudSyncEnabled() else { return false }
        guard !activeProviderScopeKey.isEmpty else { return false }
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.synchronize()
        var didChange = false

        if let data = cloud.data(forKey: providerCloudKey("icloud.watchHistory.v1")),
           let remote = try? JSONDecoder().decode(SyncedHistoryPayload.self, from: data) {
            let lookup: ProviderCatalogReconciler.CatalogLookup? = if
                let store, let credentials, store.hasCatalog(for: credentials),
                ProviderScopeKey.make(from: credentials, isDemoMode: store.isDemoMode) == activeProviderScopeKey {
                store.catalogLookupForSavedItems()
            } else {
                nil
            }
            let local = takeHistoryForUpdate()
            let merged = UserLibrarySyncMerger.mergeHistory(
                local: local,
                localClearedAt: historyClearedAt,
                localDeletedAt: deletedHistoryIDs,
                remote: remote,
                limit: lookup == nil ? 50 : local.count + remote.entries.count
            )
            let entries = if let lookup {
                Array(ProviderCatalogReconciler.reconcileWatchHistory(merged.entries, using: lookup, deletedIDs: merged.deletedEntryDates).entries.prefix(50))
            } else {
                merged.entries
            }
            if entries != watchHistory || merged.clearedAt != historyClearedAt || merged.deletedEntryDates != deletedHistoryIDs {
                watchHistory = entries
                historyClearedAt = merged.clearedAt
                deletedHistoryIDs = merged.deletedEntryDates
                saveHistory(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.favourites.v1")),
           let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<[FavouriteEntry]>.self, from: data) {
            let resolved = UserLibrarySyncMerger.resolveLatest(
                local: favourites,
                localUpdatedAt: favouritesUpdatedAt,
                remote: remote
            )
            if resolved.tookRemote {
                favourites = resolved.value
                favouritesUpdatedAt = resolved.updatedAt
                saveFavourites(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.watchLater.v1")),
           let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<[WatchLaterEntry]>.self, from: data) {
            let resolved = UserLibrarySyncMerger.resolveLatest(
                local: watchLater,
                localUpdatedAt: watchLaterUpdatedAt,
                remote: remote
            )
            if resolved.tookRemote {
                watchLater = resolved.value
                watchLaterUpdatedAt = resolved.updatedAt
                saveWatchLater(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.hiddenCategories.v1")),
           let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<[String]>.self, from: data) {
            let resolved = UserLibrarySyncMerger.resolveLatest(
                local: Array(hiddenCategoryKeys).sorted(),
                localUpdatedAt: hiddenCategoriesUpdatedAt,
                remote: remote
            )
            if resolved.tookRemote {
                hiddenCategoryKeys = Set(resolved.value)
                hiddenCategoriesUpdatedAt = resolved.updatedAt
                saveHiddenCategories(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: scopedKey(Self.cloudTasteProfileKey)),
           let remote = try? JSONDecoder().decode(TasteProfile.self, from: data) {
            // Merge only provider-independent taste preferences from unscoped cloud key so old provider IDs never bleed back
            let sanitizedRemote = remote.clearingProviderScopedSignals(at: remote.updatedAt)
            let mergedTaste = OzSyncMerger.mergeTasteProfile(local: tasteProfile, remote: sanitizedRemote)
            if mergedTaste != tasteProfile {
                tasteProfile = mergedTaste
                saveTasteProfile(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.customChannelLists.v1")),
           let remote = try? JSONDecoder().decode([CustomChannelList].self, from: data),
           !remote.isEmpty, customChannelLists.isEmpty {
            customChannelLists = remote
            customListsUpdatedAt = .now
            saveCustomChannelLists(syncCloud: false)
            didChange = true
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.pinnedCategories.v1")),
           let remote = try? JSONDecoder().decode([String].self, from: data),
           !remote.isEmpty, pinnedCategoryKeys.isEmpty {
            pinnedCategoryKeys = Set(remote)
            pinnedCategoriesUpdatedAt = .now
            savePinnedCategories(syncCloud: false)
            didChange = true
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.recentLive.v1")),
           let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<LastChannelRecall>.self, from: data) {
            let mergedRecall = LastChannelRecall.merge(
                local: lastChannelRecall,
                localUpdatedAt: lastChannelRecallUpdatedAt,
                remote: remote.value,
                remoteUpdatedAt: remote.updatedAt,
                clearedAt: historyClearedAt
            )
            if mergedRecall.value != lastChannelRecall || mergedRecall.updatedAt != lastChannelRecallUpdatedAt {
                lastChannelRecall = mergedRecall.value
                lastChannelRecallUpdatedAt = mergedRecall.updatedAt
                saveLastChannelRecall(syncCloud: false)
                didChange = true
            }
        }

        if let data = cloud.data(forKey: providerCloudKey("icloud.newEpisodeAlerts.v1")),
           let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<[NewEpisodeAlert]>.self, from: data) {
            let resolved = NewEpisodeRadarStore.mergeAlerts(
                local: newEpisodeAlerts,
                localUpdatedAt: newEpisodeAlertsUpdatedAt,
                remote: remote,
                history: watchHistory
            )
            if resolved.value != newEpisodeAlerts || resolved.updatedAt != newEpisodeAlertsUpdatedAt {
                newEpisodeAlerts = resolved.value
                newEpisodeAlertsUpdatedAt = resolved.updatedAt
                saveNewEpisodeAlerts(syncCloud: false)
                didChange = true
            }
        }

        migrateWatchLaterIntoFavourites(syncCloud: false)
        pruneStaleLastPlayed()
        return didChange
    }

    // MARK: Multi-Device Canonical Sync Bundle Export & Apply

    /// False while switching providers, when the saved lists and the sign-in briefly belong to different accounts.
    func holdsData(for credentials: ProviderCredentials) -> Bool {
        activeProviderScopeKey == ProviderScopeKey.make(from: credentials)
    }

    /// Exports ALL profiles' data, shared settings, and EPG config into a portable `OzSyncBundle`.
    func exportSyncBundle(
        credentials: ProviderCredentials,
        appSettings: AppSettings
    ) -> OzSyncBundle {
        let defaults = UserDefaults.standard
        var snapshots: [String: ProfileSyncSnapshot] = [:]
        for profile in profiles {
            if profile.id == activeProfile.id {
                snapshots[profile.id] = ProfileSyncSnapshot(
                    taste: tasteProfile,
                    watchHistory: Array((pendingCheckpointHistory ?? watchHistory).prefix(50)),
                    historyClearedAt: historyClearedAt,
                    deletedHistoryIDs: deletedHistoryIDs,
                    favourites: SyncedCollectionEnvelope(updatedAt: favouritesUpdatedAt, value: favourites),
                    watchLater: SyncedCollectionEnvelope(updatedAt: watchLaterUpdatedAt, value: watchLater),
                    hiddenCategoryKeys: SyncedCollectionEnvelope(updatedAt: hiddenCategoriesUpdatedAt, value: Array(hiddenCategoryKeys).sorted()),
                    pinnedCategoryKeys: SyncedCollectionEnvelope(updatedAt: pinnedCategoriesUpdatedAt, value: Array(pinnedCategoryKeys).sorted()),
                    customChannelLists: SyncedCollectionEnvelope(updatedAt: customListsUpdatedAt, value: customChannelLists),
                    recentLive: SyncedCollectionEnvelope(updatedAt: lastChannelRecallUpdatedAt, value: lastChannelRecall),
                    newEpisodeAlerts: SyncedCollectionEnvelope(updatedAt: newEpisodeAlertsUpdatedAt, value: newEpisodeAlerts)
                )
            } else {
                let p = profile.storagePrefix
                let attachedHist = ProviderScopeStorage.loadHistory(profilePrefix: p, scopeKey: activeProviderScopeKey, defaults: defaults)
                let attachedFavs = ProviderScopeStorage.loadFavourites(profilePrefix: p, scopeKey: activeProviderScopeKey, defaults: defaults)
                let hist = attachedHist.entries
                let histCleared = attachedHist.clearedAt
                let histDeleted = attachedHist.deletedIDs
                let favs = attachedFavs.entries
                let favsAt = attachedFavs.updatedAt
                let wl = Self.decode([WatchLaterEntry].self, forKey: p + Self.watchLaterKey, from: defaults) ?? []
                let wlAt = (defaults.object(forKey: p + Self.watchLaterUpdatedAtKey) as? Date) ?? .distantPast
                let hidden = defaults.stringArray(forKey: p + Self.hiddenCategoriesKey) ?? []
                let hiddenAt = (defaults.object(forKey: p + Self.hiddenCategoriesUpdatedAtKey) as? Date) ?? .distantPast
                let pinned = defaults.stringArray(forKey: p + Self.pinnedCategoriesKey) ?? []
                let pinnedAt = (defaults.object(forKey: p + Self.pinnedCategoriesUpdatedAtKey) as? Date) ?? .distantPast
                let lists = Self.decode([CustomChannelList].self, forKey: p + Self.customChannelListsKey, from: defaults) ?? []
                let listsAt = (defaults.object(forKey: p + Self.customChannelListsUpdatedAtKey) as? Date) ?? .distantPast
                let taste = Self.decode(TasteProfile.self, forKey: p + Self.tasteProfileKey, from: defaults) ?? .default
                let recall = Self.decode(LastChannelRecall.self, forKey: p + Self.lastChannelRecallKey, from: defaults) ?? LastChannelRecall()
                let recallAt = (defaults.object(forKey: p + Self.lastChannelRecallUpdatedAtKey) as? Date) ?? .distantPast
                let alerts = NewEpisodeRadarStore.loadAlerts(profilePrefix: p, defaults: defaults)
                let alertsAt = (defaults.object(forKey: p + Self.newEpisodeAlertsUpdatedAtKey) as? Date) ?? .distantPast
                snapshots[profile.id] = ProfileSyncSnapshot(
                    taste: taste,
                    watchHistory: Array(hist.prefix(50)),
                    historyClearedAt: histCleared,
                    deletedHistoryIDs: histDeleted,
                    favourites: SyncedCollectionEnvelope(updatedAt: favsAt, value: favs),
                    watchLater: SyncedCollectionEnvelope(updatedAt: wlAt, value: wl),
                    hiddenCategoryKeys: SyncedCollectionEnvelope(updatedAt: hiddenAt, value: hidden.sorted()),
                    pinnedCategoryKeys: SyncedCollectionEnvelope(updatedAt: pinnedAt, value: pinned.sorted()),
                    customChannelLists: SyncedCollectionEnvelope(updatedAt: listsAt, value: lists),
                    recentLive: SyncedCollectionEnvelope(updatedAt: recallAt, value: recall),
                    newEpisodeAlerts: SyncedCollectionEnvelope(updatedAt: alertsAt, value: alerts)
                )
            }
        }

        let sharedSettings = SyncedSharedSettings.from(
            appSettings,
            updatedAt: AppSettingsStore.sharedUpdatedAt(defaults: defaults)
        )
        let epgConfig = SyncedEPGConfig(
            updatedAt: ManualEPGOverrideStore.configUpdatedAt(defaults: defaults),
            manualOverrides: ManualEPGOverrideStore.load(defaults: defaults, cloud: nil),
            channelOffsets: ManualEPGOverrideStore.loadOffsets(defaults: defaults, cloud: nil),
            selectedPackIDs: PublicEPGPackSelectionStore.loadSelectedIDs(defaults: defaults, cloud: nil).sorted()
        )

        return OzSyncBundle(
            schemaVersion: 1,
            accountKey: OzSyncAccountKey.make(from: credentials),
            deviceID: OzSyncDeviceIdentity.deviceID(defaults: defaults),
            deviceName: UIDevice.current.name,
            generatedAt: .now,
            profiles: profiles,
            profilesUpdatedAt: UserProfileStore.profilesUpdatedAt(defaults: defaults),
            deletedProfileIDs: UserProfileStore.loadDeletedProfileIDs(defaults: defaults),
            profileData: snapshots,
            sharedSettings: sharedSettings,
            epgConfig: epgConfig
        )
    }

    /// Persists a merged `OzSyncBundle` across ALL profiles, updates active live state, merges shared AppSettings
    /// (preserving device-local settings), and updates EPG config. Callers check first that it belongs to the active provider.
    func applyMergedSyncBundle(
        _ merged: OzSyncBundle,
        currentSettings: inout AppSettings,
        iptvStore: IPTVStore? = nil
    ) {
        let defaults = UserDefaults.standard

        // 1. Profiles & tombstones
        profiles = merged.profiles.isEmpty ? [.mainDefault] : merged.profiles
        UserProfileStore.saveProfiles(profiles, updatedAt: merged.profilesUpdatedAt, defaults: defaults)
        UserProfileStore.saveDeletedProfileIDs(merged.deletedProfileIDs, defaults: defaults)
        if let updatedActive = profiles.first(where: { $0.id == activeProfile.id }) {
            activeProfile = updatedActive
        } else if let first = profiles.first {
            activeProfile = first
            UserProfileStore.setActiveProfileID(first.id, defaults: defaults)
        }

        // 2. Write every profile's merged snapshot to UserDefaults (and hydrate activeProfile in memory)
        // Always persist into the canonical activeProviderScopeKey rather than raw wire accountKey
        let targetScopeKey = activeProviderScopeKey
        for profile in profiles {
            guard let snap = merged.profileData[profile.id] else { continue }
            let p = profile.storagePrefix
            ProviderScopeStorage.saveHistory(
                Array(snap.watchHistory.prefix(50)),
                clearedAt: snap.historyClearedAt,
                deletedIDs: snap.deletedHistoryIDs,
                profilePrefix: p,
                scopeKey: targetScopeKey,
                defaults: defaults
            )
            ProviderScopeStorage.saveFavourites(
                snap.favourites.value,
                updatedAt: snap.favourites.updatedAt,
                profilePrefix: p,
                scopeKey: targetScopeKey,
                defaults: defaults
            )
            Self.encode(snap.watchLater.value, forKey: p + Self.watchLaterKey, into: defaults)
            defaults.set(snap.watchLater.updatedAt, forKey: p + Self.watchLaterUpdatedAtKey)
            defaults.set(snap.hiddenCategoryKeys.value.sorted(), forKey: p + Self.hiddenCategoriesKey)
            defaults.set(snap.hiddenCategoryKeys.updatedAt, forKey: p + Self.hiddenCategoriesUpdatedAtKey)
            defaults.set(snap.pinnedCategoryKeys.value.sorted(), forKey: p + Self.pinnedCategoriesKey)
            defaults.set(snap.pinnedCategoryKeys.updatedAt, forKey: p + Self.pinnedCategoriesUpdatedAtKey)
            Self.encode(snap.customChannelLists.value, forKey: p + Self.customChannelListsKey, into: defaults)
            defaults.set(snap.customChannelLists.updatedAt, forKey: p + Self.customChannelListsUpdatedAtKey)
            Self.encode(snap.taste, forKey: p + Self.tasteProfileKey, into: defaults)
            Self.encode(snap.recentLive.value, forKey: p + Self.lastChannelRecallKey, into: defaults)
            defaults.set(snap.recentLive.updatedAt, forKey: p + Self.lastChannelRecallUpdatedAtKey)
            NewEpisodeRadarStore.saveAlerts(snap.newEpisodeAlerts.value, profilePrefix: p, defaults: defaults)
            defaults.set(snap.newEpisodeAlerts.updatedAt, forKey: p + Self.newEpisodeAlertsUpdatedAtKey)

            if profile.id == activeProfile.id {
                pendingCheckpointHistory = nil
                watchHistory = Array(snap.watchHistory.prefix(50))
                historyClearedAt = snap.historyClearedAt
                deletedHistoryIDs = snap.deletedHistoryIDs
                favourites = snap.favourites.value
                favouritesUpdatedAt = snap.favourites.updatedAt
                watchLater = snap.watchLater.value
                watchLaterUpdatedAt = snap.watchLater.updatedAt
                hiddenCategoryKeys = Set(snap.hiddenCategoryKeys.value)
                hiddenCategoriesUpdatedAt = snap.hiddenCategoryKeys.updatedAt
                pinnedCategoryKeys = Set(snap.pinnedCategoryKeys.value)
                pinnedCategoriesUpdatedAt = snap.pinnedCategoryKeys.updatedAt
                customChannelLists = snap.customChannelLists.value
                customListsUpdatedAt = snap.customChannelLists.updatedAt
                tasteProfile = snap.taste
                lastChannelRecall = snap.recentLive.value
                lastChannelRecallUpdatedAt = snap.recentLive.updatedAt
                newEpisodeAlerts = snap.newEpisodeAlerts.value
                newEpisodeAlertsUpdatedAt = snap.newEpisodeAlerts.updatedAt
            }
        }

        // 3. Shared Settings (only apply if merged is newer than local sharedUpdatedAt; clamp future clocks)
        let localSettingsDate = AppSettingsStore.sharedUpdatedAt(defaults: defaults)
        let clampedSettingsDate = min(merged.sharedSettings.updatedAt, Date.now)
        if clampedSettingsDate > localSettingsDate {
            let updatedLocal = merged.sharedSettings.applying(to: currentSettings)
            currentSettings = updatedLocal
            AppSettingsStore.save(updatedLocal, markSharedModified: false, defaults: defaults)
            AppSettingsStore.setSharedUpdatedAt(clampedSettingsDate, defaults: defaults)
        }

        // 4. EPG Config (overrides, channel offsets, regional packs)
        let localEPGDate = ManualEPGOverrideStore.configUpdatedAt(defaults: defaults)
        if merged.epgConfig.updatedAt >= localEPGDate,
           (!merged.epgConfig.manualOverrides.isEmpty
            || !merged.epgConfig.channelOffsets.isEmpty
            || !merged.epgConfig.selectedPackIDs.isEmpty) {
            ManualEPGOverrideStore.save(merged.epgConfig.manualOverrides, defaults: defaults, cloud: nil)
            ManualEPGOverrideStore.saveOffsets(merged.epgConfig.channelOffsets, defaults: defaults, cloud: nil)
            PublicEPGPackSelectionStore.saveSelectedIDs(Set(merged.epgConfig.selectedPackIDs), defaults: defaults, cloud: nil)
            ManualEPGOverrideStore.setConfigUpdatedAt(merged.epgConfig.updatedAt, defaults: defaults)
            if let iptvStore {
                iptvStore.applySyncedEPGConfig(merged.epgConfig)
            }
        }

        migrateWatchLaterIntoFavourites(syncCloud: false)
        pruneStaleLastPlayed()
    }

    @ObservationIgnored private weak var cachedStore: IPTVStore?
    @ObservationIgnored private var cachedLibraryItems: [LibrarySection: [StreamItem]] = [:]
    @ObservationIgnored private var cachedCategories: [LibrarySection: [ProviderCategory]] = [:]
    @ObservationIgnored private var cachedSettings: AppSettings = AppSettingsStore.load()
    @ObservationIgnored private var cachedCredentials: ProviderCredentials = ProviderCredentialsStore.load()
    @ObservationIgnored private var topShelfEnrichmentTask: Task<Void, Never>?

    func syncTopShelf(
        store: IPTVStore? = nil,
        credentials: ProviderCredentials? = nil,
        settings: AppSettings? = nil,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        #if !os(tvOS)
        return
        #else
        guard !UITestLaunchConfig.isEnabled else { return }
        if let store {
            cachedStore = store
            cachedLibraryItems = store.items
            cachedCategories = store.categories
        }
        if let settings {
            cachedSettings = settings
        }
        if let credentials {
            cachedCredentials = credentials
        }
        let resolvedStore = store ?? cachedStore
        let activeSettings = cachedSettings
        let activeCredentials = cachedCredentials
        let catalogReady = resolvedStore.map { store in
            !store.isLoading
                && store.lastLibrarySyncDate != nil
                && store.items.values.contains(where: { !$0.isEmpty })
        } ?? false
        guard catalogReady else {
            topShelfEnrichmentTask?.cancel()
            // Never publish partial/broken cards while the library is still loading.
            // Keep an already-ready snapshot for the same provider; otherwise clear so tvOS shows the static OzOTV logo.
            let existing = SharedTopShelfStore.load()
            let existingStillValid = existing?.isDisplayReady == true
                && (activeProviderScopeKey.isEmpty || existing?.providerScopeKey == activeProviderScopeKey)
            if !existingStillValid {
                SharedTopShelfStore.clear()
                TVTopShelfContentProvider.topShelfContentDidChange()
            }
            return
        }
        let resolvedLang = (AppLanguage(rawValue: activeSettings.appLanguage) ?? .system).resolved()
        let restrictToFamilySafe = activeSettings.hasParentalPIN && activeSettings.maxMovieRating != "all"

        let snapshotLastPlayed = lastPlayed.flatMap { entry -> TopShelfEntry? in
            guard let resolvedStore, resolvedStore.lastLibrarySyncDate != nil,
                  entry.id.hasPrefix("\(LibrarySection.live.id)-") else { return entry }
            let id = String(entry.id.dropFirst("\(LibrarySection.live.id)-".count))
            return resolvedStore.item(withID: id, in: .live) == nil ? nil : entry
        }
        let snapshotContinueWatching = activeSettings.showContinueWatchingOnHome
            ? continueWatching.filter { resolvedStore?.containsCatalogItem($0.item, in: $0.section) == true }
            : []
        let snapshotFavourites = favourites.filter { resolvedStore?.containsCatalogItem($0.item, in: $0.section) == true }
        let snapshotWatchLater = watchLater
        let snapshotHidden = hiddenCategoryKeys
        let snapshotTaste = tasteProfile
        let snapshotIsKids = activeProfile.isKids
        let snapshotShowSmartRecs = activeSettings.showSmartRecommendations
        let snapshotShowTVGuide = resolvedStore?.isTVGuideEnabled(for: activeCredentials) == true
        let effectiveTopShelfContent = snapshotShowSmartRecs ? activeSettings.topShelfContent : "personal"
        let snapshotNewEpHints = activeNewEpisodeAlerts.map {
            TopShelfNewEpisodeHint(seriesID: $0.seriesID, seriesName: $0.seriesName, newCount: $0.newCount)
        }
        // Resolve recently played live channels via O(1) index so Live Now mirrors Home without copying 40k items
        var recentLiveOrdered: [StreamItem] = []
        var recentLiveSeen: Set<String> = []
        if let cur = lastChannelRecall.currentChannelID,
           let ch = resolvedStore?.item(withID: cur, in: .live),
           recentLiveSeen.insert(cur).inserted {
            recentLiveOrdered.append(ch)
        }
        for id in lastChannelRecall.recentChannelIDs {
            if let ch = resolvedStore?.item(withID: id, in: .live), recentLiveSeen.insert(id).inserted {
                recentLiveOrdered.append(ch)
            }
            if recentLiveOrdered.count >= 6 { break }
        }
        let snapshotRecentLive = recentLiveOrdered

        // Skip copying the 40k-item catalog into the background task when Top Shelf is Activity-Only
        let snapshotLibrary: [LibrarySection: [StreamItem]]
        if effectiveTopShelfContent == "personal" {
            var slim: [LibrarySection: [StreamItem]] = [:]
            if let last = snapshotLastPlayed {
                for sec in LibrarySection.allCases where last.id.hasPrefix("\(sec.id)-") {
                    let rawID = String(last.id.dropFirst("\(sec.id)-".count))
                    if let found = resolvedStore?.item(withID: rawID, in: sec) {
                        slim[sec, default: []].append(found)
                    }
                }
            }
            for hint in snapshotNewEpHints {
                if let s = resolvedStore?.item(withID: hint.seriesID, in: .series) {
                    slim[.series, default: []].append(s)
                }
            }
            snapshotLibrary = slim
        } else {
            snapshotLibrary = cachedLibraryItems
        }
        let snapshotCategories = cachedCategories
        let snapshotMediaInfo = resolvedStore?.mediaInfoCache ?? [:]
        let style = activeSettings.topShelfStyle
        let snapshotScopeKey = activeProviderScopeKey
        topShelfGeneration &+= 1
        let expectedTopShelfGen = topShelfGeneration

        topShelfEnrichmentTask?.cancel()
        topShelfEnrichmentTask = Task { [weak self] in
            // Score & sort off the main thread so playback & focus stay 60fps
            let curated = await Task.detached(priority: .utility) {
                let result = TopShelfCurator.curate(
                    lastPlayed: snapshotLastPlayed,
                    continueWatching: snapshotContinueWatching,
                    favourites: snapshotFavourites,
                    watchLater: snapshotWatchLater,
                    recentLiveChannels: snapshotRecentLive,
                    libraryItems: snapshotLibrary,
                    categories: snapshotCategories,
                    hiddenCategoryKeys: snapshotHidden,
                    playbackURLProvider: { item, section in
                        IPTVStore.resolveURL(
                            for: item,
                            section: section,
                            server: activeCredentials.server,
                            username: activeCredentials.username,
                            password: activeCredentials.password
                        )
                    },
                    maxItems: 24,
                    language: resolvedLang,
                    topShelfContent: effectiveTopShelfContent,
                    restrictToFamilySafe: restrictToFamilySafe || snapshotIsKids,
                    tasteProfile: snapshotTaste,
                    newEpisodeHints: snapshotNewEpHints,
                    providerScopeKey: snapshotScopeKey
                )
                var entries = SharedTopShelfStore.carryForwardVerifiedArtwork(
                    into: result.entries,
                    from: SharedTopShelfStore.load(),
                    expectedProviderScopeKey: snapshotScopeKey
                )
                for index in entries.indices {
                    if let info = snapshotMediaInfo[entries[index].id] {
                        entries[index].applyMediaInfo(info)
                    }
                }
                // Parallel multi-source HTTPS poster verification & rescue BEFORE publishing to Keychain
                let fastRescued = await TopShelfArtworkResolver.shared.enrichEntries(entries)
                entries = fastRescued.entries
                return (entries: entries, targets: result.targets, backupMovies: result.backupMovies)
            }.value

            // Gate Keychain publication on @MainActor generation + scope + readiness so an old or loading task never publishes broken cards
            guard !Task.isCancelled, let self,
                  self.topShelfGeneration == expectedTopShelfGen,
                  self.activeProviderScopeKey == snapshotScopeKey,
                  resolvedStore?.isLoading != true else { return }
            let pass1Snapshot = TopShelfSnapshot(
                items: curated.entries,
                updatedAt: Date(),
                style: style,
                languageCode: resolvedLang.rawValue,
                isKidsProfile: snapshotIsKids,
                showSmartRecommendations: snapshotShowSmartRecs,
                showTVGuide: snapshotShowTVGuide,
                providerScopeKey: snapshotScopeKey,
                isLibraryReady: true
            )
            if pass1Snapshot.isDisplayReady {
                SharedTopShelfStore.save(pass1Snapshot)
                TVTopShelfContentProvider.topShelfContentDidChange()
            } else if curated.targets.isEmpty {
                SharedTopShelfStore.clear()
                TVTopShelfContentProvider.topShelfContentDidChange()
            }
            // Persist rescued HTTPS artwork back onto lastPlayed so subsequent progress updates keep it immediately
            if var currentLast = self.lastPlayed,
               let enrichedLast = curated.entries.first(where: { $0.id == currentLast.id }) {
                var didUpgradeLast = false
                if let safeArt = TopShelfEntry.headBoardSafeImageURL(enrichedLast.artworkURL), currentLast.artworkURL != safeArt {
                    currentLast.artworkURL = safeArt
                    didUpgradeLast = true
                }
                if let safeBd = TopShelfEntry.headBoardSafeImageURL(enrichedLast.backdropURL), currentLast.backdropURL != safeBd {
                    currentLast.backdropURL = safeBd
                    didUpgradeLast = true
                }
                if didUpgradeLast {
                    self.lastPlayed = currentLast
                    self.saveLastPlayed()
                }
            }

            guard let resolvedStore, (activeCredentials.isComplete || resolvedStore.isDemoMode), !curated.targets.isEmpty else { return }
            var enriched = curated.entries
            let targets = curated.targets
            let backupMovies = curated.backupMovies
            var changed = false

            var seenEnrichedTargetIDs: Set<String> = []
            for target in targets {
                guard !Task.isCancelled else { return }
                guard seenEnrichedTargetIDs.insert(target.entryID).inserted else { continue }
                let matchingIndices = enriched.indices.filter { enriched[$0].id == target.entryID }
                guard !matchingIndices.isEmpty else { continue }
                switch target.section {
                case .movies, .series:
                    let info = await resolvedStore.fetchMediaInfo(
                        item: target.item,
                        section: target.section,
                        seriesDetails: nil,
                        server: activeCredentials.server,
                        username: activeCredentials.username,
                        password: activeCredentials.password
                    )
                    guard !Task.isCancelled else { return }
                    for idx in matchingIndices {
                        let before = enriched[idx]
                        enriched[idx].applyMediaInfo(info)
                        if enriched[idx] != before { changed = true }
                    }
                case .live:
                    let idx = matchingIndices[0]
                    // Only backfill live artwork if Pass 1 couldn't resolve a verified brand icon (never clobber mzstatic.com icons with raw transparent PNGs)
                    if enriched[idx].artworkURL == nil,
                       let updatedLive = resolvedStore.item(withID: target.item.id, in: .live),
                       let updatedArt = updatedLive.artwork {
                        enriched[idx].artworkURL = updatedArt
                        changed = true
                    }
                }
            }

            // Promote backup movies with verified HTTPS backdrops/artwork over picked/featured items lacking HeadBoard-safe HTTPS art
            if !backupMovies.isEmpty {
                let slotsNeedingHTTPS = enriched.indices.filter { idx in
                    let e = enriched[idx]
                    guard e.group == "picked" || e.group == "featured" else { return false }
                    guard e.id.hasPrefix("\(LibrarySection.movies.id)-") else { return false }
                    if style == "carousel" {
                        return TopShelfEntry.headBoardSafeImageURL(e.backdropURL) == nil
                    }
                    return TopShelfEntry.headBoardSafeImageURL(e.artworkURL) == nil
                        && TopShelfEntry.headBoardSafeImageURL(e.backdropURL) == nil
                }
                if !slotsNeedingHTTPS.isEmpty {
                    var slotCursor = 0
                    for backup in backupMovies where slotCursor < slotsNeedingHTTPS.count {
                        guard !Task.isCancelled else { return }
                        let info = await resolvedStore.fetchMediaInfo(
                            item: backup.item,
                            section: .movies,
                            seriesDetails: nil,
                            server: activeCredentials.server,
                            username: activeCredentials.username,
                            password: activeCredentials.password
                        )
                        guard !Task.isCancelled else { return }
                        let hasGoodArt = style == "carousel"
                            ? TopShelfEntry.headBoardSafeImageURL(info.backdropURL) != nil
                            : (TopShelfEntry.headBoardSafeImageURL(info.artwork) != nil || TopShelfEntry.headBoardSafeImageURL(info.backdropURL) != nil)
                        if hasGoodArt {
                            var candidateEntry = backup.entry
                            candidateEntry.applyMediaInfo(info)
                            enriched[slotsNeedingHTTPS[slotCursor]] = candidateEntry
                            slotCursor += 1
                            changed = true
                        }
                    }
                }
            }

            guard !Task.isCancelled,
                  self.topShelfGeneration == expectedTopShelfGen,
                  self.activeProviderScopeKey == snapshotScopeKey,
                  resolvedStore.isLoading == false else { return }
            if changed || !pass1Snapshot.isDisplayReady {
                // Run final reachability pass so any newly fetched MediaInfo URLs are guaranteed 200/206 HTTPS images
                let verifiedFinal = await TopShelfArtworkResolver.shared.enrichEntries(enriched).entries
                guard !Task.isCancelled,
                      self.topShelfGeneration == expectedTopShelfGen,
                      self.activeProviderScopeKey == snapshotScopeKey,
                      resolvedStore.isLoading == false else { return }
                let finalSnapshot = TopShelfSnapshot(
                    items: verifiedFinal,
                    updatedAt: Date(),
                    style: style,
                    languageCode: resolvedLang.rawValue,
                    isKidsProfile: snapshotIsKids,
                    showSmartRecommendations: snapshotShowSmartRecs,
                    showTVGuide: snapshotShowTVGuide,
                    providerScopeKey: snapshotScopeKey,
                    isLibraryReady: true
                )
                if finalSnapshot.isDisplayReady {
                    SharedTopShelfStore.save(finalSnapshot)
                } else {
                    SharedTopShelfStore.clear()
                }
                TVTopShelfContentProvider.topShelfContentDidChange()
            }
        }
        #endif
    }

    func seedForUITest(skipHistory: Bool = false) {
        activeProviderScopeKey = "uitest"
        watchHistory = skipHistory ? [] : UITestCatalog.seedWatchHistory
        favourites = UITestCatalog.seedFavourites
        watchLater = []
        hiddenCategoryKeys = []
        pinnedCategoryKeys = []
        newEpisodeAlerts = []
        customChannelLists = []
        lastChannelRecall = LastChannelRecall()
        lastPlayed = nil
        recommendations = .empty
        tasteProfile = .default
        guard UITestLaunchConfig.finishedSeriesGainsEpisode,
              let details = UITestCatalog.seriesDetails(for: UITestCatalog.finishedSeries.id) else { return }
        knownSeriesEpisodeCounts = [:]
        seriesEpisodeChecks = [:]
        let finished = UITestCatalog.seedFinishedSeriesEntry
        watchHistory.append(finished)
        tasteProfile.watchedItemIDs = [finished.id]
        reviewSeriesEpisodes(series: UITestCatalog.finishedSeries, details: details, isOpened: false)
    }

    private func saveHistory(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        ProviderScopeStorage.saveHistory(
            watchHistory,
            clearedAt: historyClearedAt,
            deletedIDs: deletedHistoryIDs,
            profilePrefix: activeProfile.storagePrefix,
            scopeKey: activeProviderScopeKey
        )
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let payload = SyncedHistoryPayload(
            updatedAt: .now,
            clearedAt: historyClearedAt,
            entries: Array(watchHistory.prefix(50)),
            deletedEntryDates: deletedHistoryIDs
        )
        if let data = try? JSONEncoder().encode(payload) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.watchHistory.v1"))
            cloud.synchronize()
        }
    }

    private func saveLastChannelRecall(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        Self.encode(lastChannelRecall, forKey: scopedKey(Self.lastChannelRecallKey), into: UserDefaults.standard)
        UserDefaults.standard.set(lastChannelRecallUpdatedAt, forKey: scopedKey(Self.lastChannelRecallUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: lastChannelRecallUpdatedAt, value: lastChannelRecall)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.recentLive.v1"))
            cloud.synchronize()
        }
    }

    private func saveNewEpisodeAlerts(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        NewEpisodeRadarStore.saveAlerts(newEpisodeAlerts, profilePrefix: activeProfile.storagePrefix)
        UserDefaults.standard.set(newEpisodeAlertsUpdatedAt, forKey: scopedKey(Self.newEpisodeAlertsUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: newEpisodeAlertsUpdatedAt, value: newEpisodeAlerts)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.newEpisodeAlerts.v1"))
            cloud.synchronize()
        }
    }

    private func saveFavourites(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        ProviderScopeStorage.saveFavourites(
            favourites,
            updatedAt: favouritesUpdatedAt,
            profilePrefix: activeProfile.storagePrefix,
            scopeKey: activeProviderScopeKey
        )
        if syncCloud { syncMutationRevision &+= 1 }
        #if os(iOS)
        indexSpotlightItems()
        #endif
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: favouritesUpdatedAt, value: favourites)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.favourites.v1"))
            cloud.synchronize()
        }
    }

    private func saveWatchLater(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        Self.encode(watchLater, forKey: scopedKey(Self.watchLaterKey), into: UserDefaults.standard)
        UserDefaults.standard.set(watchLaterUpdatedAt, forKey: scopedKey(Self.watchLaterUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: watchLaterUpdatedAt, value: watchLater)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.watchLater.v1"))
            cloud.synchronize()
        }
    }

    private func saveHiddenCategories(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        let sorted = Array(hiddenCategoryKeys).sorted()
        UserDefaults.standard.set(sorted, forKey: scopedKey(Self.hiddenCategoriesKey))
        UserDefaults.standard.set(hiddenCategoriesUpdatedAt, forKey: scopedKey(Self.hiddenCategoriesUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: hiddenCategoriesUpdatedAt, value: sorted)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.hiddenCategories.v1"))
            cloud.synchronize()
        }
    }

    private func saveLastPlayed() {
        guard !UITestLaunchConfig.isEnabled else { return }
        Self.encode(lastPlayed, forKey: scopedKey(Self.lastPlayedKey), into: UserDefaults.standard)
    }

    private func saveTasteProfile(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        Self.encode(tasteProfile, forKey: scopedKey(Self.tasteProfileKey), into: UserDefaults.standard)
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        // Sync only provider-independent preferences to the shared cloud TasteProfile key
        let portable = tasteProfile.clearingProviderScopedSignals(at: tasteProfile.updatedAt)
        if let data = try? JSONEncoder().encode(portable) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: scopedKey(Self.cloudTasteProfileKey))
            cloud.synchronize()
        }
    }

    private func saveCustomChannelLists(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        if syncCloud { customListsUpdatedAt = .now }
        Self.encode(customChannelLists, forKey: scopedKey(Self.customChannelListsKey), into: UserDefaults.standard)
        UserDefaults.standard.set(customListsUpdatedAt, forKey: scopedKey(Self.customChannelListsUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        if let data = try? JSONEncoder().encode(customChannelLists) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.customChannelLists.v1"))
            cloud.synchronize()
        }
    }

    private func savePinnedCategories(syncCloud: Bool = true) {
        guard !UITestLaunchConfig.isEnabled else { return }
        if syncCloud { pinnedCategoriesUpdatedAt = .now }
        let sorted = Array(pinnedCategoryKeys).sorted()
        UserDefaults.standard.set(sorted, forKey: scopedKey(Self.pinnedCategoriesKey))
        UserDefaults.standard.set(pinnedCategoriesUpdatedAt, forKey: scopedKey(Self.pinnedCategoriesUpdatedAtKey))
        if syncCloud { syncMutationRevision &+= 1 }
        guard syncCloud, !activeProviderScopeKey.isEmpty, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        if let data = try? JSONEncoder().encode(sorted) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: providerCloudKey("icloud.pinnedCategories.v1"))
            cloud.synchronize()
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, forKey key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, forKey key: String, into defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}


@MainActor
@Observable
final class NearbyProviderSync {
    struct Peer: Identifiable, Equatable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    private static let serviceType = "_ozotv-sync._tcp"
    private static let companionServiceType = "_ozotv-remote._tcp"
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var handoffListener: NWListener?
    @ObservationIgnored private var companionListener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var companionBrowser: NWBrowser?
    @ObservationIgnored private var importConnection: NWConnection?
    @ObservationIgnored private var importTimeout: Task<Void, Never>?
    var isSharing = false
    var isListeningForHandoff = false
    var isCompanionHostActive = false
    var discoveredPeers: [Peer] = []
    var companionTVPeers: [Peer] = []
    var remotePeerStatus: [String: CompanionNowPlayingState] = [:]
    var publishedNowPlaying: CompanionNowPlayingState?
    var incomingHandoff: HandoffPlaybackPayload?
    var incomingCompanionCommand: CompanionCommand?
    var remoteCompanionQueue: [HandoffPlaybackPayload] = []
    var statusMessage: String?

    // Multi-Device Profile Sync (Layer 1 Wi-Fi Middleman + Layer 2 iCloud KVS)
    var activeSetupPairingCode: String?
    var syncAccountKey: String = ""
    var isSyncing: Bool = false
    var lastSyncedAt: Date? = UserDefaults.standard.object(forKey: "ozotv.lastDeviceSyncAt.v1") as? Date
    var lastSyncedPeerName: String? = UserDefaults.standard.string(forKey: "ozotv.lastDeviceSyncPeer.v1")
    var lastSyncSummary: String?
    /// Takes and returns sealed data. Returns nil, so nothing is answered, when the sender has a different provider account.
    @ObservationIgnored var syncExchangeHandler: ((Data) -> (reply: Data, peerName: String)?)?
    @ObservationIgnored var deviceSetupHandler: ((OzDeviceSetupPayload) -> Bool)?
    @ObservationIgnored private var debouncedSyncTask: Task<Void, Never>?

    private nonisolated final class FramedReadBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var finished = false

        nonisolated func append(_ chunk: Data) -> (data: Data, complete: Bool)? {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return nil }
            buffer.append(chunk)
            if OzSyncFrameCodec.hasMagicHeader(buffer) {
                if let expected = OzSyncFrameCodec.expectedTotalLength(fromHeader: buffer) {
                    if buffer.count >= expected {
                        finished = true
                        return (buffer, true)
                    }
                    return (Data(), false)
                }
                // Waiting for full 8-byte header
                if buffer.count < OzSyncFrameCodec.headerLength {
                    return (Data(), false)
                }
                // Invalid frame length
                finished = true
                return (buffer, true)
            } else if buffer.count >= 4 {
                // Legacy unframed JSON message
                finished = true
                return (buffer, true)
            }
            return (Data(), false)
        }

        nonisolated func flushOnEOF() -> Data? {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return nil }
            finished = true
            return buffer.isEmpty ? nil : buffer
        }
    }

    private nonisolated static func receiveFramedMessage(
        on connection: NWConnection,
        buffer: FramedReadBuffer = FramedReadBuffer(),
        completion: @escaping @Sendable (Data?) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                if let outcome = buffer.append(data) {
                    if outcome.complete {
                        completion(outcome.data)
                        return
                    }
                } else {
                    return
                }
            }
            if isComplete || error != nil {
                completion(buffer.flushOnEOF())
                return
            }
            Self.receiveFramedMessage(on: connection, buffer: buffer, completion: completion)
        }
    }

    /// Runs on Apple TV & iPhone: accepts Companion commands, 2-way `.syncExchange` bundles, and authenticated `.deviceSetup`.
    func startCompanionHost() {
        guard companionListener == nil else { return }
        guard let listener = try? NWListener(using: .tcp) else { return }
        listener.service = NWListener.Service(name: UIDevice.current.name, type: Self.companionServiceType)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            let completed = OnceFlag()
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                if completed.tryFire() {
                    connection.cancel()
                }
            }
            Self.receiveFramedMessage(on: connection) { [weak self] data in
                guard completed.tryFire() else {
                    connection.cancel()
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    if let data, let message = NearbySyncEnvelope.decode(from: data) {
                        switch message {
                        case .syncExchange(let sealed):
                            if let answer = self.syncExchangeHandler?(sealed),
                               let rawReply = NearbySyncEnvelope.encode(.syncExchange(answer.reply)),
                               let framed = OzSyncFrameCodec.encode(rawReply) {
                                self.recordSyncSuccess(peerName: answer.peerName, summary: "Synced with \(answer.peerName)")
                                connection.send(content: framed, isComplete: true, completion: .contentProcessed { _ in
                                    connection.cancel()
                                })
                            } else {
                                connection.cancel()
                            }
                            return

                        case .deviceSetup(let setupPayload):
                            let expected = self.activeSetupPairingCode?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let provided = setupPayload.pairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
                            let accepted = (expected != nil && !expected!.isEmpty && expected == provided)
                                && (self.deviceSetupHandler?(setupPayload) == true)
                            let replyStatus = CompanionNowPlayingState(
                                deviceName: UIDevice.current.name,
                                title: accepted ? "SETUP_OK" : "SETUP_REJECTED",
                                subtitle: accepted ? "Ready to review on Apple TV" : "Setup not accepted",
                                section: .live,
                                isPlaying: false,
                                isMuted: false,
                                positionSeconds: 0,
                                durationSeconds: 0,
                                artworkURLString: nil,
                                updatedAt: .now,
                                needsInitialSetup: !accepted,
                                syncAccountKey: accepted ? setupPayload.bundle.accountKey : nil
                            )
                            if let raw = NearbySyncEnvelope.encode(.companionStatus(replyStatus)),
                               let framed = OzSyncFrameCodec.encode(raw) {
                                connection.send(content: framed, isComplete: true, completion: .contentProcessed { _ in
                                    connection.cancel()
                                })
                            } else {
                                connection.cancel()
                            }
                            return

                        case .companionCommand(let cmd):
                            switch cmd.action {
                            case .playItem:
                                if let payload = cmd.payload {
                                    self.incomingHandoff = payload
                                }
                            case .queueNext:
                                if let payload = cmd.payload {
                                    self.remoteCompanionQueue.append(payload)
                                }
                            case .requestStatus:
                                break
                            default:
                                self.incomingCompanionCommand = cmd
                            }

                        case .handoff(let payload):
                            self.incomingHandoff = payload
                            connection.cancel()
                            return

                        case .credentials, .companionStatus:
                            break
                        }
                    }

                    var status = self.publishedNowPlaying ?? CompanionNowPlayingState(
                        deviceName: UIDevice.current.name,
                        title: "OzOTV Ready",
                        subtitle: "Tap to browse or send a title",
                        section: .live,
                        isPlaying: false,
                        isMuted: false,
                        positionSeconds: 0,
                        durationSeconds: 0,
                        artworkURLString: nil,
                        updatedAt: .now
                    )
                    status.needsInitialSetup = (self.activeSetupPairingCode != nil)
                    // Never expose syncAccountKey on unauthenticated status probes; matching devices already derive it locally.
                    status.syncAccountKey = nil
                    if let reply = NearbySyncEnvelope.encode(.companionStatus(status)) {
                        connection.send(content: reply, isComplete: true, completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    } else {
                        connection.cancel()
                    }
                }
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { @MainActor in
                switch state {
                case .ready:
                    self.isCompanionHostActive = true
                case .failed, .cancelled:
                    self.isCompanionHostActive = false
                    self.companionListener = nil
                default:
                    break
                }
            }
        }
        companionListener = listener
        listener.start(queue: .main)
    }

    private func recordSyncSuccess(peerName: String, summary: String) {
        let now = Date.now
        lastSyncedAt = now
        lastSyncedPeerName = peerName
        lastSyncSummary = summary
        UserDefaults.standard.set(now, forKey: "ozotv.lastDeviceSyncAt.v1")
        UserDefaults.standard.set(peerName, forKey: "ozotv.lastDeviceSyncPeer.v1")
    }

    /// 1-RTT bidirectional profile/taste/history/settings sync over framed zlib TCP with a discovered peer.
    func exchangeSyncBundle(_ localBundle: OzSyncBundle, credentials: ProviderCredentials, with peer: Peer) async -> OzSyncBundle? {
        guard let sealed = OzSyncSeal.seal(localBundle, for: credentials),
              let raw = NearbySyncEnvelope.encode(.syncExchange(sealed)),
              let framed = OzSyncFrameCodec.encode(raw) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(to: peer.endpoint, using: .tcp)
            let done = OnceFlag()
            let finish: @Sendable (OzSyncBundle?) -> Void = { bundle in
                guard done.tryFire() else { return }
                connection.cancel()
                continuation.resume(returning: bundle)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                finish(nil)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: framed, isComplete: true, completion: .contentProcessed { error in
                        if error != nil {
                            finish(nil)
                            return
                        }
                        Self.receiveFramedMessage(on: connection) { replyData in
                            if let replyData,
                               case let .syncExchange(sealedReply) = NearbySyncEnvelope.decode(from: replyData) {
                                finish(OzSyncSeal.open(sealedReply, for: credentials))
                            } else {
                                finish(nil)
                            }
                        }
                    })
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: .main)
        }
    }

    /// Sends Provider Credentials + full `OzSyncBundle` authenticated by the 4-digit pairing code shown on a fresh Apple TV.
    func sendDeviceSetup(_ payload: OzDeviceSetupPayload, to peer: Peer) async -> Bool {
        guard let raw = NearbySyncEnvelope.encode(.deviceSetup(payload)),
              let framed = OzSyncFrameCodec.encode(raw) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(to: peer.endpoint, using: .tcp)
            let done = OnceFlag()
            let finish: @Sendable (Bool) -> Void = { ok in
                guard done.tryFire() else { return }
                connection.cancel()
                continuation.resume(returning: ok)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                finish(false)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: framed, isComplete: true, completion: .contentProcessed { error in
                        if error != nil {
                            finish(false)
                            return
                        }
                        Self.receiveFramedMessage(on: connection) { replyData in
                            if let replyData,
                               case let .companionStatus(st) = NearbySyncEnvelope.decode(from: replyData) {
                                finish(st.title == "SETUP_OK")
                            } else {
                                finish(false)
                            }
                        }
                    })
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: .main)
        }
    }

    /// Runs full multi-layer sync: Layer 2 (iCloud KVS bundle merge when enabled) + Layer 1 (2-way LAN exchange with matching peers).
    func syncNow(
        credentials: ProviderCredentials,
        userStore: UserLibraryStore,
        store: IPTVStore,
        appSettings: AppSettings,
        onSettingsUpdated: @escaping @MainActor (AppSettings) -> Void
    ) async {
        guard credentials.isComplete, !isSyncing, userStore.holdsData(for: credentials) else { return }
        isSyncing = true
        defer { isSyncing = false }

        var mutableSettings = appSettings
        var workingBundle = userStore.exportSyncBundle(credentials: credentials, appSettings: mutableSettings)
        syncAccountKey = workingBundle.accountKey
        var anyLocalChange = false
        var syncedPeers: [String] = []

        // Layer 2: iCloud KVS bundle merge (works automatically everywhere when iCloud KVS entitlement is active)
        if ProviderCredentialsStore.isICloudSyncEnabled() {
            if let cloudBundle = OzCloudSyncAdapter.load() {
                let outcome = OzSyncMerger.merge(local: workingBundle, remote: cloudBundle)
                if outcome.didChangeLocal {
                    workingBundle = outcome.merged
                    userStore.applyMergedSyncBundle(workingBundle, currentSettings: &mutableSettings, iptvStore: store)
                    anyLocalChange = true
                    syncedPeers.append("iCloud")
                }
                if outcome.merged != cloudBundle {
                    _ = OzCloudSyncAdapter.save(outcome.merged)
                }
            } else {
                _ = OzCloudSyncAdapter.save(workingBundle)
            }
        }

        // Layer 1: 2-way LAN Wi-Fi exchange with all discovered OzOTV peers matching this provider account
        let expectedScopeKey = userStore.activeProviderScopeKey
        let peersSnapshot = companionTVPeers
        for peer in peersSnapshot {
            guard userStore.activeProviderScopeKey == expectedScopeKey else { return }
            // Skip peers explicitly waiting for initial setup or bound to a different provider account
            if let status = remotePeerStatus[peer.name] {
                if status.needsInitialSetup == true { continue }
                if let peerAcc = status.syncAccountKey, !peerAcc.isEmpty, peerAcc != workingBundle.accountKey {
                    continue
                }
            }
            if let remoteMerged = await exchangeSyncBundle(workingBundle, credentials: credentials, with: peer) {
                guard userStore.activeProviderScopeKey == expectedScopeKey else { return }
                let outcome = OzSyncMerger.merge(local: workingBundle, remote: remoteMerged)
                if outcome.didChangeLocal {
                    workingBundle = outcome.merged
                    userStore.applyMergedSyncBundle(workingBundle, currentSettings: &mutableSettings, iptvStore: store)
                    anyLocalChange = true
                }
                syncedPeers.append(peer.name)
            }
        }
        guard userStore.activeProviderScopeKey == expectedScopeKey else { return }

        // Push final merged bundle back to iCloud if LAN peers brought newer changes
        if anyLocalChange && ProviderCredentialsStore.isICloudSyncEnabled() {
            _ = OzCloudSyncAdapter.save(workingBundle)
        }

        if anyLocalChange {
            onSettingsUpdated(mutableSettings)
            let effective = userStore.effectiveSettingsForProfile(mutableSettings)
            userStore.refreshRecommendations(store: store, settings: effective)
        }

        if !syncedPeers.isEmpty {
            let names = syncedPeers.joined(separator: ", ")
            recordSyncSuccess(peerName: names, summary: "Synced with \(names)")
        } else if peersSnapshot.isEmpty {
            lastSyncSummary = ProviderCredentialsStore.isICloudSyncEnabled()
                ? "Saved to iCloud · No nearby devices awake"
                : "No nearby devices awake on Wi-Fi"
        } else {
            lastSyncSummary = "No nearby device with the same provider answered. Update OzOTV on all your devices."
        }
    }

    func syncIfDue(
        credentials: ProviderCredentials,
        userStore: UserLibraryStore,
        store: IPTVStore,
        appSettings: AppSettings,
        maxCooldownSeconds: TimeInterval? = nil,
        onSettingsUpdated: @escaping @MainActor (AppSettings) -> Void
    ) async {
        guard credentials.isComplete else { return }
        let interval = appSettings.deviceSyncIntervalMinutes
        guard interval >= 0 else { return } // -1 = manual only
        let effectiveCooldown = maxCooldownSeconds.map { min(Double(interval * 60), $0) } ?? Double(interval * 60)
        if effectiveCooldown > 0, let last = lastSyncedAt, Date.now.timeIntervalSince(last) < effectiveCooldown {
            return
        }
        await syncNow(
            credentials: credentials,
            userStore: userStore,
            store: store,
            appSettings: appSettings,
            onSettingsUpdated: onSettingsUpdated
        )
    }

    func scheduleDebouncedSync(
        credentials: ProviderCredentials,
        userStore: UserLibraryStore,
        store: IPTVStore,
        appSettingsProvider: @escaping @MainActor () -> AppSettings,
        onSettingsUpdated: @escaping @MainActor (AppSettings) -> Void
    ) {
        guard credentials.isComplete else { return }
        let settings = appSettingsProvider()
        guard settings.deviceSyncIntervalMinutes >= 0 else { return }
        debouncedSyncTask?.cancel()
        debouncedSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            await self.syncNow(
                credentials: credentials,
                userStore: userStore,
                store: store,
                appSettings: appSettingsProvider(),
                onSettingsUpdated: onSettingsUpdated
            )
        }
    }

    func stopCompanionHost() {
        companionListener?.cancel()
        companionListener = nil
        isCompanionHostActive = false
    }

    /// Runs on iPhone/iPad: discovers nearby Apple TVs running OzOTV 2.0 for live Second-Screen remote control.
    func startCompanionBrowsing() {
        stopCompanionBrowsing()
        let localName = UIDevice.current.name
        let browser = NWBrowser(for: .bonjour(type: Self.companionServiceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let peers = results.compactMap { result -> Peer? in
                guard case let .service(name, _, _, _) = result.endpoint, name != localName else { return nil }
                return Peer(name: name, endpoint: result.endpoint)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            Task { @MainActor in
                self.companionTVPeers = peers
                for peer in peers {
                    self.refreshCompanionStatus(for: peer)
                }
            }
        }
        self.companionBrowser = browser
        browser.start(queue: .main)
    }

    func stopCompanionBrowsing() {
        companionBrowser?.cancel()
        companionBrowser = nil
        companionTVPeers = []
    }

    func refreshCompanionStatus(for peer: Peer) {
        let cmd = CompanionCommand(action: .requestStatus, seconds: nil, payload: nil, senderName: UIDevice.current.name)
        sendCompanionCommand(cmd, to: peer, completion: nil)
    }

    private nonisolated final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        nonisolated init() {}
        nonisolated func tryFire() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !fired else { return false }
            fired = true
            return true
        }
    }

    func sendCompanionCommand(
        _ command: CompanionCommand,
        to peer: Peer,
        completion: (@MainActor (CompanionNowPlayingState?) -> Void)? = nil
    ) {
        guard let data = NearbySyncEnvelope.encode(.companionCommand(command)) else {
            completion?(nil)
            return
        }
        let connection = NWConnection(to: peer.endpoint, using: .tcp)
        let done = OnceFlag()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                connection.send(content: data, isComplete: true, completion: .contentProcessed { error in
                    if error != nil {
                        guard done.tryFire() else { return }
                        connection.cancel()
                        Task { @MainActor in completion?(nil) }
                        return
                    }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { replyData, _, _, _ in
                        guard done.tryFire() else { return }
                        let parsed: CompanionNowPlayingState? = {
                            if let replyData, case let .companionStatus(st) = NearbySyncEnvelope.decode(from: replyData) {
                                return st
                            }
                            return nil
                        }()
                        connection.cancel()
                        Task { @MainActor [weak self] in
                            if let parsed {
                                self?.remotePeerStatus[peer.name] = parsed
                            }
                            completion?(parsed)
                        }
                    }
                })
            case .failed:
                guard done.tryFire() else { return }
                connection.cancel()
                Task { @MainActor in completion?(nil) }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    func startSharing(credentials: ProviderCredentials) {
        stopSharing()
        guard credentials.isComplete else { return }
        guard let listener = try? NWListener(using: .tcp) else {
            statusMessage = "Could not start local Wi-Fi sharing."
            return
        }
        listener.service = NWListener.Service(name: UIDevice.current.name, type: Self.serviceType)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            // Only accept incoming playback handoffs on the legacy sync service; never push plaintext provider credentials unauthenticated.
            let closed = OnceFlag()
            let closeOnce: @Sendable () -> Void = {
                guard closed.tryFire() else { return }
                connection.cancel()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                closeOnce()
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, _ in
                if let data, case let .handoff(handoff) = NearbySyncEnvelope.decode(from: data) {
                    Task { @MainActor [weak self] in
                        self?.incomingHandoff = handoff
                    }
                    closeOnce()
                } else if isComplete {
                    closeOnce()
                }
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor [weak self, weak listener] in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.isSharing = true
                    self.statusMessage = "Sharing on Wi-Fi as \"\(UIDevice.current.name)\" — open OzOTV on your other Apple TV to import."
                case .failed:
                    self.stopSharing()
                    self.statusMessage = "Local Wi-Fi sharing stopped."
                default:
                    break
                }
            }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    func stopSharing() {
        if listener != nil || isSharing { statusMessage = nil }
        listener?.cancel()
        listener = nil
        isSharing = false
    }

    /// Advertises this device on local Wi-Fi to receive "Send to Apple TV" playback handoffs.
    func startHandoffReceiver() {
        guard handoffListener == nil else { return }
        guard let listener = try? NWListener(using: .tcp) else { return }
        listener.service = NWListener.Service(name: UIDevice.current.name, type: Self.serviceType)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, _, _ in
                if let data, case let .handoff(payload) = NearbySyncEnvelope.decode(from: data) {
                    Task { @MainActor [weak self] in
                        self?.incomingHandoff = payload
                    }
                }
                connection.cancel()
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { @MainActor in
                switch state {
                case .ready: self.isListeningForHandoff = true
                case .failed, .cancelled:
                    self.isListeningForHandoff = false
                    self.handoffListener = nil
                default: break
                }
            }
        }
        handoffListener = listener
        listener.start(queue: .main)
    }

    func stopHandoffReceiver() {
        handoffListener?.cancel()
        handoffListener = nil
        isListeningForHandoff = false
    }

    func sendHandoff(_ payload: HandoffPlaybackPayload, to peer: Peer, completion: @escaping @MainActor (Bool) -> Void) {
        guard let data = NearbySyncEnvelope.encode(.handoff(payload)) else {
            completion(false)
            return
        }
        statusMessage = "Sending to \(peer.name)…"
        let connection = NWConnection(to: peer.endpoint, using: .tcp)
        let done = OnceFlag()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                // Drain any peer response bytes so closing does not emit TCP RST before peer finishes reading our Handoff
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                    connection.cancel()
                }
                connection.send(content: data, isComplete: true, completion: .contentProcessed { error in
                    guard done.tryFire() else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        connection.cancel()
                    }
                    Task { @MainActor [weak self] in
                        if error == nil {
                            self?.statusMessage = "Sent to \(peer.name)."
                            completion(true)
                        } else {
                            self?.statusMessage = "Could not send to \(peer.name)."
                            completion(false)
                        }
                    }
                })
            case .failed:
                guard done.tryFire() else { return }
                connection.cancel()
                Task { @MainActor [weak self] in
                    self?.statusMessage = "Connection to \(peer.name) failed."
                    completion(false)
                }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    func startBrowsing() {
        stopBrowsing()
        let localName = UIDevice.current.name
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let peers = results.compactMap { result -> Peer? in
                guard case let .service(name, _, _, _) = result.endpoint, name != localName else { return nil }
                return Peer(name: name, endpoint: result.endpoint)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            Task { @MainActor in
                self.discoveredPeers = peers
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stopBrowsing() {
        cancelCredentialImport()
        browser?.cancel()
        browser = nil
        discoveredPeers = []
    }

    private func cancelCredentialImport() {
        importTimeout?.cancel()
        importTimeout = nil
        let connection = importConnection
        importConnection = nil
        if connection != nil { statusMessage = nil }
        connection?.cancel()
    }

    func importCredentials(from peer: Peer, completion: @escaping @MainActor (ProviderCredentials?) -> Void) {
        cancelCredentialImport()
        statusMessage = "Importing from \(peer.name)…"
        let connection = NWConnection(to: peer.endpoint, using: .tcp)
        importConnection = connection
        let finish: @MainActor (ProviderCredentials?, String) -> Void = { [weak self, weak connection] credentials, status in
            guard let self, let connection, self.importConnection === connection else { return }
            self.cancelCredentialImport()
            self.statusMessage = status
            completion(credentials)
        }
        importTimeout = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            finish(nil, "No response from \(peer.name).")
        }
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .ready:
                connection?.receiveMessage { data, _, _, _ in
                    let decoded: ProviderCredentials? = {
                        if let data, case let .credentials(creds) = NearbySyncEnvelope.decode(from: data) {
                            return creds.normalized
                        }
                        return nil
                    }()
                    Task { @MainActor [decoded] in
                        let valid = decoded.flatMap { $0.isComplete ? $0 : nil }
                        finish(valid, valid == nil ? "Could not read credentials from \(peer.name)." : "Imported from \(peer.name).")
                    }
                }
            case .failed:
                Task { @MainActor in
                    finish(nil, "Connection to \(peer.name) failed.")
                }
            default:
                break
            }
        }
        connection.start(queue: .main)
    }
}

@MainActor
@Observable
final class NetworkConstrainedMonitor {
    private(set) var isExpensive = false
    private(set) var isConstrained = false
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            let constrained = path.isConstrained
            Task { @MainActor [weak self] in
                self?.isExpensive = expensive
                self?.isConstrained = constrained
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.sakromera.ozotv.netmonitor", qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    func isLowDataActive(setting: String) -> Bool {
        switch setting {
        case "on":
            return true
        case "cellular":
            return isExpensive || isConstrained
        default:
            return false
        }
    }
}

// MARK: - Offline Media Download Manager (iPhone/iPad persistent + Apple TV cache)

private final class DownloadSessionBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let storageDirectory: URL
    var onProgress: (@Sendable (_ entryID: String, _ written: Int64, _ expected: Int64, _ bytesPerSec: Double) -> Void)?
    var onFinished: (@Sendable (_ entryID: String, _ fileName: String, _ fileSize: Int64) -> Void)?
    var onFailed: (@Sendable (_ entryID: String, _ message: String) -> Void)?

    private var lastReportTime: CFAbsoluteTime = 0
    private var lastReportedBytes: Int64 = 0
    private var lastReportedEntryID: String = ""

    init(storageDirectory: URL) {
        self.storageDirectory = storageDirectory
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let desc = downloadTask.taskDescription,
              let sep = desc.firstIndex(of: "|") else { return }
        let entryID = String(desc[..<sep])
        let now = CFAbsoluteTimeGetCurrent()
        let isComplete = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
        let entryChanged = entryID != lastReportedEntryID
        // Throttle right on the network delegate queue so high-speed downloads never flood @MainActor
        if !isComplete && !entryChanged && (now - lastReportTime) < 0.25 {
            return
        }
        let dt = entryChanged ? 0 : max(0.05, now - lastReportTime)
        let deltaBytes = entryChanged ? 0 : max(0, totalBytesWritten - lastReportedBytes)
        let speed = dt > 0 ? Double(deltaBytes) / dt : 0
        lastReportTime = now
        lastReportedBytes = totalBytesWritten
        lastReportedEntryID = entryID
        onProgress?(entryID, totalBytesWritten, totalBytesExpectedToWrite, speed)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let desc = downloadTask.taskDescription,
              let sep = desc.firstIndex(of: "|") else { return }
        let entryID = String(desc[..<sep])
        let fileName = String(desc[desc.index(after: sep)...])
        let destination = storageDirectory.appendingPathComponent(fileName)

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            onFailed?(entryID, "Server returned HTTP \(http.statusCode).")
            return
        }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableDest = destination
            try? mutableDest.setResourceValues(values)
            let attrs = try fm.attributesOfItem(atPath: destination.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            onFinished?(entryID, fileName, size)
        } catch {
            onFailed?(entryID, error.localizedDescription)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        guard let error else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        guard let desc = task.taskDescription,
              let sep = desc.firstIndex(of: "|") else { return }
        let entryID = String(desc[..<sep])
        onFailed?(entryID, error.localizedDescription)
    }
}

@MainActor
@Observable
final class DownloadManager {
    struct ActiveDownload: Identifiable, Equatable {
        enum State: Equatable {
            case queued
            case downloading
            case paused
            case failed(String)
        }

        let id: String
        let section: LibrarySection
        let item: StreamItem
        let parentSeries: StreamItem?
        let seasonNumber: String?
        let sourceURL: URL
        let targetFileName: String
        var progress: Double = 0
        var bytesWritten: Int64 = 0
        var totalBytes: Int64 = 0
        var bytesPerSecond: Double = 0
        var resumeData: Data?
        var state: State = .queued

        var displayTitle: String {
            if section == .series, let parent = parentSeries {
                let ep = item.episodeTitle()
                return ep.localizedStandardContains(parent.name) ? ep : "\(parent.name) · \(ep)"
            }
            return item.name
        }

        var formattedTransferStats: String {
            let writtenStr = ByteCountFormatter.string(fromByteCount: max(0, bytesWritten), countStyle: .file)
            var parts: [String] = []
            if totalBytes > 0 {
                let totalStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                parts.append("\(writtenStr) / \(totalStr)")
            } else if bytesWritten > 0 {
                parts.append(writtenStr)
            }
            if bytesPerSecond >= 1024, state == .downloading {
                let speedStr = ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file)
                parts.append("\(speedStr)/s")
            }
            return parts.joined(separator: " · ")
        }
    }

    var downloads: [DownloadedMediaItem] = []
    var activeJobs: [ActiveDownload] = []
    var statusNotice: String?
    var lastCompletedTitle: String?
    var allowsCellularDownloads: Bool = false
    var activeProviderScopeKey: String = ProviderScopeStorage.activeScopeKey()

    @ObservationIgnored private let storageDirectory: URL
    @ObservationIgnored private let manifestURL: URL
    @ObservationIgnored private let bridge: DownloadSessionBridge
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var runningTask: URLSessionDownloadTask?
    @ObservationIgnored private var runningJobID: String?
    @ObservationIgnored private var completedBannerTask: Task<Void, Never>?

    var primaryActiveJob: ActiveDownload? {
        activeJobs.first(where: { $0.state == .downloading })
            ?? activeJobs.first(where: { $0.state == .queued })
            ?? activeJobs.first(where: { $0.state == .paused })
    }

    var totalStorageBytes: Int64 {
        downloads.reduce(0) { $0 + max(0, $1.fileSizeBytes) }
    }

    var formattedTotalStorage: String {
        ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
    }

    var hasAnyItems: Bool {
        !downloads.isEmpty || !activeJobs.isEmpty
    }

    var activeDownloadCount: Int {
        activeJobs.filter {
            switch $0.state {
            case .queued, .downloading: return true
            case .paused, .failed: return false
            }
        }.count
    }

    init() {
        let fm = FileManager.default
        #if os(tvOS)
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        #else
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        #endif
        let dir = base.appendingPathComponent("OzOTVDownloads", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var dirCopy = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dirCopy.setResourceValues(values)

        self.storageDirectory = dir
        self.manifestURL = dir.appendingPathComponent("downloads-v1.json")
        self.bridge = DownloadSessionBridge(storageDirectory: dir)

        #if os(tvOS)
        let config = URLSessionConfiguration.default
        #else
        let config = URLSessionConfiguration.background(withIdentifier: "com.sakromera.ozotv.downloads.v1")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        #endif
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)

        bridge.onProgress = { [weak self] entryID, written, expected, speed in
            Task { @MainActor [weak self] in
                self?.handleProgress(entryID: entryID, written: written, expected: expected, speed: speed)
            }
        }
        bridge.onFinished = { [weak self] entryID, fileName, fileSize in
            Task { @MainActor [weak self] in
                self?.handleFinished(entryID: entryID, fileName: fileName, fileSize: fileSize)
            }
        }
        bridge.onFailed = { [weak self] entryID, message in
            Task { @MainActor [weak self] in
                self?.handleFailed(entryID: entryID, message: message)
            }
        }

        loadManifest()
    }

    func isDownloaded(section: LibrarySection, itemID: String) -> Bool {
        localMediaURL(section: section, itemID: itemID) != nil
    }

    func downloadedItem(section: LibrarySection, itemID: String) -> DownloadedMediaItem? {
        if itemID.hasPrefix("offline-") {
            return downloads.first { $0.item.id == itemID }
        }
        let id = DownloadedMediaItem.entryID(section: section, itemID: itemID)
        return downloads.first { entry in
            guard entry.id == id, !entry.isDetachedOffline else { return false }
            if let owner = entry.providerScopeKey, !owner.isEmpty, !activeProviderScopeKey.isEmpty {
                return owner == activeProviderScopeKey
            }
            return true
        }
    }

    func localMediaURL(for entry: DownloadedMediaItem) -> URL? {
        let fileURL = storageDirectory.appendingPathComponent(entry.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return fileURL
    }

    func localMediaURL(section: LibrarySection, itemID: String) -> URL? {
        guard let entry = downloadedItem(section: section, itemID: itemID) else { return nil }
        return localMediaURL(for: entry)
    }

    func localArtworkURL(for entry: DownloadedMediaItem) -> URL? {
        guard let name = entry.artworkFileName else { return nil }
        let fileURL = storageDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    func activeJob(section: LibrarySection, itemID: String) -> ActiveDownload? {
        let id = DownloadedMediaItem.entryID(section: section, itemID: itemID)
        return activeJobs.first { $0.id == id }
    }

    @discardableResult
    func enqueueDownload(
        section: LibrarySection,
        item: StreamItem,
        parentSeries: StreamItem? = nil,
        seasonNumber: String? = nil,
        url: URL?
    ) -> Bool {
        guard section == .movies || section == .series else { return false }
        guard let url, DownloadFilePolicy.isDownloadableURL(url) else {
            statusNotice = "This stream format cannot be downloaded offline."
            return false
        }
        let id = DownloadedMediaItem.entryID(section: section, itemID: item.id)
        if isDownloaded(section: section, itemID: item.id) { return true }
        if let idx = activeJobs.firstIndex(where: { $0.id == id }) {
            if case .failed = activeJobs[idx].state {
                activeJobs[idx].state = .queued
                activeJobs[idx].progress = 0
                startNextIfIdle()
            }
            return true
        }

        let ext = DownloadFilePolicy.preferredExtension(for: url, containerExtension: item.containerExtension)
        let baseFileName = DownloadFilePolicy.safeFileName(entryID: id, extension: ext)
        // Avoid colliding with a detached offline file from a previous provider that shared the same numeric item ID
        let fileName: String = downloads.contains(where: { $0.fileName == baseFileName })
            ? DownloadFilePolicy.safeFileName(entryID: "\(id)-\(UUID().uuidString.prefix(8))", extension: ext)
            : baseFileName
        let job = ActiveDownload(
            id: id,
            section: section,
            item: item,
            parentSeries: parentSeries,
            seasonNumber: seasonNumber,
            sourceURL: url,
            targetFileName: fileName
        )
        activeJobs.append(job)
        statusNotice = nil
        startNextIfIdle()
        return true
    }

    func cancelDownload(id: String) {
        if runningJobID == id {
            runningTask?.cancel()
            runningTask = nil
            runningJobID = nil
        }
        activeJobs.removeAll { $0.id == id }
        startNextIfIdle()
    }

    /// Cancels all queued, active, paused, or failed download jobs holding old provider URLs.
    @discardableResult
    func cancelAllActiveJobs() -> Int {
        let count = activeJobs.count
        runningTask?.cancel()
        runningTask = nil
        runningJobID = nil
        activeJobs.removeAll()
        return count
    }

    /// Keeps completed local offline files intact while stripping old provider URLs, panel IDs, and remote artwork links.
    /// Guarantees every detached entry has a unique `"offline-..."` ID so it can never collide with a new provider's download.
    @discardableResult
    func stripProviderLinksFromCompletedDownloads() -> Int {
        guard !downloads.isEmpty else { return 0 }
        var seenIDs: Set<String> = []
        downloads = downloads.map { entry in
            var stripped = entry.strippingProviderLinks()
            if !seenIDs.insert(stripped.id).inserted {
                let uniqueID = "\(stripped.id)-\(UUID().uuidString.prefix(8))"
                stripped.id = uniqueID
                stripped.item = StreamItem(
                    id: uniqueID,
                    name: stripped.item.name,
                    containerExtension: stripped.item.containerExtension,
                    episodeNumber: stripped.item.episodeNumber,
                    rating: stripped.item.rating,
                    addedTimestamp: stripped.item.addedTimestamp,
                    releaseYear: stripped.item.releaseYear,
                    genreText: stripped.item.genreText,
                    country: stripped.item.country
                )
                seenIDs.insert(uniqueID)
            }
            return stripped
        }
        saveManifest()
        return downloads.count
    }

    func pauseDownload(id: String) {
        guard let idx = activeJobs.firstIndex(where: { $0.id == id }) else { return }
        if runningJobID == id, let task = runningTask {
            runningTask = nil
            runningJobID = nil
            activeJobs[idx].state = .paused
            activeJobs[idx].bytesPerSecond = 0
            task.cancel { [weak self] resumeData in
                Task { @MainActor [weak self] in
                    guard let self, let currentIdx = self.activeJobs.firstIndex(where: { $0.id == id }) else { return }
                    self.activeJobs[currentIdx].resumeData = resumeData
                }
            }
            startNextIfIdle()
        } else if activeJobs[idx].state == .queued {
            activeJobs[idx].state = .paused
            activeJobs[idx].bytesPerSecond = 0
        }
    }

    func resumeDownload(id: String) {
        guard let idx = activeJobs.firstIndex(where: { $0.id == id }) else { return }
        activeJobs[idx].state = .queued
        startNextIfIdle()
    }

    func retryDownload(id: String) {
        guard let idx = activeJobs.firstIndex(where: { $0.id == id }) else { return }
        activeJobs[idx].state = .queued
        activeJobs[idx].progress = 0
        activeJobs[idx].bytesWritten = 0
        activeJobs[idx].bytesPerSecond = 0
        activeJobs[idx].resumeData = nil
        startNextIfIdle()
    }

    func deleteDownload(id: String) {
        if let entry = downloads.first(where: { $0.id == id }) {
            let fm = FileManager.default
            try? fm.removeItem(at: storageDirectory.appendingPathComponent(entry.fileName))
            if let art = entry.artworkFileName {
                try? fm.removeItem(at: storageDirectory.appendingPathComponent(art))
            }
        }
        downloads.removeAll { $0.id == id }
        saveManifest()
    }

    func deleteAllDownloads() {
        runningTask?.cancel()
        runningTask = nil
        runningJobID = nil
        activeJobs.removeAll()
        let fm = FileManager.default
        for entry in downloads {
            try? fm.removeItem(at: storageDirectory.appendingPathComponent(entry.fileName))
            if let art = entry.artworkFileName {
                try? fm.removeItem(at: storageDirectory.appendingPathComponent(art))
            }
        }
        downloads.removeAll()
        saveManifest()
    }

    func adoptProviderScope(for credentials: ProviderCredentials) {
        let scope = ProviderScopeKey.make(from: credentials)
        activeProviderScopeKey = scope
        guard !scope.isEmpty, let legacy = ProviderScopeKey.defaultPortAlias(from: credentials)?.scopeKey else { return }
        var changed = false
        for index in downloads.indices where downloads[index].providerScopeKey == legacy {
            downloads[index].providerScopeKey = scope
            changed = true
        }
        if changed { saveManifest() }
    }

    func refreshManifest() {
        loadManifest()
    }

    private func startNextIfIdle() {
        guard runningTask == nil else { return }
        guard let nextIdx = activeJobs.firstIndex(where: { $0.state == .queued }) else { return }
        activeJobs[nextIdx].state = .downloading
        let job = activeJobs[nextIdx]
        let task: URLSessionDownloadTask
        if let resumeData = job.resumeData {
            activeJobs[nextIdx].resumeData = nil
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            var request = URLRequest(url: job.sourceURL)
            request.setValue("VLC/4.0.0 LibVLC/4.0.0", forHTTPHeaderField: "User-Agent")
            #if !os(tvOS)
            request.allowsCellularAccess = allowsCellularDownloads
            request.allowsExpensiveNetworkAccess = allowsCellularDownloads
            #endif
            task = session.downloadTask(with: request)
        }
        task.taskDescription = "\(job.id)|\(job.targetFileName)"
        runningTask = task
        runningJobID = job.id
        task.resume()
    }

    func setAllowsCellular(_ allowed: Bool) {
        let changed = allowsCellularDownloads != allowed
        allowsCellularDownloads = allowed
        guard changed, let activeID = runningJobID,
              let idx = activeJobs.firstIndex(where: { $0.id == activeID }) else { return }
        // Restart the in-flight task with updated cellular access policy so toggling takes effect immediately
        runningTask?.cancel()
        runningTask = nil
        runningJobID = nil
        activeJobs[idx].resumeData = nil
        activeJobs[idx].state = .queued
        startNextIfIdle()
    }

    private func handleProgress(entryID: String, written: Int64, expected: Int64, speed: Double) {
        guard let idx = activeJobs.firstIndex(where: { $0.id == entryID }) else { return }
        activeJobs[idx].bytesWritten = written
        activeJobs[idx].totalBytes = max(0, expected)
        activeJobs[idx].bytesPerSecond = speed
        if expected > 0 {
            activeJobs[idx].progress = min(max(Double(written) / Double(expected), 0), 1)
        }
    }

    private func handleFinished(entryID: String, fileName: String, fileSize: Int64) {
        if runningJobID == entryID {
            runningTask = nil
            runningJobID = nil
        }
        guard let jobIdx = activeJobs.firstIndex(where: { $0.id == entryID }) else {
            startNextIfIdle()
            return
        }
        let job = activeJobs.remove(at: jobIdx)
        let entry = DownloadedMediaItem(
            id: entryID,
            section: job.section,
            item: job.item,
            parentSeries: job.parentSeries,
            seasonNumber: job.seasonNumber,
            fileName: fileName,
            artworkFileName: nil,
            fileSizeBytes: fileSize,
            downloadedAt: .now,
            providerScopeKey: activeProviderScopeKey.isEmpty ? nil : activeProviderScopeKey,
            isDetachedOffline: false
        )
        downloads.removeAll { $0.id == entryID && !$0.isDetachedOffline }
        downloads.insert(entry, at: 0)
        saveManifest()
        cacheArtworkIfAvailable(for: entry)
        lastCompletedTitle = entry.displayTitle
        completedBannerTask?.cancel()
        completedBannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.lastCompletedTitle = nil
        }
        startNextIfIdle()
    }

    private func handleFailed(entryID: String, message: String) {
        if runningJobID == entryID {
            runningTask = nil
            runningJobID = nil
        }
        if let idx = activeJobs.firstIndex(where: { $0.id == entryID }) {
            activeJobs[idx].state = .failed(message)
        }
        startNextIfIdle()
    }

    private func cacheArtworkIfAvailable(for entry: DownloadedMediaItem) {
        guard let artURL = entry.item.artwork ?? entry.parentSeries?.artwork else { return }
        let targetFileName = entry.fileName
        let dir = storageDirectory
        // Derive artwork filename from the already-unique media filename so colliding IDs across providers never share artwork files
        let artFileName = DownloadFilePolicy.safeFileName(entryID: "art-\(targetFileName)", extension: "img")
        Task { [weak self] in
            var req = URLRequest(url: artURL)
            req.timeoutInterval = 10
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return }
            let dest = dir.appendingPathComponent(artFileName)
            try? data.write(to: dest, options: .atomic)
            guard let self, let idx = self.downloads.firstIndex(where: { $0.fileName == targetFileName }) else { return }
            self.downloads[idx].artworkFileName = artFileName
            self.saveManifest()
        }
    }

    private func loadManifest() {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([DownloadedMediaItem].self, from: data) else {
            downloads = []
            return
        }
        // Automatically prune files cleared by tvOS cache eviction or manual removal
        let valid = decoded.filter { fm.fileExists(atPath: storageDirectory.appendingPathComponent($0.fileName).path) }
        downloads = valid
        if valid.count != decoded.count {
            saveManifest()
        }
    }

    private func saveManifest() {
        guard let data = try? JSONEncoder().encode(downloads) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }
}

