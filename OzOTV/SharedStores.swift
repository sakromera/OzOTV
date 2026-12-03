import SwiftUI
import UIKit
import Observation
import Network
#if os(tvOS)
import TVServices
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
    private var loadedAccountKey: String?
    private var epgCache: [String: (fetchedAt: Date, programs: [EPGProgram])] = [:]
    private(set) var mediaInfoCache: [String: MediaInfoDetails] = [:]
    private var liveLogoIndex: [String: String] = [:]
    private var liveLogoLoadTask: Task<Void, Never>?

    func clearLibrary() {
        items = [:]
        categories = [:]
        categoryPreviews = [:]
        lastLibrarySyncDate = nil
        loadedAccountKey = nil
        isDemoMode = false
        hasError = false
        message = nil
        LibraryCacheStore.clear()
    }

    func loadDemoCatalog() {
        isLoading = false
        hasError = false
        isDemoMode = true
        loadedAccountKey = nil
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

    func connect(
        server: String,
        username: String,
        password: String,
        forceRefresh: Bool = false,
        refreshIntervalHours: Int = 24,
        lowDataActive: Bool = false
    ) async {
        isDemoMode = false
        guard let base = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            hasError = true
            message = "Enter a valid server URL."
            return
        }
        let accountKey = LibraryCacheStore.accountKey(server: server, username: username)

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
                let loadedCache: (
                    snapshot: CachedLibrarySnapshot,
                    items: [LibrarySection: [StreamItem]],
                    categories: [LibrarySection: [ProviderCategory]],
                    previews: [LibrarySection: [String: CategoryPreviewSummary]]
                )? = await Task.detached(priority: .userInitiated) {
                    guard let snapshot = LibraryCacheStore.load(forAccountKey: accountKey) else { return nil }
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
                        return
                    }
                }
            }
        }

        isLoading = true
        hasError = false
        message = nil
        defer { isLoading = false }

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
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                return
            }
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
        let categoryNameMap = Dictionary(
            uniqueKeysWithValues: (categories[.live] ?? []).map { ($0.id, $0.name) }
        )
        Task { [weak self] in
            let (enriched, previews) = await Task.detached(priority: .utility) {
                let enriched: [StreamItem] = liveItems.map { item in
                    var updated = item
                    if let matched = ChannelLogoCatalog.lookup(name: item.name, in: index) {
                        updated.artwork = matched
                    }
                    return updated
                }
                let previews = CategoryPreviewBuilder.build(
                    from: enriched,
                    categoryNames: categoryNameMap,
                    logoIndex: index
                )
                return (enriched, previews)
            }.value
            guard let self else { return }
            self.items[.live] = enriched
            self.categoryPreviews[.live] = previews
        }
    }

    private func fetch(base: URL, username: String, password: String, action: String) async throws -> [StreamItem] {
        let data = try await fetchData(base: base, username: username, password: password, action: action)
        return try JSONDecoder().decode([StreamItem].self, from: data)
    }

    private func fetchCategories(base: URL, username: String, password: String, action: String) async throws -> [ProviderCategory] {
        let data = try await fetchData(base: base, username: username, password: password, action: action)
        return try JSONDecoder().decode([ProviderCategory].self, from: data)
    }

    private func fetchData(
        base: URL,
        username: String,
        password: String,
        action: String,
        additionalQueryItems: [URLQueryItem] = []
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
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    func fetchSeriesDetails(seriesID: String, server: String, username: String, password: String) async throws -> SeriesDetails {
        if isDemoMode, let demo = DemoCatalog.seriesDetails(for: seriesID) {
            return demo
        }
        guard let base = URL(string: server) else { throw URLError(.badURL) }
        let data = try await fetchData(
            base: base,
            username: username,
            password: password,
            action: "get_series_info",
            additionalQueryItems: [URLQueryItem(name: "series_id", value: seriesID)]
        )
        return try JSONDecoder().decode(SeriesDetails.self, from: data)
    }

    func fetchShortEPG(streamID: String, server: String, username: String, password: String) async -> [EPGProgram] {
        if let cached = epgCache[streamID], Date.now.timeIntervalSince(cached.fetchedAt) < 180 {
            return cached.programs
        }
        guard let base = URL(string: server) else { return [] }
        guard let data = try? await fetchData(
            base: base,
            username: username,
            password: password,
            action: "get_short_epg",
            additionalQueryItems: [
                URLQueryItem(name: "stream_id", value: streamID),
                URLQueryItem(name: "limit", value: "4")
            ]
        ) else {
            return epgCache[streamID]?.programs ?? []
        }
        let programs = EPGParser.decodeShortEPG(from: data)
        epgCache[streamID] = (.now, programs)
        return programs
    }

    func fetchMediaInfo(
        item: StreamItem,
        section: LibrarySection,
        seriesDetails: SeriesDetails?,
        server: String,
        username: String,
        password: String
    ) async -> MediaInfoDetails {
        let cacheKey = "\(section.id)-\(item.id)"
        if let cached = mediaInfoCache[cacheKey] {
            return cached
        }
        if isDemoMode {
            if let demoMovie = DemoCatalog.movieDetails(for: item.id) {
                mediaInfoCache[cacheKey] = demoMovie
                return demoMovie
            }
            if section == .series, let meta = (seriesDetails ?? DemoCatalog.seriesDetails(for: item.id))?.info {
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
            if let existingMeta = seriesDetails?.info {
                merged = MediaInfoDetails.fromSeriesMetadata(existingMeta, fallbackTitle: item.name, fallbackArtwork: item.artwork)
            } else if let fetched = try? await fetchSeriesDetails(
                seriesID: item.streamID ?? item.id,
                server: server,
                username: username,
                password: password
            ) {
                merged = MediaInfoDetails.fromSeriesMetadata(fetched.info, fallbackTitle: item.name, fallbackArtwork: item.artwork)
            }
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
        let query = MediaInfoParser.cleanTitleForLookup(merged.title)
        if !query.isEmpty {
            if merged.imdbID == nil || merged.cast == nil || merged.releaseYear == nil {
                if let imdbInfo = await fetchIMDbSuggestion(query: query) {
                    merged = MediaInfoParser.merge(primary: merged, fallback: imdbInfo)
                }
            }
            if section == .movies || section == .series {
                let mediaType = section == .series ? "show" : "movie"
                if let richInfo = await fetchScreenwiseDetails(
                    query: query,
                    mediaType: mediaType,
                    preferredIMDbID: merged.imdbID
                ) {
                    // Prefer IMDb rating/votes & Parents Guide while keeping provider cast/duration
                    merged = MediaInfoParser.merge(primary: merged, fallback: richInfo)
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
            if merged.plot == nil {
                if let wikiInfo = await fetchWikipediaSummary(query: query) {
                    merged = MediaInfoParser.merge(primary: merged, fallback: wikiInfo)
                }
            }
        }

        mediaInfoCache[cacheKey] = merged
        return merged
    }

    private func fetchScreenwiseDetails(
        query: String,
        mediaType: String,
        preferredIMDbID: String?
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
                preferredType: mediaType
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

    private func fetchIMDbSuggestion(query: String) async -> MediaInfoDetails? {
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
        return MediaInfoParser.decodeIMDbSuggestion(from: data, fallbackTitle: query)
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

}

@MainActor
@Observable
final class UserLibraryStore {
    private static let historyKey = "ozotv.watchHistory.v1"
    private static let historyClearedAtKey = "ozotv.watchHistoryClearedAt.v1"
    private static let favouritesKey = "ozotv.favourites.v1"
    private static let favouritesUpdatedAtKey = "ozotv.favouritesUpdatedAt.v1"
    private static let watchLaterKey = "ozotv.watchLater.v1"
    private static let watchLaterUpdatedAtKey = "ozotv.watchLaterUpdatedAt.v1"
    private static let lastPlayedKey = "ozotv.lastPlayed.v1"
    private static let hiddenCategoriesKey = "ozotv.hiddenCategories.v1"
    private static let hiddenCategoriesUpdatedAtKey = "ozotv.hiddenCategoriesUpdatedAt.v1"
    private static let seriesSkipProfilesKey = "ozotv.seriesSkipProfiles.v1"
    private static let tasteProfileKey = "ozotv.tasteProfile.v1"

    private static let cloudHistoryKey = "ozotv.icloud.watchHistory.v1"
    private static let cloudFavouritesKey = "ozotv.icloud.favourites.v1"
    private static let cloudWatchLaterKey = "ozotv.icloud.watchLater.v1"
    private static let cloudHiddenCategoriesKey = "ozotv.icloud.hiddenCategories.v1"
    private static let cloudTasteProfileKey = "ozotv.icloud.tasteProfile.v1"

    var watchHistory: [WatchHistoryEntry]
    var favourites: [FavouriteEntry]
    var watchLater: [WatchLaterEntry]
    var lastPlayed: TopShelfEntry?
    var hiddenCategoryKeys: Set<String>
    var seriesSkipProfiles: [String: SeriesSkipProfile]
    var tasteProfile: TasteProfile
    var recommendations: RecommendationResult = .empty

    private var historyClearedAt: Date?
    private var favouritesUpdatedAt: Date
    private var watchLaterUpdatedAt: Date
    private var hiddenCategoriesUpdatedAt: Date
    private var recommendationTask: Task<Void, Never>?

    var continueWatching: [WatchHistoryEntry] {
        WatchHistory.continueWatching(from: watchHistory)
    }

    init() {
        let defaults = UserDefaults.standard
        watchHistory = Self.decode([WatchHistoryEntry].self, forKey: Self.historyKey, from: defaults) ?? []
        historyClearedAt = defaults.object(forKey: Self.historyClearedAtKey) as? Date
        favourites = Self.decode([FavouriteEntry].self, forKey: Self.favouritesKey, from: defaults) ?? []
        favouritesUpdatedAt = (defaults.object(forKey: Self.favouritesUpdatedAtKey) as? Date) ?? .distantPast
        watchLater = Self.decode([WatchLaterEntry].self, forKey: Self.watchLaterKey, from: defaults) ?? []
        watchLaterUpdatedAt = (defaults.object(forKey: Self.watchLaterUpdatedAtKey) as? Date) ?? .distantPast
        lastPlayed = Self.decode(TopShelfEntry.self, forKey: Self.lastPlayedKey, from: defaults)
        hiddenCategoryKeys = Set(defaults.stringArray(forKey: Self.hiddenCategoriesKey) ?? [])
        hiddenCategoriesUpdatedAt = (defaults.object(forKey: Self.hiddenCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        seriesSkipProfiles = Self.decode([String: SeriesSkipProfile].self, forKey: Self.seriesSkipProfilesKey, from: defaults) ?? [:]
        tasteProfile = Self.decode(TasteProfile.self, forKey: Self.tasteProfileKey, from: defaults) ?? .default
        syncFromICloud()
    }

    func isWatchLater(_ item: StreamItem, in section: LibrarySection) -> Bool {
        WatchLaterList.contains(watchLater, section: section, itemID: item.id)
    }

    func toggleWatchLater(
        _ item: StreamItem,
        in section: LibrarySection,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard section == .movies || section == .series else { return }
        watchLater = WatchLaterList.toggling(in: watchLater, section: section, item: item)
        watchLaterUpdatedAt = .now
        saveWatchLater(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func removeFromWatchLater(
        _ item: StreamItem,
        in section: LibrarySection,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard isWatchLater(item, in: section) else { return }
        watchLater = WatchLaterList.removing(in: watchLater, section: section, itemID: item.id)
        watchLaterUpdatedAt = .now
        saveWatchLater(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func updateTasteProfile(_ updated: TasteProfile) {
        var stamped = updated
        stamped.updatedAt = .now
        tasteProfile = stamped
        saveTasteProfile(syncCloud: true)
    }

    func dismissOnboardingBanner() {
        var updated = tasteProfile
        updated.dismissedOnboardingBanner = true
        updateTasteProfile(updated)
    }

    func dismissRecommendation(_ item: StreamItem, in section: LibrarySection) {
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
    }

    func markAlreadyWatched(
        _ item: StreamItem,
        in section: LibrarySection,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        var updated = tasteProfile
        let entryID = "\(section.id)-\(item.id)"
        if !updated.watchedItemIDs.contains(entryID) {
            updated.watchedItemIDs.append(entryID)
            if updated.watchedItemIDs.count > 300 {
                updated.watchedItemIDs = Array(updated.watchedItemIDs.suffix(300))
            }
        }
        updated.dismissedItemIDs.removeAll { $0 == entryID }
        if let catID = item.categoryID {
            let key = "\(section.id)-\(catID)"
            updated.watchedCategoryKeys[key, default: 0] += 1
        }
        updateTasteProfile(updated)

        // For Movies & Series, also mark as completed in watch history so it leaves Continue Watching
        // and anchors "Because You Watched <Title>" recommendations.
        if section == .movies || section == .series {
            watchHistory.removeAll { $0.id == entryID }
            let completed = WatchHistoryEntry(
                section: section,
                item: item,
                episode: nil,
                seasonNumber: nil,
                positionSeconds: 3600,
                durationSeconds: 3600,
                hiddenFromContinueWatching: true,
                watchedAt: .now
            )
            watchHistory.insert(completed, at: 0)
            if watchHistory.count > 50 {
                watchHistory = Array(watchHistory.prefix(50))
            }
            saveHistory(syncCloud: true)
            if isWatchLater(item, in: section) {
                watchLater = WatchLaterList.removing(in: watchLater, section: section, itemID: item.id)
                watchLaterUpdatedAt = .now
                saveWatchLater(syncCloud: true)
            }
            if lastPlayed?.id == entryID {
                lastPlayed = nil
                UserDefaults.standard.removeObject(forKey: Self.lastPlayedKey)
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
        settings: AppSettings
    ) {
        let items = store.items
        let cats = store.categories
        guard !items.values.allSatisfy(\.isEmpty) else {
            recommendations = .empty
            return
        }
        let profile = tasteProfile
        let history = watchHistory
        let favs = favourites
        let savedWatchLater = watchLater
        let hidden = hiddenCategoryKeys
        let familySafe = settings.hasParentalPIN && settings.maxMovieRating != "all"

        recommendationTask?.cancel()
        recommendationTask = Task { [weak self] in
            let curated = await Task.detached(priority: .userInitiated) {
                RecommendationEngine.curate(
                    profile: profile,
                    watchHistory: history,
                    favourites: favs,
                    watchLater: savedWatchLater,
                    libraryItems: items,
                    categories: cats,
                    hiddenCategoryKeys: hidden,
                    restrictToFamilySafe: familySafe
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.recommendations = curated
        }
    }

    func skipProfile(forSeriesID seriesID: String) -> SeriesSkipProfile? {
        seriesSkipProfiles[seriesID]
    }

    func recordIntroEnd(_ seconds: Double, forSeriesID seriesID: String) {
        var profile = seriesSkipProfiles[seriesID] ?? SeriesSkipProfile()
        profile.introEndSeconds = seconds
        seriesSkipProfiles[seriesID] = profile
        Self.encode(seriesSkipProfiles, forKey: Self.seriesSkipProfilesKey, into: UserDefaults.standard)
    }

    func recordCreditsDuration(_ seconds: Double, forSeriesID seriesID: String) {
        var profile = seriesSkipProfiles[seriesID] ?? SeriesSkipProfile()
        profile.creditsDurationSeconds = seconds
        seriesSkipProfiles[seriesID] = profile
        Self.encode(seriesSkipProfiles, forKey: Self.seriesSkipProfilesKey, into: UserDefaults.standard)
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

    func clearSeriesSkipProfiles() {
        seriesSkipProfiles = [:]
        UserDefaults.standard.removeObject(forKey: Self.seriesSkipProfilesKey)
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
        if section == .movies || section == .series {
            watchHistory = WatchHistory.recordingStart(
                in: watchHistory,
                section: section,
                item: item,
                episode: episode,
                seasonNumber: seasonNumber
            )
            saveHistory()
        }

        let entryID = "\(section.id)-\(item.id)"
        let existingSnapshot = lastPlayed?.id == entryID ? lastPlayed?.snapshotJPEG : nil
        let savedEntry = historyEntry(for: item.id, in: section)
        let playPayload = TopShelfPlayPayload(
            action: .play,
            section: section,
            item: item,
            episode: section == .series ? episode : nil,
            seasonNumber: seasonNumber,
            resumeSeconds: savedEntry?.resumeSeconds ?? 0
        )
        if let playURL = playPayload.makeURL() {
            let displayURL: URL? = switch section {
            case .series:
                TopShelfPlayPayload(action: .openSeries, section: .series, item: item).makeURL()
            case .movies:
                TopShelfPlayPayload(action: .openMovie, section: .movies, item: item).makeURL()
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
                statusText: section == .live ? "Live Now" : savedEntry?.subtitle,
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
        playbackURL: URL?,
        shouldSyncTopShelf: Bool = false,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard section == .movies || section == .series else { return }
        watchHistory = WatchHistory.updatingProgress(
            in: watchHistory,
            section: section,
            itemID: item.id,
            episodeID: (episode ?? item).id,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            nextEpisode: nextEpisode,
            nextSeasonNumber: nextSeasonNumber
        )
        saveHistory(syncCloud: shouldSyncTopShelf)

        if let updatedEntry = historyEntry(for: item.id, in: section),
           updatedEntry.isCompleted,
           isWatchLater(item, in: section) {
            watchLater = WatchLaterList.removing(in: watchLater, section: section, itemID: item.id)
            watchLaterUpdatedAt = .now
            saveWatchLater(syncCloud: true)
        }

        if var currentLastPlayed = lastPlayed, currentLastPlayed.id == "\(section.id)-\(item.id)",
           let updatedEntry = historyEntry(for: item.id, in: section) {
            let playPayload = TopShelfPlayPayload(
                action: .play,
                section: section,
                item: updatedEntry.item,
                episode: updatedEntry.episode,
                seasonNumber: updatedEntry.seasonNumber,
                resumeSeconds: updatedEntry.resumeSeconds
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

        if shouldSyncTopShelf {
            syncTopShelf(playbackURLProvider: playbackURLProvider)
        }
    }

    func updateLastPlayedSnapshot(
        _ jpegData: Data,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        guard var current = lastPlayed else { return }
        current.snapshotJPEG = jpegData
        lastPlayed = current
        saveLastPlayed()
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func hideFromContinueWatching(
        _ entry: WatchHistoryEntry,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        watchHistory = WatchHistory.hidingFromContinueWatching(in: watchHistory, id: entry.id)
        saveHistory()
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func removeFromHistory(
        _ entry: WatchHistoryEntry,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        watchHistory.removeAll { $0.id == entry.id }
        saveHistory()
        if lastPlayed?.id == entry.id {
            lastPlayed = nil
            UserDefaults.standard.removeObject(forKey: Self.lastPlayedKey)
        }
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func clearHistory(playbackURLProvider: (StreamItem, LibrarySection) -> URL?) {
        watchHistory = []
        historyClearedAt = .now
        UserDefaults.standard.set(historyClearedAt, forKey: Self.historyClearedAtKey)
        saveHistory(syncCloud: true)
        syncTopShelf(playbackURLProvider: playbackURLProvider)
    }

    func syncFromICloud() {
        guard ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.synchronize()

        if let data = cloud.data(forKey: Self.cloudHistoryKey),
           let remote = try? JSONDecoder().decode(SyncedHistoryPayload.self, from: data) {
            let merged = UserLibrarySyncMerger.mergeHistory(
                local: watchHistory,
                localClearedAt: historyClearedAt,
                remote: remote
            )
            if merged.entries != watchHistory || merged.clearedAt != historyClearedAt {
                watchHistory = merged.entries
                historyClearedAt = merged.clearedAt
                if let clearDate = merged.clearedAt {
                    UserDefaults.standard.set(clearDate, forKey: Self.historyClearedAtKey)
                }
                saveHistory(syncCloud: false)
            }
        }

        if let data = cloud.data(forKey: Self.cloudFavouritesKey),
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
            }
        }

        if let data = cloud.data(forKey: Self.cloudWatchLaterKey),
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
            }
        }

        if let data = cloud.data(forKey: Self.cloudHiddenCategoriesKey),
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
            }
        }

        if let data = cloud.data(forKey: Self.cloudTasteProfileKey),
           let remote = try? JSONDecoder().decode(TasteProfile.self, from: data),
           remote.updatedAt > tasteProfile.updatedAt {
            tasteProfile = remote
            saveTasteProfile(syncCloud: false)
        }
    }

    private var cachedLibraryItems: [LibrarySection: [StreamItem]] = [:]
    private var cachedCategories: [LibrarySection: [ProviderCategory]] = [:]
    private var cachedSettings: AppSettings = AppSettingsStore.load()
    private var cachedCredentials: ProviderCredentials = ProviderCredentialsStore.load()
    private var topShelfEnrichmentTask: Task<Void, Never>?

    func syncTopShelf(
        store: IPTVStore? = nil,
        credentials: ProviderCredentials? = nil,
        settings: AppSettings? = nil,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?
    ) {
        #if !os(tvOS)
        return
        #else
        if let store {
            cachedLibraryItems = store.items
            cachedCategories = store.categories
        }
        if let settings {
            cachedSettings = settings
        }
        if let credentials {
            cachedCredentials = credentials
        }
        let activeSettings = cachedSettings
        let activeCredentials = cachedCredentials
        let resolvedLang = (AppLanguage(rawValue: activeSettings.appLanguage) ?? .system).resolved()
        let restrictToFamilySafe = activeSettings.hasParentalPIN && activeSettings.maxMovieRating != "all"

        let snapshotLastPlayed = lastPlayed
        let snapshotContinueWatching = continueWatching
        let snapshotFavourites = favourites
        let snapshotWatchLater = watchLater
        let snapshotLibrary = cachedLibraryItems
        let snapshotCategories = cachedCategories
        let snapshotHidden = hiddenCategoryKeys
        let snapshotTaste = tasteProfile
        let snapshotMediaInfo = store?.mediaInfoCache ?? [:]
        let style = activeSettings.topShelfStyle
        let topShelfContent = activeSettings.topShelfContent

        topShelfEnrichmentTask?.cancel()
        topShelfEnrichmentTask = Task { [weak self] in
            // Score & sort the full catalog and write to Keychain off the main thread so playback & focus stay 60fps
            let curated = await Task.detached(priority: .utility) {
                let result = TopShelfCurator.curate(
                    lastPlayed: snapshotLastPlayed,
                    continueWatching: snapshotContinueWatching,
                    favourites: snapshotFavourites,
                    watchLater: snapshotWatchLater,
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
                    maxItems: 12,
                    language: resolvedLang,
                    topShelfContent: topShelfContent,
                    restrictToFamilySafe: restrictToFamilySafe,
                    tasteProfile: snapshotTaste
                )
                var entries = result.entries
                for index in entries.indices {
                    if let info = snapshotMediaInfo[entries[index].id] {
                        entries[index].applyMediaInfo(info)
                    }
                }
                SharedTopShelfStore.save(
                    TopShelfSnapshot(
                        items: entries,
                        updatedAt: Date(),
                        style: style,
                        languageCode: resolvedLang.rawValue
                    )
                )
                return (entries: entries, targets: result.targets, backupMovies: result.backupMovies)
            }.value

            guard !Task.isCancelled, self != nil else { return }
            TVTopShelfContentProvider.topShelfContentDidChange()

            guard let store, let credentials, credentials.isComplete, !curated.targets.isEmpty else { return }
            var enriched = curated.entries
            let targets = curated.targets
            let backupMovies = curated.backupMovies
            var changed = false

            for target in targets {
                guard !Task.isCancelled else { return }
                guard let idx = enriched.firstIndex(where: { $0.id == target.entryID }) else { continue }
                switch target.section {
                case .movies, .series:
                    let info = await store.fetchMediaInfo(
                        item: target.item,
                        section: target.section,
                        seriesDetails: nil,
                        server: credentials.server,
                        username: credentials.username,
                        password: credentials.password
                    )
                    guard !Task.isCancelled else { return }
                    let before = enriched[idx]
                    enriched[idx].applyMediaInfo(info)
                    if enriched[idx] != before { changed = true }
                case .live:
                    if let streamID = target.item.streamID {
                        let programs = await store.fetchShortEPG(
                            streamID: streamID,
                            server: credentials.server,
                            username: credentials.username,
                            password: credentials.password
                        )
                        guard !Task.isCancelled else { return }
                        let nowNext = EPGNowNext.resolve(from: programs)
                        if let current = nowNext.current ?? nowNext.next {
                            let prefix = nowNext.current != nil
                                ? L10n.format("On Now: {1}", current.title, language: resolvedLang)
                                : L10n.format("Up Next: {1}", current.title, language: resolvedLang)
                            var liveSummary = prefix
                            if let desc = MediaInfoParser.nonEmpty(current.description) {
                                liveSummary += " — \(desc)"
                            }
                            if enriched[idx].summary != liveSummary {
                                enriched[idx].summary = liveSummary
                                enriched[idx].statusText = L10n.t("LIVE NOW", language: resolvedLang)
                                changed = true
                            }
                        }
                    }
                    // Also pick up iptv-org enriched logo if live artwork was updated after initial sync
                    if let updatedLive = store.items[.live]?.first(where: { $0.id == target.item.id }),
                       let updatedArt = updatedLive.artwork,
                       enriched[idx].artworkURL != updatedArt {
                        enriched[idx].artworkURL = updatedArt
                        changed = true
                    }
                }
            }

            // In Cinema Carousel mode, promote backup movies that return a real HTTPS 16:9 backdrop over vertical-only posters
            if style == "carousel", !backupMovies.isEmpty {
                let slotsNeedingBackdrop = enriched.indices.filter { idx in
                    let e = enriched[idx]
                    return e.group == "featured"
                        && e.id.hasPrefix("\(LibrarySection.movies.id)-")
                        && e.backdropURL?.scheme?.lowercased() != "https"
                }
                if !slotsNeedingBackdrop.isEmpty {
                    var slotCursor = 0
                    for backup in backupMovies where slotCursor < slotsNeedingBackdrop.count {
                        guard !Task.isCancelled else { return }
                        let info = await store.fetchMediaInfo(
                            item: backup.item,
                            section: .movies,
                            seriesDetails: nil,
                            server: credentials.server,
                            username: credentials.username,
                            password: credentials.password
                        )
                        guard !Task.isCancelled else { return }
                        if let bd = info.backdropURL, bd.scheme?.lowercased() == "https" {
                            var candidateEntry = backup.entry
                            candidateEntry.applyMediaInfo(info)
                            enriched[slotsNeedingBackdrop[slotCursor]] = candidateEntry
                            slotCursor += 1
                            changed = true
                        }
                    }
                }
            }

            guard !Task.isCancelled, changed, self != nil else { return }
            let finalEntries = enriched
            await Task.detached(priority: .utility) {
                SharedTopShelfStore.save(
                    TopShelfSnapshot(
                        items: finalEntries,
                        updatedAt: Date(),
                        style: style,
                        languageCode: resolvedLang.rawValue
                    )
                )
            }.value
            guard !Task.isCancelled else { return }
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
        #endif
    }

    private func saveHistory(syncCloud: Bool = true) {
        Self.encode(watchHistory, forKey: Self.historyKey, into: UserDefaults.standard)
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let payload = SyncedHistoryPayload(
            updatedAt: .now,
            clearedAt: historyClearedAt,
            entries: Array(watchHistory.prefix(50))
        )
        if let data = try? JSONEncoder().encode(payload) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: Self.cloudHistoryKey)
            cloud.synchronize()
        }
    }

    private func saveFavourites(syncCloud: Bool = true) {
        Self.encode(favourites, forKey: Self.favouritesKey, into: UserDefaults.standard)
        UserDefaults.standard.set(favouritesUpdatedAt, forKey: Self.favouritesUpdatedAtKey)
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: favouritesUpdatedAt, value: favourites)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: Self.cloudFavouritesKey)
            cloud.synchronize()
        }
    }

    private func saveWatchLater(syncCloud: Bool = true) {
        Self.encode(watchLater, forKey: Self.watchLaterKey, into: UserDefaults.standard)
        UserDefaults.standard.set(watchLaterUpdatedAt, forKey: Self.watchLaterUpdatedAtKey)
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: watchLaterUpdatedAt, value: watchLater)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: Self.cloudWatchLaterKey)
            cloud.synchronize()
        }
    }

    private func saveHiddenCategories(syncCloud: Bool = true) {
        let sorted = Array(hiddenCategoryKeys).sorted()
        UserDefaults.standard.set(sorted, forKey: Self.hiddenCategoriesKey)
        UserDefaults.standard.set(hiddenCategoriesUpdatedAt, forKey: Self.hiddenCategoriesUpdatedAtKey)
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        let envelope = SyncedCollectionEnvelope(updatedAt: hiddenCategoriesUpdatedAt, value: sorted)
        if let data = try? JSONEncoder().encode(envelope) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: Self.cloudHiddenCategoriesKey)
            cloud.synchronize()
        }
    }

    private func saveLastPlayed() {
        Self.encode(lastPlayed, forKey: Self.lastPlayedKey, into: UserDefaults.standard)
    }

    private func saveTasteProfile(syncCloud: Bool = true) {
        Self.encode(tasteProfile, forKey: Self.tasteProfileKey, into: UserDefaults.standard)
        guard syncCloud, ProviderCredentialsStore.isICloudSyncEnabled() else { return }
        if let data = try? JSONEncoder().encode(tasteProfile) {
            let cloud = NSUbiquitousKeyValueStore.default
            cloud.set(data, forKey: Self.cloudTasteProfileKey)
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
    private var listener: NWListener?
    private var browser: NWBrowser?
    var isSharing = false
    var discoveredPeers: [Peer] = []
    var statusMessage: String?

    func startSharing(credentials: ProviderCredentials) {
        stopSharing()
        guard let payload = try? JSONEncoder().encode(credentials.normalized) else { return }
        guard let listener = try? NWListener(using: .tcp) else {
            statusMessage = "Could not start local Wi-Fi sharing."
            return
        }
        listener.service = NWListener.Service(name: UIDevice.current.name, type: Self.serviceType)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.send(content: payload, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { @MainActor in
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
        listener?.cancel()
        listener = nil
        isSharing = false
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
        browser?.cancel()
        browser = nil
        discoveredPeers = []
    }

    func importCredentials(from peer: Peer, completion: @escaping @MainActor (ProviderCredentials?) -> Void) {
        statusMessage = "Importing from \(peer.name)…"
        let connection = NWConnection(to: peer.endpoint, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                connection.receiveMessage { [weak self] data, _, _, _ in
                    let decoded = data.flatMap { try? JSONDecoder().decode(ProviderCredentials.self, from: $0) }?.normalized
                    connection.cancel()
                    guard let self else { return }
                    Task { @MainActor in
                        if let decoded, decoded.isComplete {
                            self.statusMessage = "Imported from \(peer.name)."
                            completion(decoded)
                        } else {
                            self.statusMessage = "Could not read credentials from \(peer.name)."
                            completion(nil)
                        }
                    }
                }
            case .failed:
                connection.cancel()
                Task { @MainActor in
                    self.statusMessage = "Connection to \(peer.name) failed."
                    completion(nil)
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

    private let storageDirectory: URL
    private let manifestURL: URL
    private let bridge: DownloadSessionBridge
    private var session: URLSession!
    private var runningTask: URLSessionDownloadTask?
    private var runningJobID: String?
    private var completedBannerTask: Task<Void, Never>?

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
        let id = DownloadedMediaItem.entryID(section: section, itemID: itemID)
        return downloads.first { $0.id == id }
    }

    func localMediaURL(section: LibrarySection, itemID: String) -> URL? {
        let id = DownloadedMediaItem.entryID(section: section, itemID: itemID)
        guard let entry = downloads.first(where: { $0.id == id }) else { return nil }
        let fileURL = storageDirectory.appendingPathComponent(entry.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return fileURL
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
        let fileName = DownloadFilePolicy.safeFileName(entryID: id, extension: ext)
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
            downloadedAt: .now
        )
        downloads.removeAll { $0.id == entryID }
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
        let entryID = entry.id
        let dir = storageDirectory
        let artFileName = DownloadFilePolicy.safeFileName(entryID: "art-\(entryID)", extension: "img")
        Task { [weak self] in
            var req = URLRequest(url: artURL)
            req.timeoutInterval = 10
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return }
            let dest = dir.appendingPathComponent(artFileName)
            try? data.write(to: dest, options: .atomic)
            guard let self, let idx = self.downloads.firstIndex(where: { $0.id == entryID }) else { return }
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

