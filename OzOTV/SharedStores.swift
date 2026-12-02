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
    private static let lastPlayedKey = "ozotv.lastPlayed.v1"
    private static let hiddenCategoriesKey = "ozotv.hiddenCategories.v1"
    private static let hiddenCategoriesUpdatedAtKey = "ozotv.hiddenCategoriesUpdatedAt.v1"
    private static let seriesSkipProfilesKey = "ozotv.seriesSkipProfiles.v1"

    private static let cloudHistoryKey = "ozotv.icloud.watchHistory.v1"
    private static let cloudFavouritesKey = "ozotv.icloud.favourites.v1"
    private static let cloudHiddenCategoriesKey = "ozotv.icloud.hiddenCategories.v1"

    var watchHistory: [WatchHistoryEntry]
    var favourites: [FavouriteEntry]
    var lastPlayed: TopShelfEntry?
    var hiddenCategoryKeys: Set<String>
    var seriesSkipProfiles: [String: SeriesSkipProfile]

    private var historyClearedAt: Date?
    private var favouritesUpdatedAt: Date
    private var hiddenCategoriesUpdatedAt: Date

    var continueWatching: [WatchHistoryEntry] {
        WatchHistory.continueWatching(from: watchHistory)
    }

    init() {
        let defaults = UserDefaults.standard
        watchHistory = Self.decode([WatchHistoryEntry].self, forKey: Self.historyKey, from: defaults) ?? []
        historyClearedAt = defaults.object(forKey: Self.historyClearedAtKey) as? Date
        favourites = Self.decode([FavouriteEntry].self, forKey: Self.favouritesKey, from: defaults) ?? []
        favouritesUpdatedAt = (defaults.object(forKey: Self.favouritesUpdatedAtKey) as? Date) ?? .distantPast
        lastPlayed = Self.decode(TopShelfEntry.self, forKey: Self.lastPlayedKey, from: defaults)
        hiddenCategoryKeys = Set(defaults.stringArray(forKey: Self.hiddenCategoriesKey) ?? [])
        hiddenCategoriesUpdatedAt = (defaults.object(forKey: Self.hiddenCategoriesUpdatedAtKey) as? Date) ?? .distantPast
        seriesSkipProfiles = Self.decode([String: SeriesSkipProfile].self, forKey: Self.seriesSkipProfilesKey, from: defaults) ?? [:]
        syncFromICloud()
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
        let snapshotLibrary = cachedLibraryItems
        let snapshotCategories = cachedCategories
        let snapshotHidden = hiddenCategoryKeys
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
                    maxItems: 8,
                    language: resolvedLang,
                    topShelfContent: topShelfContent,
                    restrictToFamilySafe: restrictToFamilySafe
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

