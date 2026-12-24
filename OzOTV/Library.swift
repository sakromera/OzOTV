import CryptoKit
import Foundation
import ImageIO
import OSLog
import Security

nonisolated enum LibrarySection: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case live = "Live"
    case movies = "Movies"
    case series = "Series"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .live: "dot.radiowaves.left.and.right"
        case .movies: "film"
        case .series: "tv"
        }
    }
}

nonisolated struct StreamItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    var streamID: String?
    var categoryID: String?
    var containerExtension: String?
    var episodeNumber: Int?
    var directSource: URL?
    var artwork: URL?
    var backdrop: URL?
    var rating: Double?
    var addedTimestamp: Int?
    var releaseYear: Int?
    var genreText: String?
    var country: String?
    var epgChannelID: String?
    var tvArchive: Bool?
    var tvArchiveDurationDays: Int?
    var catchupSourceTemplate: String?

    init(
        id: String,
        name: String,
        streamID: String? = nil,
        categoryID: String? = nil,
        containerExtension: String? = nil,
        episodeNumber: Int? = nil,
        directSource: URL? = nil,
        artwork: URL? = nil,
        backdrop: URL? = nil,
        rating: Double? = nil,
        addedTimestamp: Int? = nil,
        releaseYear: Int? = nil,
        genreText: String? = nil,
        country: String? = nil,
        epgChannelID: String? = nil,
        tvArchive: Bool? = nil,
        tvArchiveDurationDays: Int? = nil,
        catchupSourceTemplate: String? = nil
    ) {
        self.id = id
        self.name = name
        self.streamID = streamID
        self.categoryID = categoryID
        self.containerExtension = containerExtension
        self.episodeNumber = episodeNumber
        self.directSource = directSource
        self.artwork = artwork
        self.backdrop = backdrop
        self.rating = rating
        self.addedTimestamp = addedTimestamp
        self.releaseYear = releaseYear
        self.genreText = genreText
        self.country = country
        self.epgChannelID = epgChannelID
        self.tvArchive = tvArchive
        self.tvArchiveDurationDays = tvArchiveDurationDays
        self.catchupSourceTemplate = catchupSourceTemplate
    }

    enum CodingKeys: String, CodingKey {
        case name, title, streamID = "stream_id", artwork = "stream_icon"
        case id, seriesID = "series_id", cover, categoryID = "category_id"
        case containerExtension = "container_extension", directSource = "direct_source"
        case episodeNumber = "episode_num", info
        case backdropPath = "backdrop_path", rating, rating5 = "rating_5based"
        case added, lastModified = "last_modified"
        case year, releaseDate, releaseDateSnake = "release_date", genre
        case country, originCountry = "origin_country"
        case epgChannelID = "epg_channel_id"
        case tvArchive = "tv_archive"
        case tvArchiveDurationDays = "tv_archive_duration"
        case catchupSourceTemplate = "catchup_source"
    }

    private static func parseReleaseYear(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = Int(trimmed), (1920...2035).contains(exact) {
            return exact
        }
        // Extract leading YYYY from ISO/localized dates like "2024-03-01" or "01/05/2023"
        let prefix4 = String(trimmed.prefix(4))
        if let y = Int(prefix4), (1920...2035).contains(y) {
            return y
        }
        return TopShelfEntry.inferReleaseYear(from: trimmed)
    }

    private struct EpisodeInfoArtwork: Decodable {
        let movieImage: String?
        let coverBig: String?

        enum CodingKeys: String, CodingKey {
            case movieImage = "movie_image"
            case coverBig = "cover_big"
        }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try values.decodeIfPresent(String.self, forKey: .name)
            ?? values.decodeIfPresent(String.self, forKey: .title)
        name = decodedName ?? "Untitled"
        categoryID = values.stringValue(forKey: .categoryID)
        containerExtension = try values.decodeIfPresent(String.self, forKey: .containerExtension)
        episodeNumber = values.intValue(forKey: .episodeNumber)
        directSource = try values.decodeIfPresent(String.self, forKey: .directSource).flatMap(URL.init(string:))
        let fallbackID = values.stringValue(forKey: .id)
        streamID = values.stringValue(forKey: .streamID)
            ?? fallbackID
            ?? values.stringValue(forKey: .seriesID)
        id = streamID ?? fallbackID ?? name
        let episodeInfo = try? values.decodeIfPresent(EpisodeInfoArtwork.self, forKey: .info)
        artwork = [
            try? values.decodeIfPresent(String.self, forKey: .artwork),
            try? values.decodeIfPresent(String.self, forKey: .cover),
            episodeInfo?.movieImage,
            episodeInfo?.coverBig
        ]
        .compactMap { Self.parseArtworkURL($0, isBackdrop: false) }
        .first
        backdrop = values.firstBackdropURL(forKey: .backdropPath)
        if let r = values.doubleValue(forKey: .rating), r > 0 {
            rating = r
        } else if let r5 = values.doubleValue(forKey: .rating5), r5 > 0 {
            rating = r5 * 2.0
        } else {
            rating = nil
        }
        addedTimestamp = values.intValue(forKey: .added) ?? values.intValue(forKey: .lastModified)
        releaseYear = Self.parseReleaseYear(values.stringValue(forKey: .year))
            ?? Self.parseReleaseYear(values.stringValue(forKey: .releaseDate))
            ?? Self.parseReleaseYear(values.stringValue(forKey: .releaseDateSnake))
        let rawGenre = values.stringValue(forKey: .genre)?.trimmingCharacters(in: .whitespacesAndNewlines)
        genreText = (rawGenre?.isEmpty == false && rawGenre?.lowercased() != "n/a") ? rawGenre : nil
        country = values.countryString(forKey: .country) ?? values.countryString(forKey: .originCountry)
        let rawEpg = values.stringValue(forKey: .epgChannelID)?.trimmingCharacters(in: .whitespacesAndNewlines)
        epgChannelID = (rawEpg?.isEmpty == false) ? rawEpg : nil
        if let archiveBool = try? values.decodeIfPresent(Bool.self, forKey: .tvArchive) {
            tvArchive = archiveBool
        } else if let archiveInt = values.intValue(forKey: .tvArchive) {
            tvArchive = archiveInt > 0
        } else {
            tvArchive = nil
        }
        tvArchiveDurationDays = values.intValue(forKey: .tvArchiveDurationDays)
        catchupSourceTemplate = try? values.decodeIfPresent(String.self, forKey: .catchupSourceTemplate)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(streamID, forKey: .streamID)
        try container.encodeIfPresent(categoryID, forKey: .categoryID)
        try container.encodeIfPresent(containerExtension, forKey: .containerExtension)
        try container.encodeIfPresent(episodeNumber, forKey: .episodeNumber)
        try container.encodeIfPresent(directSource?.absoluteString, forKey: .directSource)
        try container.encodeIfPresent(artwork?.absoluteString, forKey: .artwork)
        try container.encodeIfPresent(backdrop?.absoluteString, forKey: .backdropPath)
        try container.encodeIfPresent(rating, forKey: .rating)
        try container.encodeIfPresent(addedTimestamp, forKey: .added)
        try container.encodeIfPresent(releaseYear, forKey: .year)
        try container.encodeIfPresent(genreText, forKey: .genre)
        try container.encodeIfPresent(country, forKey: .country)
        try container.encodeIfPresent(epgChannelID, forKey: .epgChannelID)
        try container.encodeIfPresent(tvArchive, forKey: .tvArchive)
        try container.encodeIfPresent(tvArchiveDurationDays, forKey: .tvArchiveDurationDays)
        try container.encodeIfPresent(catchupSourceTemplate, forKey: .catchupSourceTemplate)
    }

    var supportsCatchUp: Bool {
        if tvArchive == true && (tvArchiveDurationDays ?? 1) > 0 { return true }
        if let tpl = catchupSourceTemplate, !tpl.isEmpty { return true }
        return false
    }

    func episodeTitle(fallbackNumber: Int? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != "Untitled" { return trimmed }
        if let number = episodeNumber ?? fallbackNumber { return "Episode \(number)" }
        return "Episode"
    }

    static func parseArtworkURL(_ raw: String?, isBackdrop: Bool = false) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "n/a",
              trimmed.lowercased() != "null",
              trimmed != "0" else {
            return nil
        }
        // Expand bare TMDB image hashes (e.g. "/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg") sent by Xtream UI panels
        if trimmed.range(of: #"^/[A-Za-z0-9]{20,40}\.(?:jpg|jpeg|png|webp)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let size = isBackdrop ? "w780" : "w500"
            return URL(string: "https://image.tmdb.org/t/p/\(size)\(trimmed)")
        }
        let candidate = URL(string: trimmed)
            ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        guard let url = candidate,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "file" else {
            return nil
        }
        if scheme != "file", (url.host ?? "").isEmpty { return nil }
        return TopShelfEntry.headBoardSafeImageURL(url) ?? url
    }
}

nonisolated struct ProviderCategory: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case id = "category_id"
        case name = "category_name"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? "Other"
        id = values.stringValue(forKey: .id) ?? name
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
    }

    static func distinctIDs(_ categories: [Self]) -> [Self] {
        var seen: Set<String> = []
        return categories.filter { seen.insert($0.id).inserted }
    }
}

nonisolated struct CachedLibrarySnapshot: Codable, Sendable {
    var accountKey: String
    let savedAt: Date
    let live: [StreamItem]
    let movies: [StreamItem]
    let series: [StreamItem]
    var liveCategories: [ProviderCategory]
    var movieCategories: [ProviderCategory]
    var seriesCategories: [ProviderCategory]
    var embeddedEPGURL: URL? = nil

    mutating func removeDuplicateCategoryIDs() {
        liveCategories = ProviderCategory.distinctIDs(liveCategories)
        movieCategories = ProviderCategory.distinctIDs(movieCategories)
        seriesCategories = ProviderCategory.distinctIDs(seriesCategories)
    }
}

nonisolated enum LibraryCacheStore {
    private static let legacyFileName = "ozotv-library-cache-v1.json"
    private static let filePrefix = "ozotv-library-cache-"
    private static let fileSuffix = ".json"

    /// Normalizes only case-insensitive URL components (scheme & host), preserving path and query case
    /// so case-sensitive playlist URLs like `/Playlist.m3u` and `/playlist.m3u` stay distinct.
    static func normalizeServerURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme,
              let host = comps.host else {
            return trimmed
        }
        comps.scheme = scheme.lowercased()
        comps.host = host.lowercased()
        if comps.path == "/" {
            comps.path = ""
        }
        return comps.string ?? trimmed
    }

    static func accountKey(server: String, username: String) -> String {
        let normServer = normalizeServerURL(server)
        let normUser = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(normServer)|\(normUser)"
    }

    private static func scopedFileName(forAccountKey accountKey: String) -> String {
        let digest = SHA256.hash(data: Data(accountKey.utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(filePrefix)\(hex)\(fileSuffix)"
    }

    static func cacheFileURL(in directory: URL? = nil) -> URL? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(legacyFileName)
    }

    static func cacheFileURL(forAccountKey accountKey: String, in directory: URL? = nil) -> URL? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(scopedFileName(forAccountKey: accountKey))
    }

    static func isFresh(savedAt: Date, refreshIntervalHours: Int, now: Date = .now) -> Bool {
        if refreshIntervalHours < 0 { return true }   // Manual only
        if refreshIntervalHours == 0 { return false } // Every launch
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < Double(refreshIntervalHours) * 3600
    }

    static func load(forAccountKey accountKey: String, directory: URL? = nil) -> CachedLibrarySnapshot? {
        if let scopedURL = cacheFileURL(forAccountKey: accountKey, in: directory),
           let data = try? Data(contentsOf: scopedURL),
           var snapshot = try? JSONDecoder().decode(CachedLibrarySnapshot.self, from: data),
           snapshot.accountKey == accountKey {
            snapshot.removeDuplicateCategoryIDs()
            return snapshot
        }

        // Fallback & one-time migration from legacy single-file cache
        guard let legacyURL = cacheFileURL(in: directory),
              let data = try? Data(contentsOf: legacyURL),
              var snapshot = try? JSONDecoder().decode(CachedLibrarySnapshot.self, from: data),
              snapshot.accountKey == accountKey else {
            return nil
        }
        snapshot.removeDuplicateCategoryIDs()
        save(snapshot, directory: directory)
        try? FileManager.default.removeItem(at: legacyURL)
        return snapshot
    }

    static func load(for credentials: ProviderCredentials, directory: URL? = nil) -> CachedLibrarySnapshot? {
        let accountKey = ProviderScopeKey.cacheAccountKey(from: credentials)
        if let snapshot = load(forAccountKey: accountKey, directory: directory) {
            return snapshot
        }
        guard let alias = ProviderScopeKey.defaultPortAlias(from: credentials),
              var snapshot = load(forAccountKey: alias.cacheKey, directory: directory) else { return nil }
        snapshot.accountKey = accountKey
        save(snapshot, directory: directory)
        return snapshot
    }

    static func save(_ snapshot: CachedLibrarySnapshot, directory: URL? = nil) {
        guard let url = cacheFileURL(forAccountKey: snapshot.accountKey, in: directory),
              let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    static func clear(forAccountKey accountKey: String, directory: URL? = nil) {
        if let scopedURL = cacheFileURL(forAccountKey: accountKey, in: directory) {
            try? FileManager.default.removeItem(at: scopedURL)
        }
        if let legacyURL = cacheFileURL(in: directory),
           let data = try? Data(contentsOf: legacyURL),
           let snapshot = try? JSONDecoder().decode(CachedLibrarySnapshot.self, from: data),
           snapshot.accountKey == accountKey {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    static func clear(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let base else { return }
        if let files = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix(filePrefix) && file.lastPathComponent.hasSuffix(fileSuffix) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        try? FileManager.default.removeItem(at: base.appendingPathComponent(legacyFileName))
    }
}

/// Persistent disk cache for fetched provider/IMDb/Wikipedia `MediaInfoDetails` so country, genre,
/// director, cast, and releaseYear survive app restarts and continuously sharpen recommendations.
nonisolated enum MediaInfoDiskCache {
    private static let fileName = "ozotv-mediainfo-cache-v1.json"

    private struct Envelope: Codable {
        var order: [String]
        var entries: [String: MediaInfoDetails]
    }

    static func cacheFileURL(in directory: URL? = nil) -> URL? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(fileName)
    }

    static func load(directory: URL? = nil) -> [String: MediaInfoDetails] {
        guard let url = cacheFileURL(in: directory),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return [:]
        }
        return decoded.entries
    }

    static func save(_ cache: [String: MediaInfoDetails], maxEntries: Int = 1000, directory: URL? = nil) {
        guard let url = cacheFileURL(in: directory) else { return }
        let keys = Array(cache.keys)
        let keptKeys: [String]
        if keys.count > maxEntries {
            keptKeys = Array(keys.sorted().suffix(maxEntries))
        } else {
            keptKeys = keys
        }
        var trimmed: [String: MediaInfoDetails] = [:]
        trimmed.reserveCapacity(keptKeys.count)
        for k in keptKeys {
            if let v = cache[k] { trimmed[k] = v }
        }
        let env = Envelope(order: keptKeys, entries: trimmed)
        guard let data = try? JSONEncoder().encode(env) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func clear(directory: URL? = nil) {
        guard let url = cacheFileURL(in: directory) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Lightweight per-profile impression tracker that rotates ignored recommendations out after repeated unclicked days.
nonisolated enum RecommendationFatigueStore {
    private static let storageKey = "ozotv.recFatigue.v1"

    private struct Record: Codable {
        var lastDay: Int
        var daysShown: Int
    }

    static func loadCounts(
        profilePrefix: String = "",
        defaults: UserDefaults = .standard,
        now: Date = .now
    ) -> [String: Int] {
        let today = max(0, Int(now.timeIntervalSince1970 / 86_400))
        let raw = loadRecords(profilePrefix: profilePrefix, defaults: defaults)
        var counts: [String: Int] = [:]
        for (id, rec) in raw where (today - rec.lastDay) <= 14 {
            counts[id] = rec.daysShown
        }
        return counts
    }

    @discardableResult
    static func recordShown(
        ids: [String],
        profilePrefix: String = "",
        defaults: UserDefaults = .standard,
        now: Date = .now
    ) -> [String: Int] {
        guard !ids.isEmpty else { return loadCounts(profilePrefix: profilePrefix, defaults: defaults, now: now) }
        let today = max(0, Int(now.timeIntervalSince1970 / 86_400))
        var records = loadRecords(profilePrefix: profilePrefix, defaults: defaults)
            .filter { today - $0.value.lastDay <= 14 }
        for id in ids {
            if var existing = records[id] {
                if existing.lastDay < today {
                    existing.daysShown += 1
                    existing.lastDay = today
                    records[id] = existing
                }
            } else {
                records[id] = Record(lastDay: today, daysShown: 1)
            }
        }
        if records.count > 220 {
            let trimmed = records.sorted { $0.value.lastDay > $1.value.lastDay }.prefix(220)
            records = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        saveRecords(records, profilePrefix: profilePrefix, defaults: defaults)
        return records.mapValues(\.daysShown)
    }

    static func clear(
        entryID: String,
        profilePrefix: String = "",
        defaults: UserDefaults = .standard
    ) {
        var records = loadRecords(profilePrefix: profilePrefix, defaults: defaults)
        guard records.removeValue(forKey: entryID) != nil else { return }
        saveRecords(records, profilePrefix: profilePrefix, defaults: defaults)
    }

    static func clearAll(
        profilePrefix: String = "",
        defaults: UserDefaults = .standard
    ) {
        defaults.removeObject(forKey: profilePrefix + storageKey)
    }

    private static func loadRecords(profilePrefix: String, defaults: UserDefaults) -> [String: Record] {
        guard let data = defaults.data(forKey: profilePrefix + storageKey),
              let decoded = try? JSONDecoder().decode([String: Record].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveRecords(_ records: [String: Record], profilePrefix: String, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: profilePrefix + storageKey)
    }
}

private nonisolated extension KeyedDecodingContainer {
    func stringValue(forKey key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }
        return nil
    }

    func countryString(forKey key: Key) -> String? {
        let raw: String?
        if let str = try? decode(String.self, forKey: key) {
            raw = str
        } else if let list = try? decode([String].self, forKey: key) {
            let joined = list
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            raw = joined.isEmpty ? nil : joined
        } else {
            raw = nil
        }
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "n/a",
              trimmed.lowercased() != "null",
              trimmed != "0" else {
            return nil
        }
        return trimmed
    }

    func intValue(forKey key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) {
            return value
        }
        if let value = try? decode(String.self, forKey: key) {
            return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func doubleValue(forKey key: Key) -> Double? {
        if let value = try? decode(Double.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return Double(value)
        }
        if let value = try? decode(String.self, forKey: key) {
            return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func firstBackdropURL(forKey key: Key) -> URL? {
        let candidates: [String]
        if let array = try? decode([String].self, forKey: key) {
            candidates = array
        } else if let single = try? decode(String.self, forKey: key) {
            candidates = [single]
        } else {
            return nil
        }
        for raw in candidates {
            if let url = StreamItem.parseArtworkURL(raw, isBackdrop: true) {
                return url
            }
        }
        return nil
    }
}

nonisolated struct SeriesDetails: Decodable, Sendable {
    let info: SeriesMetadata?
    let episodes: [String: [StreamItem]]

    var seasons: [String] {
        episodes.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
    }

    var allEpisodes: [StreamItem] {
        seasons.flatMap { episodes[$0] ?? [] }
    }

    var episodeSeasonMap: [String: String] {
        var map: [String: String] = [:]
        for (season, eps) in episodes {
            for ep in eps { map[ep.id] = season }
        }
        return map
    }

    /// Picks the active history season if it still has unwatched episodes; otherwise the first season with unwatched episodes.
    func firstUnwatchedSeason(for history: WatchHistoryEntry?) -> String? {
        if let history {
            if let ep = history.episode,
               let epSeason = seasonNumber(containing: ep.id),
               let eps = episodes[epSeason],
               eps.contains(where: { !history.isEpisodeWatched($0.id) }) {
                return epSeason
            }
            if let saved = history.seasonNumber,
               let eps = episodes[saved],
               eps.contains(where: { !history.isEpisodeWatched($0.id) }) {
                return saved
            }
            if let nextUnwatched = seasons.first(where: { season in
                (episodes[season] ?? []).contains(where: { !history.isEpisodeWatched($0.id) })
            }) {
                return nextUnwatched
            }
            if let saved = history.seasonNumber, seasons.contains(saved) {
                return saved
            }
        }
        return seasons.first
    }

    func seasonNumber(containing episodeID: String) -> String? {
        seasons.first { season in
            (episodes[season] ?? []).contains { $0.id == episodeID }
        }
    }

    func episode(matching saved: StreamItem) -> StreamItem? {
        allEpisodes.first { $0.id == saved.id || (saved.streamID != nil && $0.streamID == saved.streamID) }
    }
}

nonisolated struct SeriesMetadata: Decodable, Sendable {
    let name: String?
    let plot: String?
    let cover: URL?
    let backdropURL: URL?
    let cast: String?
    let director: String?
    let genre: String?
    let releaseDate: String?
    let rating: String?
    let episodeRunTime: String?
    let originalName: String?
    let imdbID: String?
    let country: String?

    init(
        name: String? = nil,
        plot: String? = nil,
        cover: URL? = nil,
        backdropURL: URL? = nil,
        cast: String? = nil,
        director: String? = nil,
        genre: String? = nil,
        releaseDate: String? = nil,
        rating: String? = nil,
        episodeRunTime: String? = nil,
        originalName: String? = nil,
        imdbID: String? = nil,
        country: String? = nil
    ) {
        self.name = name
        self.plot = plot
        self.cover = cover
        self.backdropURL = backdropURL
        self.cast = cast
        self.director = director
        self.genre = genre
        self.releaseDate = releaseDate
        self.rating = rating
        self.episodeRunTime = episodeRunTime
        self.originalName = originalName
        self.imdbID = imdbID
        self.country = country
    }

    enum CodingKeys: String, CodingKey {
        case name, plot, cover, cast, director, genre, rating
        case backdropPath = "backdrop_path"
        case releaseDate = "releaseDate"
        case releaseDateLower = "releasedate"
        case episodeRunTime = "episode_run_time"
        case originalName = "o_name"
        case originalNameAlt = "original_name"
        case imdbID = "imdb_id"
        case country, originCountry = "origin_country"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try? c.decode(String.self, forKey: .name)
        plot = try? c.decode(String.self, forKey: .plot)
        if let coverString = try? c.decode(String.self, forKey: .cover) {
            cover = URL(string: coverString.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            cover = nil
        }
        backdropURL = c.firstBackdropURL(forKey: .backdropPath)
        cast = try? c.decode(String.self, forKey: .cast)
        director = try? c.decode(String.self, forKey: .director)
        genre = try? c.decode(String.self, forKey: .genre)
        releaseDate = (try? c.decode(String.self, forKey: .releaseDate))
            ?? (try? c.decode(String.self, forKey: .releaseDateLower))
        rating = Self.decodeFlexibleString(c, forKey: .rating)
        episodeRunTime = Self.decodeFlexibleString(c, forKey: .episodeRunTime)
        originalName = (try? c.decode(String.self, forKey: .originalName))
            ?? (try? c.decode(String.self, forKey: .originalNameAlt))
        imdbID = MediaInfoParser.validIMDbID(try? c.decode(String.self, forKey: .imdbID))
        country = c.countryString(forKey: .country) ?? c.countryString(forKey: .originCountry)
    }

    private static func decodeFlexibleString(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
        if let s = try? c.decode(String.self, forKey: key) { return s }
        if let d = try? c.decode(Double.self, forKey: key) { return String(format: "%.1f", d) }
        if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
        return nil
    }
}

nonisolated struct ParentsGuideInfo: Codable, Equatable, Sendable {
    var ageRating: String?
    var recommendedAge: String?
    var safetyScore: Int?
    var watchFor: String?
    var safetySummary: String?
    var themesSummary: String?

    var hasContent: Bool {
        ageRating != nil || recommendedAge != nil || watchFor != nil || safetySummary != nil || themesSummary != nil
    }
}

nonisolated struct MediaInfoDetails: Codable, Equatable, Sendable {
    var title: String
    var originalTitle: String? = nil
    var plot: String?
    var cast: String?
    var director: String?
    var genre: String?
    var country: String? = nil
    var releaseYear: String?
    var rating: String?
    var imdbVotes: Int?
    var rottenTomatoesScore: Int?
    var duration: String?
    var artwork: URL?
    var backdropURL: URL? = nil
    var imdbID: String?
    var parentsGuide: ParentsGuideInfo?
    var sources: [String]

    var hasRichDetails: Bool {
        !(plot ?? "").isEmpty || !(cast ?? "").isEmpty || !(director ?? "").isEmpty || !(genre ?? "").isEmpty
    }

    var creditedNames: [String] {
        [cast, director].compactMap { $0 }.flatMap { field in
            field.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    static func fromSeriesMetadata(_ meta: SeriesMetadata?, fallbackTitle: String, fallbackArtwork: URL?) -> MediaInfoDetails {
        let rawYear = meta?.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let year = rawYear.flatMap { $0.count >= 4 ? String($0.prefix(4)) : ($0.isEmpty ? nil : $0) }
        let runtime = meta?.episodeRunTime.flatMap { $0.isEmpty ? nil : "\($0) min" }
        let resolvedTitle = MediaInfoParser.preferredDisplayTitle(
            providerName: meta?.name,
            originalName: meta?.originalName,
            catalogTitle: fallbackTitle
        )
        return MediaInfoDetails(
            title: resolvedTitle,
            originalTitle: MediaInfoParser.nonEmpty(meta?.originalName),
            plot: MediaInfoParser.nonEmpty(meta?.plot),
            cast: MediaInfoParser.nonEmpty(meta?.cast),
            director: MediaInfoParser.nonEmpty(meta?.director),
            genre: MediaInfoParser.nonEmpty(meta?.genre),
            country: MediaInfoParser.nonEmpty(meta?.country),
            releaseYear: year,
            rating: MediaInfoParser.cleanRating(meta?.rating),
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: runtime,
            artwork: meta?.cover ?? fallbackArtwork,
            backdropURL: meta?.backdropURL,
            imdbID: MediaInfoParser.validIMDbID(meta?.imdbID),
            parentsGuide: nil,
            sources: meta != nil ? ["Provider"] : []
        )
    }
}

nonisolated enum MediaInfoParser {
    private struct VODInfoEnvelope: Decodable {
        let info: VODInfoFields?
    }

    private struct VODInfoFields: Decodable {
        let name: String?
        let originalName: String?
        let imdbID: String?
        let plot: String?
        let description: String?
        let cast: String?
        let actors: String?
        let director: String?
        let genre: String?
        let country: String?
        let releaseDate: String?
        let rating: String?
        let duration: String?
        let coverBig: String?
        let movieImage: String?
        let backdropURL: URL?

        enum CodingKeys: String, CodingKey {
            case name, plot, description, cast, actors, director, genre, rating, duration
            case country, originCountry = "origin_country"
            case originalName = "o_name"
            case originalNameAlt = "original_name"
            case originalTitle = "original_title"
            case imdbID = "imdb_id"
            case releaseDate = "releasedate"
            case releaseDateCamel = "releaseDate"
            case coverBig = "cover_big"
            case movieImage = "movie_image"
            case backdropPath = "backdrop_path"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try? c.decode(String.self, forKey: .name)
            originalName = (try? c.decode(String.self, forKey: .originalName))
                ?? (try? c.decode(String.self, forKey: .originalNameAlt))
                ?? (try? c.decode(String.self, forKey: .originalTitle))
            imdbID = MediaInfoParser.validIMDbID(try? c.decode(String.self, forKey: .imdbID))
            plot = try? c.decode(String.self, forKey: .plot)
            description = try? c.decode(String.self, forKey: .description)
            cast = try? c.decode(String.self, forKey: .cast)
            actors = try? c.decode(String.self, forKey: .actors)
            director = try? c.decode(String.self, forKey: .director)
            genre = try? c.decode(String.self, forKey: .genre)
            country = c.countryString(forKey: .country) ?? c.countryString(forKey: .originCountry)
            releaseDate = (try? c.decode(String.self, forKey: .releaseDate))
                ?? (try? c.decode(String.self, forKey: .releaseDateCamel))
            if let s = try? c.decode(String.self, forKey: .rating) {
                rating = s
            } else if let d = try? c.decode(Double.self, forKey: .rating) {
                rating = String(format: "%.1f", d)
            } else {
                rating = nil
            }
            duration = try? c.decode(String.self, forKey: .duration)
            coverBig = try? c.decode(String.self, forKey: .coverBig)
            movieImage = try? c.decode(String.self, forKey: .movieImage)
            backdropURL = c.firstBackdropURL(forKey: .backdropPath)
        }
    }

    private struct IMDbResponse: Decodable {
        struct Entry: Decodable {
            struct ImageInfo: Decodable {
                let imageUrl: String?
            }
            let id: String?
            let l: String?
            let s: String?
            let y: Int?
            let q: String?
            let i: ImageInfo?
        }
        let d: [Entry]?
    }

    private struct WikiSummary: Decodable {
        struct Thumbnail: Decodable {
            let source: String?
        }
        let title: String?
        let extract: String?
        let description: String?
        let thumbnail: Thumbnail?
    }

    struct ScreenwiseSearchHit: Equatable, Sendable {
        let slug: String
        let watchFor: String?
    }

    private struct ScreenwiseSearchEnvelope: Decodable {
        struct Result: Decodable {
            struct Media: Decodable {
                struct WisePreview: Decodable {
                    let watchFor: String?
                }
                struct ExternalIDs: Decodable {
                    let imdbId: String?
                }
                let slug: String?
                let type: String?
                let externalIds: ExternalIDs?
                let wise: WisePreview?
            }
            let media: Media?
        }
        let results: [Result]?
    }

    private struct ScreenwiseDetailResponse: Decodable {
        struct AgeRange: Decodable {
            let low: Int?
            let high: Int?
        }
        struct ExternalIDs: Decodable {
            let imdbId: String?
        }
        struct ExternalRatings: Decodable {
            struct IMDbScore: Decodable {
                let score: Double?
                let votes: Int?
            }
            struct RTScore: Decodable {
                let critics: Int?
            }
            let imdb: IMDbScore?
            let rottenTomatoes: RTScore?
        }
        struct WiseDetail: Decodable {
            struct Dimension: Decodable {
                let score: Int?
                let reason: String?
            }
            struct Dimensions: Decodable {
                let safe: Dimension?
                let wholesome: Dimension?
            }
            let dimensions: Dimensions?
        }
        let title: String?
        let releaseYear: Int?
        let developer: String?
        let genres: [String]?
        let synopsis: String?
        let imageUrl: String?
        let ageRating: String?
        let ageRange: AgeRange?
        let externalIds: ExternalIDs?
        let externalRatings: ExternalRatings?
        let wise: WiseDetail?
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func validIMDbID(_ value: String?) -> String? {
        guard let raw = nonEmpty(value)?.lowercased(),
              raw.hasPrefix("tt"),
              raw.dropFirst(2).allSatisfy(\.isNumber),
              raw.count >= 7 else {
            return nil
        }
        return raw
    }

    static func containsArabic(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0600...0x06FF).contains(scalar.value)
                || (0x0750...0x077F).contains(scalar.value)
                || (0x08A0...0x08FF).contains(scalar.value)
                || (0xFB50...0xFDFF).contains(scalar.value)
                || (0xFE70...0xFEFF).contains(scalar.value)
        }
    }

    static func containsLatinLetters(_ text: String) -> Bool {
        let count = text.unicodeScalars.reduce(into: 0) { acc, scalar in
            if (0x0041...0x005A).contains(scalar.value) || (0x0061...0x007A).contains(scalar.value) {
                acc += 1
            }
        }
        return count >= 2
    }

    /// Prevents an Arabic TMDB-localized `get_vod_info`/`get_series_info` title from overwriting an English catalog title.
    static func preferredDisplayTitle(
        providerName: String?,
        originalName: String?,
        catalogTitle: String
    ) -> String {
        let cleanCatalog = TopShelfEntry.cleanDisplayTitle(catalogTitle)
        let catalogIsEnglish = containsLatinLetters(cleanCatalog) && !containsArabic(cleanCatalog)
        let orig = nonEmpty(originalName).map { TopShelfEntry.cleanDisplayTitle($0) }
        let prov = nonEmpty(providerName).map { TopShelfEntry.cleanDisplayTitle($0) }

        if catalogIsEnglish {
            if let orig, containsLatinLetters(orig), !containsArabic(orig) {
                return orig
            }
            if let prov, containsArabic(prov) {
                return cleanCatalog.isEmpty ? catalogTitle : cleanCatalog
            }
            if let prov, containsLatinLetters(prov) {
                return prov
            }
            return cleanCatalog.isEmpty ? catalogTitle : cleanCatalog
        }

        return prov ?? orig ?? (cleanCatalog.isEmpty ? catalogTitle : cleanCatalog)
    }

    /// Ordered, deduplicated lookup candidates prioritizing English/Latin titles so IMDb & Parents Guide stay accurate.
    static func lookupTitleCandidates(
        catalogTitle: String,
        originalName: String?,
        providerName: String?
    ) -> [String] {
        let rawCandidates = [originalName, catalogTitle, providerName].compactMap(nonEmpty)
        var latinFirst: [String] = []
        var others: [String] = []
        var seen: Set<String> = []

        for raw in rawCandidates {
            let cleaned = cleanTitleForLookup(raw)
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            guard seen.insert(key).inserted else { continue }
            if containsLatinLetters(cleaned) && !containsArabic(cleaned) {
                latinFirst.append(cleaned)
            } else {
                others.append(cleaned)
            }
        }
        return latinFirst + others
    }

    static func cleanRating(_ value: String?) -> String? {
        guard let raw = nonEmpty(value), raw != "0", raw != "0.0", raw != "N/A" else { return nil }
        return raw
    }

    private static let rxLookupPrefix = try! NSRegularExpression(pattern: #"^\s*(?:[A-Z0-9]{2,4}\s*[\|\-–—:]\s*|\|[A-Z0-9\s-]{1,10}\|\s*)"#)
    private static let rxLookupNoisePatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"\bS\d{1,2}\s*E\d{1,3}\b.*$"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"[\(\[\{]\s*(?:19|20)\d{2}\s*[\)\]\}]"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:4K|UHD|FHD|HD|1080p|720p|2160p|HDR10?|HEVC|x264|x265|WEB-DL|BluRay|WEBRip|MULTI|AR|EN|SUB|DUB|VIP|NF|AMZN|DSNP|ATVP)\b"#, options: [.caseInsensitive])
    ]
    private static let rxArabicBlock = try! NSRegularExpression(pattern: #"[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]+"#)
    private static let rxTrailingSep = try! NSRegularExpression(pattern: #"[\|\-–—:]+\s*$"#)
    private static let rxLeadingSep = try! NSRegularExpression(pattern: #"^\s*[\|\-–—:]+"#)
    private static let rxMultiSpace = try! NSRegularExpression(pattern: #"\s+"#)

    @inline(__always)
    private static func replace(_ rx: NSRegularExpression, in text: String, with template: String) -> String {
        rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func cleanTitleForLookup(_ rawTitle: String) -> String {
        // Country/provider prefix must stay case-sensitive so Title Case words like "Dune: Part Two" or "Thor: Ragnarok" aren't stripped.
        var cleaned = replace(rxLookupPrefix, in: rawTitle, with: " ")
        for rx in rxLookupNoisePatterns {
            cleaned = replace(rx, in: cleaned, with: " ")
        }
        // If a bilingual IPTV title combines English + Arabic (e.g. "Dune: Part Two - كثيب الجزء الثاني"),
        // strip the Arabic segment so IMDb / Parents Guide lookup hits the exact English title.
        if containsLatinLetters(cleaned) && containsArabic(cleaned) {
            cleaned = replace(rxArabicBlock, in: cleaned, with: " ")
        }
        if cleaned.contains(".") { cleaned = cleaned.replacingOccurrences(of: ".", with: " ") }
        if cleaned.contains("_") { cleaned = cleaned.replacingOccurrences(of: "_", with: " ") }
        cleaned = replace(rxTrailingSep, in: cleaned, with: "")
        cleaned = replace(rxLeadingSep, in: cleaned, with: "")
        cleaned = replace(rxMultiSpace, in: cleaned, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    private static func validHTTPURL(_ raw: String?) -> URL? {
        guard let trimmed = nonEmpty(raw),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    static func decodeVODInfo(from data: Data, fallbackTitle: String, fallbackArtwork: URL?) -> MediaInfoDetails? {
        guard let envelope = try? JSONDecoder().decode(VODInfoEnvelope.self, from: data),
              let info = envelope.info else {
            return nil
        }
        let rawYear = nonEmpty(info.releaseDate)
        let year = rawYear.map { $0.count >= 4 ? String($0.prefix(4)) : $0 }
        let artworkURL = [info.coverBig, info.movieImage]
            .compactMap(validHTTPURL)
            .first ?? fallbackArtwork
        let resolvedTitle = preferredDisplayTitle(
            providerName: info.name,
            originalName: info.originalName,
            catalogTitle: fallbackTitle
        )
        return MediaInfoDetails(
            title: resolvedTitle,
            originalTitle: nonEmpty(info.originalName),
            plot: nonEmpty(info.plot) ?? nonEmpty(info.description),
            cast: nonEmpty(info.cast) ?? nonEmpty(info.actors),
            director: nonEmpty(info.director),
            genre: nonEmpty(info.genre),
            country: nonEmpty(info.country),
            releaseYear: year,
            rating: cleanRating(info.rating),
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: nonEmpty(info.duration),
            artwork: artworkURL,
            backdropURL: info.backdropURL,
            imdbID: info.imdbID,
            parentsGuide: nil,
            sources: ["Provider"]
        )
    }

    static func decodeIMDbSuggestion(
        from data: Data,
        fallbackTitle: String,
        preferredYear: String? = nil
    ) -> MediaInfoDetails? {
        guard let response = try? JSONDecoder().decode(IMDbResponse.self, from: data),
              let entries = response.d else {
            return nil
        }
        let ttEntries = entries.filter { ($0.id ?? "").hasPrefix("tt") }
        let expectedYear = preferredYear.flatMap { Int($0.prefix(4)) }
        let yearMatch: IMDbResponse.Entry? = expectedYear.flatMap { yr in
            ttEntries.first { entry in
                guard let y = entry.y else { return false }
                return abs(y - yr) <= 1
            }
        }
        guard let best = yearMatch ?? ttEntries.first ?? entries.first,
              let title = nonEmpty(best.l) else {
            return nil
        }
        return MediaInfoDetails(
            title: title,
            originalTitle: title,
            plot: nil,
            cast: nonEmpty(best.s),
            director: nil,
            genre: nonEmpty(best.q),
            releaseYear: best.y.map(String.init),
            rating: nil,
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: nil,
            artwork: nonEmpty(best.i?.imageUrl).flatMap(URL.init(string:)),
            imdbID: (best.id ?? "").hasPrefix("tt") ? best.id : nil,
            parentsGuide: nil,
            sources: ["IMDb"]
        )
    }

    static func decodeScreenwiseSearch(
        from data: Data,
        preferredIMDbID: String? = nil,
        preferredType: String = "movie",
        requireIMDbIDMatch: Bool = false
    ) -> ScreenwiseSearchHit? {
        guard let envelope = try? JSONDecoder().decode(ScreenwiseSearchEnvelope.self, from: data),
              let results = envelope.results, !results.isEmpty else {
            return nil
        }
        let exact = results.first { result in
            guard let preferredIMDbID, !preferredIMDbID.isEmpty else { return false }
            return result.media?.externalIds?.imdbId == preferredIMDbID
        }
        let chosen = requireIMDbIDMatch ? exact : (exact ?? results.first(where: { $0.media?.type == preferredType }) ?? results.first)
        guard let slug = nonEmpty(chosen?.media?.slug) else { return nil }
        return ScreenwiseSearchHit(slug: slug, watchFor: nonEmpty(chosen?.media?.wise?.watchFor))
    }

    static func decodeScreenwiseDetail(
        from data: Data,
        watchFor: String?,
        fallbackTitle: String
    ) -> MediaInfoDetails? {
        guard let detail = try? JSONDecoder().decode(ScreenwiseDetailResponse.self, from: data) else {
            return nil
        }
        let recommendedAge: String? = detail.ageRange?.low.map { "\($0)+" }
        let guide = ParentsGuideInfo(
            ageRating: nonEmpty(detail.ageRating),
            recommendedAge: recommendedAge,
            safetyScore: detail.wise?.dimensions?.safe?.score,
            watchFor: nonEmpty(watchFor),
            safetySummary: nonEmpty(detail.wise?.dimensions?.safe?.reason),
            themesSummary: nonEmpty(detail.wise?.dimensions?.wholesome?.reason)
        )
        let imdbScore = detail.externalRatings?.imdb?.score.map { String(format: "%.1f", $0) }
        let genres = detail.genres?.filter { !$0.isEmpty }.joined(separator: ", ")
        var sources = ["Parents Guide"]
        if imdbScore != nil || nonEmpty(detail.externalIds?.imdbId) != nil {
            sources.insert("IMDb", at: 0)
        }
        return MediaInfoDetails(
            title: nonEmpty(detail.title) ?? fallbackTitle,
            plot: nonEmpty(detail.synopsis),
            cast: nil,
            director: nonEmpty(detail.developer),
            genre: nonEmpty(genres),
            releaseYear: detail.releaseYear.map(String.init),
            rating: cleanRating(imdbScore),
            imdbVotes: detail.externalRatings?.imdb?.votes,
            rottenTomatoesScore: detail.externalRatings?.rottenTomatoes?.critics,
            duration: nil,
            artwork: nonEmpty(detail.imageUrl).flatMap(URL.init(string:)),
            imdbID: nonEmpty(detail.externalIds?.imdbId),
            parentsGuide: guide.hasContent ? guide : nil,
            sources: sources
        )
    }

    private static let wikiDemonymMap: [(token: String, country: String)] = [
        ("egyptian", "Egypt"),
        ("saudi", "Saudi Arabia"),
        ("emirati", "United Arab Emirates"),
        ("kuwaiti", "Kuwait"),
        ("qatari", "Qatar"),
        ("bahraini", "Bahrain"),
        ("omani", "Oman"),
        ("lebanese", "Lebanon"),
        ("syrian", "Syria"),
        ("jordanian", "Jordan"),
        ("moroccan", "Morocco"),
        ("tunisian", "Tunisia"),
        ("algerian", "Algeria"),
        ("american", "United States"),
        ("british", "United Kingdom"),
        ("turkish", "Turkey"),
        ("french", "France"),
        ("spanish", "Spain"),
        ("mexican", "Mexico"),
        ("argentine", "Argentina"),
        ("colombian", "Colombia"),
        ("south korean", "South Korea"),
        ("korean", "South Korea"),
        ("japanese", "Japan"),
        ("indian", "India"),
        ("german", "Germany"),
        ("italian", "Italy"),
        ("canadian", "Canada"),
        ("australian", "Australia")
    ]

    static func extractCountryFromDescription(_ text: String?) -> String? {
        guard let text = nonEmpty(text)?.lowercased() else { return nil }
        let padded = " \(text) "
        for entry in wikiDemonymMap {
            if padded.contains(" \(entry.token) ") || padded.contains("-\(entry.token) ") || padded.contains(" \(entry.token)-") {
                return entry.country
            }
        }
        return nil
    }

    static func decodeWikipediaSummary(from data: Data, fallbackTitle: String) -> MediaInfoDetails? {
        guard let summary = try? JSONDecoder().decode(WikiSummary.self, from: data),
              let extract = nonEmpty(summary.extract) else {
            return nil
        }
        let leadSentence = extract.split(separator: ".").first.map(String.init)
        let inferredCountry = extractCountryFromDescription(summary.description)
            ?? extractCountryFromDescription(leadSentence)
        return MediaInfoDetails(
            title: nonEmpty(summary.title) ?? fallbackTitle,
            plot: extract,
            cast: nil,
            director: nil,
            genre: nonEmpty(summary.description),
            country: inferredCountry,
            releaseYear: nil,
            rating: nil,
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: nil,
            artwork: nonEmpty(summary.thumbnail?.source).flatMap { StreamItem.parseArtworkURL($0) },
            imdbID: nil,
            parentsGuide: nil,
            sources: ["Wikipedia"]
        )
    }

    static func merge(primary: MediaInfoDetails, fallback: MediaInfoDetails) -> MediaInfoDetails {
        var combinedSources = primary.sources
        for source in fallback.sources where !combinedSources.contains(source) {
            combinedSources.append(source)
        }
        let mergedGuide: ParentsGuideInfo? = {
            switch (primary.parentsGuide, fallback.parentsGuide) {
            case (nil, let right): return right
            case (let left, nil): return left
            case (let left?, let right?):
                return ParentsGuideInfo(
                    ageRating: left.ageRating ?? right.ageRating,
                    recommendedAge: left.recommendedAge ?? right.recommendedAge,
                    safetyScore: left.safetyScore ?? right.safetyScore,
                    watchFor: left.watchFor ?? right.watchFor,
                    safetySummary: left.safetySummary ?? right.safetySummary,
                    themesSummary: left.themesSummary ?? right.themesSummary
                )
            }
        }()
        let bestArtwork: URL? = {
            if let p = primary.artwork, p.scheme?.lowercased() == "https" { return p }
            if let f = fallback.artwork, f.scheme?.lowercased() == "https" { return f }
            return primary.artwork ?? fallback.artwork
        }()
        let bestBackdrop: URL? = {
            if let p = primary.backdropURL, p.scheme?.lowercased() == "https" { return p }
            if let f = fallback.backdropURL, f.scheme?.lowercased() == "https" { return f }
            return primary.backdropURL ?? fallback.backdropURL
        }()
        return MediaInfoDetails(
            title: nonEmpty(primary.title) ?? fallback.title,
            originalTitle: nonEmpty(primary.originalTitle) ?? fallback.originalTitle,
            plot: nonEmpty(primary.plot) ?? fallback.plot,
            cast: nonEmpty(primary.cast) ?? fallback.cast,
            director: nonEmpty(primary.director) ?? fallback.director,
            genre: nonEmpty(primary.genre) ?? fallback.genre,
            country: nonEmpty(primary.country) ?? fallback.country,
            releaseYear: nonEmpty(primary.releaseYear) ?? fallback.releaseYear,
            rating: cleanRating(primary.rating) ?? cleanRating(fallback.rating),
            imdbVotes: primary.imdbVotes ?? fallback.imdbVotes,
            rottenTomatoesScore: primary.rottenTomatoesScore ?? fallback.rottenTomatoesScore,
            duration: nonEmpty(primary.duration) ?? fallback.duration,
            artwork: bestArtwork,
            backdropURL: bestBackdrop,
            imdbID: nonEmpty(primary.imdbID) ?? fallback.imdbID,
            parentsGuide: mergedGuide,
            sources: combinedSources
        )
    }

    static func parseDurationSeconds(_ raw: String?) -> Double? {
        guard let text = nonEmpty(raw) else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 3 {
            let total = parts[0] * 3600 + parts[1] * 60 + parts[2]
            return total > 0 ? Double(total) : nil
        }
        if parts.count == 2 {
            let total = parts[0] * 60 + parts[1]
            return total > 0 ? Double(total) : nil
        }
        let lower = text.lowercased()
        let digits = lower.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.first
        guard let value = digits, value > 0 else { return nil }
        if lower.contains("hr") || lower.contains("hour") {
            return Double(value * 3600)
        }
        if lower.contains("sec") {
            return Double(value)
        }
        // Xtream episode_run_time / duration minutes (e.g. "45 min" or "124")
        return Double(value * 60)
    }
}

nonisolated struct LibrarySearchResult: Identifiable, Sendable {
    let section: LibrarySection
    let item: StreamItem

    var id: String { "\(section.id)-\(item.id)" }
}

nonisolated enum LibrarySearchScope: Sendable {
    case library
    case section(LibrarySection)

    func results(
        matching searchText: String,
        items: [LibrarySection: [StreamItem]],
        hiddenCategoryKeys: Set<String> = [],
        mediaInfoCache: [String: MediaInfoDetails] = [:]
    ) -> [LibrarySearchResult] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let sections: [LibrarySection] = switch self {
        case .library: LibrarySection.allCases
        case .section(let section): [section]
        }

        return sections.flatMap { section in
            (items[section] ?? [])
                .filter { item in
                    if !hiddenCategoryKeys.isEmpty, let categoryID = item.categoryID,
                       HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: categoryID) {
                        return false
                    }
                    if item.name.localizedStandardContains(query) { return true }
                    guard !mediaInfoCache.isEmpty else { return false }
                    return mediaInfoCache["\(section.id)-\(item.id)"]?.creditedNames
                        .contains(where: { $0.localizedStandardContains(query) }) == true
                }
                .map { LibrarySearchResult(section: section, item: $0) }
        }
    }
}

nonisolated enum PlaybackQueue {
    static func neighbors(of current: StreamItem, in queue: [StreamItem]) -> (previous: StreamItem?, next: StreamItem?) {
        guard let index = queue.firstIndex(where: { $0.id == current.id }) else {
            return (nil, nil)
        }
        let previous = index > queue.startIndex ? queue[queue.index(before: index)] : nil
        let nextIndex = queue.index(after: index)
        let next = nextIndex < queue.endIndex ? queue[nextIndex] : nil
        return (previous, next)
    }
}

nonisolated enum IOSWatchLayout {
    case inline
    case portraitFullscreen
    case landscapeFullscreen

    var isFullscreen: Bool { self != .inline }

    enum VideoSwipe: Equatable {
        case enterFullscreen
        case exitFullscreen
        case dismissPlayer
    }

    /// Reversible YouTube-style vertical swipe mapping:
    /// - Inline: swipe up -> enterFullscreen, swipe down -> dismissPlayer
    /// - Fullscreen (portrait or landscape): swipe down -> exitFullscreen back to inline
    func videoSwipe(horizontal: CGFloat, vertical: CGFloat) -> VideoSwipe? {
        guard abs(vertical) > 1.25 * abs(horizontal) else { return nil }
        if vertical <= -65 && self == .inline { return .enterFullscreen }
        if vertical >= 70 {
            return isFullscreen ? .exitFullscreen : .dismissPlayer
        }
        return nil
    }

    /// Collapses the expanded queue shelf only on a deliberate downward vertical drag so horizontal carousel scrolling never dismisses it.
    static func shouldCollapseShelf(horizontal: CGFloat, vertical: CGFloat) -> Bool {
        vertical >= 28 && abs(vertical) > 1.25 * abs(horizontal)
    }

    /// Maps physical device orientation changes into watch layout state.
    func layoutForDeviceRotation(isLandscape: Bool, portraitFullscreenActive: Bool) -> IOSWatchLayout {
        if isLandscape {
            return .landscapeFullscreen
        }
        return portraitFullscreenActive ? .portraitFullscreen : .inline
    }
}

nonisolated struct WatchHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    let section: LibrarySection
    var item: StreamItem
    var episode: StreamItem?
    var seasonNumber: String?
    var positionSeconds: Double
    var durationSeconds: Double
    var hiddenFromContinueWatching: Bool = false
    var watchedAt: Date
    var episodePositions: [String: Double] = [:]
    var completedEpisodeIDs: Set<String> = []
    var episodeWatchedDates: [String: Date] = [:]
    var episodeWatchedTombstones: [String: Date] = [:]
    var manuallyMarkedWatched: Bool = false
    /// Episodes that existed when the whole series was marked watched; anything else is new.
    var markedWatchedEpisodeIDs: Set<String>? = nil
    /// Episode count when the series was removed from Up Next, so other devices don't announce those episodes again.
    var removedAtEpisodeCount: Int? = nil
    /// When a scan put a new episode in Up Next. Only affects ordering: `watchedAt` stays the user's last activity, so
    /// anything they really did to the series wins when devices sync.
    var queuedAt: Date? = nil
    var isQueuedNextEpisode: Bool = false

    enum CodingKeys: String, CodingKey {
        case section, item, episode, seasonNumber, positionSeconds, durationSeconds, hiddenFromContinueWatching, watchedAt, episodePositions, completedEpisodeIDs, episodeWatchedDates, episodeWatchedTombstones, manuallyMarkedWatched, markedWatchedEpisodeIDs, removedAtEpisodeCount, queuedAt, isQueuedNextEpisode
    }

    init(
        section: LibrarySection,
        item: StreamItem,
        episode: StreamItem?,
        seasonNumber: String?,
        positionSeconds: Double,
        durationSeconds: Double,
        hiddenFromContinueWatching: Bool = false,
        watchedAt: Date,
        episodePositions: [String: Double] = [:],
        completedEpisodeIDs: Set<String> = [],
        episodeWatchedDates: [String: Date] = [:],
        episodeWatchedTombstones: [String: Date] = [:],
        manuallyMarkedWatched: Bool = false,
        isQueuedNextEpisode: Bool = false
    ) {
        self.section = section
        self.item = item
        self.episode = episode
        self.seasonNumber = seasonNumber
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.hiddenFromContinueWatching = hiddenFromContinueWatching
        self.watchedAt = watchedAt
        self.episodePositions = episodePositions
        self.completedEpisodeIDs = completedEpisodeIDs
        self.episodeWatchedDates = episodeWatchedDates
        self.episodeWatchedTombstones = episodeWatchedTombstones
        self.manuallyMarkedWatched = manuallyMarkedWatched
        self.isQueuedNextEpisode = isQueuedNextEpisode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        section = try c.decode(LibrarySection.self, forKey: .section)
        item = try c.decode(StreamItem.self, forKey: .item)
        episode = try c.decodeIfPresent(StreamItem.self, forKey: .episode)
        seasonNumber = try c.decodeIfPresent(String.self, forKey: .seasonNumber)
        positionSeconds = try c.decode(Double.self, forKey: .positionSeconds)
        durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        hiddenFromContinueWatching = try c.decodeIfPresent(Bool.self, forKey: .hiddenFromContinueWatching) ?? false
        watchedAt = try c.decode(Date.self, forKey: .watchedAt)
        episodePositions = try c.decodeIfPresent([String: Double].self, forKey: .episodePositions) ?? [:]
        completedEpisodeIDs = try c.decodeIfPresent(Set<String>.self, forKey: .completedEpisodeIDs) ?? []
        episodeWatchedDates = try c.decodeIfPresent([String: Date].self, forKey: .episodeWatchedDates) ?? [:]
        episodeWatchedTombstones = try c.decodeIfPresent([String: Date].self, forKey: .episodeWatchedTombstones) ?? [:]
        manuallyMarkedWatched = try c.decodeIfPresent(Bool.self, forKey: .manuallyMarkedWatched) ?? false
        markedWatchedEpisodeIDs = try c.decodeIfPresent(Set<String>.self, forKey: .markedWatchedEpisodeIDs)
        removedAtEpisodeCount = try c.decodeIfPresent(Int.self, forKey: .removedAtEpisodeCount)
        queuedAt = try c.decodeIfPresent(Date.self, forKey: .queuedAt)
        isQueuedNextEpisode = try c.decodeIfPresent(Bool.self, forKey: .isQueuedNextEpisode) ?? false
    }

    var id: String { "\(section.id)-\(item.id)" }
    var playableItem: StreamItem { episode ?? item }
    var sortDate: Date { max(watchedAt, queuedAt ?? .distantPast) }

    /// One scan can queue several series at the same moment; the ID keeps their order identical on every device.
    func sortsBefore(_ other: WatchHistoryEntry) -> Bool {
        sortDate == other.sortDate ? id < other.id : sortDate > other.sortDate
    }

    var progress: Double? {
        guard durationSeconds > 0 else { return nil }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    /// Watching past 90% treats remaining runtime as end credits so finished titles don't linger in Continue Watching.
    static let completionThreshold: Double = 0.90

    var isCompleted: Bool {
        guard durationSeconds >= 60 else { return false }
        return (positionSeconds / durationSeconds) >= Self.completionThreshold
    }

    func isEpisodeWatched(_ episodeID: String) -> Bool {
        if completedEpisodeIDs.contains(episodeID) { return true }
        if playableItem.id == episodeID && isCompleted { return true }
        return section == .series && manuallyMarkedWatched
    }

    var isContinueWatchingCandidate: Bool {
        guard !isCompleted && !hiddenFromContinueWatching else { return false }
        if positionSeconds >= 10 { return true }
        return section == .series && episode != nil && isQueuedNextEpisode
    }

    var resumeSeconds: Double {
        guard !isCompleted, positionSeconds >= 10 else { return 0 }
        return positionSeconds
    }

    /// Returns unfinished resume position for a specific episode (or the movie itself), or `0` if unstarted/completed.
    func resumeSeconds(forEpisodeID episodeID: String) -> Double {
        if playableItem.id == episodeID {
            return resumeSeconds
        }
        guard section == .series, let saved = episodePositions[episodeID], saved >= 10 else {
            return 0
        }
        return saved
    }

    var subtitle: String {
        var parts: [String] = []
        if section == .series, let episode {
            if let seasonNumber, !seasonNumber.isEmpty {
                if let epNum = episode.episodeNumber {
                    parts.append("S\(seasonNumber) · EP \(epNum)")
                } else {
                    parts.append("Season \(seasonNumber)")
                }
            } else if let epNum = episode.episodeNumber {
                parts.append("EP \(epNum)")
            }
            let epTitle = episode.episodeTitle()
            if !parts.contains(epTitle) {
                parts.append(epTitle)
            }
        }
        if isCompleted {
            parts.append("Watched")
        } else if durationSeconds > positionSeconds + 60, positionSeconds >= 5 {
            let remainingMinutes = max(1, Int(((durationSeconds - positionSeconds) / 60).rounded()))
            parts.append("\(remainingMinutes)m left")
        } else if positionSeconds >= 5 {
            parts.append("At \(PlaybackClock.format(positionSeconds))")
        }
        return parts.isEmpty ? section.rawValue : parts.joined(separator: " · ")
    }
}

nonisolated enum PlaybackClock {
    static func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}

nonisolated enum WatchHistory {
    static let maxEntries = 40
    static let maxSavedEpisodePositions = 20

    private static func trimmedEpisodePositions(_ map: [String: Double], keeping priorityID: String?) -> [String: Double] {
        guard map.count > maxSavedEpisodePositions else { return map }
        var copy = map
        for key in copy.keys where key != priorityID {
            if copy.count <= maxSavedEpisodePositions { break }
            copy.removeValue(forKey: key)
        }
        return copy
    }

    static func recordingStart(
        in entries: [WatchHistoryEntry],
        section: LibrarySection,
        item: StreamItem,
        episode: StreamItem? = nil,
        seasonNumber: String? = nil,
        now: Date = Date()
    ) -> [WatchHistoryEntry] {
        guard section == .movies || section == .series else { return entries }
        let entryID = "\(section.id)-\(item.id)"
        let targetPlayableID = (episode ?? item).id
        let existing = entries.first { $0.id == entryID }
        let keepProgress = existing?.playableItem.id == targetPlayableID && !(existing?.isCompleted ?? false)

        var episodeMap = existing?.episodePositions ?? [:]
        var completedEpisodes = existing?.completedEpisodeIDs ?? []
        var watchedDates = existing?.episodeWatchedDates ?? [:]
        var tombstones = existing?.episodeWatchedTombstones ?? [:]
        if let existing {
            for epID in completedEpisodes where watchedDates[epID] == nil {
                watchedDates[epID] = existing.watchedAt
            }
        }
        if section == .series, let existing {
            let prevID = existing.playableItem.id
            if existing.isCompleted {
                episodeMap.removeValue(forKey: prevID)
                completedEpisodes.insert(prevID)
                watchedDates[prevID] = watchedDates[prevID] ?? existing.watchedAt
                tombstones.removeValue(forKey: prevID)
            } else if existing.positionSeconds >= 3 {
                episodeMap[prevID] = existing.positionSeconds
            }
            episodeMap = trimmedEpisodePositions(episodeMap, keeping: targetPlayableID)
        }

        let restoredPosition: Double
        let restoredDuration: Double
        if keepProgress {
            restoredPosition = existing?.positionSeconds ?? 0
            restoredDuration = existing?.durationSeconds ?? 0
        } else if section == .series, let savedPos = episodeMap[targetPlayableID], savedPos >= 3 {
            restoredPosition = savedPos
            restoredDuration = 0
        } else {
            restoredPosition = 0
            restoredDuration = 0
        }

        let mergedItem: StreamItem
        if var updated = Optional(item), updated.artwork == nil, let existingArtwork = existing?.item.artwork {
            updated.artwork = existingArtwork
            mergedItem = updated
        } else {
            mergedItem = item
        }

        let keepQueuedNext = section == .series
            && episode != nil
            && (existing?.isQueuedNextEpisode == true
                || existing?.isContinueWatchingCandidate == true
                || existing?.isCompleted == true
                || !completedEpisodes.isEmpty
                || (existing != nil && existing?.playableItem.id != targetPlayableID))

        let updatedEntry = WatchHistoryEntry(
            section: section,
            item: mergedItem,
            episode: section == .series ? episode : nil,
            seasonNumber: section == .series ? (seasonNumber ?? (keepProgress ? existing?.seasonNumber : nil)) : nil,
            positionSeconds: restoredPosition,
            durationSeconds: restoredDuration,
            hiddenFromContinueWatching: false,
            watchedAt: now,
            episodePositions: episodeMap,
            completedEpisodeIDs: completedEpisodes,
            episodeWatchedDates: watchedDates,
            episodeWatchedTombstones: tombstones,
            isQueuedNextEpisode: keepQueuedNext
        )
        let remaining = entries.filter { $0.id != entryID }
        return Array(([updatedEntry] + remaining).prefix(maxEntries))
    }

    /// Returns the next unwatched episode after `currentID` in `queue`, falling back to the earliest earlier
    /// unwatched episode before returning `nil` (so `nil` strictly means every other queued episode is watched).
    static func nextUnwatchedEpisode(
        after currentID: String,
        in queue: [StreamItem],
        entry: WatchHistoryEntry?,
        allowWrap: Bool = true
    ) -> StreamItem? {
        guard let idx = queue.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
        if idx + 1 < queue.count,
           let after = queue[(idx + 1)...].first(where: { entry?.isEpisodeWatched($0.id) != true }) {
            return after
        }
        guard allowWrap else { return nil }
        return queue[..<idx].first { entry?.isEpisodeWatched($0.id) != true }
    }

    static func updatingProgress(
        in entries: [WatchHistoryEntry],
        section: LibrarySection,
        itemID: String,
        episodeID: String? = nil,
        positionSeconds: Double,
        durationSeconds: Double,
        nextEpisode: StreamItem? = nil,
        nextSeasonNumber: String? = nil,
        now: Date = Date()
    ) -> [WatchHistoryEntry] {
        guard section == .movies || section == .series else { return entries }
        let entryID = "\(section.id)-\(itemID)"
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return entries }
        if let episodeID, entries[index].playableItem.id != episodeID {
            return entries
        }

        var updated = entries
        var entry = updated[index]
        let previousWatchedAt = entry.watchedAt
        for epID in entry.completedEpisodeIDs where entry.episodeWatchedDates[epID] == nil {
            entry.episodeWatchedDates[epID] = previousWatchedAt
        }
        let activeEpisodeID = entry.playableItem.id
        entry.positionSeconds = max(0, positionSeconds)
        if durationSeconds > 0 {
            entry.durationSeconds = durationSeconds
        }
        entry.watchedAt = now
        if entry.positionSeconds >= 10 {
            entry.isQueuedNextEpisode = false
        }

        if section == .series {
            if entry.isCompleted {
                entry.episodePositions.removeValue(forKey: activeEpisodeID)
                entry.completedEpisodeIDs.insert(activeEpisodeID)
                entry.episodeWatchedDates[activeEpisodeID] = now
                entry.episodeWatchedTombstones.removeValue(forKey: activeEpisodeID)
            } else if entry.positionSeconds >= 10 {
                entry.episodePositions[activeEpisodeID] = entry.positionSeconds
                entry.episodePositions = trimmedEpisodePositions(entry.episodePositions, keeping: activeEpisodeID)
            }
        }

        if section == .series, entry.isCompleted, let nextEpisode, !entry.completedEpisodeIDs.contains(nextEpisode.id) {
            entry.episode = nextEpisode
            if let nextSeasonNumber {
                entry.seasonNumber = nextSeasonNumber
            }
            entry.positionSeconds = entry.episodePositions[nextEpisode.id].flatMap { $0 >= 10 ? $0 : nil } ?? 0
            entry.durationSeconds = 0
            entry.hiddenFromContinueWatching = false
            entry.isQueuedNextEpisode = true
        }

        updated[index] = entry
        return updated
    }

    static func settingEpisodeWatched(
        in entries: [WatchHistoryEntry],
        series: StreamItem,
        episode: StreamItem,
        seasonNumber: String? = nil,
        watched: Bool,
        allEpisodes: [StreamItem] = [],
        seasonForEpisode: (StreamItem) -> String? = { _ in nil },
        now: Date = Date()
    ) -> [WatchHistoryEntry] {
        settingEpisodesWatched(
            in: entries,
            series: series,
            episodes: [episode],
            seasonNumber: seasonNumber,
            watched: watched,
            allEpisodes: allEpisodes,
            seasonForEpisode: seasonForEpisode,
            now: now
        )
    }

    static func settingEpisodesWatched(
        in entries: [WatchHistoryEntry],
        series: StreamItem,
        episodes targetEpisodes: [StreamItem],
        seasonNumber: String? = nil,
        watched: Bool,
        allEpisodes: [StreamItem] = [],
        seasonForEpisode: (StreamItem) -> String? = { _ in nil },
        now: Date = Date()
    ) -> [WatchHistoryEntry] {
        guard !targetEpisodes.isEmpty else { return entries }
        let targetIDs = Set(targetEpisodes.map(\.id))
        let entryID = "\(LibrarySection.series.id)-\(series.id)"
        let existingIndex = entries.firstIndex(where: { $0.id == entryID })
        let existing = existingIndex.map { entries[$0] }

        if watched {
            var episodeMap = existing?.episodePositions ?? [:]
            var completed = existing?.completedEpisodeIDs ?? []
            var watchedDates = existing?.episodeWatchedDates ?? [:]
            var tombstones = existing?.episodeWatchedTombstones ?? [:]
            if let existing {
                for epID in completed where watchedDates[epID] == nil {
                    watchedDates[epID] = existing.watchedAt
                }
            }
            for id in targetIDs {
                episodeMap.removeValue(forKey: id)
                watchedDates[id] = now
                tombstones.removeValue(forKey: id)
            }
            completed.formUnion(targetIDs)

            // If user is actively mid-way through a different episode outside the marked set, preserve their resume position
            if var current = existing,
               !targetIDs.contains(current.playableItem.id),
               current.positionSeconds >= 10,
               !current.isCompleted {
                current.episodePositions = episodeMap
                current.completedEpisodeIDs = completed
                current.episodeWatchedDates = watchedDates
                current.episodeWatchedTombstones = tombstones
                current.watchedAt = now
                var updated = entries
                updated[existingIndex!] = current
                return updated
            }

            let lastTarget: StreamItem = {
                if let lastIdx = allEpisodes.lastIndex(where: { targetIDs.contains($0.id) }) {
                    return allEpisodes[lastIdx]
                }
                return targetEpisodes.last!
            }()

            let nextUnwatched: StreamItem? = {
                if let idx = allEpisodes.firstIndex(where: { $0.id == lastTarget.id }),
                   let after = allEpisodes[(idx + 1)...].first(where: { !completed.contains($0.id) }) {
                    return after
                }
                return allEpisodes.first { !completed.contains($0.id) }
            }()

            let mergedSeries: StreamItem = {
                var copy = series
                if copy.artwork == nil, let art = existing?.item.artwork {
                    copy.artwork = art
                }
                return copy
            }()

            let updatedEntry: WatchHistoryEntry
            if let next = nextUnwatched {
                let nextPos = episodeMap[next.id].flatMap { $0 >= 10 ? $0 : nil } ?? 0
                updatedEntry = WatchHistoryEntry(
                    section: .series,
                    item: mergedSeries,
                    episode: next,
                    seasonNumber: seasonForEpisode(next) ?? seasonNumber ?? existing?.seasonNumber,
                    positionSeconds: nextPos,
                    durationSeconds: 0,
                    hiddenFromContinueWatching: false,
                    watchedAt: now,
                    episodePositions: episodeMap,
                    completedEpisodeIDs: completed,
                    episodeWatchedDates: watchedDates,
                    episodeWatchedTombstones: tombstones,
                    manuallyMarkedWatched: false,
                    isQueuedNextEpisode: true
                )
            } else {
                updatedEntry = WatchHistoryEntry(
                    section: .series,
                    item: mergedSeries,
                    episode: lastTarget,
                    seasonNumber: seasonForEpisode(lastTarget) ?? seasonNumber ?? existing?.seasonNumber,
                    positionSeconds: 3600,
                    durationSeconds: 3600,
                    hiddenFromContinueWatching: false,
                    watchedAt: now,
                    episodePositions: episodeMap,
                    completedEpisodeIDs: completed,
                    episodeWatchedDates: watchedDates,
                    episodeWatchedTombstones: tombstones,
                    manuallyMarkedWatched: false,
                    isQueuedNextEpisode: false
                )
            }

            let remaining = entries.filter { $0.id != entryID }
            return Array(([updatedEntry] + remaining).prefix(maxEntries))
        } else {
            guard let existingIndex, var current = existing else { return entries }
            let previousWatchedAt = current.watchedAt
            var completed = current.completedEpisodeIDs
            for epID in completed where current.episodeWatchedDates[epID] == nil {
                current.episodeWatchedDates[epID] = previousWatchedAt
            }
            if current.manuallyMarkedWatched {
                for ep in allEpisodes where !targetIDs.contains(ep.id) {
                    completed.insert(ep.id)
                    current.episodeWatchedDates[ep.id] = current.episodeWatchedDates[ep.id] ?? current.watchedAt
                }
                current.manuallyMarkedWatched = false
            }
            completed.subtract(targetIDs)
            current.completedEpisodeIDs = completed
            for id in targetIDs {
                current.episodePositions.removeValue(forKey: id)
                current.episodeWatchedDates.removeValue(forKey: id)
                current.episodeWatchedTombstones[id] = now
            }
            current.watchedAt = now

            if targetIDs.contains(current.playableItem.id) || current.isCompleted {
                let firstTarget = allEpisodes.first(where: { targetIDs.contains($0.id) }) ?? targetEpisodes.first!
                current.episode = firstTarget
                current.seasonNumber = seasonForEpisode(firstTarget) ?? seasonNumber ?? current.seasonNumber
                current.positionSeconds = 0
                current.durationSeconds = 0
                current.hiddenFromContinueWatching = false
                current.isQueuedNextEpisode = true
            }

            var updated = entries
            updated[existingIndex] = current
            return updated
        }
    }

    /// Puts the first of `newEpisodes` back in Up Next for a series the user had finished, keeping older episodes watched.
    /// The entry lands just behind the most recent title so it never replaces what the user is currently watching.
    static func queueingNewEpisodes(
        in entries: [WatchHistoryEntry],
        series: StreamItem,
        newEpisodes: [StreamItem],
        allEpisodes: [StreamItem],
        isMarkedWatched: Bool = true,
        notBefore: Date? = nil,
        seasonForEpisode: (StreamItem) -> String? = { _ in nil },
        now: Date = Date()
    ) -> [WatchHistoryEntry] {
        guard let first = newEpisodes.first else { return entries }
        let entryID = "\(LibrarySection.series.id)-\(series.id)"
        let existing = entries.first { $0.id == entryID }
        let newIDs = Set(newEpisodes.map(\.id))

        var completed = existing?.completedEpisodeIDs ?? []
        if let existing, existing.isCompleted, !existing.manuallyMarkedWatched {
            completed.insert(existing.playableItem.id)
        }
        if isMarkedWatched || existing == nil || existing?.manuallyMarkedWatched == true {
            // The whole series counted as watched, so older episodes stay watched even if history never recorded them.
            completed.formUnion(allEpisodes.map(\.id).filter { existing?.episodeWatchedTombstones[$0] == nil })
        }
        completed.subtract(newIDs)
        var watchedDates = existing?.episodeWatchedDates ?? [:]
        for id in completed where watchedDates[id] == nil {
            watchedDates[id] = existing?.watchedAt ?? .distantPast
        }

        var remaining = entries.filter { $0.id != entryID }
        // Just newer than the finished entry it came from, so it replaces that on every device but loses to anything the
        // user does. A series that aged out of history was last watched before everything still in it.
        let afterClear = notBefore?.addingTimeInterval(1)
        let watchedAt: Date = if let existing {
            max(existing.watchedAt.addingTimeInterval(1), afterClear ?? .distantPast)
        } else {
            afterClear ?? remaining.last { !$0.manuallyMarkedWatched }?.watchedAt.addingTimeInterval(-1) ?? now
        }
        let behindLatest = remaining.first { !$0.manuallyMarkedWatched }?.sortDate.addingTimeInterval(-1) ?? now

        var item = series
        if item.artwork == nil { item.artwork = existing?.item.artwork }
        let positions = existing?.episodePositions ?? [:]
        var queued = WatchHistoryEntry(
            section: .series,
            item: item,
            episode: first,
            seasonNumber: seasonForEpisode(first) ?? existing?.seasonNumber,
            positionSeconds: positions[first.id].flatMap { $0 >= 10 ? $0 : nil } ?? 0,
            durationSeconds: 0,
            watchedAt: watchedAt,
            episodePositions: positions,
            completedEpisodeIDs: completed,
            episodeWatchedDates: watchedDates,
            episodeWatchedTombstones: existing?.episodeWatchedTombstones ?? [:],
            isQueuedNextEpisode: true
        )
        queued.queuedAt = min(now, behindLatest)
        let index = remaining.firstIndex { $0.manuallyMarkedWatched || queued.sortsBefore($0) } ?? remaining.endIndex
        remaining.insert(queued, at: index)
        return Array(remaining.prefix(max(maxEntries, entries.count)))
    }

    static func removing(in entries: [WatchHistoryEntry], id: String) -> [WatchHistoryEntry] {
        entries.filter { $0.id != id }
    }

    /// Appends a manually marked "Already Watched" title to the end of watch history with `watchedAt: now` and
    /// `manuallyMarkedWatched = true` so it wins cross-device sync over stale unfinished progress while always sorting after real watch history.
    static func appendingAlreadyWatched(
        in entries: [WatchHistoryEntry],
        section: LibrarySection,
        item: StreamItem,
        clearedAt: Date? = nil,
        now: Date = Date(),
        limit: Int = 50
    ) -> [WatchHistoryEntry] {
        guard section == .movies || section == .series else { return entries }
        let entryID = "\(section.id)-\(item.id)"
        var remaining = entries.filter { $0.id != entryID }
        let effectiveDate = clearedAt.map { max(now, $0.addingTimeInterval(1)) } ?? now
        let completed = WatchHistoryEntry(
            section: section,
            item: item,
            episode: nil,
            seasonNumber: nil,
            positionSeconds: 3600,
            durationSeconds: 3600,
            hiddenFromContinueWatching: true,
            watchedAt: effectiveDate,
            manuallyMarkedWatched: true
        )
        remaining.append(completed)
        return Array(remaining.prefix(limit))
    }

    static func hidingFromContinueWatching(in entries: [WatchHistoryEntry], id: String, episodeCount: Int? = nil) -> [WatchHistoryEntry] {
        entries.map { entry in
            guard entry.id == id else { return entry }
            var copy = entry
            copy.hiddenFromContinueWatching = true
            copy.removedAtEpisodeCount = episodeCount
            return copy
        }
    }

    static func continueWatching(from entries: [WatchHistoryEntry]) -> [WatchHistoryEntry] {
        entries.filter(\.isContinueWatchingCandidate)
    }
}

nonisolated struct FavouriteEntry: Identifiable, Codable, Hashable, Sendable {
    let section: LibrarySection
    var item: StreamItem
    var addedAt: Date

    var id: String { "\(section.id)-\(item.id)" }
}

nonisolated enum FavouriteList {
    static func contains(_ entries: [FavouriteEntry], section: LibrarySection, itemID: String) -> Bool {
        let id = "\(section.id)-\(itemID)"
        return entries.contains { $0.id == id }
    }

    static func toggling(
        in entries: [FavouriteEntry],
        section: LibrarySection,
        item: StreamItem,
        now: Date = Date()
    ) -> [FavouriteEntry] {
        let id = "\(section.id)-\(item.id)"
        if entries.contains(where: { $0.id == id }) {
            return entries.filter { $0.id != id }
        }
        return [FavouriteEntry(section: section, item: item, addedAt: now)] + entries
    }
}

nonisolated struct WatchLaterEntry: Identifiable, Codable, Hashable, Sendable {
    let section: LibrarySection
    var item: StreamItem
    var addedAt: Date

    var id: String { "\(section.id)-\(item.id)" }
}

nonisolated enum WatchLaterList {
    static func contains(_ entries: [WatchLaterEntry], section: LibrarySection, itemID: String) -> Bool {
        let id = "\(section.id)-\(itemID)"
        return entries.contains { $0.id == id }
    }

    static func toggling(
        in entries: [WatchLaterEntry],
        section: LibrarySection,
        item: StreamItem,
        now: Date = Date()
    ) -> [WatchLaterEntry] {
        guard section == .movies || section == .series else { return entries }
        let id = "\(section.id)-\(item.id)"
        if entries.contains(where: { $0.id == id }) {
            return entries.filter { $0.id != id }
        }
        return [WatchLaterEntry(section: section, item: item, addedAt: now)] + entries
    }

    static func removing(
        in entries: [WatchLaterEntry],
        section: LibrarySection,
        itemID: String
    ) -> [WatchLaterEntry] {
        let id = "\(section.id)-\(itemID)"
        return entries.filter { $0.id != id }
    }
}

nonisolated struct DownloadedMediaItem: Identifiable, Codable, Hashable, Sendable {
    var id: String
    let section: LibrarySection
    var item: StreamItem
    var parentSeries: StreamItem?
    var seasonNumber: String?
    var fileName: String
    var artworkFileName: String?
    var fileSizeBytes: Int64
    var downloadedAt: Date
    var providerScopeKey: String? = nil
    var isDetachedOffline: Bool = false

    init(
        id: String,
        section: LibrarySection,
        item: StreamItem,
        parentSeries: StreamItem? = nil,
        seasonNumber: String? = nil,
        fileName: String,
        artworkFileName: String? = nil,
        fileSizeBytes: Int64,
        downloadedAt: Date,
        providerScopeKey: String? = nil,
        isDetachedOffline: Bool = false
    ) {
        self.id = id
        self.section = section
        self.item = item
        self.parentSeries = parentSeries
        self.seasonNumber = seasonNumber
        self.fileName = fileName
        self.artworkFileName = artworkFileName
        self.fileSizeBytes = fileSizeBytes
        self.downloadedAt = downloadedAt
        self.providerScopeKey = providerScopeKey
        self.isDetachedOffline = isDetachedOffline
    }

    enum CodingKeys: String, CodingKey {
        case id, section, item, parentSeries, seasonNumber, fileName, artworkFileName, fileSizeBytes, downloadedAt, providerScopeKey, isDetachedOffline
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        section = try c.decode(LibrarySection.self, forKey: .section)
        item = try c.decode(StreamItem.self, forKey: .item)
        parentSeries = try c.decodeIfPresent(StreamItem.self, forKey: .parentSeries)
        seasonNumber = try c.decodeIfPresent(String.self, forKey: .seasonNumber)
        fileName = try c.decode(String.self, forKey: .fileName)
        artworkFileName = try c.decodeIfPresent(String.self, forKey: .artworkFileName)
        fileSizeBytes = try c.decode(Int64.self, forKey: .fileSizeBytes)
        downloadedAt = try c.decode(Date.self, forKey: .downloadedAt)
        providerScopeKey = try c.decodeIfPresent(String.self, forKey: .providerScopeKey)
        isDetachedOffline = try c.decodeIfPresent(Bool.self, forKey: .isDetachedOffline) ?? false
    }

    var displayTitle: String {
        if section == .series, let parent = parentSeries {
            let ep = item.episodeTitle()
            return ep.localizedStandardContains(parent.name) ? ep : "\(parent.name) · \(ep)"
        }
        return item.name
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, fileSizeBytes), countStyle: .file)
    }

    static func entryID(section: LibrarySection, itemID: String) -> String {
        "\(section.id)-\(itemID)"
    }

    /// Removes all provider-scoped stream URLs, panel IDs, and remote artwork URLs while keeping
    /// the local offline file, local cached artwork, and display title intact.
    /// Marks the item detached so it can never hijack a colliding item ID from a different provider.
    func strippingProviderLinks() -> DownloadedMediaItem {
        func sanitize(_ src: StreamItem, offlineID: String) -> StreamItem {
            StreamItem(
                id: offlineID,
                name: src.name,
                streamID: nil,
                categoryID: nil,
                containerExtension: src.containerExtension,
                episodeNumber: src.episodeNumber,
                directSource: nil,
                artwork: nil,
                backdrop: nil,
                rating: src.rating,
                addedTimestamp: src.addedTimestamp,
                releaseYear: src.releaseYear,
                genreText: src.genreText,
                country: src.country,
                epgChannelID: nil,
                tvArchive: nil,
                tvArchiveDurationDays: nil,
                catchupSourceTemplate: nil
            )
        }
        var copy = self
        let detachedID = id.hasPrefix("offline-") ? id : "offline-\(id)"
        let offlineItemID = item.id.hasPrefix("offline-") ? item.id : "offline-\(id)"
        copy.id = detachedID
        copy.item = sanitize(item, offlineID: offlineItemID)
        copy.parentSeries = parentSeries.map { p in
            // Use a stable show-level offline ID derived from the series ID so downloaded episodes of the same show stay grouped in playback queues
            let offlineParentID = p.id.hasPrefix("offline-series-") ? p.id : "offline-series-\(p.id)"
            return sanitize(p, offlineID: offlineParentID)
        }
        copy.providerScopeKey = nil
        copy.isDetachedOffline = true
        return copy
    }
}

nonisolated enum DownloadFilePolicy {
    private static let unsupportedExtensions: Set<String> = ["m3u8", "m3u", "mpd", "ism", "pls"]

    static func isDownloadableURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        if unsupportedExtensions.contains(ext) {
            return false
        }
        return true
    }

    static func preferredExtension(for url: URL, containerExtension: String?) -> String {
        let urlExt = url.pathExtension.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !urlExt.isEmpty && !unsupportedExtensions.contains(urlExt) && urlExt.count <= 5 {
            return urlExt
        }
        if let raw = containerExtension?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty && !unsupportedExtensions.contains(raw) && raw.count <= 5 {
            return raw
        }
        return "mp4"
    }

    static func safeFileName(entryID: String, extension ext: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = entryID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return "\(String(cleaned)).\(ext)"
    }
}

nonisolated struct TopShelfPlayPayload: Codable, Hashable, Sendable {
    enum Action: String, Codable, Hashable, Sendable {
        case play
        case openSeries
        case openMovie
        case playSomething
        case openTVGuide
        case openSearch
        case openHub
        case openSection
    }

    let action: Action
    let section: LibrarySection
    let item: StreamItem
    var episode: StreamItem?
    var seasonNumber: String?
    var resumeSeconds: Double = 0
    var hubID: String? = nil
    var providerScopeKey: String? = nil

    var isQuickNavigation: Bool {
        switch action {
        case .playSomething, .openTVGuide, .openSearch, .openHub, .openSection:
            return true
        case .play, .openMovie, .openSeries:
            return false
        }
    }

    /// Ensures item-backed Top Shelf deep links from a previous provider can never open or play after a switch.
    func isValidForProvider(scopeKey activeScopeKey: String) -> Bool {
        if isQuickNavigation { return true }
        guard !activeScopeKey.isEmpty else { return false }
        guard let stamped = providerScopeKey, !stamped.isEmpty else { return false }
        return stamped == activeScopeKey
    }

    static func makeQuickURL(action: Action, section: LibrarySection? = nil, hubID: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "ozotv"
        components.host = "open"
        var items = [URLQueryItem(name: "quick", value: action.rawValue)]
        if let section {
            items.append(URLQueryItem(name: "section", value: section.id))
        }
        if let hubID, !hubID.isEmpty {
            items.append(URLQueryItem(name: "hub", value: hubID))
        }
        components.queryItems = items
        return components.url
    }

    func makeURL() -> URL? {
        if action == .playSomething || action == .openTVGuide || action == .openSearch || action == .openHub || action == .openSection {
            return Self.makeQuickURL(action: action, section: action == .openSection ? section : nil, hubID: hubID)
        }
        // Strip non-playback metadata so deep-link URLs and Keychain Top Shelf snapshots stay compact
        func slim(_ src: StreamItem) -> StreamItem {
            StreamItem(
                id: src.id,
                name: src.name,
                streamID: src.streamID,
                categoryID: src.categoryID,
                containerExtension: src.containerExtension,
                episodeNumber: src.episodeNumber,
                directSource: src.directSource,
                artwork: src.artwork
            )
        }
        let compact = TopShelfPlayPayload(
            action: action,
            section: section,
            item: slim(item),
            episode: episode.map(slim),
            seasonNumber: seasonNumber,
            resumeSeconds: resumeSeconds,
            hubID: hubID,
            providerScopeKey: providerScopeKey
        )
        guard let data = try? JSONEncoder().encode(compact) else { return nil }
        let base64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var components = URLComponents()
        components.scheme = "ozotv"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "payload", value: base64)]
        return components.url
    }

    static func decode(from url: URL) -> TopShelfPlayPayload? {
        guard url.scheme?.lowercased() == "ozotv",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        if let quickRaw = components.queryItems?.first(where: { $0.name == "quick" })?.value,
           let quickAction = Action(rawValue: quickRaw) {
            let hub = components.queryItems?.first(where: { $0.name == "hub" })?.value
            let secRaw = components.queryItems?.first(where: { $0.name == "section" })?.value
            let resolvedSection = secRaw.flatMap { id in LibrarySection.allCases.first(where: { $0.id == id }) } ?? .movies
            return TopShelfPlayPayload(
                action: quickAction,
                section: resolvedSection,
                item: StreamItem(id: "quick-\(quickRaw)-\(resolvedSection.id)", name: quickRaw),
                hubID: hub
            )
        }
        guard var encoded = components.queryItems?.first(where: { $0.name == "payload" })?.value,
              !encoded.isEmpty else {
            return nil
        }
        encoded = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = encoded.count % 4
        if remainder > 0 {
            encoded += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return try? JSONDecoder().decode(TopShelfPlayPayload.self, from: data)
    }
}

nonisolated struct TopShelfEntry: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var title: String
    var contextTitle: String
    var summary: String?
    var artworkURL: URL?
    var backdropURL: URL? = nil
    var previewVideoURL: URL?
    var playURL: URL
    var displayURL: URL?
    var snapshotJPEG: Data?
    var genre: String? = nil
    var durationSeconds: Double? = nil
    var releaseYear: Int? = nil
    var ratingText: String? = nil
    var cast: [String]? = nil
    var director: String? = nil
    var categoryName: String? = nil
    var statusText: String? = nil
    var qualityTags: [String]? = nil
    var isLive: Bool? = nil
    var playbackProgress: Double? = nil
    var group: String? = nil // "continue", "picked", "live", "watchLater", "favourites", "featured"

    private static let trustedArtworkCDNHosts = [
        "tmdb.org", "media-amazon.com", "imdb.com", "imgur.com",
        "wikimedia.org", "wikipedia.org", "tvmaze.com", "mzstatic.com", "githubusercontent.com"
    ]

    static func isTrustedArtworkCDN(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return trustedArtworkCDNHosts.contains(where: { host.contains($0) })
    }

    /// HeadBoard enforces ATS (HTTPS) with valid certs; upgrades trusted CDNs, resizes multi-MB IMDb originals, and rejects custom-port IPTV hosts.
    static func headBoardSafeImageURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        // Custom IPTV panel ports (:8080, :8443, :25461) almost always serve cleartext or self-signed certs rejected by HeadBoard
        if let port = url.port, port != 443 && port != 80 {
            return nil
        }
        var resolved: URL?
        if scheme == "https" {
            resolved = url
        } else if scheme == "http", isTrustedArtworkCDN(url) {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "https"
            comps?.port = nil
            resolved = comps?.url
        }
        guard let candidate = resolved else { return nil }
        let abs = candidate.absoluteString

        // Resize 12-megapixel (2764x4096, 2+ MB) raw IMDb posters down to crisp 780px (~120 KB) so HeadBoard never drops them
        if host.contains("media-amazon.com"), abs.hasSuffix("@._V1_.jpg") {
            let resized = String(abs.dropLast("@._V1_.jpg".count)) + "@._V1_UX780_.jpg"
            return URL(string: resized) ?? candidate
        }
        // Strip analytics query strings from Wikimedia image URLs so HeadBoard sees a clean image path
        if host.contains("wikimedia.org"), candidate.query != nil {
            var comps = URLComponents(url: candidate, resolvingAgainstBaseURL: false)
            comps?.query = nil
            return comps?.url ?? candidate
        }
        return candidate
    }

    static func previewVideoURL(for playbackURL: URL?, section: LibrarySection) -> URL? {
        guard let playbackURL else { return nil }
        let ext = playbackURL.pathExtension.lowercased()
        if section == .live {
            if ext == "m3u8" { return playbackURL }
            guard var components = URLComponents(url: playbackURL, resolvingAgainstBaseURL: false) else { return nil }
            components.path = URL(fileURLWithPath: components.path)
                .deletingPathExtension()
                .appendingPathExtension("m3u8")
                .path
            return components.url
        }
        let nativeVideoExtensions: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
        return nativeVideoExtensions.contains(ext) ? playbackURL : nil
    }

    private static let rxTag4K = try! NSRegularExpression(pattern: #"\b(?:4K|UHD|2160P)\b"#)
    private static let rxTagHD = try! NSRegularExpression(pattern: #"\b(?:FHD|HD|1080P|720P)\b"#)
    private static let rxTagDV = try! NSRegularExpression(pattern: #"\b(?:DOLBY\s*VISION|DOVI|DV)\b"#)
    private static let rxTagHDR = try! NSRegularExpression(pattern: #"\b(?:HDR10\+?|HDR)\b"#)
    private static let rxTagAtmos = try! NSRegularExpression(pattern: #"\bATMOS\b"#)
    private static let rxReleaseYear = try! NSRegularExpression(pattern: #"(?:[\(\[\s]|^)((?:19|20)\d{2})(?:[\)\]\s]|$)"#)
    private static let rxDisplayNoise: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"\b(?:DOLBY\s*VISION|DOVI|ATMOS|HDR(?:10\+?)?|2160P|1080P|720P)\b"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"^\s*[\|\-:]+\s*"#),
        try! NSRegularExpression(pattern: #"\s*[\|\-:]+\s*$"#),
        try! NSRegularExpression(pattern: #"\s+"#)
    ]
    private static let displayTrimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "|-:"))

    static func inferQualityTags(from title: String) -> [String] {
        var tags: [String] = []
        let upper = title.uppercased()
        let range = NSRange(upper.startIndex..., in: upper)
        if rxTag4K.firstMatch(in: upper, range: range) != nil {
            tags.append("4K")
        } else if rxTagHD.firstMatch(in: upper, range: range) != nil {
            tags.append("HD")
        }
        if rxTagDV.firstMatch(in: upper, range: range) != nil {
            tags.append("DV")
        } else if rxTagHDR.firstMatch(in: upper, range: range) != nil {
            tags.append("HDR")
        }
        if rxTagAtmos.firstMatch(in: upper, range: range) != nil {
            tags.append("ATMOS")
        }
        return tags
    }

    static func inferReleaseYear(from title: String) -> Int? {
        let nsRange = NSRange(title.startIndex..<title.endIndex, in: title)
        let matches = rxReleaseYear.matches(in: title, range: nsRange)
        for match in matches.reversed() {
            if let range = Range(match.range(at: 1), in: title),
               let year = Int(title[range]),
               (1920...2035).contains(year) {
                return year
            }
        }
        return nil
    }

    static func cleanDisplayTitle(_ rawTitle: String) -> String {
        var cleaned = MediaInfoParser.cleanTitleForLookup(rawTitle)
        for rx in rxDisplayNoise {
            cleaned = rx.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned), withTemplate: " ")
        }
        cleaned = cleaned.trimmingCharacters(in: displayTrimSet)
        return cleaned.isEmpty ? rawTitle : cleaned
    }

    static func formatRating(_ rating: Double?) -> String? {
        guard let rating, rating > 0 else { return nil }
        return String(format: "★ %.1f / 10", min(rating, 10.0))
    }

    mutating func applyMediaInfo(_ info: MediaInfoDetails) {
        if let backdrop = Self.headBoardSafeImageURL(info.backdropURL),
           (Self.headBoardSafeImageURL(backdropURL) == nil || (!Self.isTrustedArtworkCDN(backdropURL) && Self.isTrustedArtworkCDN(backdrop))) {
            backdropURL = backdrop
        }
        // Upgrade nil, cleartext http://, custom-port, or untrusted provider artwork to verified HTTPS CDN art
        if let art = Self.headBoardSafeImageURL(info.artwork),
           (Self.headBoardSafeImageURL(artworkURL) == nil || (!Self.isTrustedArtworkCDN(artworkURL) && Self.isTrustedArtworkCDN(art))) {
            artworkURL = art
        }
        if let plot = MediaInfoParser.nonEmpty(info.plot) {
            summary = plot
        }
        if let g = MediaInfoParser.nonEmpty(info.genre) {
            genre = g
        }
        if let y = info.releaseYear.flatMap(Int.init), (1920...2035).contains(y) {
            releaseYear = y
        }
        if let dur = MediaInfoParser.parseDurationSeconds(info.duration), dur > 0 {
            durationSeconds = dur
        }
        if let r = MediaInfoParser.cleanRating(info.rating) {
            var badge = "★ \(r)"
            if let rt = info.rottenTomatoesScore, rt > 0 {
                badge += " · 🍅 \(rt)%"
            }
            ratingText = badge
        }
        if let castRaw = MediaInfoParser.nonEmpty(info.cast) {
            let names = castRaw
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !names.isEmpty {
                cast = Array(names.prefix(3))
            }
        }
        if let dir = MediaInfoParser.nonEmpty(info.director) {
            director = dir
        }
    }
}

nonisolated struct TopShelfEnrichmentTarget: Sendable {
    let entryID: String
    let section: LibrarySection
    let item: StreamItem
}

nonisolated struct TopShelfCuratedResult: Sendable {
    let entries: [TopShelfEntry]
    let targets: [TopShelfEnrichmentTarget]
    let backupMovies: [(entry: TopShelfEntry, item: StreamItem)]
}

nonisolated struct TopShelfNewEpisodeHint: Sendable {
    let seriesID: String
    let seriesName: String
    let newCount: Int
}

nonisolated enum TopShelfCurator {
    static func curate(
        lastPlayed: TopShelfEntry?,
        continueWatching: [WatchHistoryEntry],
        favourites: [FavouriteEntry],
        watchLater: [WatchLaterEntry] = [],
        recentLiveChannels: [StreamItem] = [],
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?,
        maxItems: Int = 24,
        language: AppLanguage = .english,
        topShelfContent: String = "featured",
        restrictToFamilySafe: Bool = false,
        tasteProfile: TasteProfile = .default,
        newEpisodeHints: [TopShelfNewEpisodeHint] = [],
        providerScopeKey: String? = nil,
        now: Date = .now
    ) -> TopShelfCuratedResult {
        var entries: [TopShelfEntry] = []
        var targets: [TopShelfEnrichmentTarget] = []
        var seenIDs: Set<String> = []
        var seenContinueIDs: Set<String> = []
        var seenLiveIDs: Set<String> = []
        var seenMyListIDs: Set<String> = []
        var seenTitles: Set<String> = []

        var categoryNameMap: [LibrarySection: [String: String]] = [:]
        for (section, cats) in categories {
            categoryNameMap[section] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name) })
        }

        func categoryName(for item: StreamItem, in section: LibrarySection) -> String? {
            guard let catID = item.categoryID else { return nil }
            return categoryNameMap[section]?[catID]
        }

        func isHidden(_ item: StreamItem, in section: LibrarySection) -> Bool {
            guard let catID = item.categoryID else { return false }
            return hiddenCategoryKeys.contains("\(section.id)-\(catID)")
        }

        func reserveTitle(_ rawTitle: String) -> Bool {
            let key = TopShelfEntry.cleanDisplayTitle(rawTitle).lowercased()
            return seenTitles.insert(key).inserted
        }

        func lookupItem(entryID: String) -> (LibrarySection, StreamItem)? {
            for section in LibrarySection.allCases {
                let prefix = "\(section.id)-"
                guard entryID.hasPrefix(prefix) else { continue }
                let itemID = String(entryID.dropFirst(prefix.count))
                if let found = libraryItems[section]?.first(where: { $0.id == itemID }) {
                    return (section, found)
                }
            }
            return nil
        }

        let continueLabel = L10n.t("CONTINUE WATCHING", language: language)
        let watchLaterLabel = L10n.t("WATCH LATER", language: language)
        let yourListLabel = L10n.t("YOUR LIST", language: language)
        let featuredMovieLabel = L10n.t("FEATURED MOVIE", language: language)
        let featuredSeriesLabel = L10n.t("FEATURED SERIES", language: language)
        let liveNowLabel = L10n.t("LIVE NOW", language: language)

        // Taste affinity: categories the user already watches, favourites, watch later, or seeded in onboarding
        var preferredCategoryKeys: Set<String> = Set(tasteProfile.seedCategoryKeys).union(tasteProfile.watchedCategoryKeys.keys)
        let dismissedSet = tasteProfile.hiddenVODEntryIDs
        let continueSuppressedSet = Set(tasteProfile.dismissedItemIDs).union(tasteProfile.dislikedItemIDs)
        for entry in continueWatching {
            if let catID = entry.item.categoryID {
                preferredCategoryKeys.insert("\(entry.section.id)-\(catID)")
            }
        }
        for fav in favourites {
            if let catID = fav.item.categoryID {
                preferredCategoryKeys.insert("\(fav.section.id)-\(catID)")
            }
        }
        for saved in watchLater {
            if let catID = saved.item.categoryID {
                preferredCategoryKeys.insert("\(saved.section.id)-\(catID)")
            }
        }

        let personalOnly = topShelfContent == "personal"
        let continueLimit = min(8, maxItems)
        var addedContinue = 0

        // 1a. New Episode Radar alerts first in Up Next (exact same order & dedup as Home Up Next)
        let newEpBadge = L10n.t("NEW EPISODE", language: language)
        for hint in newEpisodeHints where entries.count < maxItems && addedContinue < continueLimit {
            let entryID = "\(LibrarySection.series.id)-\(hint.seriesID)"
            guard !continueSuppressedSet.contains(entryID) else { continue }
            guard let seriesItem = (libraryItems[.series] ?? []).first(where: { $0.id == hint.seriesID }) else { continue }
            guard seenContinueIDs.insert(entryID).inserted else { continue }
            seenIDs.insert(entryID)
            _ = reserveTitle(seriesItem.name)
            let payload = TopShelfPlayPayload(
                action: .openSeries,
                section: .series,
                item: seriesItem,
                providerScopeKey: providerScopeKey
            )
            guard let primaryURL = payload.makeURL() else { continue }
            let catName = categoryName(for: seriesItem, in: .series)
            entries.append(
                TopShelfEntry(
                    id: entryID,
                    title: TopShelfEntry.cleanDisplayTitle(seriesItem.name),
                    contextTitle: "\(newEpBadge) · +\(hint.newCount)",
                    summary: "+\(hint.newCount) \(L10n.t("New Episodes", language: language))",
                    artworkURL: seriesItem.artwork,
                    backdropURL: seriesItem.backdrop,
                    previewVideoURL: nil,
                    playURL: primaryURL,
                    displayURL: primaryURL,
                    snapshotJPEG: nil,
                    genre: catName,
                    releaseYear: TopShelfEntry.inferReleaseYear(from: seriesItem.name),
                    ratingText: TopShelfEntry.formatRating(seriesItem.rating),
                    categoryName: catName,
                    statusText: "+\(hint.newCount) \(L10n.t("NEW", language: language))",
                    qualityTags: nil,
                    isLive: false,
                    playbackProgress: nil,
                    group: "continue"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: entryID, section: .series, item: seriesItem))
            addedContinue += 1
        }

        // 1b. Up Next — Continue Watching (canonical synced Watch History order, independent of Live count)
        for entry in continueWatching where entries.count < maxItems && addedContinue < continueLimit {
            guard !continueSuppressedSet.contains(entry.id) else { continue }
            guard seenContinueIDs.insert(entry.id).inserted else { continue }
            seenIDs.insert(entry.id)
            _ = reserveTitle(entry.item.name)
            let payload = TopShelfPlayPayload(
                action: .play,
                section: entry.section,
                item: entry.item,
                episode: entry.episode,
                seasonNumber: entry.seasonNumber,
                resumeSeconds: entry.resumeSeconds,
                providerScopeKey: providerScopeKey
            )
            guard let playURL = payload.makeURL() else { continue }
            let displayURL: URL? = switch entry.section {
            case .series:
                TopShelfPlayPayload(action: .openSeries, section: .series, item: entry.item, providerScopeKey: providerScopeKey).makeURL()
            case .movies:
                TopShelfPlayPayload(action: .openMovie, section: .movies, item: entry.item, providerScopeKey: providerScopeKey).makeURL()
            case .live:
                nil
            }
            let streamURL = playbackURLProvider(entry.playableItem, entry.section)
            let catName = categoryName(for: entry.item, in: entry.section)
            let tags = TopShelfEntry.inferQualityTags(from: entry.item.name)
            entries.append(
                TopShelfEntry(
                    id: entry.id,
                    title: TopShelfEntry.cleanDisplayTitle(entry.item.name),
                    contextTitle: "\(continueLabel) · \(entry.subtitle.uppercased())",
                    summary: entry.subtitle,
                    artworkURL: entry.item.artwork ?? entry.episode?.artwork,
                    backdropURL: entry.item.backdrop,
                    previewVideoURL: TopShelfEntry.previewVideoURL(for: streamURL, section: entry.section),
                    playURL: playURL,
                    displayURL: displayURL,
                    snapshotJPEG: nil,
                    genre: catName,
                    durationSeconds: entry.durationSeconds > 60 ? entry.durationSeconds : nil,
                    releaseYear: TopShelfEntry.inferReleaseYear(from: entry.item.name),
                    ratingText: TopShelfEntry.formatRating(entry.item.rating),
                    categoryName: catName,
                    statusText: entry.subtitle,
                    qualityTags: tags.isEmpty ? nil : tags,
                    isLive: false,
                    playbackProgress: entry.progress,
                    group: "continue"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: entry.id, section: entry.section, item: entry.item))
            addedContinue += 1
        }

        // 1c. Live Now — Synced Recently Played Live channels first, then Favourite Live TV channels (deduped).
        // Fall back to device-local Live lastPlayed only on cold start before the live catalog has resolved.
        let liveFavs = favourites.filter { $0.section == .live }
        var liveCandidates: [(id: String, item: StreamItem, context: String)] = []
        for ch in recentLiveChannels {
            liveCandidates.append(("\(LibrarySection.live.id)-\(ch.id)", ch, liveNowLabel))
        }
        for fav in liveFavs {
            liveCandidates.append((fav.id, fav.item, "\(liveNowLabel) · \(yourListLabel)"))
        }
        var addedLive = 0
        let liveLimit = personalOnly ? 8 : 6
        if liveCandidates.isEmpty, var last = lastPlayed {
            let inferredLive = (last.isLive == true) || last.id.hasPrefix("\(LibrarySection.live.id)-")
            if inferredLive, entries.count < maxItems {
                seenIDs.insert(last.id)
                seenLiveIDs.insert(last.id)
                _ = reserveTitle(last.title)
                last.isLive = true
                last.group = "live"
                last.contextTitle = liveNowLabel
                let rawID = String(last.id.dropFirst("\(LibrarySection.live.id)-".count))
                targets.append(TopShelfEnrichmentTarget(
                    entryID: last.id,
                    section: .live,
                    item: StreamItem(id: rawID, name: last.title, streamID: rawID, artwork: last.artworkURL, backdrop: last.backdropURL)
                ))
                entries.append(last)
                addedLive += 1
            }
        }
        for cand in liveCandidates where entries.count < maxItems && addedLive < liveLimit {
            guard !isHidden(cand.item, in: .live) else { continue }
            guard seenLiveIDs.insert(cand.id).inserted else { continue }
            seenIDs.insert(cand.id)
            _ = reserveTitle(cand.item.name)
            let payload = TopShelfPlayPayload(action: .play, section: .live, item: cand.item, providerScopeKey: providerScopeKey)
            guard let primaryURL = payload.makeURL() else { continue }
            let catName = categoryName(for: cand.item, in: .live)
            let tags = TopShelfEntry.inferQualityTags(from: cand.item.name)
            entries.append(
                TopShelfEntry(
                    id: cand.id,
                    title: TopShelfEntry.cleanDisplayTitle(cand.item.name),
                    contextTitle: cand.context,
                    summary: catName ?? L10n.t("Live TV", language: language),
                    artworkURL: cand.item.artwork,
                    backdropURL: cand.item.backdrop,
                    previewVideoURL: nil,
                    playURL: primaryURL,
                    displayURL: nil,
                    snapshotJPEG: nil,
                    genre: catName,
                    releaseYear: nil,
                    ratingText: nil,
                    categoryName: catName,
                    statusText: liveNowLabel,
                    qualityTags: tags.isEmpty ? nil : tags,
                    isLive: true,
                    group: "live"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: cand.id, section: .live, item: cand.item))
            addedLive += 1
        }

        // 1d. Legacy Watch Later (kept for backwards-compatible snapshots; unified My List mirrors Home & My Stuff)
        let watchLaterLimit = min(12, maxItems)
        var addedWatchLater = 0
        for saved in watchLater where entries.count < maxItems && addedWatchLater < watchLaterLimit {
            guard seenMyListIDs.insert(saved.id).inserted else { continue }
            seenIDs.insert(saved.id)
            _ = reserveTitle(saved.item.name)
            let action: TopShelfPlayPayload.Action = saved.section == .series ? .openSeries : .openMovie
            let payload = TopShelfPlayPayload(action: action, section: saved.section, item: saved.item, providerScopeKey: providerScopeKey)
            guard let primaryURL = payload.makeURL() else { continue }
            let streamURL = saved.section == .series ? nil : playbackURLProvider(saved.item, saved.section)
            let catName = categoryName(for: saved.item, in: saved.section)
            let tags = TopShelfEntry.inferQualityTags(from: saved.item.name)
            let sectionLabel = L10n.t(saved.section.rawValue, language: language).uppercased()
            entries.append(
                TopShelfEntry(
                    id: saved.id,
                    title: TopShelfEntry.cleanDisplayTitle(saved.item.name),
                    contextTitle: "\(watchLaterLabel) · \(sectionLabel)",
                    summary: catName ?? L10n.t(saved.section.rawValue, language: language),
                    artworkURL: saved.item.artwork,
                    backdropURL: saved.item.backdrop,
                    previewVideoURL: TopShelfEntry.previewVideoURL(for: streamURL, section: saved.section),
                    playURL: primaryURL,
                    displayURL: primaryURL,
                    snapshotJPEG: nil,
                    genre: catName,
                    releaseYear: TopShelfEntry.inferReleaseYear(from: saved.item.name),
                    ratingText: TopShelfEntry.formatRating(saved.item.rating),
                    categoryName: catName,
                    qualityTags: tags.isEmpty ? nil : tags,
                    isLive: false,
                    group: "watchLater"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: saved.id, section: saved.section, item: saved.item))
            addedWatchLater += 1
        }

        // 2. My List — Non-Live Favourites (never hidden just because a title is also in Up Next)
        let favouriteLimit = min(12, maxItems)
        var addedFavourites = 0
        for fav in favourites where fav.section != .live && entries.count < maxItems && addedFavourites < favouriteLimit {
            guard seenMyListIDs.insert(fav.id).inserted else { continue }
            seenIDs.insert(fav.id)
            _ = reserveTitle(fav.item.name)
            let action: TopShelfPlayPayload.Action = fav.section == .series ? .openSeries : .play
            let payload = TopShelfPlayPayload(action: action, section: fav.section, item: fav.item, providerScopeKey: providerScopeKey)
            guard let primaryURL = payload.makeURL() else { continue }
            let displayURL: URL? = switch fav.section {
            case .series: primaryURL
            case .movies: TopShelfPlayPayload(action: .openMovie, section: .movies, item: fav.item, providerScopeKey: providerScopeKey).makeURL()
            case .live: nil
            }
            let streamURL = fav.section == .series ? nil : playbackURLProvider(fav.item, fav.section)
            let catName = categoryName(for: fav.item, in: fav.section)
            let tags = TopShelfEntry.inferQualityTags(from: fav.item.name)
            let sectionLabel = L10n.t(fav.section.rawValue, language: language).uppercased()
            entries.append(
                TopShelfEntry(
                    id: fav.id,
                    title: TopShelfEntry.cleanDisplayTitle(fav.item.name),
                    contextTitle: "\(yourListLabel) · \(sectionLabel)",
                    summary: catName ?? L10n.t(fav.section.rawValue, language: language),
                    artworkURL: fav.item.artwork,
                    backdropURL: fav.item.backdrop,
                    previewVideoURL: TopShelfEntry.previewVideoURL(for: streamURL, section: fav.section),
                    playURL: primaryURL,
                    displayURL: displayURL,
                    snapshotJPEG: nil,
                    genre: catName,
                    releaseYear: TopShelfEntry.inferReleaseYear(from: fav.item.name),
                    ratingText: TopShelfEntry.formatRating(fav.item.rating),
                    categoryName: catName,
                    statusText: nil,
                    qualityTags: tags.isEmpty ? nil : tags,
                    isLive: false,
                    group: "favourites"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: fav.id, section: fav.section, item: fav.item))
            addedFavourites += 1
        }

        // In "personal" mode stop here (History, Watch Later, Favourites & Live Favourites only).
        // In Adaptive mode ("featured"), always add Picked for You taste discoveries (up to 6 fresh titles) + backup HTTPS movies!
        guard !personalOnly, entries.count < maxItems else {
            return TopShelfCuratedResult(entries: entries, targets: targets, backupMovies: [])
        }

        // 3. Personalized & Daily-Rotating Featured Movies & Series
        func isHTTPS(_ url: URL?) -> Bool {
            url?.scheme?.lowercased() == "https"
        }

        func isFamilySafeCategory(_ name: String?) -> Bool {
            guard let lower = name?.lowercased() else { return true }
            let blocked = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw", "for adults"]
            return !blocked.contains(where: { lower.contains($0) })
        }

        func isKidsOrFamilyCategory(_ name: String?) -> Bool {
            guard let lower = name?.lowercased() else { return false }
            let safe = ["kids", "family", "animation", "cartoon", "disney", "children", "pixar", "anime", "أطفال", "عائلي", "كرتون", "رسوم", "enfant", "famille", "infantil", "kinder", "çocuk", "aile"]
            return safe.contains(where: { lower.contains($0) })
        }

        let resolvedLang = language.resolved()
        let langHints: [String] = switch resolvedLang {
        case .arabic: ["ar", "arab", "arabic", "عربي", "عربى", "مصري", "خليجي", "شامي", "رمضان"]
        case .french: ["fr", "french", "français", "francais"]
        case .spanish: ["es", "esp", "spanish", "español", "latino"]
        case .german: ["de", "ger", "german", "deutsch"]
        case .turkish: ["tr", "turk", "turkish", "türk", "türkçe"]
        case .english, .system: ["en", "eng", "english", "usa", "uk", "hollywood", "netflix", "apple"]
        }

        func matchesLanguage(_ item: StreamItem, catName: String?) -> Bool {
            let haystack = "\(catName ?? "") \(item.name)".lowercased()
            return langHints.contains { hint in
                if hint.count <= 2 {
                    return haystack.range(of: "\\b\(hint)\\b", options: .regularExpression) != nil
                }
                return haystack.contains(hint)
            }
        }

        let daySeed = max(0, Int(now.timeIntervalSince1970 / 86_400))

        func rankedFeatured(in section: LibrarySection) -> [StreamItem] {
            let candidates = (libraryItems[section] ?? []).filter { item in
                guard !isHidden(item, in: section) else { return false }
                guard !dismissedSet.contains("\(section.id)-\(item.id)") else { return false }
                let catName = categoryName(for: item, in: section)
                guard isFamilySafeCategory(catName) else { return false }
                if restrictToFamilySafe && !isKidsOrFamilyCategory(catName) { return false }
                return isHTTPS(item.backdrop) || isHTTPS(item.artwork)
            }

            // Precompute lightweight taste bonuses per category to keep sorting O(N) fast
            var catTasteBonus: [String: Int] = [:]
            if !tasteProfile.contentLanguages.isEmpty || !tasteProfile.genres.isEmpty {
                for (catID, catName) in categoryNameMap[section] ?? [:] {
                    let lower = catName.lowercased()
                    var bonus = 0
                    if !tasteProfile.contentLanguages.isEmpty,
                       RecommendationEngine.matchesAnyLanguage(lower, languages: tasteProfile.contentLanguages) {
                        bonus += 4
                    }
                    if !tasteProfile.genres.isEmpty,
                       RecommendationEngine.matchedGenre(in: lower, preferredGenres: tasteProfile.genres) != nil {
                        bonus += 4
                    }
                    if bonus > 0 { catTasteBonus[catID] = bonus }
                }
            }

            let sorted = candidates.sorted { lhs, rhs in
                let lhsCatKey = lhs.categoryID.map { "\(section.id)-\($0)" }
                let rhsCatKey = rhs.categoryID.map { "\(section.id)-\($0)" }
                let lhsCatName = categoryName(for: lhs, in: section)
                let rhsCatName = categoryName(for: rhs, in: section)

                let lhsScore =
                    (lhsCatKey.map { preferredCategoryKeys.contains($0) ? 6 : 0 } ?? 0) +
                    (lhs.categoryID.flatMap { catTasteBonus[$0] } ?? 0) +
                    ((lhs.rating ?? 0) >= 6.5 ? 4 : 0) +
                    (isHTTPS(lhs.backdrop) ? 3 : 0) +
                    (matchesLanguage(lhs, catName: lhsCatName) ? 2 : 0)
                let rhsScore =
                    (rhsCatKey.map { preferredCategoryKeys.contains($0) ? 6 : 0 } ?? 0) +
                    (rhs.categoryID.flatMap { catTasteBonus[$0] } ?? 0) +
                    ((rhs.rating ?? 0) >= 6.5 ? 4 : 0) +
                    (isHTTPS(rhs.backdrop) ? 3 : 0) +
                    (matchesLanguage(rhs, catName: rhsCatName) ? 2 : 0)
                if lhsScore != rhsScore { return lhsScore > rhsScore }
                let lhsRating = lhs.rating ?? 0
                let rhsRating = rhs.rating ?? 0
                if abs(lhsRating - rhsRating) >= 0.3 { return lhsRating > rhsRating }
                let lhsAdded = lhs.addedTimestamp ?? 0
                let rhsAdded = rhs.addedTimestamp ?? 0
                if lhsAdded != rhsAdded { return lhsAdded > rhsAdded }
                return lhs.id > rhs.id
            }

            // Deterministic daily rotation across the top 36 highest-ranked titles
            let pool = Array(sorted.prefix(36))
            guard pool.count > 6 else { return pool }
            let offset = (daySeed * 3) % pool.count
            return Array(pool[offset...]) + Array(pool[..<offset])
        }

        func makeFeaturedEntry(for candidate: StreamItem, in section: LibrarySection, reason: String? = nil) -> TopShelfEntry? {
            let entryID = "\(section.id)-\(candidate.id)"
            let action: TopShelfPlayPayload.Action = section == .series ? .openSeries : .play
            let payload = TopShelfPlayPayload(action: action, section: section, item: candidate, providerScopeKey: providerScopeKey)
            guard let primaryURL = payload.makeURL() else { return nil }
            let displayURL: URL? = section == .series
                ? primaryURL
                : TopShelfPlayPayload(action: .openMovie, section: .movies, item: candidate, providerScopeKey: providerScopeKey).makeURL()
            let streamURL = section == .series ? nil : playbackURLProvider(candidate, section)
            let catName = categoryName(for: candidate, in: section)
            let tags = TopShelfEntry.inferQualityTags(from: candidate.name)
            let contextTitle: String = {
                if let reason, !reason.isEmpty {
                    let picked = L10n.t("Picked for You", language: language).uppercased()
                    let localizedReason = L10n.t(reason, language: language).uppercased()
                    return localizedReason == picked ? picked : "\(picked) · \(localizedReason)"
                }
                return section == .movies ? featuredMovieLabel : featuredSeriesLabel
            }()
            return TopShelfEntry(
                id: entryID,
                title: TopShelfEntry.cleanDisplayTitle(candidate.name),
                contextTitle: contextTitle,
                summary: catName ?? L10n.t(section.rawValue, language: language),
                artworkURL: candidate.artwork,
                backdropURL: candidate.backdrop,
                previewVideoURL: TopShelfEntry.previewVideoURL(for: streamURL, section: section),
                playURL: primaryURL,
                displayURL: displayURL,
                snapshotJPEG: nil,
                genre: catName,
                releaseYear: TopShelfEntry.inferReleaseYear(from: candidate.name),
                ratingText: TopShelfEntry.formatRating(candidate.rating),
                categoryName: catName,
                qualityTags: tags.isEmpty ? nil : tags,
                isLive: false,
                group: "picked"
            )
        }

        // 3. Taste-Matched "Picked for You" discoveries (up to 6 fresh titles, never duplicating Favourites/Watch Later/History)
        let pickedBudget = min(6, maxItems - entries.count)
        var pickedAdded = 0
        let hasPersonalSignals = tasteProfile.hasAnyPreferences || !favourites.isEmpty || !watchLater.isEmpty || !continueWatching.isEmpty
        var backupMovies: [(entry: TopShelfEntry, item: StreamItem)] = []
        if hasPersonalSignals && pickedBudget > 0 {
            let curatedRecs = RecommendationEngine.curate(
                profile: tasteProfile,
                watchHistory: continueWatching,
                favourites: favourites,
                watchLater: watchLater,
                libraryItems: libraryItems,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                restrictToFamilySafe: restrictToFamilySafe,
                pickedLimit: 24,
                becauseLimit: 8,
                sportsLimit: 0,
                now: now
            )
            let relevantRecs = (curatedRecs.pickedForYou + curatedRecs.becauseYouWatched).filter { $0.score >= 30 }
            let httpsRecs = relevantRecs.filter { TopShelfEntry.headBoardSafeImageURL($0.item.backdrop) != nil || TopShelfEntry.headBoardSafeImageURL($0.item.artwork) != nil }
            let recList = httpsRecs.isEmpty ? relevantRecs : (httpsRecs + relevantRecs.filter { TopShelfEntry.headBoardSafeImageURL($0.item.backdrop) == nil && TopShelfEntry.headBoardSafeImageURL($0.item.artwork) == nil })
            for rec in recList {
                let entryID = "\(rec.section.id)-\(rec.item.id)"
                if pickedAdded < pickedBudget && entries.count < maxItems {
                    guard seenIDs.insert(entryID).inserted, reserveTitle(rec.item.name) else { continue }
                    guard let entry = makeFeaturedEntry(for: rec.item, in: rec.section, reason: rec.reason) else { continue }
                    entries.append(entry)
                    targets.append(TopShelfEnrichmentTarget(entryID: entryID, section: rec.section, item: rec.item))
                    pickedAdded += 1
                } else if rec.section == .movies && backupMovies.count < 6 {
                    guard seenIDs.insert(entryID).inserted, reserveTitle(rec.item.name) else { continue }
                    guard let entry = makeFeaturedEntry(for: rec.item, in: .movies, reason: rec.reason) else { continue }
                    backupMovies.append((entry, rec.item))
                }
            }
        }

        // Cold-start / fill fallback when user has few or no taste matches yet (HTTPS-art candidates only)
        var movieQueue = (pickedAdded < pickedBudget || backupMovies.count < 6) ? rankedFeatured(in: .movies)[...] : [][...]
        var seriesQueue = (pickedAdded < pickedBudget) ? rankedFeatured(in: .series)[...] : [][...]
        var pickMovieNext = true

        while pickedAdded < pickedBudget && entries.count < maxItems && (!movieQueue.isEmpty || !seriesQueue.isEmpty) {
            let section: LibrarySection
            let candidate: StreamItem
            if pickMovieNext, let m = movieQueue.popFirst() {
                section = .movies
                candidate = m
            } else if let s = seriesQueue.popFirst() {
                section = .series
                candidate = s
            } else if let m = movieQueue.popFirst() {
                section = .movies
                candidate = m
            } else {
                break
            }
            pickMovieNext.toggle()

            let entryID = "\(section.id)-\(candidate.id)"
            guard seenIDs.insert(entryID).inserted, reserveTitle(candidate.name) else { continue }
            guard let featuredEntry = makeFeaturedEntry(for: candidate, in: section) else { continue }
            entries.append(featuredEntry)
            targets.append(TopShelfEnrichmentTarget(entryID: entryID, section: section, item: candidate))
            pickedAdded += 1
        }

        // Up to 6 backup movie candidates so background enrichment can swap in verified HTTPS artwork/backdrops
        while backupMovies.count < 6, let m = movieQueue.popFirst() {
            let entryID = "\(LibrarySection.movies.id)-\(m.id)"
            guard seenIDs.insert(entryID).inserted, reserveTitle(m.name),
                  let entry = makeFeaturedEntry(for: m, in: .movies) else { continue }
            backupMovies.append((entry, m))
        }

        return TopShelfCuratedResult(entries: entries, targets: targets, backupMovies: backupMovies)
    }
}

nonisolated struct LiveEdgeTracker: Sendable {
    private(set) var hasStarted = false
    private(set) var lagSeconds: Double = 0
    private var lastSampleUptime: Double?
    private var startWallUptime: Double?
    private var startMediaSeconds: Double?

    mutating func reset() {
        hasStarted = false
        lagSeconds = 0
        lastSampleUptime = nil
        startWallUptime = nil
        startMediaSeconds = nil
    }

    mutating func recordSample(
        uptimeSeconds: Double,
        isPlaying: Bool,
        isPaused: Bool,
        mediaTimeSeconds: Double?
    ) {
        if !hasStarted {
            guard isPlaying else { return }
            hasStarted = true
            lastSampleUptime = uptimeSeconds
            if let mediaTimeSeconds, mediaTimeSeconds > 0 {
                startWallUptime = uptimeSeconds
                startMediaSeconds = mediaTimeSeconds
            }
            lagSeconds = 0
            return
        }

        let dt = max(0, uptimeSeconds - (lastSampleUptime ?? uptimeSeconds))
        lastSampleUptime = uptimeSeconds

        if isPaused || !isPlaying {
            lagSeconds += dt
        }

        if let mediaTimeSeconds, mediaTimeSeconds > 0 {
            if startMediaSeconds == nil {
                startWallUptime = uptimeSeconds - lagSeconds
                startMediaSeconds = mediaTimeSeconds
            } else if let startWall = startWallUptime,
                      let startMedia = startMediaSeconds,
                      mediaTimeSeconds >= startMedia {
                let wallElapsed = max(0, uptimeSeconds - startWall)
                let mediaElapsed = mediaTimeSeconds - startMedia
                let clockDrift = wallElapsed - mediaElapsed
                // Only trust PTS drift when the stream clock advances normally without multi-hour PCR jumps
                if mediaElapsed > 0.5 && clockDrift >= 0 && clockDrift < 21_600 {
                    lagSeconds = max(lagSeconds, clockDrift)
                }
            }
        }
    }

    func isBehindLive(isPaused: Bool, thresholdSeconds: Double = 4) -> Bool {
        guard hasStarted else { return false }
        return isPaused || lagSeconds >= thresholdSeconds
    }
}

nonisolated struct TopShelfSnapshot: Codable, Hashable, Sendable {
    var items: [TopShelfEntry]
    var updatedAt: Date
    var style: String? = nil
    var languageCode: String? = nil
    var isKidsProfile: Bool? = nil
    var showSmartRecommendations: Bool? = nil
    var showTVGuide: Bool? = nil
    var providerScopeKey: String? = nil
    var isLibraryReady: Bool? = nil

    /// True only when the main app confirmed the library finished loading AND at least one item has HeadBoard-safe HTTPS artwork.
    var isDisplayReady: Bool {
        guard isLibraryReady == true, !items.isEmpty else { return false }
        let preferBackdrop = style == "carousel"
        return items.contains { entry in
            if preferBackdrop {
                return TopShelfEntry.headBoardSafeImageURL(entry.backdropURL) != nil
                    || TopShelfEntry.headBoardSafeImageURL(entry.artworkURL) != nil
            }
            return TopShelfEntry.headBoardSafeImageURL(entry.artworkURL) != nil
        }
    }
}

nonisolated enum SharedTopShelfStore {
    private static let service = "com.sakromera.ozotv.topshelf"
    private static let account = "snapshot.v1"

    static func clear() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse!
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func save(_ snapshot: TopShelfSnapshot) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse!
        ]
        if write(snapshot, query: query) == errSecSuccess {
            return
        }
        var slim = snapshot
        slim.items = slim.items.map { item in
            var copy = item
            copy.snapshotJPEG = nil
            return copy
        }
        if write(slim, query: query) == errSecSuccess {
            return
        }
        // Fallback: trim item count if Keychain value size limit was exceeded
        if slim.items.count > 6 {
            slim.items = Array(slim.items.prefix(6))
            _ = write(slim, query: query)
        }
    }

    private static func write(_ snapshot: TopShelfSnapshot, query: [CFString: Any]) -> OSStatus {
        guard let data = try? JSONEncoder().encode(snapshot) else { return errSecParam }
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData] = data
        attributes[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load() -> TopShelfSnapshot? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse!,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }

    /// Deterministically merges previously verified HTTPS artwork into newly curated entries so progress ticks or relaunches never revert to raw `http://` URLs.
    /// Never carries artwork across different providers when `expectedProviderScopeKey` is provided.
    static func carryForwardVerifiedArtwork(
        into entries: [TopShelfEntry],
        from previous: TopShelfSnapshot?,
        expectedProviderScopeKey: String? = nil
    ) -> [TopShelfEntry] {
        guard let previous, !previous.items.isEmpty else { return entries }
        if let expected = expectedProviderScopeKey, !expected.isEmpty,
           previous.providerScopeKey != expected {
            return entries
        }
        let prevByID = Dictionary(previous.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return entries.map { entry in
            guard let old = prevByID[entry.id] else { return entry }
            var copy = entry
            if let oldArt = TopShelfEntry.headBoardSafeImageURL(old.artworkURL),
               (TopShelfEntry.headBoardSafeImageURL(copy.artworkURL) == nil
                || (!TopShelfEntry.isTrustedArtworkCDN(copy.artworkURL) && TopShelfEntry.isTrustedArtworkCDN(oldArt))) {
                copy.artworkURL = oldArt
            }
            if let oldBd = TopShelfEntry.headBoardSafeImageURL(old.backdropURL),
               (TopShelfEntry.headBoardSafeImageURL(copy.backdropURL) == nil
                || (!TopShelfEntry.isTrustedArtworkCDN(copy.backdropURL) && TopShelfEntry.isTrustedArtworkCDN(oldBd))) {
                copy.backdropURL = oldBd
            }
            return copy
        }
    }
}

actor TopShelfArtworkResolver {
    static let shared = TopShelfArtworkResolver()

    enum ImageAspectConstraint: String, Sendable {
        case any
        case portraitPoster
        case squareIcon
    }

    private var urlValidityCache: [String: Bool] = [:]
    private var rescuedPosterCache: [String: URL] = [:]
    private var rescuedBrandIconCache: [String: URL] = [:]
    private var negativeBrandIconKeys: Set<String> = []

    private struct ITunesSearchResponse: Decodable {
        struct AppResult: Decodable {
            let trackName: String?
            let artworkUrl512: String?
            let primaryGenreName: String?
        }
        let results: [AppResult]?
    }

    private struct TVMazeShowResponse: Decodable {
        struct ImageSet: Decodable {
            let original: String?
            let medium: String?
        }
        let name: String?
        let image: ImageSet?
    }

    private struct WikiPageImagesResponse: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct Thumb: Decodable {
                    let source: String?
                }
                let title: String?
                let index: Int?
                let thumbnail: Thumb?
            }
            let pages: [String: Page]?
        }
        let query: Query?
    }

    private static func imageProperties(from data: Data) -> (width: Int, height: Int, hasAlpha: Bool)? {
        guard !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else {
            return nil
        }
        let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
        return (w, h, hasAlpha)
    }

    func verifyReachableHTTPS(
        _ rawURL: URL?,
        aspect: ImageAspectConstraint = .any,
        session: URLSession = .shared
    ) async -> URL? {
        guard let safe = TopShelfEntry.headBoardSafeImageURL(rawURL) else { return nil }
        let key = "\(safe.absoluteString)|\(aspect.rawValue)"
        if let cached = urlValidityCache[key] {
            return cached ? safe : nil
        }
        var req = URLRequest(url: safe, timeoutInterval: 2.2)
        // 32 KB covers PNG, JPEG EXIF/SOF, WebP, and GIF headers without downloading full images
        req.setValue(aspect == .any ? "bytes=0-63" : "bytes=0-32767", forHTTPHeaderField: "Range")
        req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty else {
            urlValidityCache[key] = false
            return nil
        }
        let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if mime.hasPrefix("text/html") || mime.hasPrefix("application/json") {
            urlValidityCache[key] = false
            return nil
        }
        if aspect != .any, let dims = Self.imageProperties(from: data) {
            let ratio = Double(dims.width) / Double(dims.height)
            switch aspect {
            case .portraitPoster:
                // Reject wide/landscape thumbnails (e.g. 16:9 episode frames) so `.poster` (2:3) cards never zoom 2.6x
                if ratio > 0.92 || min(dims.width, dims.height) < 120 {
                    urlValidityCache[key] = false
                    return nil
                }
            case .squareIcon:
                // Reject non-square AND transparent edge-to-edge PNG cutouts (they render grey & zoomed on tvOS HeadBoard);
                // opaque padded 1:1 tiles (e.g. App Store mzstatic.com icons or opaque JPEGs) render crisp and full-color.
                let isOfficialAppIcon = (safe.host?.lowercased().contains("mzstatic.com") ?? false)
                if ratio > 1.25 || ratio < 0.80 || min(dims.width, dims.height) < 120 || (!isOfficialAppIcon && dims.hasAlpha) {
                    urlValidityCache[key] = false
                    return nil
                }
            case .any:
                break
            }
        }
        urlValidityCache[key] = true
        return safe
    }

    /// Maps a raw IPTV Live TV channel name (e.g. "AR | beIN SPORTS 1 HD", "MBC 2 FHD") to an official App Store brand query.
    nonisolated static func matchChannelBrandQuery(for channelName: String) -> (cacheKey: String, term: String, country: String, requireOverlap: Bool)? {
        let lower = channelName.lowercased()
        let curatedBrands: [(tokens: [String], key: String, term: String, country: String)] = [
            (["bein sport", "bein xtra", "bein max", "bein 4k", "bein nba", "bein"], "bein-sports", "beIN SPORTS", "us"),
            (["mbc", "shahid", "شاهد"], "mbc-shahid", "MBC Shahid", "us"),
            (["osn"], "osn", "OSN+", "us"),
            (["jazeera", "الجزيرة", "الجزيره"], "al-jazeera", "Al Jazeera", "us"),
            (["arabiya", "العربية", "العربيه", "alhadath", "الحدث"], "al-arabiya", "Al Arabiya", "us"),
            (["ssc", "thmanyah", "ثمانية"], "ssc-shahid", "MBC Shahid", "sa"),
            (["ad sport", "abu dhabi", "أبو ظبي", "ابوظبي"], "adtv", "ADtv", "ae"),
            (["alkass", "al kass", "الكأس", "الكاس"], "alkass", "Alkass", "qa"),
            (["rotana", "روتانا"], "rotana", "Rotana On Demand", "us"),
            (["on time", "ontime", "watch it", "dmc", "cbc", "alhayat"], "watch-it", "WATCH IT", "eg"),
            (["dubai", "دبي", "awaan"], "dubai-tv", "Dubai Now", "ae"),
            (["sky sport"], "sky-sports", "Sky Sports", "gb"),
            (["sky news"], "sky-news", "Sky News", "gb"),
            (["sky cinema", "sky movies", "sky atlantic", "sky "], "sky-uk", "Sky Go", "gb"),
            (["espn"], "espn", "ESPN", "us"),
            (["cnn"], "cnn", "CNN", "us"),
            (["bbc"], "bbc", "BBC News", "us"),
            (["fox sport"], "fox-sports", "FOX Sports", "us"),
            (["fox news"], "fox-news", "Fox News", "us"),
            (["dazn"], "dazn", "DAZN", "us"),
            (["tnt sport", "bt sport"], "tnt-sports", "TNT Sports", "gb"),
            (["disney"], "disney", "Disney+", "us"),
            (["nat geo", "natgeo", "national geographic"], "natgeo", "National Geographic", "us"),
            (["discovery"], "discovery", "Discovery+", "us"),
            (["hbo", "cinemax"], "hbo-max", "Max", "us"),
            (["starz"], "starzplay", "STARZPLAY", "us"),
            (["paramount", "showtime"], "paramount", "Paramount+", "us"),
            (["france 24", "france24"], "france24", "France 24", "us"),
            (["euronews"], "euronews", "Euronews", "us"),
            (["bloomberg"], "bloomberg", "Bloomberg", "us"),
            (["cnbc"], "cnbc", "CNBC", "us"),
            (["trt"], "trt", "TRT", "us"),
            (["tod"], "tod", "TOD", "qa"),
            (["cartoon network"], "cartoon-network", "Cartoon Network", "us"),
            (["nickelodeon", "nick jr", "nicktoons"], "nickelodeon", "Nickelodeon", "us"),
            (["netflix"], "netflix", "Netflix", "us"),
            (["canal+", "canal plus"], "canal-plus", "myCANAL", "fr"),
            (["abc "], "abc", "ABC", "us"),
            (["nbc"], "nbc", "NBC", "us"),
            (["cbs"], "cbs", "CBS", "us")
        ]
        for brand in curatedBrands {
            if brand.tokens.contains(where: { lower.contains($0) }) {
                return (brand.key, brand.term, brand.country, false)
            }
        }
        // Generic brand extraction: strip IPTV prefixes, quality badges, and trailing channel numbers
        let normalized = ChannelLogoCatalog.normalize(channelName)
            .split(separator: " ")
            .filter { token in
                guard !token.isEmpty else { return false }
                return !token.allSatisfy(\.isNumber)
            }
            .prefix(2)
            .joined(separator: " ")
        guard normalized.count >= 3 else { return nil }
        return ("generic-\(normalized)", normalized, "us", true)
    }

    /// Resolves an official `512x512` padded `1:1` square HTTPS channel/network icon via Apple's iTunes Search API (`mzstatic.com`).
    func resolveChannelBrandIconURL(
        channelName: String,
        session: URLSession = .shared
    ) async -> URL? {
        guard let spec = Self.matchChannelBrandQuery(for: channelName) else { return nil }
        if let cached = rescuedBrandIconCache[spec.cacheKey] { return cached }
        if negativeBrandIconKeys.contains(spec.cacheKey) { return nil }

        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: spec.term),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "country", value: spec.country),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 3.5)
        req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data),
              let results = decoded.results, !results.isEmpty else {
            return nil
        }

        let allowedGenres: Set<String> = ["entertainment", "sports", "news", "photo & video", "lifestyle", "kids"]
        let queryTokens = Set(spec.term.lowercased().split(separator: " ").map(String.init).filter { $0.count >= 2 })

        let chosen = results.first { app in
            guard let artStr = app.artworkUrl512, !artStr.isEmpty else { return false }
            let genre = (app.primaryGenreName ?? "").lowercased()
            let title = (app.trackName ?? "").lowercased()
            if title.contains("hotel") || title.contains("airline") || title.contains("bank") {
                return false
            }
            if spec.requireOverlap {
                guard allowedGenres.contains(genre) else { return false }
                return queryTokens.contains(where: { title.contains($0) })
            }
            return allowedGenres.contains(genre) || queryTokens.contains(where: { title.contains($0) })
        } ?? (spec.requireOverlap ? nil : results.first(where: { !($0.artworkUrl512 ?? "").isEmpty }))

        if let artStr = chosen?.artworkUrl512,
           let artURL = TopShelfEntry.headBoardSafeImageURL(URL(string: artStr)) {
            rescuedBrandIconCache[spec.cacheKey] = artURL
            return artURL
        }
        negativeBrandIconKeys.insert(spec.cacheKey)
        return nil
    }

    private static func cleanSearchSubject(_ raw: String) -> String {
        var cleaned = MediaInfoParser.cleanTitleForLookup(raw)
        for prefix in ["مسلسل ", "فيلم ", "فلم ", "برنامج "] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return cleaned
    }

    private static func titlesOverlap(_ query: String, _ candidate: String) -> Bool {
        let stopWords: Set<String> = ["the", "and", "for", "of", "in", "on", "to", "at", "by", "from", "film", "movie", "series", "tv", "فيلم", "مسلسل"]
        func tokens(_ s: String) -> Set<String> {
            Set(
                s.lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { $0.count >= 2 && !stopWords.contains($0) }
            )
        }
        let q = tokens(query)
        let c = tokens(candidate)
        guard !q.isEmpty, !c.isEmpty else { return false }
        return !q.isDisjoint(with: c)
    }

    func rescuePosterURL(
        title: String,
        isSeries: Bool,
        releaseYear: Int?,
        session: URLSession = .shared
    ) async -> URL? {
        let clean = Self.cleanSearchSubject(title)
        guard clean.count >= 2 else { return nil }
        let cacheKey = "\(isSeries ? "s" : "m")|\(clean.lowercased())|\(releaseYear ?? 0)"
        if let hit = rescuedPosterCache[cacheKey] {
            return hit
        }

        // 1. IMDb Suggestion CDN (resized to crisp 780px JPEG)
        if let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let imdbURL = URL(string: "https://v3.sg.media-imdb.com/suggestion/x/\(encoded).json") {
            var req = URLRequest(url: imdbURL, timeoutInterval: 2.5)
            req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await session.data(for: req),
               (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
               let parsed = MediaInfoParser.decodeIMDbSuggestion(
                from: data,
                fallbackTitle: clean,
                preferredYear: releaseYear.map(String.init)
               ),
               Self.titlesOverlap(clean, parsed.title),
               let verified = await verifyReachableHTTPS(parsed.artwork, aspect: .portraitPoster, session: session) {
                rescuedPosterCache[cacheKey] = verified
                return verified
            }
        }

        // 2. TVMaze Show Lookup (strictly for TV series, requiring title overlap so unrelated shows never replace a poster)
        if isSeries {
            var comps = URLComponents(string: "https://api.tvmaze.com/singlesearch/shows")
            comps?.queryItems = [URLQueryItem(name: "q", value: clean)]
            if let mazeURL = comps?.url {
                var req = URLRequest(url: mazeURL, timeoutInterval: 2.5)
                req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
                if let (data, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
                   let show = try? JSONDecoder().decode(TVMazeShowResponse.self, from: data),
                   Self.titlesOverlap(clean, show.name ?? ""),
                   let rawImg = show.image?.original ?? show.image?.medium,
                   let verified = await verifyReachableHTTPS(URL(string: rawImg), aspect: .portraitPoster, session: session) {
                    rescuedPosterCache[cacheKey] = verified
                    return verified
                }
            }
        }

        // 3. Wikipedia MediaWiki `pageimages` with `pilicense=any` (requires title overlap + portrait aspect)
        let isArabic = MediaInfoParser.containsArabic(clean)
        let wikiHost = isArabic ? "ar.wikipedia.org" : "en.wikipedia.org"
        let qualifiedQuery = isArabic
            ? "\(clean) \(isSeries ? "مسلسل" : "فيلم")"
            : "\(clean) \(isSeries ? "TV series" : "film")"
        for queryVariant in [qualifiedQuery, clean] {
            var comps = URLComponents(string: "https://\(wikiHost)/w/api.php")
            comps?.queryItems = [
                URLQueryItem(name: "action", value: "query"),
                URLQueryItem(name: "generator", value: "search"),
                URLQueryItem(name: "gsrsearch", value: queryVariant),
                URLQueryItem(name: "gsrlimit", value: "3"),
                URLQueryItem(name: "prop", value: "pageimages"),
                URLQueryItem(name: "pilicense", value: "any"),
                URLQueryItem(name: "pithumbsize", value: "800"),
                URLQueryItem(name: "format", value: "json")
            ]
            guard let wikiURL = comps?.url else { continue }
            var req = URLRequest(url: wikiURL, timeoutInterval: 2.5)
            req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await session.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
                  let decoded = try? JSONDecoder().decode(WikiPageImagesResponse.self, from: data),
                  let pages = decoded.query?.pages?.values else { continue }
            let ordered = pages.sorted { ($0.index ?? 999) < ($1.index ?? 999) }
            for page in ordered {
                guard Self.titlesOverlap(clean, page.title ?? "") else { continue }
                if let thumb = page.thumbnail?.source,
                   let parsedURL = StreamItem.parseArtworkURL(thumb),
                   let verified = await verifyReachableHTTPS(parsedURL, aspect: .portraitPoster, session: session) {
                    rescuedPosterCache[cacheKey] = verified
                    return verified
                }
            }
        }

        return nil
    }

    func enrichEntries(
        _ entries: [TopShelfEntry],
        session: URLSession = .shared
    ) async -> (entries: [TopShelfEntry], didChange: Bool) {
        guard !entries.isEmpty else { return ([], false) }
        let logoIndex = ChannelLogoCatalog.loadCachedIndex() ?? [:]

        var updated = entries
        var changed = false

        await withTaskGroup(of: (Int, URL?, URL?).self) { group in
            for (idx, entry) in entries.enumerated() {
                group.addTask {
                    let isLive = (entry.isLive == true) || entry.group == "live" || entry.id.hasPrefix("\(LibrarySection.live.id)-")
                    let validBackdrop = await self.verifyReachableHTTPS(
                        entry.backdropURL,
                        aspect: .any,
                        session: session
                    )

                    if isLive {
                        // Priority 1: Keep already-resolved official opaque 1:1 App Store brand icon
                        if let existing = entry.artworkURL,
                           existing.host?.lowercased().contains("mzstatic.com") == true,
                           let verifiedOfficial = await self.verifyReachableHTTPS(existing, aspect: .squareIcon, session: session) {
                            return (idx, verifiedOfficial, validBackdrop)
                        }
                        // Priority 2: Official full-color padded 512x512 network brand icon (beIN, Rotana, MBC, OSN, etc.)
                        if let brandIcon = await self.resolveChannelBrandIconURL(channelName: entry.title, session: session) {
                            return (idx, brandIcon, validBackdrop)
                        }
                        // Priority 3: Opaque 1:1 HTTPS logo from provider or iptv-org (rejecting transparent edge-to-edge cutouts)
                        var validArtwork = await self.verifyReachableHTTPS(
                            entry.artworkURL,
                            aspect: .squareIcon,
                            session: session
                        )
                        if validArtwork == nil,
                           let logo = ChannelLogoCatalog.lookup(name: entry.title, in: logoIndex) {
                            validArtwork = await self.verifyReachableHTTPS(logo, aspect: .squareIcon, session: session)
                        }
                        return (idx, validArtwork, validBackdrop)
                    }

                    var validArtwork = await self.verifyReachableHTTPS(
                        entry.artworkURL,
                        aspect: .portraitPoster,
                        session: session
                    )
                    if validArtwork == nil {
                        let isSeries = entry.id.hasPrefix("\(LibrarySection.series.id)-")
                        validArtwork = await self.rescuePosterURL(
                            title: entry.title,
                            isSeries: isSeries,
                            releaseYear: entry.releaseYear,
                            session: session
                        )
                    }
                    return (idx, validArtwork, validBackdrop)
                }
            }

            for await (idx, art, bd) in group {
                if updated[idx].artworkURL != art {
                    updated[idx].artworkURL = art
                    changed = true
                }
                if updated[idx].backdropURL != bd {
                    updated[idx].backdropURL = bd
                    changed = true
                }
            }
        }

        return (updated, changed)
    }
}

nonisolated struct ProviderHTTPStatusError: Error, Sendable {
    let statusCode: Int
    var retryAt: Date? = nil

    static func permitsCatalogCache(after error: Error, allowEmptyCatalog: Bool) -> Bool {
        if let status = (error as? Self)?.statusCode {
            return status == 408 || status == 429 || (500..<600).contains(status)
        }
        switch (error as? URLError)?.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost, .notConnectedToInternet:
            return true
        case .cannotParseResponse:
            return allowEmptyCatalog
        default:
            return false
        }
    }

    static func validate(_ response: URLResponse, reportStatus: Bool, now: Date = .now) throws {
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            if reportStatus {
                let retry = http.statusCode == 429
                    ? retryDeadline(from: http.value(forHTTPHeaderField: "Retry-After"), now: now)
                    : nil
                throw Self(statusCode: http.statusCode, retryAt: retry)
            }
            throw URLError(.badServerResponse)
        }
    }

    private static func retryDeadline(from header: String?, now: Date) -> Date {
        guard let value = header?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return now.addingTimeInterval(60)
        }
        if let seconds = Int(value), seconds >= 0 {
            return now.addingTimeInterval(TimeInterval(max(seconds, 1)))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.twoDigitStartDate = formatter.calendar.date(byAdding: .year, value: -50, to: now)
        let dateText = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for format in ["EEE, dd MMM yyyy HH:mm:ss 'GMT'", "EEEE, dd-MMM-yy HH:mm:ss 'GMT'", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: dateText) {
                return max(date, now.addingTimeInterval(1))
            }
        }
        return now.addingTimeInterval(60)
    }

    func episodeListMessage(language: AppLanguage) -> String {
        if let retryAt {
            let time = retryAt.formatted(.dateTime.month().day().hour().minute().second().locale(Locale(identifier: language.localeIdentifier)))
            return L10n.format("The provider is limiting episode requests (HTTP 429). Try again after {1}.", time, language: language)
        }
        return L10n.format("Could not load episodes (HTTP {1}).", "\(statusCode)", language: language)
    }
}

@MainActor
final class ProviderEpisodeRequests {
    private static let keyPrefix = "ozotv.episodeList.retryAt.v1."

    private struct Key: Hashable, Sendable {
        let scope: String
        let seriesID: String
        let generation: Int
    }

    private struct Request {
        let id = UUID()
        let task: Task<SeriesDetails, Error>
        var clients: Set<UUID>
    }

    private let defaults: UserDefaults
    private var requests: [Key: Request] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func retryAt(for scope: String, defaults: UserDefaults = .standard, now: Date = .now) -> Date? {
        guard !scope.isEmpty else { return nil }
        let key = keyPrefix + scope
        guard let date = defaults.object(forKey: key) as? Date else { return nil }
        guard date > now else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return date
    }

    func load(
        scope: String,
        seriesID: String,
        generation: Int,
        fetch: @escaping @MainActor () async throws -> SeriesDetails
    ) async throws -> SeriesDetails {
        try Task.checkCancellation()
        if let cooldown = Self.retryAt(for: scope, defaults: defaults) {
            throw ProviderHTTPStatusError(statusCode: 429, retryAt: cooldown)
        }
        let key = Key(scope: scope, seriesID: seriesID, generation: generation)
        let client = UUID()
        let request: Request
        if var inFlight = requests[key] {
            inFlight.clients.insert(client)
            request = inFlight
        } else {
            let task = Task { [defaults] in
                try Task.checkCancellation()
                if let cooldown = Self.retryAt(for: scope, defaults: defaults) {
                    throw ProviderHTTPStatusError(statusCode: 429, retryAt: cooldown)
                }
                do {
                    return try await fetch()
                } catch let error as ProviderHTTPStatusError where error.statusCode == 429 {
                    guard !scope.isEmpty, let newDeadline = error.retryAt else { throw error }
                    let deadline = max(newDeadline, Self.retryAt(for: scope, defaults: defaults) ?? newDeadline)
                    defaults.set(deadline, forKey: Self.keyPrefix + scope)
                    throw ProviderHTTPStatusError(statusCode: 429, retryAt: deadline)
                }
            }
            request = Request(task: task, clients: [client])
        }
        requests[key] = request
        let requestID = request.id
        defer { leave(key, requestID: requestID, client: client) }
        return try await withTaskCancellationHandler {
            let result = await request.task.result
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            Task { @MainActor in
                self.leave(key, requestID: requestID, client: client)
            }
        }
    }

    private func leave(_ key: Key, requestID: UUID, client: UUID) {
        guard var request = requests[key], request.id == requestID, request.clients.remove(client) != nil else { return }
        if request.clients.isEmpty {
            requests[key] = nil
            request.task.cancel()
        } else {
            requests[key] = request
        }
    }
}

nonisolated enum ProviderSourceType: String, Codable, Hashable, Sendable {
    case xtream
    case m3u
}

nonisolated struct ProviderCredentials: Codable, Equatable, Hashable, Sendable {
    var server: String
    var username: String
    var password: String
    var sourceType: ProviderSourceType = .xtream
    var xmltvURL: String = ""
    var epgOffsetMinutes: Int = 0

    static let empty = ProviderCredentials(server: "", username: "", password: "")

    init(
        server: String,
        username: String,
        password: String,
        sourceType: ProviderSourceType = .xtream,
        xmltvURL: String = "",
        epgOffsetMinutes: Int = 0
    ) {
        self.server = server
        self.username = username
        self.password = password
        self.sourceType = sourceType
        self.xmltvURL = xmltvURL
        self.epgOffsetMinutes = epgOffsetMinutes
    }

    enum CodingKeys: String, CodingKey {
        case server, username, password, sourceType, xmltvURL, epgOffsetMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = (try? c.decode(String.self, forKey: .server)) ?? ""
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        password = (try? c.decode(String.self, forKey: .password)) ?? ""
        sourceType = (try? c.decode(ProviderSourceType.self, forKey: .sourceType)) ?? .xtream
        xmltvURL = (try? c.decode(String.self, forKey: .xmltvURL)) ?? ""
        epgOffsetMinutes = (try? c.decode(Int.self, forKey: .epgOffsetMinutes)) ?? 0
    }

    var normalized: ProviderCredentials {
        ProviderCredentials(
            server: server.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            sourceType: sourceType,
            xmltvURL: xmltvURL.trimmingCharacters(in: .whitespacesAndNewlines),
            epgOffsetMinutes: epgOffsetMinutes
        )
    }

    var isM3U: Bool {
        if sourceType == .m3u { return true }
        let lower = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && password.isEmpty
            && (lower.hasSuffix(".m3u") || lower.hasSuffix(".m3u8") || lower.contains("type=m3u")) {
            return true
        }
        return false
    }

    var isComplete: Bool {
        let clean = normalized
        if clean.isM3U {
            let prefix = clean.server.prefix(8).lowercased()
            return prefix.hasPrefix("http://") || prefix.hasPrefix("https://") || prefix.hasPrefix("file://") || clean.server.hasPrefix("#EXTM3U")
        }
        return !clean.server.isEmpty && !clean.username.isEmpty && !clean.password.isEmpty
    }
}

nonisolated enum ProviderCredentialsStore {
    private static let service = "com.sakromera.ozotv.provider"
    private static let account = "credentials.v1"
    private static let syncPreferenceKey = "ozotv.provider.syncWithICloud.v1"
    private static let ubiquitousKey = "ozotv.provider.credentials.v1"
    private static let legacyServerKey = "iptv.server"
    private static let legacyUsernameKey = "iptv.username"
    private static let legacyPasswordKey = "iptv.password"

    static func isICloudSyncEnabled(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: syncPreferenceKey) == nil {
            return true
        }
        return defaults.bool(forKey: syncPreferenceKey)
    }

    static func setICloudSyncEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: syncPreferenceKey)
    }

    static func load(defaults: UserDefaults = .standard) -> ProviderCredentials {
        let syncEnabled = isICloudSyncEnabled(defaults: defaults)
        if syncEnabled {
            // tvOS does not sync kSecAttrSynchronizable Keychain items via iCloud; NSUbiquitousKeyValueStore syncs across Apple TVs when signed with an iCloud KVS entitlement
            if let kvs = readUbiquitous() {
                clearLegacy(from: defaults)
                return kvs.normalized
            }
            if let synced = readKeychain(synchronizable: true) {
                clearLegacy(from: defaults)
                return synced.normalized
            }
        }
        if let local = readKeychain(synchronizable: false) {
            clearLegacy(from: defaults)
            return local.normalized
        }
        if let legacy = legacyCredentials(from: defaults) {
            _ = save(legacy, syncWithICloud: syncEnabled, defaults: defaults)
            return legacy
        }
        return .empty
    }

    @discardableResult
    static func save(
        _ credentials: ProviderCredentials,
        syncWithICloud: Bool = true,
        defaults: UserDefaults = .standard
    ) -> Bool {
        #if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("-UITestMode") else { return true }
        #endif
        let clean = credentials.normalized
        guard clean.isComplete else {
            setICloudSyncEnabled(syncWithICloud, defaults: defaults)
            clear(defaults: defaults)
            return true
        }
        guard let data = try? JSONEncoder().encode(clean) else { return false }

        if syncWithICloud && writeKeychain(data: data, synchronizable: true) == errSecSuccess {
            deleteKeychainCopy(synchronizable: false)
        } else {
            guard writeKeychain(data: data, synchronizable: false) == errSecSuccess else { return false }
            if syncWithICloud { deleteKeychainCopy(synchronizable: true) }
        }
        if syncWithICloud { writeUbiquitous(data: data) }
        setICloudSyncEnabled(syncWithICloud, defaults: defaults)
        clearLegacy(from: defaults)
        return true
    }

    static func clear(defaults: UserDefaults = .standard) {
        #if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("-UITestMode") else { return }
        #endif
        if isICloudSyncEnabled(defaults: defaults) {
            NSUbiquitousKeyValueStore.default.removeObject(forKey: ubiquitousKey)
            NSUbiquitousKeyValueStore.default.synchronize()
            deleteAllKeychainCopies()
        } else {
            deleteKeychainCopy(synchronizable: false)
        }
        clearLegacy(from: defaults)
    }

    private static func readUbiquitous() -> ProviderCredentials? {
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()
        guard let data = store.data(forKey: ubiquitousKey) else { return nil }
        return try? JSONDecoder().decode(ProviderCredentials.self, from: data)
    }

    private static func writeUbiquitous(data: Data) {
        let store = NSUbiquitousKeyValueStore.default
        store.set(data, forKey: ubiquitousKey)
        store.synchronize()
    }

    static func legacyCredentials(from defaults: UserDefaults) -> ProviderCredentials? {
        let candidate = ProviderCredentials(
            server: defaults.string(forKey: legacyServerKey) ?? "",
            username: defaults.string(forKey: legacyUsernameKey) ?? "",
            password: defaults.string(forKey: legacyPasswordKey) ?? ""
        ).normalized
        return candidate.isComplete ? candidate : nil
    }

    static func clearLegacy(from defaults: UserDefaults) {
        defaults.removeObject(forKey: legacyServerKey)
        defaults.removeObject(forKey: legacyUsernameKey)
        defaults.removeObject(forKey: legacyPasswordKey)
    }

    private static func readKeychain(synchronizable: Bool) -> ProviderCredentials? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ProviderCredentials.self, from: data)
    }

    private static func writeKeychain(data: Data, synchronizable: Bool) -> OSStatus {
        let accessibility: CFString = synchronizable
            ? kSecAttrAccessibleAfterFirstUnlock
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ]
        let update: [CFString: Any] = [kSecValueData: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        var attributes = query
        attributes[kSecAttrAccessible] = accessibility
        attributes[kSecValueData] = data
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func deleteKeychainCopy(synchronizable: Bool) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func deleteAllKeychainCopies() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny
        ]
        SecItemDelete(query as CFDictionary)
    }
}

nonisolated enum ScrubCalculator {
    /// Duration-aware accelerated step for discrete D-pad clicks or holds on the tvOS progress bar.
    static func discreteStep(durationSeconds: Double, streak: Int) -> Double {
        guard durationSeconds > 0 else { return 15 }
        let base: Double = if durationSeconds <= 600 {
            10
        } else if durationSeconds <= 2400 {
            15
        } else {
            30
        }
        let multiplier: Double = switch streak {
        case ...2: 1
        case 3...5: 2
        case 6...9: 4
        default: 8
        }
        let maxPerTick = max(base, durationSeconds * 0.05)
        return min(base * multiplier, maxPerTick)
    }

    /// Maps continuous Siri Remote touch-surface horizontal pan deltas to timeline seconds.
    /// Slow drags give fine precision; brisk swipes cover large spans of long movies.
    static func panDeltaSeconds(
        deltaX: Double,
        velocityX: Double,
        durationSeconds: Double
    ) -> Double {
        guard durationSeconds > 0, deltaX != 0 else { return 0 }
        let secondsPerFullSwipe = min(max(durationSeconds * 0.10, 60), 900)
        let baseSecondsPerPoint = secondsPerFullSwipe / 700.0
        let speed = abs(velocityX)
        let velocityFactor: Double
        if speed < 350 {
            velocityFactor = 0.45
        } else if speed < 1100 {
            velocityFactor = 0.45 + ((speed - 350) / 750.0) * 0.75
        } else {
            let extra = min((speed - 1100) / 2400.0, 1.0)
            velocityFactor = 1.20 + extra * 1.40
        }
        return deltaX * baseSecondsPerPoint * velocityFactor
    }
}

nonisolated enum PhoneSetupHTTP {
    static let maxRequestBytes = 16_384

    enum Request {
        case waiting
        case invalid
        case complete(method: String, target: String, body: String)
    }

    static func decodeRequest(_ bytes: Data) -> Request {
        guard bytes.count <= maxRequestBytes else { return .invalid }
        guard let separator = bytes.range(of: Data([13, 10, 13, 10])) else {
            return bytes.count == maxRequestBytes ? .invalid : .waiting
        }
        guard let header = String(data: bytes[..<separator.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = header.components(separatedBy: "\r\n")
        let requestLine = (lines.first ?? "").split(separator: " ")
        guard requestLine.count == 3 else { return .invalid }
        let method = String(requestLine[0])
        let target = String(requestLine[1])
        if method == "GET" { return .complete(method: method, target: target, body: "") }
        guard method == "POST" else { return .invalid }
        let lengths = lines.dropFirst().compactMap { line -> String? in
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
        let remainingCapacity = maxRequestBytes - bytes.distance(from: bytes.startIndex, to: separator.upperBound)
        guard lengths.count == 1, let length = lengths.first.flatMap(Int.init),
              length > 0, length <= remainingCapacity else { return .invalid }
        let bodyBytes = bytes[separator.upperBound...]
        guard bodyBytes.count >= length else { return .waiting }
        guard let body = String(data: bodyBytes.prefix(length), encoding: .utf8) else { return .invalid }
        return .complete(method: method, target: target, body: body)
    }

    static func extractQueryToken(fromRequestTarget target: String) -> String? {
        guard let components = URLComponents(string: "http://localhost\(target)") else { return nil }
        return components.queryItems?.first(where: { $0.name == "t" })?.value
    }

    static func parseFormFields(_ body: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawKey = parts.first else { continue }
            let rawValue = parts.count > 1 ? String(parts[1]) : ""
            let key = decodeFormComponent(String(rawKey))
            let value = decodeFormComponent(rawValue)
            fields[key] = value
        }
        return fields
    }

    static func parseCredentials(fromFormBody body: String) -> ProviderCredentials? {
        let fields = parseFormFields(body)
        if fields["sourceType"] == ProviderSourceType.m3u.rawValue {
            let credentials = ProviderCredentials(server: fields["playlist"] ?? "", username: "", password: "", sourceType: .m3u).normalized
            guard let scheme = URLComponents(string: credentials.server)?.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  SavedProviderDraft(credentials: credentials).issue(in: []) == nil else { return nil }
            return credentials
        }
        let creds = ProviderCredentials(
            server: fields["server"] ?? "",
            username: fields["username"] ?? "",
            password: fields["password"] ?? ""
        ).normalized
        return SavedProviderDraft(credentials: creds).issue(in: []) == nil ? creds : nil
    }

    private static func decodeFormComponent(_ raw: String) -> String {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
    }

    static func htmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func renderHTMLPage(current: ProviderCredentials, saved: Bool, token: String, invalid: Bool = false) -> String {
        let escapedServer = htmlEscaped(current.server)
        let escapedUser = htmlEscaped(current.username)
        let escapedToken = htmlEscaped(token)
        let banner = saved
            ? #"<div class="ok" role="status">Sent. Review and save the provider on your Apple TV.</div>"#
            : invalid ? #"<div class="error" role="alert">Check the address and sign-in details, then try again.</div>"# : ""
        let forms = """
          <form method="POST" action="/save?t=\(escapedToken)">
            <label for="server">Server URL</label>
            <input id="server" name="server" type="url" autocomplete="url" placeholder="http://example.com:8080" value="\(escapedServer)" required>
            <label for="username">Username</label>
            <input id="username" name="username" type="text" autocomplete="username" autocapitalize="none" autocorrect="off" value="\(escapedUser)" required>
            <label for="password">Password</label>
            <input id="password" name="password" type="password" autocomplete="current-password" required>
            <button type="submit">Send login to Apple TV</button>
          </form>
          <details>
            <summary>Use a playlist link instead</summary>
            <form method="POST" action="/save?t=\(escapedToken)">
              <input name="sourceType" type="hidden" value="m3u">
              <label for="playlist">M3U / M3U8 link</label>
              <input id="playlist" name="playlist" type="url" placeholder="https://example.com/list.m3u" required>
              <button type="submit">Send playlist to Apple TV</button>
            </form>
          </details>
        """
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <title>OzOTV Setup</title>
        <style>
          body{margin:0;padding:24px;font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#090c14;color:#f5f7fa;}
          .card{max-width:440px;margin:20px auto;padding:24px;border-radius:20px;background:#131824;border:1px solid rgba(255,255,255,.12);}
          h1{margin:0 0 6px;font-size:24px;color:#38d9f5;}
          p{margin:0 0 20px;color:#9aa6bd;font-size:14px;line-height:1.4;}
          label{display:block;font-size:13px;font-weight:600;color:#cbd5e1;margin:14px 0 6px;}
          input{width:100%;box-sizing:border-box;padding:13px 14px;border-radius:12px;border:1px solid rgba(255,255,255,.16);background:#0c1018;color:#fff;font-size:16px;}
          button{width:100%;margin-top:22px;padding:14px;border:0;border-radius:12px;background:#148ea8;color:#fff;font-size:17px;font-weight:700;}
          .ok{padding:12px 14px;border-radius:12px;background:rgba(46,224,112,.16);border:1px solid rgba(46,224,112,.45);color:#7ef2a9;font-size:14px;font-weight:600;margin-bottom:16px;}
          .error{color:#ffd2d2;margin-bottom:16px;}
          details{margin-top:22px;}
        </style>
        </head>
        <body>
        <div class="card">
          <h1>OzOTV</h1>
          <p>Enter the server login or playlist link from your TV service.</p>
          \(banner)
          \(saved ? "" : forms)
        </div>
        </body>
        </html>
        """
    }
}

nonisolated enum EPGOffsetFormatter {
    static let standardMinuteOptions: [Int] = [
        -360, -300, -240, -180, -120, -90, -60, -30,
        0,
        30, 60, 90, 120, 180, 240, 300, 360
    ]

    static func label(forMinutes minutes: Int) -> String {
        guard minutes != 0 else { return "0m (Auto)" }
        let sign = minutes > 0 ? "+" : "-"
        let absMin = abs(minutes)
        let h = absMin / 60
        let m = absMin % 60
        if h > 0 && m > 0 { return "\(sign)\(h)h \(m)m" }
        if h > 0 { return "\(sign)\(h)h" }
        return "\(sign)\(m)m"
    }
}

nonisolated struct EPGProgram: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String
    let start: Date
    let end: Date
    var subtitle: String?
    var category: String?
    var iconURLString: String?
    var isLiveBroadcast: Bool

    init(
        id: String,
        title: String,
        description: String,
        start: Date,
        end: Date,
        subtitle: String? = nil,
        category: String? = nil,
        iconURLString: String? = nil,
        isLiveBroadcast: Bool = false
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.start = start
        self.end = end
        self.subtitle = subtitle
        self.category = category
        self.iconURLString = iconURLString
        self.isLiveBroadcast = isLiveBroadcast
    }

    enum CodingKeys: String, CodingKey {
        case id, title, description, start, end, subtitle, category, iconURLString, isLiveBroadcast
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        iconURLString = try? c.decodeIfPresent(String.self, forKey: .iconURLString)
        isLiveBroadcast = (try? c.decode(Bool.self, forKey: .isLiveBroadcast)) ?? false
    }

    func progress(at now: Date = .now) -> Double? {
        let duration = end.timeIntervalSince(start)
        guard duration > 0, now >= start, now < end else { return nil }
        return min(max(now.timeIntervalSince(start) / duration, 0), 1)
    }

    func shifted(byMinutes minutes: Int) -> EPGProgram {
        guard minutes != 0 else { return self }
        let delta = TimeInterval(minutes * 60)
        return EPGProgram(
            id: id,
            title: title,
            description: description,
            start: start.addingTimeInterval(delta),
            end: end.addingTimeInterval(delta),
            subtitle: subtitle,
            category: category,
            iconURLString: iconURLString,
            isLiveBroadcast: isLiveBroadcast
        )
    }

    var isSportsProgram: Bool {
        let hay = "\(category ?? "") \(title) \(subtitle ?? "")".lowercased()
        let sportsCues = [
            "sport", "football", "soccer", "premier league", "champions league", "laliga", "la liga",
            "serie a", "bundesliga", "ligue 1", "nba", "basketball", "nfl", "ufc", "mma", "boxing",
            "formula 1", "f1", "motorsport", "motogp", "tennis", "wimbledon", "atp", "wta", "cricket",
            "golf", "pga", "wwe", "wrestling", "nhl", "mlb", "rugby", "olympic", "رياض", "مباراة", "دوري"
        ]
        if sportsCues.contains(where: { hay.contains($0) }) { return true }
        if isLiveBroadcast && (hay.contains(" vs ") || hay.contains(" vs. ") || hay.contains(" @ ")) { return true }
        return false
    }

    var isMovieProgram: Bool {
        let cat = (category ?? "").lowercased()
        if ["movie", "film", "cinema", "feature", "أفلام", "فيلم"].contains(where: { cat.contains($0) }) {
            return true
        }
        let durationMin = end.timeIntervalSince(start) / 60.0
        if cat.isEmpty && durationMin >= 85 && durationMin <= 220 && !isSportsProgram {
            let lowerTitle = title.lowercased()
            let nonMovieCues = ["news", "live", "studio", "show", "episode", "s0", "s1", "ep ", "أخبار", "نشرة"]
            if !nonMovieCues.contains(where: { lowerTitle.contains($0) }) { return true }
        }
        return false
    }
}

nonisolated struct EPGNowNext: Equatable, Sendable {
    let current: EPGProgram?
    let next: EPGProgram?

    var isEmpty: Bool { current == nil && next == nil }

    static func resolve(from programs: [EPGProgram], at now: Date = .now) -> EPGNowNext {
        let sorted = programs.sorted { $0.start < $1.start }
        let current = sorted.first { $0.start <= now && $0.end > now }
        let nextCutoff = current?.end ?? now
        let next = sorted.first { $0.id != current?.id && $0.start >= nextCutoff }
        return EPGNowNext(current: current, next: next)
    }
}

nonisolated enum EPGParser {
    private struct ShortEPGResponse: Decodable {
        let epgListings: [RawListing]?

        enum CodingKeys: String, CodingKey {
            case epgListings = "epg_listings"
        }
    }

    private struct RawListing: Decodable {
        let id: String?
        let title: String?
        let description: String?
        let startTimestamp: Double?
        let stopTimestamp: Double?
        let start: String?
        let end: String?

        enum CodingKeys: String, CodingKey {
            case id, title, description, start, end
            case startTimestamp = "start_timestamp"
            case stopTimestamp = "stop_timestamp"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = Self.decodeString(c, forKey: .id)
            title = try? c.decode(String.self, forKey: .title)
            description = try? c.decode(String.self, forKey: .description)
            start = try? c.decode(String.self, forKey: .start)
            end = try? c.decode(String.self, forKey: .end)
            startTimestamp = Self.decodeTimestamp(c, forKey: .startTimestamp)
            stopTimestamp = Self.decodeTimestamp(c, forKey: .stopTimestamp)
        }

        private static func decodeString(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
            if let s = try? c.decode(String.self, forKey: key) { return s }
            if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
            return nil
        }

        private static func decodeTimestamp(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Double? {
            if let d = try? c.decode(Double.self, forKey: key) { return d }
            if let i = try? c.decode(Int.self, forKey: key) { return Double(i) }
            if let s = try? c.decode(String.self, forKey: key), let d = Double(s) { return d }
            return nil
        }
    }

    static func decodeShortEPG(from data: Data) -> [EPGProgram] {
        guard let response = try? JSONDecoder().decode(ShortEPGResponse.self, from: data),
              let listings = response.epgListings else {
            return []
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        func normalizeEpoch(_ rawTS: Double?) -> Date? {
            guard let ts = rawTS, ts > 0 else { return nil }
            // Normalize millisecond Unix timestamps returned by some Xtream forks
            let seconds = ts > 10_000_000_000 ? (ts / 1000.0) : ts
            return Date(timeIntervalSince1970: seconds)
        }

        return listings.compactMap { raw in
            let title = cleanHTML(decodeMaybeBase64(raw.title ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }

            let startDate: Date? = normalizeEpoch(raw.startTimestamp)
                ?? raw.start.flatMap(formatter.date(from:))
            let endDate: Date? = normalizeEpoch(raw.stopTimestamp)
                ?? raw.end.flatMap(formatter.date(from:))
            guard let start = startDate, let end = endDate, end > start else { return nil }

            let description = cleanHTML(decodeMaybeBase64(raw.description ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
            let programID = raw.id ?? "\(Int(start.timeIntervalSince1970))-\(title)"
            return EPGProgram(id: programID, title: title, description: description, start: start, end: end)
        }
    }

    private static func cleanHTML(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    static func decodeMaybeBase64(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Xtream panels base64-encode EPG titles/descriptions; fall back to raw text if not valid UTF-8 base64
        if let decoded = Data(base64Encoded: trimmed, options: .ignoreUnknownCharacters),
           !decoded.isEmpty,
           let text = String(data: decoded, encoding: .utf8),
           !text.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\n" && $0 != "\r" && $0 != "\t" }) {
            return text
        }
        return trimmed
    }
}

nonisolated struct MediaChapter: Equatable, Sendable {
    let name: String
    let startSeconds: Double
    let endSeconds: Double
}

nonisolated enum ChapterNavigator {
    static func currentChapter(in chapters: [MediaChapter], at currentSeconds: Double) -> MediaChapter? {
        let sorted = chapters.sorted { $0.startSeconds < $1.startSeconds }
        if let containing = sorted.first(where: { currentSeconds >= $0.startSeconds && currentSeconds < $0.endSeconds }) {
            return containing
        }
        return sorted.last { $0.startSeconds <= currentSeconds }
    }

    static func previousChapter(from chapters: [MediaChapter], at currentSeconds: Double) -> MediaChapter? {
        let sorted = chapters.sorted { $0.startSeconds < $1.startSeconds }
        guard sorted.count > 1 else { return nil }
        if let currentIdx = sorted.lastIndex(where: { $0.startSeconds <= currentSeconds }) {
            let current = sorted[currentIdx]
            // Standard player convention: restart current chapter if >3s into it, else jump to prior chapter
            if currentSeconds - current.startSeconds > 3 {
                return current
            }
            return currentIdx > 0 ? sorted[currentIdx - 1] : current
        }
        return nil
    }

    static func nextChapter(from chapters: [MediaChapter], at currentSeconds: Double) -> MediaChapter? {
        let sorted = chapters.sorted { $0.startSeconds < $1.startSeconds }
        guard sorted.count > 1 else { return nil }
        return sorted.first { $0.startSeconds > currentSeconds + 0.5 }
    }
}

nonisolated enum HiddenCategories {
    static func key(section: LibrarySection, categoryID: String) -> String {
        "\(section.id):\(categoryID)"
    }

    static func contains(_ keys: Set<String>, section: LibrarySection, categoryID: String) -> Bool {
        keys.contains(key(section: section, categoryID: categoryID))
    }

    static func toggling(in keys: Set<String>, section: LibrarySection, categoryID: String) -> Set<String> {
        var updated = keys
        let target = key(section: section, categoryID: categoryID)
        if updated.contains(target) {
            updated.remove(target)
        } else {
            updated.insert(target)
        }
        return updated
    }

    static func visibleCategories(
        from categories: [ProviderCategory],
        in section: LibrarySection,
        hiddenKeys: Set<String>,
        includeHidden: Bool = false
    ) -> [ProviderCategory] {
        guard !includeHidden else { return categories }
        return categories.filter { !contains(hiddenKeys, section: section, categoryID: $0.id) }
    }
}

nonisolated struct CategoryPreviewSummary: Equatable, Sendable {
    let itemCount: Int
    let artworkURLs: [URL]
    let sampleTitles: [String]

    init(itemCount: Int, artworkURLs: [URL], sampleTitles: [String] = []) {
        self.itemCount = itemCount
        self.artworkURLs = artworkURLs
        self.sampleTitles = sampleTitles
    }
}

nonisolated enum CategoryPreviewBuilder {
    static func build(
        from items: [StreamItem],
        maxArtworks: Int = 3,
        categoryNames: [String: String] = [:],
        logoIndex: [String: String] = [:]
    ) -> [String: CategoryPreviewSummary] {
        var counts: [String: Int] = [:]
        var artworks: [String: [URL]] = [:]
        var seenURLs: [String: Set<URL>] = [:]
        var samples: [String: [String]] = [:]

        for item in items {
            guard let categoryID = item.categoryID, !categoryID.isEmpty else { continue }
            counts[categoryID, default: 0] += 1

            if maxArtworks > 0 {
                var titleList = samples[categoryID] ?? []
                if titleList.count < maxArtworks {
                    let badge = ChannelLogoCatalog.shortBadge(for: item.name)
                    if !badge.isEmpty && !titleList.contains(badge) {
                        titleList.append(badge)
                        samples[categoryID] = titleList
                    }
                }

                var list = artworks[categoryID] ?? []
                if list.count < maxArtworks,
                   let url = item.artwork,
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    var seen = seenURLs[categoryID] ?? []
                    if seen.insert(url).inserted {
                        list.append(url)
                        artworks[categoryID] = list
                        seenURLs[categoryID] = seen
                    }
                }
            }
        }

        var result: [String: CategoryPreviewSummary] = [:]
        result.reserveCapacity(counts.count)
        for (categoryID, count) in counts {
            var urls = artworks[categoryID] ?? []
            // Fallback to category name logo lookup when individual channels yielded no logos
            if urls.isEmpty,
               !logoIndex.isEmpty,
               let categoryName = categoryNames[categoryID],
               let fallbackURL = ChannelLogoCatalog.lookup(name: categoryName, in: logoIndex) {
                urls = [fallbackURL]
            }
            result[categoryID] = CategoryPreviewSummary(
                itemCount: count,
                artworkURLs: urls,
                sampleTitles: samples[categoryID] ?? []
            )
        }
        return result
    }
}

nonisolated enum ChannelLogoCatalog {
    static let channelsAPIURL = URL(string: "https://iptv-org.github.io/api/channels.json")!
    static let logosAPIURL = URL(string: "https://iptv-org.github.io/api/logos.json")!
    private static let cacheFileName = "ozotv-channel-logos-v1.json"
    private static let aliasCacheFileName = "ozotv-channel-aliases-v1.json"
    private static let cacheTTLSeconds: TimeInterval = 7 * 24 * 3600

    private static let technicalNoiseTokens: Set<String> = [
        "hd", "fhd", "uhd", "sd", "4k", "8k", "hevc", "h265", "h264", "p2p", "vip",
        "raw", "low", "backup", "50fps", "60fps", "multi", "ultra", "h", "265", "264",
        "ar", "en", "us", "uk", "fr", "de", "es", "tr", "arabic", "english",
        "server", "s1", "s2", "s3", "lq", "hq", "fullhd", "full"
    ]

    private static let trailingRegionTokens: Set<String> = [
        "egypt", "ksa", "uae", "qatar", "kuwait", "mena", "arabia",
        "international", "intl", "europe", "middle", "east", "usa", "uk",
        "france", "germany", "spain", "turkey", "hd", "tv"
    ]

    private struct RawChannel: Decodable {
        let id: String
        let name: String
        let altNames: [String]?

        enum CodingKeys: String, CodingKey {
            case id, name
            case altNames = "alt_names"
        }
    }

    private struct RawLogo: Decodable {
        let channel: String
        let url: String
        let format: String?
        let inUse: Bool?
        let width: Int?

        enum CodingKeys: String, CodingKey {
            case channel, url, format, width
            case inUse = "in_use"
        }
    }

    static func normalize(_ rawName: String) -> String {
        var s = rawName.lowercased()
        // Strip provider decorative tags like || G ||, || Family ||, [HD], (VIP)
        s = s.replacingOccurrences(of: #"\|\|[^|]*\|\|"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[\[\(\{][^\]\)\}]*[\]\)\}]"#, with: " ", options: .regularExpression)
        // Strip leading country/provider prefix like "AR | ", "US: ", "UK - "
        s = s.replacingOccurrences(of: #"^\s*[a-z]{2,4}\s*[:|\-]\s*"#, with: " ", options: .regularExpression)
        // Keep Latin, digits, and Arabic letters
        let cleaned = s.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        let tokens = String(cleaned)
            .split(separator: " ")
            .map(String.init)
            .filter { !technicalNoiseTokens.contains($0) }
        return tokens.joined(separator: " ")
    }

    static func shortBadge(for rawName: String) -> String {
        let normalized = normalize(rawName)
        let words = normalized.split(separator: " ").map(String.init)
        guard !words.isEmpty else {
            return String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10)).uppercased()
        }
        let joined = words.prefix(3).joined(separator: " ")
        return String(joined.prefix(14)).uppercased()
    }

    static func buildIndex(channelsData: Data, logosData: Data) -> [String: String] {
        guard let channels = try? JSONDecoder().decode([RawChannel].self, from: channelsData),
              let logos = try? JSONDecoder().decode([RawLogo].self, from: logosData) else {
            return [:]
        }

        // Select best raster logo per channel id (AsyncImage does not decode SVG)
        var bestByChannelID: [String: (score: Int, url: String)] = [:]
        bestByChannelID.reserveCapacity(logos.count / 2)
        for logo in logos {
            let fmt = (logo.format ?? "").uppercased()
            let lowerURL = logo.url.lowercased()
            guard lowerURL.hasPrefix("http://") || lowerURL.hasPrefix("https://") else { continue }
            if fmt == "SVG" || lowerURL.hasSuffix(".svg") { continue }
            if !fmt.isEmpty && fmt != "PNG" && fmt != "JPEG" && fmt != "JPG" && fmt != "WEBP" { continue }

            var score = 0
            if logo.inUse == true { score += 4 }
            if fmt == "PNG" { score += 3 } else { score += 1 }
            if (logo.width ?? 0) >= 200 { score += 2 }
            if lowerURL.hasPrefix("https://") { score += 2 }
            if lowerURL.contains("imgur.com") || lowerURL.contains("wikimedia.org") || lowerURL.contains("cloudfront.net") || lowerURL.contains("tmsimg.com") {
                score += 2
            }

            if let existing = bestByChannelID[logo.channel], existing.score >= score {
                continue
            }
            bestByChannelID[logo.channel] = (score, logo.url)
        }

        var index: [String: String] = [:]
        index.reserveCapacity(bestByChannelID.count)

        // Pass 1: exact normalized names & alt_names
        for channel in channels {
            guard let logoURL = bestByChannelID[channel.id]?.url else { continue }
            var names = [channel.name]
            if let altNames = channel.altNames {
                names.append(contentsOf: altNames)
            }
            for raw in names {
                let key = normalize(raw)
                guard !key.isEmpty else { continue }
                if index[key] == nil {
                    index[key] = logoURL
                }
                if key.contains("sports") {
                    let singular = key.replacingOccurrences(of: "sports", with: "sport")
                    if index[singular] == nil {
                        index[singular] = logoURL
                    }
                }
            }
        }

        // Pass 2: region-trimmed aliases (e.g. "Rotana Cinema Egypt" -> "rotana cinema") without overriding exact matches
        for channel in channels {
            guard let logoURL = bestByChannelID[channel.id]?.url else { continue }
            let key = normalize(channel.name)
            var parts = key.split(separator: " ").map(String.init)
            var trimmed = false
            while parts.count > 1, let last = parts.last, trailingRegionTokens.contains(last) {
                parts.removeLast()
                trimmed = true
            }
            if trimmed {
                let alias = parts.joined(separator: " ")
                if !alias.isEmpty && index[alias] == nil {
                    index[alias] = logoURL
                }
            }
        }

        return index
    }

    static func lookup(name: String, in index: [String: String]) -> URL? {
        guard !index.isEmpty else { return nil }
        let key = normalize(name)
        guard !key.isEmpty else { return nil }

        func match(_ candidate: String) -> URL? {
            if let direct = index[candidate], let url = URL(string: direct) {
                return url
            }
            if candidate.contains("sport") && !candidate.contains("sports") {
                let plural = candidate.replacingOccurrences(of: "sport", with: "sports")
                if let hit = index[plural], let url = URL(string: hit) {
                    return url
                }
            }
            return nil
        }

        if let hit = match(key) { return hit }

        var parts = key.split(separator: " ").map(String.init)
        while parts.count > 1 {
            parts.removeLast()
            let candidate = parts.joined(separator: " ")
            if candidate.count >= 3, let hit = match(candidate) {
                return hit
            }
        }
        return nil
    }

    static func loadCachedIndex(cacheDirectory: URL? = nil, now: Date = .now) -> [String: String]? {
        guard let fileURL = cacheURL(in: cacheDirectory) else { return nil }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let modified = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(modified) < cacheTTLSeconds,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data),
              !decoded.isEmpty else {
            return nil
        }
        return decoded
    }

    static func saveCachedIndex(_ index: [String: String], cacheDirectory: URL? = nil) {
        guard !index.isEmpty, let fileURL = cacheURL(in: cacheDirectory) else { return }
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func fetchOrLoadIndex(cacheDirectory: URL? = nil) async -> [String: String] {
        if let cached = loadCachedIndex(cacheDirectory: cacheDirectory) {
            return cached
        }
        let channelsReq = URLRequest(url: channelsAPIURL, timeoutInterval: 25)
        let logosReq = URLRequest(url: logosAPIURL, timeoutInterval: 25)
        do {
            async let channelsPair = URLSession.shared.data(for: channelsReq)
            async let logosPair = URLSession.shared.data(for: logosReq)
            let (channelsData, channelsResp) = try await channelsPair
            let (logosData, logosResp) = try await logosPair
            guard let cHTTP = channelsResp as? HTTPURLResponse, (200..<300).contains(cHTTP.statusCode),
                  let lHTTP = logosResp as? HTTPURLResponse, (200..<300).contains(lHTTP.statusCode) else {
                return [:]
            }
            let built = await Task.detached(priority: .utility) {
                let idx = buildIndex(channelsData: channelsData, logosData: logosData)
                saveCachedIndex(idx, cacheDirectory: cacheDirectory)
                let aliasMap = buildAliasMap(channelsData: channelsData)
                saveCachedAliasMap(aliasMap, cacheDirectory: cacheDirectory)
                return idx
            }.value
            return built
        } catch {
            return [:]
        }
    }

    /// Builds a normalized multilingual alias -> canonical XMLTV ID map (`"إم بي سي 3"` -> `"mbc3.ae"`, `"sky sports epl"` -> `"skysportspremierleague.uk"`) from `iptv-org/api/channels.json`.
    static func buildAliasMap(channelsData: Data) -> [String: String] {
        guard let channels = try? JSONDecoder().decode([RawChannel].self, from: channelsData) else {
            return [:]
        }
        var aliases: [String: String] = [:]
        aliases.reserveCapacity(channels.count * 2)
        for ch in channels {
            let canonicalID = ch.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !canonicalID.isEmpty else { continue }
            var allNames = [ch.name]
            if let alt = ch.altNames {
                allNames.append(contentsOf: alt)
            }
            for raw in allNames {
                let norm = normalize(raw)
                if !norm.isEmpty, aliases[norm] == nil {
                    aliases[norm] = canonicalID
                }
                let compact = norm.replacingOccurrences(of: " ", with: "")
                if compact.count >= 3, aliases[compact] == nil {
                    aliases[compact] = canonicalID
                }
            }
        }
        return aliases
    }

    static func loadCachedAliasMap(cacheDirectory: URL? = nil, now: Date = .now) -> [String: String]? {
        let base = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let fileURL = base?.appendingPathComponent(aliasCacheFileName),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let modified = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(modified) < cacheTTLSeconds,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data),
              !decoded.isEmpty else {
            return nil
        }
        return decoded
    }

    static func saveCachedAliasMap(_ map: [String: String], cacheDirectory: URL? = nil) {
        let base = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard !map.isEmpty, let fileURL = base?.appendingPathComponent(aliasCacheFileName),
              let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func fetchOrLoadAliasMap(cacheDirectory: URL? = nil) async -> [String: String] {
        if let cached = loadCachedAliasMap(cacheDirectory: cacheDirectory) {
            return cached
        }
        let req = URLRequest(url: channelsAPIURL, timeoutInterval: 25)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return [:]
        }
        return await Task.detached(priority: .utility) {
            let built = buildAliasMap(channelsData: data)
            saveCachedAliasMap(built, cacheDirectory: cacheDirectory)
            return built
        }.value
    }

    private static func cacheURL(in directory: URL?) -> URL? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(cacheFileName)
    }
}

nonisolated struct AppSettings: Codable, Equatable, Sendable {
    var appLanguage: String = "system"
    var accentTheme: String = "cyan"
    var startScreen: String = "home"
    var defaultSortAlphabetically: Bool = false
    var showContinueWatchingOnHome: Bool = true
    var skipStepSeconds: Int = 60
    var defaultAspectRatio: String = "default"
    var preferredAudioLanguage: String = "system"
    var preferredSubtitleLanguage: String = "off"
    var subtitleSize: String = "medium"
    var liveCachingMs: Int = 1500
    var hudAutoHideSeconds: Int = 6
    var defaultPlaybackSpeed: Double = 1.0
    var hardwareDecoding: Bool = true
    var audioDelayMs: Int = 0
    var sleepTimerMinutes: Int = 0
    var autoPlayNextEpisode: Bool = true
    var showMovieDetailsScreen: Bool = true
    var parentalPIN: String = ""
    var maxMovieRating: String = "all"
    var topShelfStyle: String = "poster"
    var topShelfContent: String = "featured"
    var libraryRefreshHours: Int = 24
    var lowDataMode: String = "off"
    var downloadOverCellular: Bool = false
    var subtitleColor: String = "white"
    var subtitleBackgroundOpacity: Int = 128
    var rememberTrackLanguages: Bool = true
    var deinterlaceMode: String = "auto"
    var audioNormalization: Bool = false
    var audioBoostPercent: Int = 100
    var showStreamStats: Bool = false
    var showProfilePickerOnLaunch: Bool = true
    var deviceSyncIntervalMinutes: Int = 15 // 15 | 60 | 0 (every launch) | -1 (manual)
    var showSmartRecommendations: Bool = false // opt-in Discover page; Home stays purely activity-driven by default

    static let `default` = AppSettings()

    var hasParentalPIN: Bool {
        parentalPIN.count == 4
    }

    /// libVLC `:freetype-rel-fontsize` is an inverse screen-height divisor (smaller = larger text).
    var subtitleFreetypeRelFontSize: Int {
        switch subtitleSize {
        case "small": return 20
        case "large": return 12
        default: return 16
        }
    }

    /// libVLC `:freetype-color` 24-bit RGB integer.
    var subtitleFreetypeColorRGB: Int {
        switch subtitleColor {
        case "yellow": return 0xFFFF00
        case "cyan": return 0x38BDF8
        case "green": return 0x4ADE80
        default: return 0xFFFFFF
        }
    }

    enum CodingKeys: String, CodingKey {
        case appLanguage, accentTheme, startScreen, defaultSortAlphabetically, showContinueWatchingOnHome
        case skipStepSeconds, defaultAspectRatio, preferredAudioLanguage
        case preferredSubtitleLanguage, subtitleSize, liveCachingMs
        case hudAutoHideSeconds, defaultPlaybackSpeed, hardwareDecoding, audioDelayMs, sleepTimerMinutes
        case autoPlayNextEpisode
        case showMovieDetailsScreen, parentalPIN, maxMovieRating
        case topShelfStyle, topShelfContent, libraryRefreshHours, lowDataMode, downloadOverCellular
        case subtitleColor, subtitleBackgroundOpacity, rememberTrackLanguages
        case deinterlaceMode, audioNormalization, audioBoostPercent, showStreamStats, showProfilePickerOnLaunch
        case deviceSyncIntervalMinutes, showSmartRecommendations
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appLanguage = (try? c.decode(String.self, forKey: .appLanguage)) ?? "system"
        accentTheme = (try? c.decode(String.self, forKey: .accentTheme)) ?? "cyan"
        startScreen = (try? c.decode(String.self, forKey: .startScreen)) ?? "home"
        defaultSortAlphabetically = (try? c.decode(Bool.self, forKey: .defaultSortAlphabetically)) ?? false
        showContinueWatchingOnHome = (try? c.decode(Bool.self, forKey: .showContinueWatchingOnHome)) ?? true
        skipStepSeconds = (try? c.decode(Int.self, forKey: .skipStepSeconds)) ?? 60
        defaultAspectRatio = (try? c.decode(String.self, forKey: .defaultAspectRatio)) ?? "default"
        preferredAudioLanguage = (try? c.decode(String.self, forKey: .preferredAudioLanguage)) ?? "system"
        preferredSubtitleLanguage = (try? c.decode(String.self, forKey: .preferredSubtitleLanguage)) ?? "off"
        subtitleSize = (try? c.decode(String.self, forKey: .subtitleSize)) ?? "medium"
        liveCachingMs = (try? c.decode(Int.self, forKey: .liveCachingMs)) ?? 1500
        hudAutoHideSeconds = (try? c.decode(Int.self, forKey: .hudAutoHideSeconds)) ?? 6
        defaultPlaybackSpeed = (try? c.decode(Double.self, forKey: .defaultPlaybackSpeed)) ?? 1.0
        hardwareDecoding = (try? c.decode(Bool.self, forKey: .hardwareDecoding)) ?? true
        audioDelayMs = (try? c.decode(Int.self, forKey: .audioDelayMs)) ?? 0
        sleepTimerMinutes = (try? c.decode(Int.self, forKey: .sleepTimerMinutes)) ?? 0
        autoPlayNextEpisode = (try? c.decode(Bool.self, forKey: .autoPlayNextEpisode)) ?? true
        showMovieDetailsScreen = (try? c.decode(Bool.self, forKey: .showMovieDetailsScreen)) ?? true
        parentalPIN = (try? c.decode(String.self, forKey: .parentalPIN)) ?? ""
        maxMovieRating = (try? c.decode(String.self, forKey: .maxMovieRating)) ?? "all"
        topShelfStyle = (try? c.decode(String.self, forKey: .topShelfStyle)) ?? "poster"
        topShelfContent = (try? c.decode(String.self, forKey: .topShelfContent)) ?? "featured"
        libraryRefreshHours = (try? c.decode(Int.self, forKey: .libraryRefreshHours)) ?? 24
        lowDataMode = (try? c.decode(String.self, forKey: .lowDataMode)) ?? "off"
        downloadOverCellular = (try? c.decode(Bool.self, forKey: .downloadOverCellular)) ?? false
        subtitleColor = (try? c.decode(String.self, forKey: .subtitleColor)) ?? "white"
        subtitleBackgroundOpacity = (try? c.decode(Int.self, forKey: .subtitleBackgroundOpacity)) ?? 128
        rememberTrackLanguages = (try? c.decode(Bool.self, forKey: .rememberTrackLanguages)) ?? true
        deinterlaceMode = (try? c.decode(String.self, forKey: .deinterlaceMode)) ?? "auto"
        audioNormalization = (try? c.decode(Bool.self, forKey: .audioNormalization)) ?? false
        audioBoostPercent = (try? c.decode(Int.self, forKey: .audioBoostPercent)) ?? 100
        showStreamStats = (try? c.decode(Bool.self, forKey: .showStreamStats)) ?? false
        showProfilePickerOnLaunch = (try? c.decode(Bool.self, forKey: .showProfilePickerOnLaunch)) ?? true
        deviceSyncIntervalMinutes = (try? c.decode(Int.self, forKey: .deviceSyncIntervalMinutes)) ?? 15
        showSmartRecommendations = (try? c.decode(Bool.self, forKey: .showSmartRecommendations)) ?? false
    }
}

nonisolated enum ParentalRatingGuard {
    static func severityRank(for rating: String?) -> Int? {
        guard let raw = rating?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !raw.isEmpty else {
            return nil
        }
        switch raw {
        case "G", "TV-G", "TV-Y", "U": return 0
        case "PG", "TV-PG", "TV-Y7": return 1
        case "PG-13", "TV-14", "12", "12A", "13+": return 2
        case "R", "TV-MA", "NC-17", "15", "16", "18", "18+", "X": return 3
        default: return nil
        }
    }

    static func isRestricted(ageRating: String?, maxAllowed: String) -> Bool {
        guard maxAllowed != "all", let limit = severityRank(for: maxAllowed), let actual = severityRank(for: ageRating) else {
            return false
        }
        return actual > limit
    }
}

nonisolated enum AppSettingsStore {
    private static let key = "ozotv.appSettings.v1"
    private static let sharedUpdatedAtKey = "ozotv.appSettings.sharedUpdatedAt.v1"

    static func load(defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    static func sharedUpdatedAt(defaults: UserDefaults = .standard) -> Date {
        (defaults.object(forKey: sharedUpdatedAtKey) as? Date) ?? .distantPast
    }

    static func setSharedUpdatedAt(_ date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: sharedUpdatedAtKey)
    }

    static func save(_ settings: AppSettings, markSharedModified: Bool = true, defaults: UserDefaults = .standard) {
        #if DEBUG
        guard !ProcessInfo.processInfo.arguments.contains("-UITestMode") else { return }
        #endif
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
        if markSharedModified {
            defaults.set(Date.now, forKey: sharedUpdatedAtKey)
        }
    }
}

nonisolated enum TrackLanguageMatcher {
    static func nextTrackIndex(after selected: Int?, count: Int, includesOff: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let selected, (0..<count).contains(selected) else { return 0 }
        if selected + 1 < count { return selected + 1 }
        return includesOff ? nil : 0
    }

    static func matchingIndex(in trackNames: [String], languageCode: String) -> Int? {
        let tokens: [String]
        switch languageCode.lowercased() {
        case "ar":
            tokens = ["arabic", "عربي", "العربية", "[ar]", "(ar)", " ara", "ar "]
        case "en":
            tokens = ["english", "[en]", "(en)", " eng", "en "]
        case "fr":
            tokens = ["french", "français", "francais", "[fr]", "(fr)", " fra", " fre", "fr "]
        case "es":
            tokens = ["spanish", "español", "espanol", "[es]", "(es)", " spa", "es "]
        case "de":
            tokens = ["german", "deutsch", "[de]", "(de)", " deu", " ger", "de "]
        case "tr":
            tokens = ["turkish", "türkçe", "turkce", "[tr]", "(tr)", " tur", "tr "]
        default:
            return nil
        }
        return trackNames.firstIndex { raw in
            let lower = " \(raw.lowercased()) "
            return tokens.contains { lower.contains($0) }
        }
    }

    static func inferLanguageCode(from trackName: String) -> String? {
        for code in ["ar", "en", "fr", "es", "de", "tr"] {
            if matchingIndex(in: [trackName], languageCode: code) != nil {
                return code
            }
        }
        return nil
    }
}

// MARK: - iCloud Library Sync Helpers

nonisolated struct SyncedCollectionEnvelope<Value: Codable & Sendable>: Codable, Sendable {
    var updatedAt: Date
    var value: Value
}

nonisolated extension SyncedCollectionEnvelope: Equatable where Value: Equatable {}

nonisolated struct SyncedHistoryPayload: Codable, Sendable {
    var updatedAt: Date
    var clearedAt: Date?
    var entries: [WatchHistoryEntry]
    var deletedEntryDates: [String: Date] = [:]

    enum CodingKeys: String, CodingKey {
        case updatedAt, clearedAt, entries, deletedEntryDates
    }

    init(
        updatedAt: Date,
        clearedAt: Date?,
        entries: [WatchHistoryEntry],
        deletedEntryDates: [String: Date] = [:]
    ) {
        self.updatedAt = updatedAt
        self.clearedAt = clearedAt
        self.entries = entries
        self.deletedEntryDates = deletedEntryDates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
        clearedAt = try? c.decodeIfPresent(Date.self, forKey: .clearedAt)
        entries = (try? c.decode([WatchHistoryEntry].self, forKey: .entries)) ?? []
        deletedEntryDates = (try? c.decodeIfPresent([String: Date].self, forKey: .deletedEntryDates)) ?? [:]
    }
}

nonisolated enum UserLibrarySyncMerger {
    /// Merges local and remote watch history by entry ID (newest watchedAt wins),
    /// honoring both `clearedAt` (Clear All) and per-entry deletion tombstones (`deletedEntryDates`).
    static func mergeHistory(
        local: [WatchHistoryEntry],
        localClearedAt: Date?,
        localDeletedAt: [String: Date] = [:],
        remote: SyncedHistoryPayload,
        limit: Int = 50
    ) -> (entries: [WatchHistoryEntry], clearedAt: Date?, deletedEntryDates: [String: Date]) {
        let effectiveClear: Date? = switch (localClearedAt, remote.clearedAt) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }

        var mergedDeleted = localDeletedAt
        for (id, date) in remote.deletedEntryDates {
            if let existing = mergedDeleted[id] {
                if date > existing { mergedDeleted[id] = date }
            } else {
                mergedDeleted[id] = date
            }
        }
        if let clearDate = effectiveClear {
            mergedDeleted = mergedDeleted.filter { $0.value > clearDate }
        }
        if mergedDeleted.count > 200 {
            let trimmed = mergedDeleted.sorted { $0.value > $1.value }.prefix(200)
            mergedDeleted = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }

        var byID: [String: WatchHistoryEntry] = [:]
        for entry in local + remote.entries {
            if let clearDate = effectiveClear, entry.watchedAt <= clearDate {
                continue
            }
            if let deletedDate = mergedDeleted[entry.id], entry.watchedAt <= deletedDate {
                continue
            }
            if let existing = byID[entry.id] {
                let entryWins = entry.watchedAt > existing.watchedAt
                    || (entry.watchedAt == existing.watchedAt && entry.positionSeconds > existing.positionSeconds)
                var winner = entryWins ? entry : existing
                let loser = entryWins ? existing : entry
                // Merge explicit per-episode unwatched tombstones (latest timestamp wins)
                var mergedTombstones = loser.episodeWatchedTombstones
                for (epID, ts) in winner.episodeWatchedTombstones {
                    if let existingTS = mergedTombstones[epID] {
                        mergedTombstones[epID] = max(existingTS, ts)
                    } else {
                        mergedTombstones[epID] = ts
                    }
                }

                // LWW per-episode completion merge: compare each episode's completion timestamp against its unmark tombstone
                var mergedCompleted: Set<String> = []
                var mergedWatchedDates: [String: Date] = [:]
                let candidateCompleted = winner.completedEpisodeIDs.union(loser.completedEpisodeIDs)
                for epID in candidateCompleted {
                    let wDate: Date? = winner.completedEpisodeIDs.contains(epID)
                        ? (winner.episodeWatchedDates[epID] ?? winner.watchedAt)
                        : nil
                    let lDate: Date? = loser.completedEpisodeIDs.contains(epID)
                        ? (loser.episodeWatchedDates[epID] ?? loser.watchedAt)
                        : nil
                    let latestWatched: Date = switch (wDate, lDate) {
                    case let (a?, b?): max(a, b)
                    case let (a?, nil): a
                    case let (nil, b?): b
                    case (nil, nil): .distantPast
                    }
                    if let tomb = mergedTombstones[epID], tomb >= latestWatched {
                        continue
                    }
                    mergedCompleted.insert(epID)
                    mergedWatchedDates[epID] = latestWatched
                    mergedTombstones.removeValue(forKey: epID)
                }
                // Pointing at an episode this copy already knew was watched means the user is replaying it.
                let isReplay = winner.completedEpisodeIDs.contains(winner.playableItem.id)
                winner.completedEpisodeIDs = mergedCompleted
                winner.episodeWatchedDates = mergedWatchedDates
                winner.episodeWatchedTombstones = mergedTombstones

                // Union per-episode resume positions while suppressing stale checkpoints superseded by a newer
                // completion or explicit unmark timestamp (preserving newer rewatch checkpoints).
                var mergedPositions: [String: Double] = [:]
                for (epID, pos) in loser.episodePositions {
                    if let tomb = mergedTombstones[epID], tomb >= loser.watchedAt { continue }
                    if let done = mergedWatchedDates[epID], done >= loser.watchedAt { continue }
                    mergedPositions[epID] = pos
                }
                for (epID, pos) in winner.episodePositions {
                    if let tomb = mergedTombstones[epID], tomb > winner.watchedAt { continue }
                    if let done = mergedWatchedDates[epID], done > winner.watchedAt { continue }
                    mergedPositions[epID] = pos
                }
                winner.episodePositions = mergedPositions

                // Revalidate queued next-episode pointer if the other copy shows that episode was already watched.
                if winner.section == .series,
                   winner.isQueuedNextEpisode,
                   !isReplay,
                   mergedCompleted.contains(winner.playableItem.id) {
                    if loser.section == .series,
                       !loser.isCompleted,
                       !mergedCompleted.contains(loser.playableItem.id) {
                        winner.episode = loser.episode
                        winner.seasonNumber = loser.seasonNumber
                        winner.positionSeconds = loser.positionSeconds
                        winner.durationSeconds = loser.durationSeconds
                        winner.isQueuedNextEpisode = loser.isQueuedNextEpisode
                    } else {
                        winner.isQueuedNextEpisode = false
                        winner.positionSeconds = max(winner.positionSeconds, 3600)
                        winner.durationSeconds = max(winner.durationSeconds, 3600)
                    }
                }
                if winner.manuallyMarkedWatched, winner.markedWatchedEpisodeIDs == nil, loser.manuallyMarkedWatched {
                    winner.markedWatchedEpisodeIDs = loser.markedWatchedEpisodeIDs
                }
                if winner.watchedAt == loser.watchedAt {
                    winner.queuedAt = [winner.queuedAt, loser.queuedAt].compactMap { $0 }.max()
                    // Hiding keeps `watchedAt`, so between otherwise equal copies the hidden one is the later change.
                    if loser.hiddenFromContinueWatching {
                        winner.hiddenFromContinueWatching = true
                        winner.removedAtEpisodeCount = [winner.removedAtEpisodeCount, loser.removedAtEpisodeCount].compactMap { $0 }.max()
                    }
                }
                byID[entry.id] = winner
            } else {
                byID[entry.id] = entry
            }
        }

        let sorted = byID.values
            .sorted { lhs, rhs in
                if lhs.manuallyMarkedWatched != rhs.manuallyMarkedWatched {
                    return !lhs.manuallyMarkedWatched
                }
                return lhs.sortsBefore(rhs)
            }
            .prefix(limit)
        return (Array(sorted), effectiveClear, mergedDeleted)
    }

    static func resolveLatest<Value: Codable & Sendable>(
        local: Value,
        localUpdatedAt: Date,
        remote: SyncedCollectionEnvelope<Value>
    ) -> (value: Value, updatedAt: Date, tookRemote: Bool) {
        if remote.updatedAt > localUpdatedAt {
            return (remote.value, remote.updatedAt, true)
        }
        return (local, localUpdatedAt, false)
    }
}

// MARK: - Stream Auto-Reconnect Policy

nonisolated enum StreamReconnectPolicy {
    static let maxAttempts = 3

    static func delaySeconds(forAttempt attempt: Int) -> Double {
        switch attempt {
        case ...1: return 1.5
        case 2: return 3.0
        default: return 6.0
        }
    }
}

@MainActor
final class StreamReconnectTimer {
    private var task: Task<Void, Never>?

    var isPending: Bool { task != nil }

    func schedule(after delay: Duration, retry: @escaping @MainActor () -> Void) {
        guard !isPending else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            retry()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

// MARK: - Live Stream Caching, Stall Watchdog & Preview Handoff Policies

nonisolated enum LiveCachingPolicy {
    static let presetOptionsMs: [Int] = [600, 1500, 3000, 5000]

    /// Preserves the user's configured live jitter buffer across initial play, reconnects, failovers, and resets.
    static func effectiveCachingMs(configuredMs: Int, isLowData: Bool) -> Int {
        let base = configuredMs > 0 ? configuredMs : 1500
        let clamped = min(max(base, 600), 10_000)
        return isLowData ? min(clamped, 1000) : clamped
    }
}

nonisolated enum PreviewHandoffPolicy {
    static let maxRetirementWaitSeconds: Double = 1.5

    /// On 1-connection (or unknown-limit) providers, wait for any in-flight off-main player retirement
    /// to finish closing its socket before opening the next live stream.
    static func shouldAwaitRetirementBeforePlay(reportedMaxConnections: Int?) -> Bool {
        if let limit = reportedMaxConnections, limit >= 2 { return false }
        return true
    }
}

nonisolated struct LiveStreamStallWatchdog: Sendable {
    struct StatsSample: Equatable, Sendable {
        let displayedPictures: UInt64
        let playedAudioBuffers: UInt64
        let demuxReadBytes: UInt64
    }

    enum Status: Equatable, Sendable {
        case paused
        case starting
        case healthy
        case buffering(elapsedSeconds: Double)
        case stalled
    }

    private struct MonotonicCounter: Sendable {
        var baseline: UInt64?

        mutating func reset() {
            baseline = nil
        }

        /// Baselines on first read, rebaselines on drops (reset or uninitialized spike), and returns true only on strict increase.
        mutating func record(_ value: UInt64) -> Bool {
            guard let previous = baseline else {
                baseline = value
                return false
            }
            if value > previous {
                baseline = value
                return true
            }
            if value < previous {
                baseline = value
            }
            return false
        }
    }

    let startupTimeoutSeconds: Double
    let stallTimeoutSeconds: Double
    let recoveryConfirmationSeconds: Double

    private(set) var hasRenderedOutput = false
    private(set) var hasRenderedVideo = false
    private(set) var hasRenderedAudio = false
    private(set) var stalledSeconds: Double = 0
    private(set) var healthyStreakSeconds: Double = 0
    private var lastSampleUptime: Double?
    private var needsRebaselineAfterPause = false
    private var videoCounter = MonotonicCounter()
    private var audioCounter = MonotonicCounter()
    private var demuxCounter = MonotonicCounter()

    var hasConfirmedRecovery: Bool {
        hasRenderedOutput && healthyStreakSeconds >= recoveryConfirmationSeconds
    }

    init(
        startupTimeoutSeconds: Double = 15.0,
        stallTimeoutSeconds: Double = 10.0,
        recoveryConfirmationSeconds: Double = 8.0
    ) {
        self.startupTimeoutSeconds = startupTimeoutSeconds
        self.stallTimeoutSeconds = stallTimeoutSeconds
        self.recoveryConfirmationSeconds = max(1.0, recoveryConfirmationSeconds)
    }

    mutating func reset() {
        hasRenderedOutput = false
        hasRenderedVideo = false
        hasRenderedAudio = false
        stalledSeconds = 0
        healthyStreakSeconds = 0
        lastSampleUptime = nil
        needsRebaselineAfterPause = false
        videoCounter.reset()
        audioCounter.reset()
        demuxCounter.reset()
    }

    mutating func recordSample(
        uptimeSeconds: Double,
        isUserPaused: Bool,
        isBuffering: Bool,
        stats: StatsSample?
    ) -> Status {
        if isUserPaused {
            stalledSeconds = 0
            healthyStreakSeconds = 0
            needsRebaselineAfterPause = true
            lastSampleUptime = uptimeSeconds
            return .paused
        }

        if needsRebaselineAfterPause {
            needsRebaselineAfterPause = false
            videoCounter.reset()
            audioCounter.reset()
            demuxCounter.reset()
            lastSampleUptime = uptimeSeconds
            stalledSeconds = 0
            healthyStreakSeconds = 0
        }

        let dt = lastSampleUptime.map { min(max(0, uptimeSeconds - $0), 2.0) } ?? 0
        lastSampleUptime = uptimeSeconds

        var renderedProgress = false
        var demuxProgress = false

        if let stats {
            let videoAdvanced = videoCounter.record(stats.displayedPictures)
            let audioAdvanced = audioCounter.record(stats.playedAudioBuffers)
            demuxProgress = demuxCounter.record(stats.demuxReadBytes)

            // Treat a positive displayed-picture count (after rebaseline/validation) as video-bearing
            // so a frozen first frame cannot hide behind continuing audio buffers.
            if videoAdvanced || (stats.displayedPictures > 0 && stats.displayedPictures < 1_000_000) {
                hasRenderedVideo = true
            }
            if audioAdvanced { hasRenderedAudio = true }

            if hasRenderedVideo {
                // Once video frames have rendered, a frozen picture is a stall even if demux bytes or audio keep arriving.
                renderedProgress = videoAdvanced
            } else if hasRenderedAudio {
                renderedProgress = audioAdvanced
            } else {
                renderedProgress = videoAdvanced || audioAdvanced
            }
        }

        if renderedProgress {
            hasRenderedOutput = true
            stalledSeconds = 0
            healthyStreakSeconds += dt
            return .healthy
        }

        healthyStreakSeconds = 0
        stalledSeconds += dt
        let threshold = hasRenderedOutput ? stallTimeoutSeconds : startupTimeoutSeconds
        if stalledSeconds >= threshold {
            return .stalled
        }
        if isBuffering || (!hasRenderedOutput && demuxProgress) || (hasRenderedOutput && stalledSeconds >= 2.0) {
            return .buffering(elapsedSeconds: stalledSeconds)
        }
        return hasRenderedOutput ? .healthy : .starting
    }
}

// MARK: - Saved Multi-Provider Profiles

nonisolated struct SavedProviderProfile: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var credentials: ProviderCredentials
    var addedAt: Date

    static func profileID(for credentials: ProviderCredentials) -> String {
        let clean = credentials.normalized
        let isM3U = clean.isM3U
        var server = clean.server
        if var url = URLComponents(string: server),
           let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(),
           scheme == "http" || scheme == "https" {
            url.scheme = scheme
            url.host = host
            url.fragment = nil
            if (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80) {
                url.port = nil
            }
            if !isM3U {
                while url.percentEncodedPath.hasSuffix("/") { url.percentEncodedPath.removeLast() }
            } else if url.percentEncodedPath == "/" {
                url.percentEncodedPath = ""
            }
            server = url.string ?? server
        }
        let user = isM3U ? "" : clean.username
        let key = "\(isM3U ? "m3u" : "xtream")|\(user.utf8.count):\(user)\(server)"
        return SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func defaultName(for credentials: ProviderCredentials) -> String {
        let clean = credentials.normalized
        if let url = URL(string: clean.server) {
            if url.isFileURL { return url.lastPathComponent }
            if let host = url.host, !host.isEmpty { return host }
        }
        return clean.isM3U ? "M3U Playlist" : "Xtream Codes"
    }

    static func displayName(for credentials: ProviderCredentials, in profiles: [Self]) -> String {
        let id = profileID(for: credentials)
        if let name = profiles.first(where: { $0.id == id })?.name, !name.isEmpty {
            return name
        }
        return defaultName(for: credentials)
    }

    var connectionLabel: String {
        Self.connectionLabel(for: credentials)
    }

    static func connectionLabel(for credentials: ProviderCredentials) -> String {
        let url = URLComponents(string: credentials.normalized.server)
        let host = url?.host.flatMap { $0.isEmpty ? nil : $0 } ?? defaultName(for: credentials)
        let hostAndPort = url?.port.map { "\(host):\($0)" } ?? host
        let address = if let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            "\(scheme)://\(hostAndPort)"
        } else {
            hostAndPort
        }
        return credentials.isM3U
            ? "M3U · \(address)"
            : "Xtream · \(address) · \(credentials.username)"
    }

    func hasSameDetails(as other: Self) -> Bool {
        id == other.id && name == other.name && credentials.normalized == other.credentials.normalized
    }
}

nonisolated enum SavedProviderIssue: String, Error, Sendable {
    case server = "Enter a server address that starts with http:// or https://."
    case playlist = "Enter a playlist link that starts with http:// or https://, or import a playlist file."
    case username = "Enter the username from your provider."
    case password = "Enter the password from your provider."
    case guide = "Check the TV guide links. Each must start with http:// or https://."
    case duplicate = "This connection is already saved. Use Edit on its row to change it."
    case limit = "You can save up to 12 providers. Remove one before adding another."
    case stale = "This provider changed while you were editing. Cancel and open it again."
    case syncConflict = "This provider has different details in iCloud. Turn off the pending sync change to keep using your local details."
    case connection = "Could not connect. Check the address, sign-in details, and internet connection. No changes were saved."
    case storage = "OzOTV could not save the provider. Try again."
}

nonisolated struct SavedProviderDraft: Equatable, Sendable {
    let original: SavedProviderProfile?
    var name: String
    var credentials: ProviderCredentials

    init(editing original: SavedProviderProfile? = nil, credentials: ProviderCredentials = .empty, name: String = "") {
        self.original = original
        self.name = original?.name ?? name
        self.credentials = original?.credentials ?? credentials
        if self.credentials.isM3U { self.credentials.sourceType = .m3u }
    }

    var connection: ProviderCredentials {
        var clean = credentials.normalized
        if clean.sourceType == .m3u {
            clean.username = ""
            clean.password = ""
        }
        return clean
    }

    var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? SavedProviderProfile.defaultName(for: connection) : trimmed
    }

    func withConnection(_ incoming: ProviderCredentials, includeGuideSettings: Bool) -> Self {
        var result = self
        let guideURL = credentials.xmltvURL
        let guideOffset = credentials.epgOffsetMinutes
        result.credentials = incoming.normalized
        if result.credentials.isM3U { result.credentials.sourceType = .m3u }
        if !includeGuideSettings {
            result.credentials.xmltvURL = guideURL
            result.credentials.epgOffsetMinutes = guideOffset
        }
        return result
    }

    func issue(in profiles: [SavedProviderProfile]) -> SavedProviderIssue? {
        let clean = connection
        if clean.sourceType == .m3u {
            let isLocal = URL(string: clean.server).map { $0.isFileURL && !$0.path.isEmpty } ?? false
            guard Self.isWebURL(clean.server) || isLocal || clean.server.hasPrefix("#EXTM3U") else { return .playlist }
        } else {
            guard Self.isWebURL(clean.server) else { return .server }
            guard !clean.username.isEmpty else { return .username }
            guard !clean.password.isEmpty else { return .password }
        }
        let guideURLs = clean.xmltvURL.components(separatedBy: CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines))
        if guideURLs.contains(where: { !$0.isEmpty && !Self.isWebURL($0) }) { return .guide }
        let id = SavedProviderProfile.profileID(for: clean)
        if let original, !profiles.contains(original) { return .stale }
        if profiles.contains(where: { $0.id == id && $0.id != original?.id }) { return .duplicate }
        if original == nil && profiles.count >= 12 { return .limit }
        return nil
    }

    func applying(to profiles: [SavedProviderProfile]) throws(SavedProviderIssue) -> [SavedProviderProfile] {
        if let issue = issue(in: profiles) { throw issue }
        let clean = connection
        let saved = SavedProviderProfile(
            id: SavedProviderProfile.profileID(for: clean), name: resolvedName, credentials: clean, addedAt: .now
        )
        return [saved] + profiles.filter { $0.id != original?.id }
    }

    private static func isWebURL(_ raw: String) -> Bool {
        guard raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URLComponents(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return false }
        return url.port.map { (1...65535).contains($0) } ?? true
    }
}

nonisolated enum SavedProviderRequest: Sendable {
    case save(SavedProviderDraft)
    case use(SavedProviderProfile)

    var credentials: ProviderCredentials {
        switch self {
        case .save(let draft): draft.connection
        case .use(let profile): profile.credentials
        }
    }

    var name: String {
        switch self {
        case .save(let draft): draft.resolvedName
        case .use(let profile): profile.name
        }
    }

    func appliesToSelection(_ current: ProviderCredentials) -> Bool {
        if case .save(let draft) = self, let original = draft.original {
            return current.isComplete && original.id == SavedProviderProfile.profileID(for: current)
        }
        return true
    }
}

nonisolated enum SavedProvidersStore {
    private static let localKey = "ozotv.savedProviders.v1"
    private static let ubiquitousKey = "ozotv.savedProviders.icloud.v1"
    private static let deletedKey = "ozotv.savedProviders.deleted.v1"
    private static let logger = Logger(subsystem: "com.sakromera.ozotv", category: "SavedProviders")

    static func cloudListChanged(_ notification: Notification) -> Bool {
        guard let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] else { return true }
        return keys.contains(ubiquitousKey) || keys.contains(deletedKey)
    }

    private struct Snapshot {
        var profiles: [SavedProviderProfile] = []
        var deleted: [String: Date] = [:]

        func merging(_ other: Snapshot) -> Snapshot {
            let deleted = deleted.merging(other.deleted, uniquingKeysWith: max)
            return Snapshot(profiles: coalesced(profiles + other.profiles, deleted: deleted), deleted: deleted)
        }

        mutating func delete(id: String) {
            profiles.removeAll { $0.id == id }
            deleted[id] = .now
        }
    }

    static func load(defaults: UserDefaults = .standard, includeICloud: Bool = true) -> [SavedProviderProfile] {
        let sync = includeICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults)
        do {
            return try snapshot(defaults: defaults, sync: sync).profiles
        } catch {
            logger.error("Could not load the saved provider list")
            return []
        }
    }

    static func isRemoved(_ credentials: ProviderCredentials, defaults: UserDefaults = .standard, includeICloud: Bool) -> Bool {
        let sync = includeICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults)
        do {
            let list = try snapshot(defaults: defaults, sync: sync)
            let id = SavedProviderProfile.profileID(for: credentials)
            return list.deleted[id] != nil && !list.profiles.contains { $0.id == id }
        } catch {
            logger.error("Could not check whether the provider was removed")
            return false
        }
    }

    private static func snapshot(defaults: UserDefaults, sync: Bool) throws(SavedProviderIssue) -> Snapshot {
        var local = try migrate(
            profiles: defaults.data(forKey: localKey),
            deleted: defaults.data(forKey: deletedKey)
        ) { defaults.set($0, forKey: localKey) }
        guard sync else { return local }
        let remote = try cloudSnapshot()
        let fromCloud = local.deleted.merging(remote.deleted, uniquingKeysWith: max)
        if fromCloud != local.deleted {
            local.deleted = fromCloud
            local.profiles = coalesced(local.profiles, deleted: fromCloud)
            try save(local, defaults: defaults, syncToICloud: false)
        }
        return local.merging(remote)
    }

    private static func cloudSnapshot() throws(SavedProviderIssue) -> Snapshot {
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.synchronize()
        return try migrate(profiles: cloud.data(forKey: ubiquitousKey), deleted: cloud.data(forKey: deletedKey)) {
            cloud.set($0, forKey: ubiquitousKey)
            cloud.synchronize()
        }
    }

    static func coalesced(_ profiles: [SavedProviderProfile], deleted: [String: Date] = [:]) -> [SavedProviderProfile] {
        var byID: [String: SavedProviderProfile] = [:]
        for var profile in profiles {
            profile.id = SavedProviderProfile.profileID(for: profile.credentials)
            if let removedAt = deleted[profile.id], profile.addedAt <= removedAt { continue }
            if let previous = byID[profile.id], previous.addedAt >= profile.addedAt { continue }
            byID[profile.id] = profile
        }
        return byID.values.sorted { $0.addedAt == $1.addedAt ? $0.id < $1.id : $0.addedAt > $1.addedAt }
    }

    private static func migrate(profiles: Data?, deleted: Data?, write: (Data) -> Void) throws(SavedProviderIssue) -> Snapshot {
        do {
            let decoder = JSONDecoder()
            let saved = try profiles.map { try decoder.decode([SavedProviderProfile].self, from: $0) } ?? []
            let removals = try deleted.map { try decoder.decode([String: Date].self, from: $0) } ?? [:]
            let migrated = coalesced(saved, deleted: removals)
            if migrated != saved { write(try JSONEncoder().encode(migrated)) }
            return Snapshot(profiles: migrated, deleted: removals)
        } catch {
            throw .storage
        }
    }

    private static func save(
        _ list: Snapshot,
        defaults: UserDefaults,
        syncToICloud: Bool
    ) throws(SavedProviderIssue) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(list.profiles),
              let deleted = try? encoder.encode(list.deleted) else { throw .storage }
        defaults.set(deleted, forKey: deletedKey)
        defaults.set(data, forKey: localKey)
        if syncToICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults) {
            let store = NSUbiquitousKeyValueStore.default
            store.set(deleted, forKey: deletedKey)
            store.set(data, forKey: ubiquitousKey)
            store.synchronize()
        }
    }

    @discardableResult
    static func commit(
        _ request: SavedProviderRequest,
        syncToICloud: Bool,
        updateSelection: Bool,
        defaults: UserDefaults = .standard
    ) throws(SavedProviderIssue) -> [SavedProviderProfile] {
        let wasSyncing = ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults)
        // Validate against the visible list; merge cloud-only entries before publishing when enabling sync.
        let current = try snapshot(defaults: defaults, sync: wasSyncing && (syncToICloud || updateSelection))
        var updated = current
        let enablingSync = updateSelection && syncToICloud && !wasSyncing
        if enablingSync {
            updated = try current.merging(cloudSnapshot())
            let reviewed: SavedProviderProfile?
            switch request {
            case .save(let draft): reviewed = draft.original
            case .use(let profile): reviewed = profile
            }
            if let reviewed {
                guard current.profiles.contains(reviewed) else { throw .stale }
                guard let index = updated.profiles.firstIndex(where: { $0.hasSameDetails(as: reviewed) }) else { throw .syncConflict }
                if case .save = request { updated.profiles[index] = reviewed }
            }
        }
        switch request {
        case .save(let draft):
            if let original = draft.original, !current.profiles.contains(original) { throw .stale }
            updated.profiles = try draft.applying(to: updated.profiles)
            if let original = draft.original, original.id != updated.profiles.first?.id {
                updated.delete(id: original.id)
            }
        case .use(let profile):
            guard current.profiles.contains(profile),
                  enablingSync || updated.profiles.contains(profile) else { throw .stale }
        }
        if updateSelection && !ProviderCredentialsStore.save(request.credentials, syncWithICloud: syncToICloud, defaults: defaults) {
            throw .storage
        }
        try save(updated, defaults: defaults, syncToICloud: syncToICloud)
        return updated.profiles
    }

    @discardableResult
    static func upsert(
        credentials: ProviderCredentials,
        name: String? = nil,
        defaults: UserDefaults = .standard,
        syncToICloud: Bool = true,
        onlyIfMissing: Bool = false,
        allowReAdd: Bool = false
    ) -> [SavedProviderProfile] {
        let clean = credentials.normalized
        do {
            let sync = syncToICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults)
            var list = try snapshot(defaults: defaults, sync: sync)
            guard clean.isComplete else {
                logger.error("Cannot register incomplete provider credentials")
                return list.profiles
            }
            let id = SavedProviderProfile.profileID(for: clean)
            let existing = list.profiles.first(where: { $0.id == id })
            if existing != nil && onlyIfMissing { return list.profiles }
            if existing == nil && list.deleted[id] != nil && !allowReAdd { return list.profiles }
            let explicit = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = explicit.flatMap { $0.isEmpty ? nil : $0 }
                ?? existing.flatMap { $0.name.isEmpty ? nil : $0.name }
                ?? SavedProviderProfile.defaultName(for: clean)
            list.profiles.removeAll { $0.id == id }
            list.profiles.insert(SavedProviderProfile(id: id, name: resolvedName, credentials: clean, addedAt: .now), at: 0)
            try save(list, defaults: defaults, syncToICloud: syncToICloud)
            return list.profiles
        } catch {
            logger.error("Could not register the provider")
            return load(defaults: defaults, includeICloud: syncToICloud)
        }
    }

    @discardableResult
    static func remove(
        _ profile: SavedProviderProfile,
        defaults: UserDefaults = .standard,
        syncToICloud: Bool = true
    ) throws(SavedProviderIssue) -> [SavedProviderProfile] {
        let sync = syncToICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults)
        var list = try snapshot(defaults: defaults, sync: sync)
        guard list.profiles.contains(profile) else { throw .stale }
        list.delete(id: profile.id)
        try save(list, defaults: defaults, syncToICloud: syncToICloud)
        return list.profiles
    }
}

// MARK: - Provider-Scoped Reset, Attachment, Migration & Catalog Reconciliation

nonisolated enum ProviderScopeKey {
    static let demo = "demo"

    private static func identityServer(_ raw: String) -> String {
        let normalized = LibraryCacheStore.normalizeServerURL(raw)
        guard var url = URLComponents(string: normalized), let port = defaultPort(for: url.scheme),
              url.port == port else { return normalized }
        url.port = nil
        return url.string ?? normalized
    }

    private static func defaultPort(for scheme: String?) -> Int? {
        switch scheme {
        case "http": 80
        case "https": 443
        default: nil
        }
    }

    private static func scope(server: String, source: ProviderSourceType, username: String) -> String {
        let raw = "\(source.rawValue)|\(server)|\(username)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func defaultPortAlias(from credentials: ProviderCredentials) -> (scopeKey: String, cacheKey: String)? {
        let clean = credentials.normalized
        guard clean.isComplete, var explicit = URLComponents(string: identityServer(clean.server)),
              explicit.port == nil, let port = defaultPort(for: explicit.scheme), explicit.host != nil else { return nil }
        explicit.port = port
        guard let server = explicit.string else { return nil }
        let source: ProviderSourceType = clean.isM3U ? .m3u : clean.sourceType
        return (
            scope(server: server, source: source, username: clean.isM3U ? "" : clean.username),
            "\(source.rawValue)|\(server)|\(clean.isM3U ? "m3u" : clean.username)"
        )
    }

    /// Canonical, collision-free scope key for a provider (normalized sourceType + server + username).
    /// Preserves URL path and query case so distinct case-sensitive endpoints never collide.
    /// Returns `""` when signed out / incomplete.
    static func make(from credentials: ProviderCredentials, isDemoMode: Bool = false) -> String {
        if isDemoMode { return demo }
        let clean = credentials.normalized
        guard clean.isComplete else { return "" }
        let effectiveType: ProviderSourceType = clean.isM3U ? .m3u : clean.sourceType
        let normalizedUser = effectiveType == .m3u ? "" : clean.username
        return scope(server: identityServer(clean.server), source: effectiveType, username: normalizedUser)
    }

    /// Case-preserving cache key matching `ProviderScopeKey.make` identity so case-sensitive usernames
    /// or URL paths never share an offline catalog cache across accounts.
    static func cacheAccountKey(from credentials: ProviderCredentials) -> String {
        let clean = credentials.normalized
        let normServer = identityServer(clean.server)
        let effectiveType: ProviderSourceType = clean.isM3U ? .m3u : clean.sourceType
        let userPart = effectiveType == .m3u ? "m3u" : clean.username
        return "\(effectiveType.rawValue)|\(normServer)|\(userPart)"
    }
}

nonisolated enum ProviderSwitchAction: String, Codable, Hashable, Sendable {
    /// Kept globally across all providers without requiring reconfiguration.
    case keep
    /// Attached to each provider: parked when switching away, restored & catalog-validated when returning, permanently deleted when that provider is removed.
    case attachToProvider
    /// Cleared immediately and recalculated from the new provider's catalog.
    case recalculate
    /// Cleared because it holds provider-specific links or identifiers with no stable cross-provider identity.
    case clear
}

nonisolated enum ProviderDataSurface: String, CaseIterable, Codable, Hashable, Sendable {
    case preferencesAndProfiles
    case tastePreferences
    case completedDownloads
    case favourites
    case watchHistoryAndContinueWatching
    case topShelfOffers
    case recommendations
    case spotlightIndex
    case lastPlayedAndResume
    case newEpisodeRadar
    case recentLiveChannels
    case customChannelListEntries
    case hiddenAndPinnedCategories
    case tasteProviderSignals
    case directEPGOverrides
    case programReminders
    case mediaInfoCache
    case activeDownloadJobs
}

nonisolated struct ProviderSurfacePolicy: Equatable, Hashable, Sendable {
    let surface: ProviderDataSurface
    let action: ProviderSwitchAction
    let plainLanguageRule: String
}

/// Explicit per-data-type rules for switching providers — single source of truth shared by code and UI copy.
nonisolated enum ProviderSwitchPolicy {
    static let rules: [ProviderSurfacePolicy] = [
        ProviderSurfacePolicy(
            surface: .preferencesAndProfiles,
            action: .keep,
            plainLanguageRule: "App settings, parental controls, profiles, and Trakt preferences stay intact."
        ),
        ProviderSurfacePolicy(
            surface: .tastePreferences,
            action: .keep,
            plainLanguageRule: "Your languages, genres, moods, era, and rating preferences stay intact."
        ),
        ProviderSurfacePolicy(
            surface: .completedDownloads,
            action: .keep,
            plainLanguageRule: "Completed offline downloads stay on your device with old provider links removed."
        ),
        ProviderSurfacePolicy(
            surface: .favourites,
            action: .attachToProvider,
            plainLanguageRule: "Favourites stay attached to each provider (restored if you switch back; deleted if you remove that provider)."
        ),
        ProviderSurfacePolicy(
            surface: .watchHistoryAndContinueWatching,
            action: .attachToProvider,
            plainLanguageRule: "Watch history and Continue Watching stay attached to each provider (restored if you switch back; deleted if you remove that provider)."
        ),
        ProviderSurfacePolicy(
            surface: .topShelfOffers,
            action: .recalculate,
            plainLanguageRule: "Top Shelf offers are refreshed for the active provider."
        ),
        ProviderSurfacePolicy(
            surface: .recommendations,
            action: .recalculate,
            plainLanguageRule: "Recommendations are recalculated against the new provider using your saved preferences."
        ),
        ProviderSurfacePolicy(
            surface: .spotlightIndex,
            action: .recalculate,
            plainLanguageRule: "Spotlight search items are updated for the new provider."
        ),
        ProviderSurfacePolicy(
            surface: .lastPlayedAndResume,
            action: .clear,
            plainLanguageRule: "Last played shortcut was cleared."
        ),
        ProviderSurfacePolicy(
            surface: .newEpisodeRadar,
            action: .clear,
            plainLanguageRule: "New episode alerts from the previous provider were cleared."
        ),
        ProviderSurfacePolicy(
            surface: .recentLiveChannels,
            action: .clear,
            plainLanguageRule: "Recent live channels were cleared."
        ),
        ProviderSurfacePolicy(
            surface: .customChannelListEntries,
            action: .clear,
            plainLanguageRule: "Custom channel list names were kept; channels from the previous provider were cleared."
        ),
        ProviderSurfacePolicy(
            surface: .hiddenAndPinnedCategories,
            action: .clear,
            plainLanguageRule: "Hidden and pinned categories were cleared."
        ),
        ProviderSurfacePolicy(
            surface: .tasteProviderSignals,
            action: .clear,
            plainLanguageRule: "Previous provider title/category dismissals and reactions were cleared while keeping your preferences."
        ),
        ProviderSurfacePolicy(
            surface: .directEPGOverrides,
            action: .clear,
            plainLanguageRule: "Stream-ID EPG overrides from the previous provider were cleared; channel-name matches were kept."
        ),
        ProviderSurfacePolicy(
            surface: .programReminders,
            action: .clear,
            plainLanguageRule: "Scheduled program reminders from the previous provider were cancelled."
        ),
        ProviderSurfacePolicy(
            surface: .mediaInfoCache,
            action: .clear,
            plainLanguageRule: "Cached metadata from the previous provider was cleared."
        ),
        ProviderSurfacePolicy(
            surface: .activeDownloadJobs,
            action: .clear,
            plainLanguageRule: "In-progress downloads from the previous provider were cancelled."
        )
    ]

    static func rule(for surface: ProviderDataSurface) -> ProviderSurfacePolicy {
        rules.first { $0.surface == surface }!
    }
}

/// Plain-language outcome produced once per completed provider switch to inform the user what was kept, switched, recalculated, or cleared.
nonisolated struct ProviderSwitchSummary: Equatable, Identifiable, Sendable {
    let id: UUID
    let targetProviderName: String
    let targetScopeKey: String
    let profileID: String
    var restoredFavouritesCount: Int
    var restoredHistoryCount: Int
    var unavailableSavedItemCount: Int
    let clearedCustomListChannelsCount: Int
    let clearedHiddenCategoriesCount: Int
    let clearedPinnedCategoriesCount: Int
    let clearedRecentLiveCount: Int
    let clearedNewEpisodeAlertsCount: Int
    let cancelledRemindersCount: Int
    let cancelledActiveDownloadsCount: Int
    let keptLocalDownloadsCount: Int
    let clearedDirectEPGOverridesCount: Int
    let clearedTasteSignalsCount: Int
    let previousFavouritesParkedCount: Int
    let previousHistoryParkedCount: Int

    init(
        id: UUID = UUID(),
        targetProviderName: String,
        targetScopeKey: String,
        profileID: String,
        restoredFavouritesCount: Int = 0,
        restoredHistoryCount: Int = 0,
        unavailableSavedItemCount: Int = 0,
        clearedCustomListChannelsCount: Int = 0,
        clearedHiddenCategoriesCount: Int = 0,
        clearedPinnedCategoriesCount: Int = 0,
        clearedRecentLiveCount: Int = 0,
        clearedNewEpisodeAlertsCount: Int = 0,
        cancelledRemindersCount: Int = 0,
        cancelledActiveDownloadsCount: Int = 0,
        keptLocalDownloadsCount: Int = 0,
        clearedDirectEPGOverridesCount: Int = 0,
        clearedTasteSignalsCount: Int = 0,
        previousFavouritesParkedCount: Int = 0,
        previousHistoryParkedCount: Int = 0
    ) {
        self.id = id
        self.targetProviderName = targetProviderName
        self.targetScopeKey = targetScopeKey
        self.profileID = profileID
        self.restoredFavouritesCount = restoredFavouritesCount
        self.restoredHistoryCount = restoredHistoryCount
        self.unavailableSavedItemCount = unavailableSavedItemCount
        self.clearedCustomListChannelsCount = clearedCustomListChannelsCount
        self.clearedHiddenCategoriesCount = clearedHiddenCategoriesCount
        self.clearedPinnedCategoriesCount = clearedPinnedCategoriesCount
        self.clearedRecentLiveCount = clearedRecentLiveCount
        self.clearedNewEpisodeAlertsCount = clearedNewEpisodeAlertsCount
        self.cancelledRemindersCount = cancelledRemindersCount
        self.cancelledActiveDownloadsCount = cancelledActiveDownloadsCount
        self.keptLocalDownloadsCount = keptLocalDownloadsCount
        self.clearedDirectEPGOverridesCount = clearedDirectEPGOverridesCount
        self.clearedTasteSignalsCount = clearedTasteSignalsCount
        self.previousFavouritesParkedCount = previousFavouritesParkedCount
        self.previousHistoryParkedCount = previousHistoryParkedCount
    }

    var headline: String {
        "Switched to \(targetProviderName)"
    }

    func applies(to scopeKey: String, profileID: String) -> Bool {
        !scopeKey.isEmpty && scopeKey == targetScopeKey && profileID == self.profileID
    }

    /// Plain-language bullet points reflecting every explicit per-surface rule that took effect.
    var details: [String] {
        var lines: [String] = []
        lines.append("Kept: your settings, profiles, and taste preferences.")
        if keptLocalDownloadsCount > 0 {
            lines.append("Kept: \(keptLocalDownloadsCount) completed offline download\(keptLocalDownloadsCount == 1 ? "" : "s") (old provider links removed).")
        }

        // Provider-attached Favourites & Watch History
        if restoredFavouritesCount > 0 || restoredHistoryCount > 0 {
            var restoredParts: [String] = []
            if restoredFavouritesCount > 0 {
                restoredParts.append("\(restoredFavouritesCount) favourite\(restoredFavouritesCount == 1 ? "" : "s")")
            }
            if restoredHistoryCount > 0 {
                restoredParts.append("\(restoredHistoryCount) watch history item\(restoredHistoryCount == 1 ? "" : "s")")
            }
            lines.append("Loaded for this provider: \(restoredParts.joined(separator: " and ")).")
        } else {
            lines.append("Favourites and watch history are saved per provider — this provider starts fresh, and your previous provider's lists remain attached to it if you switch back.")
        }

        if unavailableSavedItemCount > 0 {
            lines.append("Kept \(unavailableSavedItemCount) saved item\(unavailableSavedItemCount == 1 ? "" : "s") not currently available from this provider.")
        }

        lines.append("Refreshed: recommendations and Top Shelf offers for the new provider.")

        var clearedParts: [String] = []
        if clearedRecentLiveCount > 0 { clearedParts.append("recent live channels") }
        if clearedCustomListChannelsCount > 0 { clearedParts.append("channels inside custom lists (list names kept)") }
        if clearedHiddenCategoriesCount > 0 || clearedPinnedCategoriesCount > 0 { clearedParts.append("hidden & pinned categories") }
        if clearedNewEpisodeAlertsCount > 0 { clearedParts.append("new episode alerts") }
        if cancelledRemindersCount > 0 { clearedParts.append("\(cancelledRemindersCount) program reminder\(cancelledRemindersCount == 1 ? "" : "s")") }
        if cancelledActiveDownloadsCount > 0 { clearedParts.append("\(cancelledActiveDownloadsCount) in-progress download\(cancelledActiveDownloadsCount == 1 ? "" : "s")") }
        if clearedDirectEPGOverridesCount > 0 { clearedParts.append("stream-ID EPG overrides") }
        if clearedTasteSignalsCount > 0 { clearedParts.append("old title reactions/dismissals") }
        if !clearedParts.isEmpty {
            lines.append("Cleared from the previous provider: \(clearedParts.joined(separator: ", ")).")
        }
        return lines
    }
}

/// Refreshes saved metadata without treating a missing catalog result as a user deletion.
nonisolated enum ProviderCatalogReconciler {
    struct ReconcileResult<Entry: Sendable>: Sendable {
        let entries: [Entry]
        let unavailableCount: Int
    }

    struct CatalogLookup: Sendable {
        let byID: [LibrarySection: [String: StreamItem]]
        /// Unambiguous exact `directSource` URL lookup per section so M3U playlists reordered by row index
        /// do not lose saved favourites or watch history within the same provider.
        let byUniqueDirectURL: [LibrarySection: [String: StreamItem]]
    }

    static func buildLookup(from items: [LibrarySection: [StreamItem]]) -> CatalogLookup {
        var byID: [LibrarySection: [String: StreamItem]] = [:]
        var byUniqueURL: [LibrarySection: [String: StreamItem]] = [:]
        for (section, list) in items {
            var map: [String: StreamItem] = [:]
            var urlCounts: [String: Int] = [:]
            var urlFirst: [String: StreamItem] = [:]
            map.reserveCapacity(list.count)
            for item in list {
                map[item.id] = item
                if let sid = item.streamID, map[sid] == nil {
                    map[sid] = item
                }
                if let urlStr = item.directSource?.absoluteString, !urlStr.isEmpty {
                    urlCounts[urlStr, default: 0] += 1
                    if urlFirst[urlStr] == nil {
                        urlFirst[urlStr] = item
                    }
                }
            }
            var uniqueURLMap: [String: StreamItem] = [:]
            for (urlStr, count) in urlCounts where count == 1 {
                if let item = urlFirst[urlStr] {
                    uniqueURLMap[urlStr] = item
                }
            }
            byID[section] = map
            byUniqueURL[section] = uniqueURLMap
        }
        return CatalogLookup(byID: byID, byUniqueDirectURL: byUniqueURL)
    }

    static func catalogIndex(from items: [LibrarySection: [StreamItem]]) -> [LibrarySection: [String: StreamItem]] {
        buildLookup(from: items).byID
    }

    /// Checks whether a given item belongs to the active provider's catalog.
    /// Falls back to an unambiguous exact `directSource` URL match within the same section to survive M3U row reordering.
    static func catalogItem(
        for item: StreamItem,
        in section: LibrarySection,
        lookup: CatalogLookup
    ) -> StreamItem? {
        if let map = lookup.byID[section] {
            if let exact = map[item.id] { return exact }
            if let sid = item.streamID, let byStream = map[sid] { return byStream }
        }
        if let urlStr = item.directSource?.absoluteString,
           let byURL = lookup.byUniqueDirectURL[section]?[urlStr] {
            return byURL
        }
        return nil
    }

    static func catalogItem(
        for item: StreamItem,
        in section: LibrarySection,
        index: [LibrarySection: [String: StreamItem]]
    ) -> StreamItem? {
        guard let map = index[section] else { return nil }
        if let exact = map[item.id] { return exact }
        if let sid = item.streamID, let byStream = map[sid] { return byStream }
        return nil
    }

    static func reconcileFavourites(
        _ entries: [FavouriteEntry],
        using lookup: CatalogLookup
    ) -> ReconcileResult<FavouriteEntry> {
        var unavailable = 0
        var seen: Set<String> = []
        let updatedEntries = entries.compactMap { entry -> FavouriteEntry? in
            let fresh = catalogItem(for: entry.item, in: entry.section, lookup: lookup)
            var updated = entry
            if let fresh { updated.item = fresh }
            guard seen.insert(updated.id).inserted else { return nil }
            if fresh == nil {
                unavailable += 1
            }
            return updated
        }
        return ReconcileResult(entries: updatedEntries, unavailableCount: unavailable)
    }

    static func reconcileWatchHistory(
        _ entries: [WatchHistoryEntry],
        using lookup: CatalogLookup,
        deletedIDs: [String: Date] = [:]
    ) -> ReconcileResult<WatchHistoryEntry> {
        var deletions = deletedIDs
        var unavailableIDs: Set<String> = []
        let updatedEntries = entries.map { entry in
            guard let fresh = catalogItem(for: entry.item, in: entry.section, lookup: lookup) else {
                unavailableIDs.insert(entry.id)
                return entry
            }
            var updated = entry
            updated.item = fresh
            if updated.id != entry.id, let deletedAt = deletedIDs[entry.id] {
                deletions[updated.id] = max(deletions[updated.id] ?? .distantPast, deletedAt)
            }
            return updated
        }
        let visible = updatedEntries.filter { entry in
            deletions[entry.id].map { entry.watchedAt > $0 } ?? true
        }
        // A reordered playlist can bring old and new row IDs together after sync.
        let reconciled = Set(visible.map(\.id)).count == visible.count ? visible : UserLibrarySyncMerger.mergeHistory(
            local: visible,
            localClearedAt: nil,
            remote: SyncedHistoryPayload(updatedAt: .distantPast, clearedAt: nil, entries: []),
            limit: visible.count
        ).entries
        return ReconcileResult(entries: reconciled, unavailableCount: reconciled.filter { unavailableIDs.contains($0.id) }.count)
    }
}

/// Manages per-provider storage for attached user lists (Favourites & Watch History), one-time migration
/// from legacy unscoped keys, and permanent purge when a saved provider is deleted.
nonisolated enum ProviderScopeStorage {
    static let currentMigrationVersion = 1

    private static let migrationVersionKey = "ozotv.providerScope.migrationVersion.v1"
    private static let activeScopeKeyDefaultsKey = "ozotv.providerScope.activeKey.v1"
    private static let knownScopeKeysDefaultsKey = "ozotv.providerScope.knownKeys.v1"

    // Legacy unscoped UserDefaults base keys (matching UserLibraryStore)
    private static let legacyHistoryKey = "ozotv.watchHistory.v1"
    private static let legacyHistoryClearedAtKey = "ozotv.watchHistoryClearedAt.v1"
    private static let legacyDeletedHistoryIDsKey = "ozotv.deletedHistoryIDs.v1"
    private static let legacyFavouritesKey = "ozotv.favourites.v1"
    private static let legacyFavouritesUpdatedAtKey = "ozotv.favouritesUpdatedAt.v1"
    private static let legacyWatchLaterKey = "ozotv.watchLater.v1"

    struct AttachedHistorySnapshot: Equatable, Sendable {
        var entries: [WatchHistoryEntry]
        var clearedAt: Date?
        var deletedIDs: [String: Date]
    }

    struct AttachedFavouritesSnapshot: Equatable, Sendable {
        var entries: [FavouriteEntry]
        var updatedAt: Date
    }

    static func scopedKey(profilePrefix: String, scopeKey: String, base: String) -> String {
        guard !scopeKey.isEmpty else { return profilePrefix + base }
        return "\(profilePrefix)ozotv.provider.\(scopeKey).\(base)"
    }

    static func activeScopeKey(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: activeScopeKeyDefaultsKey) ?? ""
    }

    static func setActiveScopeKey(_ scopeKey: String, defaults: UserDefaults = .standard) {
        defaults.set(scopeKey, forKey: activeScopeKeyDefaultsKey)
        if !scopeKey.isEmpty {
            registerKnownScopeKey(scopeKey, defaults: defaults)
        }
    }

    static func knownScopeKeys(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: knownScopeKeysDefaultsKey) ?? [])
    }

    static func registerKnownScopeKey(_ scopeKey: String, defaults: UserDefaults = .standard) {
        guard !scopeKey.isEmpty else { return }
        var keys = knownScopeKeys(defaults: defaults)
        if keys.insert(scopeKey).inserted {
            defaults.set(Array(keys).sorted(), forKey: knownScopeKeysDefaultsKey)
        }
    }

    // MARK: Favourites (Attached to Provider)

    static func loadFavourites(
        profilePrefix: String,
        scopeKey: String,
        defaults: UserDefaults = .standard
    ) -> AttachedFavouritesSnapshot {
        guard !scopeKey.isEmpty else {
            return AttachedFavouritesSnapshot(entries: [], updatedAt: .distantPast)
        }
        let entriesKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "favourites.v1")
        let updatedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "favouritesUpdatedAt.v1")
        let entries: [FavouriteEntry]
        if let data = defaults.data(forKey: entriesKey),
           let decoded = try? JSONDecoder().decode([FavouriteEntry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
        let updatedAt = (defaults.object(forKey: updatedKey) as? Date) ?? .distantPast
        return AttachedFavouritesSnapshot(entries: entries, updatedAt: updatedAt)
    }

    static func saveFavourites(
        _ entries: [FavouriteEntry],
        updatedAt: Date,
        profilePrefix: String,
        scopeKey: String,
        defaults: UserDefaults = .standard
    ) {
        guard !scopeKey.isEmpty else { return }
        registerKnownScopeKey(scopeKey, defaults: defaults)
        let entriesKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "favourites.v1")
        let updatedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "favouritesUpdatedAt.v1")
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: entriesKey)
        }
        defaults.set(updatedAt, forKey: updatedKey)
    }

    // MARK: Watch History (Attached to Provider)

    static func loadHistory(
        profilePrefix: String,
        scopeKey: String,
        defaults: UserDefaults = .standard
    ) -> AttachedHistorySnapshot {
        guard !scopeKey.isEmpty else {
            return AttachedHistorySnapshot(entries: [], clearedAt: nil, deletedIDs: [:])
        }
        let entriesKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "watchHistory.v1")
        let clearedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "watchHistoryClearedAt.v1")
        let deletedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "deletedHistoryIDs.v1")
        let entries: [WatchHistoryEntry]
        if let data = defaults.data(forKey: entriesKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryEntry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
        let clearedAt = defaults.object(forKey: clearedKey) as? Date
        let deletedIDs: [String: Date]
        if let data = defaults.data(forKey: deletedKey),
           let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
            deletedIDs = decoded
        } else {
            deletedIDs = [:]
        }
        return AttachedHistorySnapshot(entries: entries, clearedAt: clearedAt, deletedIDs: deletedIDs)
    }

    static func saveHistory(
        _ entries: [WatchHistoryEntry],
        clearedAt: Date?,
        deletedIDs: [String: Date],
        profilePrefix: String,
        scopeKey: String,
        defaults: UserDefaults = .standard
    ) {
        guard !scopeKey.isEmpty else { return }
        registerKnownScopeKey(scopeKey, defaults: defaults)
        let entriesKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "watchHistory.v1")
        let clearedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "watchHistoryClearedAt.v1")
        let deletedKey = scopedKey(profilePrefix: profilePrefix, scopeKey: scopeKey, base: "deletedHistoryIDs.v1")
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: entriesKey)
        }
        if let clearedAt {
            defaults.set(clearedAt, forKey: clearedKey)
        } else {
            defaults.removeObject(forKey: clearedKey)
        }
        if let data = try? JSONEncoder().encode(deletedIDs) {
            defaults.set(data, forKey: deletedKey)
        }
    }

    // MARK: One-Time Migration for Existing Users

    static func migrateDefaultPortAlias(
        credentials: ProviderCredentials,
        profilePrefixes: [String],
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = nil
    ) {
        guard let alias = ProviderScopeKey.defaultPortAlias(from: credentials) else { return }
        let scope = ProviderScopeKey.make(from: credentials)
        guard !scope.isEmpty, alias.scopeKey != scope else { return }

        for prefix in Set(profilePrefixes) {
            let marker = scopedKey(profilePrefix: prefix, scopeKey: scope, base: "defaultPortAliasMerged.v1")
            guard !defaults.bool(forKey: marker) else { continue }
            func cloudKey(_ key: String, _ scopeKey: String) -> String {
                scopedKey(profilePrefix: prefix, scopeKey: scopeKey, base: key)
            }
            func favourites(_ key: String) -> AttachedFavouritesSnapshot {
                let local = loadFavourites(profilePrefix: prefix, scopeKey: key, defaults: defaults)
                guard let data = cloud?.data(forKey: cloudKey("icloud.favourites.v1", key)),
                      let remote = try? JSONDecoder().decode(SyncedCollectionEnvelope<[FavouriteEntry]>.self, from: data),
                      remote.updatedAt > local.updatedAt else { return local }
                return AttachedFavouritesSnapshot(entries: remote.value, updatedAt: remote.updatedAt)
            }
            func history(_ key: String) -> AttachedHistorySnapshot {
                let local = loadHistory(profilePrefix: prefix, scopeKey: key, defaults: defaults)
                guard let data = cloud?.data(forKey: cloudKey("icloud.watchHistory.v1", key)),
                      let remote = try? JSONDecoder().decode(SyncedHistoryPayload.self, from: data) else { return local }
                let merged = UserLibrarySyncMerger.mergeHistory(
                    local: local.entries, localClearedAt: local.clearedAt, localDeletedAt: local.deletedIDs, remote: remote
                )
                return AttachedHistorySnapshot(entries: merged.entries, clearedAt: merged.clearedAt, deletedIDs: merged.deletedEntryDates)
            }

            let previousFavs = favourites(alias.scopeKey)
            let previousHistory = history(alias.scopeKey)
            let hasFavourites = previousFavs.updatedAt > .distantPast || !previousFavs.entries.isEmpty
            let hasHistory = !previousHistory.entries.isEmpty || previousHistory.clearedAt != nil || !previousHistory.deletedIDs.isEmpty
            guard hasFavourites || hasHistory else { continue }

            if hasFavourites {
                let currentFavs = favourites(scope)
                let sharedMarker = cloudKey("icloud.defaultPortFavouriteMigration.v1", scope)
                let migratedRevision = cloud?.object(forKey: sharedMarker) as? Date
                let canonicalCloud = cloud?.data(forKey: cloudKey("icloud.favourites.v1", scope))
                    .flatMap { try? JSONDecoder().decode(SyncedCollectionEnvelope<[FavouriteEntry]>.self, from: $0) }
                let alreadyMigrated = migratedRevision.map { $0 >= previousFavs.updatedAt } == true
                    || canonicalCloud.map { $0.updatedAt >= previousFavs.updatedAt } == true
                let (primary, secondary) = currentFavs.updatedAt >= previousFavs.updatedAt ? (currentFavs, previousFavs) : (previousFavs, currentFavs)
                var seen: Set<String> = []
                if alreadyMigrated {
                    saveFavourites(currentFavs.entries, updatedAt: currentFavs.updatedAt, profilePrefix: prefix, scopeKey: scope, defaults: defaults)
                } else {
                    let favs = primary.entries.isEmpty && primary.updatedAt > secondary.updatedAt
                        ? []
                        : (primary.entries + secondary.entries).filter { seen.insert($0.id).inserted }
                    let updatedAt = max(Date.now, primary.updatedAt)
                    saveFavourites(favs, updatedAt: updatedAt, profilePrefix: prefix, scopeKey: scope, defaults: defaults)
                    if let cloud, let data = try? JSONEncoder().encode(SyncedCollectionEnvelope(updatedAt: updatedAt, value: favs)) {
                        cloud.set(data, forKey: cloudKey("icloud.favourites.v1", scope))
                        cloud.set(previousFavs.updatedAt, forKey: sharedMarker)
                    }
                }
            }

            if hasHistory {
                let currentHistory = history(scope)
                let updatedAt = Date.now
                let merged = UserLibrarySyncMerger.mergeHistory(
                    local: currentHistory.entries,
                    localClearedAt: currentHistory.clearedAt,
                    localDeletedAt: currentHistory.deletedIDs,
                    remote: SyncedHistoryPayload(
                        updatedAt: updatedAt, clearedAt: previousHistory.clearedAt,
                        entries: previousHistory.entries, deletedEntryDates: previousHistory.deletedIDs
                    )
                )
                saveHistory(
                    merged.entries, clearedAt: merged.clearedAt, deletedIDs: merged.deletedEntryDates,
                    profilePrefix: prefix, scopeKey: scope, defaults: defaults
                )
                if let cloud, let data = try? JSONEncoder().encode(SyncedHistoryPayload(
                    updatedAt: updatedAt, clearedAt: merged.clearedAt, entries: merged.entries, deletedEntryDates: merged.deletedEntryDates
                )) {
                    cloud.set(data, forKey: cloudKey("icloud.watchHistory.v1", scope))
                }
            }
            defaults.set(true, forKey: marker)
        }
    }

    /// Migrates pre-scoping unscoped favourites & watch history into the active provider's scope
    /// across all user profiles without touching `AppSettings`, `UserProfiles`, or `TasteProfile`.
    /// When launched signed out (`activeScopeKey.isEmpty`), leaves migration pending so legacy data
    /// is never silently abandoned before the user reconnects.
    @discardableResult
    static func migrateLegacyDataIfNeeded(
        activeScopeKey: String,
        profilePrefixes: [String],
        defaults: UserDefaults = .standard
    ) -> Bool {
        let current = defaults.integer(forKey: migrationVersionKey)
        guard current < currentMigrationVersion else {
            if !activeScopeKey.isEmpty && self.activeScopeKey(defaults: defaults).isEmpty {
                setActiveScopeKey(activeScopeKey, defaults: defaults)
            }
            return false
        }
        guard !activeScopeKey.isEmpty else {
            // Keep migration pending until a provider scope is established.
            return false
        }

        let uniquePrefixes = Array(Set(profilePrefixes.isEmpty ? [""] : profilePrefixes))
        for p in uniquePrefixes {
            // Migrate Favourites (+ legacy Watch Later merged in)
            let existingScopedFavs = loadFavourites(profilePrefix: p, scopeKey: activeScopeKey, defaults: defaults)
            if existingScopedFavs.entries.isEmpty {
                var legacyFavs: [FavouriteEntry] = []
                if let data = defaults.data(forKey: p + legacyFavouritesKey),
                   let decoded = try? JSONDecoder().decode([FavouriteEntry].self, from: data) {
                    legacyFavs = decoded
                }
                if let wlData = defaults.data(forKey: p + legacyWatchLaterKey),
                   let wlDecoded = try? JSONDecoder().decode([WatchLaterEntry].self, from: wlData) {
                    var seen = Set(legacyFavs.map(\.id))
                    for w in wlDecoded where seen.insert(w.id).inserted {
                        legacyFavs.append(FavouriteEntry(section: w.section, item: w.item, addedAt: w.addedAt))
                    }
                }
                let favUpdated = (defaults.object(forKey: p + legacyFavouritesUpdatedAtKey) as? Date) ?? (legacyFavs.isEmpty ? .distantPast : .now)
                if !legacyFavs.isEmpty {
                    saveFavourites(legacyFavs, updatedAt: favUpdated, profilePrefix: p, scopeKey: activeScopeKey, defaults: defaults)
                }
            }

            // Migrate Watch History
            let existingScopedHistory = loadHistory(profilePrefix: p, scopeKey: activeScopeKey, defaults: defaults)
            if existingScopedHistory.entries.isEmpty {
                var legacyHistory: [WatchHistoryEntry] = []
                if let data = defaults.data(forKey: p + legacyHistoryKey),
                   let decoded = try? JSONDecoder().decode([WatchHistoryEntry].self, from: data) {
                    legacyHistory = decoded
                }
                let clearedAt = defaults.object(forKey: p + legacyHistoryClearedAtKey) as? Date
                var deletedIDs: [String: Date] = [:]
                if let data = defaults.data(forKey: p + legacyDeletedHistoryIDsKey),
                   let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
                    deletedIDs = decoded
                }
                if !legacyHistory.isEmpty || clearedAt != nil || !deletedIDs.isEmpty {
                    saveHistory(
                        legacyHistory,
                        clearedAt: clearedAt,
                        deletedIDs: deletedIDs,
                        profilePrefix: p,
                        scopeKey: activeScopeKey,
                        defaults: defaults
                    )
                }
            }
        }
        setActiveScopeKey(activeScopeKey, defaults: defaults)
        defaults.set(currentMigrationVersion, forKey: migrationVersionKey)
        return true
    }

    // MARK: Permanent Purge When a Saved Provider Is Deleted

    /// Permanently deletes all provider-attached favourites & watch history across every profile (and iCloud KVS)
    /// when the user removes a saved provider.
    static func purgeProviderData(
        scopeKey: String,
        profilePrefixes: [String],
        cacheAccountKey: String? = nil,
        cacheDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = nil
    ) {
        guard !scopeKey.isEmpty else { return }
        let uniquePrefixes = Array(Set(profilePrefixes.isEmpty ? [""] : profilePrefixes))
        let bases = [
            "favourites.v1",
            "favouritesUpdatedAt.v1",
            "watchHistory.v1",
            "watchHistoryClearedAt.v1",
            "deletedHistoryIDs.v1"
        ]
        let cloudBases = [
            "icloud.favourites.v1",
            "icloud.watchHistory.v1",
            "icloud.watchLater.v1",
            "icloud.hiddenCategories.v1",
            "icloud.pinnedCategories.v1",
            "icloud.customChannelLists.v1",
            "icloud.recentLive.v1",
            "icloud.newEpisodeAlerts.v1"
        ]
        for p in uniquePrefixes {
            for base in bases {
                defaults.removeObject(forKey: scopedKey(profilePrefix: p, scopeKey: scopeKey, base: base))
            }
            if let cloud {
                for base in cloudBases {
                    cloud.removeObject(forKey: scopedKey(profilePrefix: p, scopeKey: scopeKey, base: base))
                }
            }
        }
        cloud?.synchronize()

        var keys = knownScopeKeys(defaults: defaults)
        if keys.remove(scopeKey) != nil {
            defaults.set(Array(keys).sorted(), forKey: knownScopeKeysDefaultsKey)
        }
        if activeScopeKey(defaults: defaults) == scopeKey {
            defaults.removeObject(forKey: activeScopeKeyDefaultsKey)
        }
        if let cacheAccountKey, !cacheAccountKey.isEmpty {
            LibraryCacheStore.clear(forAccountKey: cacheAccountKey, directory: cacheDirectory)
        }
    }
}

// MARK: - Legal Public Demo Streams (App Store Review & Instant Preview)

nonisolated enum DemoCatalog {
    static let liveCategories = [ProviderCategory(id: "demo-live", name: "Demo Channels")]
    static let movieCategories = [ProviderCategory(id: "demo-movies", name: "Open Cinema")]
    static let seriesCategories = [ProviderCategory(id: "demo-series", name: "Blender Shorts")]

    static let liveItems: [StreamItem] = [
        StreamItem(
            id: "demo-live-bipbop",
            name: "Apple BipBop HD (Multi-Track HLS)",
            streamID: "demo-live-bipbop",
            categoryID: "demo-live",
            directSource: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8")
        ),
        StreamItem(
            id: "demo-live-16x9",
            name: "Apple Live 16:9 Test Feed",
            streamID: "demo-live-16x9",
            categoryID: "demo-live",
            directSource: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")
        )
    ]

    static let movieItems: [StreamItem] = [
        StreamItem(
            id: "demo-movie-bbb",
            name: "Big Buck Bunny",
            streamID: "demo-movie-bbb",
            categoryID: "demo-movies",
            containerExtension: "m3u8",
            directSource: URL(string: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"),
            artwork: URL(string: "https://peach.blender.org/wp-content/uploads/bbb-splash.png"),
            backdrop: URL(string: "https://peach.blender.org/wp-content/uploads/bbb-splash.png"),
            rating: 8.2
        ),
        StreamItem(
            id: "demo-movie-sintel",
            name: "Sintel",
            streamID: "demo-movie-sintel",
            categoryID: "demo-movies",
            containerExtension: "mp4",
            directSource: URL(string: "https://archive.org/download/Sintel/sintel-2048-surround_512kb.mp4"),
            artwork: URL(string: "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg"),
            backdrop: URL(string: "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg"),
            rating: 8.5
        ),
        StreamItem(
            id: "demo-movie-tos",
            name: "Tears of Steel",
            streamID: "demo-movie-tos",
            categoryID: "demo-movies",
            containerExtension: "m3u8",
            directSource: URL(string: "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8"),
            artwork: URL(string: "https://mango.blender.org/wp-content/uploads/2013/05/01_thom_celia_bridge.jpg"),
            backdrop: URL(string: "https://mango.blender.org/wp-content/uploads/2013/05/01_thom_celia_bridge.jpg"),
            rating: 7.9
        )
    ]

    static let seriesItems: [StreamItem] = [
        StreamItem(
            id: "demo-series-blender",
            name: "Blender Open Shorts",
            streamID: "demo-series-blender",
            categoryID: "demo-series",
            artwork: URL(string: "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg"),
            backdrop: URL(string: "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg"),
            rating: 8.4
        )
    ]

    static func movieDetails(for id: String) -> MediaInfoDetails? {
        switch id {
        case "demo-movie-bbb":
            return MediaInfoDetails(
                title: "Big Buck Bunny",
                plot: "A large, gentle rabbit faces three mischievous forest rodents who disturb his peaceful morning in this Blender Foundation open-source animated film.",
                cast: "Blender Open Movie Project",
                director: "Sacha Goedegebure",
                genre: "Animation · Comedy",
                releaseYear: "2008",
                rating: "8.2",
                duration: "10m",
                artwork: movieItems[0].artwork,
                backdropURL: movieItems[0].backdrop,
                sources: ["Demo"]
            )
        case "demo-movie-sintel":
            return MediaInfoDetails(
                title: "Sintel",
                plot: "A lone wanderer searches a rugged fantasy world for a baby dragon she once rescued and named Scales.",
                cast: "Halina Reijn, Thom Hoffman",
                director: "Colin Levy",
                genre: "Animation · Fantasy",
                releaseYear: "2010",
                rating: "8.5",
                duration: "15m",
                artwork: movieItems[1].artwork,
                backdropURL: movieItems[1].backdrop,
                sources: ["Demo"]
            )
        case "demo-movie-tos":
            return MediaInfoDetails(
                title: "Tears of Steel",
                plot: "In a futuristic Amsterdam, a group of scientists and warriors gather at the Oude Kerk to stage a crucial event from the past and save the world from destructive robots.",
                cast: "Derek de Lint, Sergio Hasselbaink",
                director: "Ian Hubert",
                genre: "Sci-Fi · Short",
                releaseYear: "2012",
                rating: "7.9",
                duration: "12m",
                artwork: movieItems[2].artwork,
                backdropURL: movieItems[2].backdrop,
                sources: ["Demo"]
            )
        default:
            return nil
        }
    }

    static func seriesDetails(for id: String) -> SeriesDetails? {
        guard id == "demo-series-blender" else { return nil }
        let ep1 = StreamItem(
            id: "demo-ep-1",
            name: "E01 · Elephant's Dream",
            streamID: "demo-ep-1",
            categoryID: "demo-series",
            containerExtension: "mp4",
            episodeNumber: 1,
            directSource: URL(string: "https://archive.org/download/ElephantsDream/ed_1024_512kb.mp4"),
            artwork: URL(string: "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg")
        )
        let ep2 = StreamItem(
            id: "demo-ep-2",
            name: "E02 · Big Buck Bunny",
            streamID: "demo-ep-2",
            categoryID: "demo-series",
            containerExtension: "m3u8",
            episodeNumber: 2,
            directSource: URL(string: "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"),
            artwork: URL(string: "https://peach.blender.org/wp-content/uploads/bbb-splash.png")
        )
        let ep3 = StreamItem(
            id: "demo-ep-3",
            name: "E03 · Sintel",
            streamID: "demo-ep-3",
            categoryID: "demo-series",
            containerExtension: "mp4",
            episodeNumber: 3,
            directSource: URL(string: "https://archive.org/download/Sintel/sintel-2048-surround_512kb.mp4"),
            artwork: URL(string: "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg")
        )
        return SeriesDetails(
            info: SeriesMetadata(
                name: "Blender Open Shorts",
                plot: "Curated Creative Commons animated shorts from the Blender Foundation, included to preview OzOTV playback, series browsing, and Up Next.",
                cover: seriesItems[0].artwork,
                backdropURL: seriesItems[0].backdrop,
                cast: "Blender Institute",
                director: "Blender Foundation",
                genre: "Animation · Anthology",
                releaseDate: "2006–2012",
                rating: "8.4",
                episodeRunTime: "12"
            ),
            episodes: ["1": [ep1, ep2, ep3]]
        )
    }
}

// MARK: - Low Data Mode Stream Variant Matcher

nonisolated enum LowDataVariantMatcher {
    enum QualityTier: Int, Comparable, Sendable {
        case low = 0
        case sd = 1
        case hd = 2
        case fhd = 3
        case uhd = 4

        static func < (lhs: QualityTier, rhs: QualityTier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        var label: String {
            switch self {
            case .low: return "LOW"
            case .sd: return "SD"
            case .hd: return "HD"
            case .fhd: return "FHD"
            case .uhd: return "4K"
            }
        }
    }

    struct Match: Equatable, Sendable {
        let item: StreamItem
        let tier: QualityTier
        var qualityLabel: String { tier.label }
    }

    static func qualityTier(of title: String) -> QualityTier? {
        let upper = title.uppercased()
        if matches(upper, pattern: #"(?:^|[^A-Z0-9])(?:8K|4K|UHD|2160P|RAW|REMUX)(?:$|[^A-Z0-9])"#) {
            return .uhd
        }
        if matches(upper, pattern: #"(?:^|[^A-Z0-9])(?:FULL\s*HD|FHD|1080P)(?:$|[^A-Z0-9])"#) {
            return .fhd
        }
        if matches(upper, pattern: #"(?:^|[^A-Z0-9])(?:HD|720P)(?:$|[^A-Z0-9])"#) {
            return .hd
        }
        if matches(upper, pattern: #"(?:^|[^A-Z0-9])(?:SD|576P)(?:$|[^A-Z0-9])"#) {
            return .sd
        }
        if matches(upper, pattern: #"(?:^|[^A-Z0-9])(?:LOW|LQ|480P|360P)(?:$|[^A-Z0-9])"#) {
            return .low
        }
        return nil
    }

    static func isHighBandwidth(title: String) -> Bool {
        qualityTier(of: title) == .uhd
    }

    static func normalizedBaseKey(for title: String) -> String {
        var cleaned = title.uppercased()
        let stripPatterns = [
            #"(?:^|[^A-Z0-9])(?:DOLBY\s*VISION|FULL\s*HD|HDR10\+?|HDR|DOVI|ATMOS)(?:$|[^A-Z0-9])"#,
            #"(?:^|[^A-Z0-9])(?:8K|4K|UHD|2160P|FHD|1080P|HD|720P|SD|576P|480P|360P|LOW|LQ|RAW|REMUX)(?:$|[^A-Z0-9])"#,
            #"(?:^|[^A-Z0-9])(?:HEVC|H\.?265|H\.?264|60FPS|50FPS|VIP|BACKUP|BKUP|DV)(?:$|[^A-Z0-9])"#
        ]
        for pattern in stripPatterns {
            // Repeat once so adjacent tokens separated by a single space both match
            for _ in 0..<2 {
                cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
        }
        cleaned = cleaned.replacingOccurrences(of: #"[\[\]\(\)\{\}\|•·\-:_/\\]+"#, with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Finds a lower-bandwidth sibling of `item` in `catalog` (e.g. `beIN Sports 1 4K` -> `beIN Sports 1 SD`).
    /// Prefers SD, then LOW, then HD, then FHD (always strictly lower than the source item's quality tier).
    static func preferredLowDataVariant(for item: StreamItem, in catalog: [StreamItem]) -> Match? {
        let baseKey = normalizedBaseKey(for: item.name)
        guard baseKey.count >= 3 else { return nil }

        let sourceTier = qualityTier(of: item.name)
        if sourceTier == .low { return nil }

        // Preference order: SD (best data/clarity balance), then LOW, then HD, then FHD
        let preferenceOrder: [QualityTier] = [.sd, .low, .hd, .fhd]
        func preferenceRank(_ tier: QualityTier) -> Int {
            preferenceOrder.firstIndex(of: tier) ?? 99
        }

        var best: Match?
        for candidate in catalog {
            guard candidate.id != item.id else { continue }
            guard let candidateTier = qualityTier(of: candidate.name) else { continue }
            if let sourceTier {
                guard candidateTier < sourceTier else { continue }
            } else {
                // Only auto-downgrade unmarked streams when an explicit SD or LOW variant exists
                guard candidateTier == .sd || candidateTier == .low else { continue }
            }
            guard normalizedBaseKey(for: candidate.name) == baseKey else { continue }

            let match = Match(item: candidate, tier: candidateTier)
            if let current = best {
                let newRank = preferenceRank(match.tier)
                let curRank = preferenceRank(current.tier)
                if newRank < curRank {
                    best = match
                } else if newRank == curRank {
                    let newSameCat = candidate.categoryID != nil && candidate.categoryID == item.categoryID
                    let curSameCat = current.item.categoryID != nil && current.item.categoryID == item.categoryID
                    if newSameCat && !curSameCat {
                        best = match
                    }
                }
            } else {
                best = match
            }
        }
        return best
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - User Taste Profile & On-Device Recommendation Engine

nonisolated struct TasteProfile: Codable, Equatable, Sendable {
    var hasCompletedOnboarding: Bool = false
    var dismissedOnboardingBanner: Bool = false
    var contentLanguages: [String] = []
    var preferredCountries: [String] = []
    var genres: [String] = []
    var excludedGenres: [String] = []
    var contentMix: String = "balanced" // "balanced" | "movies" | "series"
    var sports: [String] = []
    var recency: String = "all" // "all" | "new"
    var preferredEra: String = "all" // "all" | "recent" (2021+) | "modern" (2010+) | "classics" (<2005)
    var minRating: Double = 0 // 0 = any, 6.5 = solid, 7.5 = acclaimed
    var moods: [String] = [] // smart, adrenaline, gritty, feelgood, epic, truestory
    var dubSubPreference: String = "any" // "any" | "subtitled" | "dubbed"
    var seedCategoryKeys: [String] = []
    var seedItemIDs: [String] = []
    var boostedCategoryKeys: [String] = []
    var excludedCategoryKeys: [String] = []
    var lovedItemIDs: [String] = []
    var dislikedItemIDs: [String] = []
    var likedDirectors: [String] = []
    var likedActors: [String] = []
    var kidsAgeBand: String = "all" // "all" | "3-6" | "7-9" | "10-12"
    var kidsWorlds: [String] = [] // disney, superheroes, anime, nature, arabic_kids
    var dismissedItemIDs: [String] = []
    var downvotedCategoryKeys: [String: Int] = [:]
    var watchedItemIDs: [String] = []
    var watchedCategoryKeys: [String: Int] = [:]
    var updatedAt: Date = .distantPast
    var preferencesUpdatedAt: Date = .distantPast

    static let `default` = TasteProfile()

    var hasAnyPreferences: Bool {
        !contentLanguages.isEmpty || !preferredCountries.isEmpty || !genres.isEmpty || !excludedGenres.isEmpty || !sports.isEmpty
            || !seedCategoryKeys.isEmpty || !boostedCategoryKeys.isEmpty || !excludedCategoryKeys.isEmpty
            || !moods.isEmpty || !kidsWorlds.isEmpty || !watchedCategoryKeys.isEmpty
            || minRating > 0 || preferredEra != "all" || contentMix != "balanced" || recency != "all" || dubSubPreference != "any"
    }

    /// Entry IDs (`"\(section.id)-\(item.id)"`) that must be hidden across all discovery, chart, hub, and browse views.
    var hiddenVODEntryIDs: Set<String> {
        Set(dismissedItemIDs)
            .union(watchedItemIDs)
            .union(dislikedItemIDs)
    }

    func summaryText(language: AppLanguage) -> String {
        var parts: [String] = []
        if !contentLanguages.isEmpty {
            let names = contentLanguages.prefix(3).compactMap { code in
                RecommendationEngine.languageOptions.first(where: { $0.id == code }).map { L10n.t($0.titleKey, language: language) }
            }
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        if !preferredCountries.isEmpty {
            let names = preferredCountries.prefix(2).compactMap { code in
                RecommendationEngine.countryOptions.first(where: { $0.id == code }).map { L10n.t($0.titleKey, language: language) }
            }
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        if !genres.isEmpty {
            let names = genres.prefix(2).compactMap { id in
                RecommendationEngine.genreOptions.first(where: { $0.id == id }).map { L10n.t($0.titleKey, language: language) }
            }
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        if minRating >= 6.5 {
            parts.append("★ \(String(format: "%.1f+", minRating))")
        }
        if !excludedGenres.isEmpty {
            parts.append("-\(excludedGenres.count) \(L10n.t("Blocked", language: language))")
        }
        if !moods.isEmpty, parts.count < 3 {
            let names = moods.prefix(2).compactMap { id in
                RecommendationEngine.moodOptions.first(where: { $0.id == id }).map { L10n.t($0.titleKey, language: language) }
            }
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        if !kidsWorlds.isEmpty {
            let names = kidsWorlds.prefix(2).compactMap { id in
                RecommendationEngine.kidsWorldOptions.first(where: { $0.id == id }).map { L10n.t($0.titleKey, language: language) }
            }
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        if parts.isEmpty {
            return L10n.t("Set up languages, genres, moods & quality bar", language: language)
        }
        return parts.joined(separator: " · ")
    }

    enum CodingKeys: String, CodingKey {
        case hasCompletedOnboarding, dismissedOnboardingBanner, contentLanguages, preferredCountries, genres, excludedGenres
        case contentMix, sports, recency, preferredEra, minRating, moods, dubSubPreference
        case seedCategoryKeys, seedItemIDs, boostedCategoryKeys, excludedCategoryKeys
        case lovedItemIDs, dislikedItemIDs, likedDirectors, likedActors
        case kidsAgeBand, kidsWorlds
        case dismissedItemIDs, downvotedCategoryKeys, watchedItemIDs, watchedCategoryKeys, updatedAt, preferencesUpdatedAt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasCompletedOnboarding = (try? c.decode(Bool.self, forKey: .hasCompletedOnboarding)) ?? false
        dismissedOnboardingBanner = (try? c.decode(Bool.self, forKey: .dismissedOnboardingBanner)) ?? false
        contentLanguages = (try? c.decode([String].self, forKey: .contentLanguages)) ?? []
        preferredCountries = (try? c.decode([String].self, forKey: .preferredCountries)) ?? []
        genres = (try? c.decode([String].self, forKey: .genres)) ?? []
        excludedGenres = (try? c.decode([String].self, forKey: .excludedGenres)) ?? []
        contentMix = (try? c.decode(String.self, forKey: .contentMix)) ?? "balanced"
        sports = (try? c.decode([String].self, forKey: .sports)) ?? []
        recency = (try? c.decode(String.self, forKey: .recency)) ?? "all"
        preferredEra = (try? c.decode(String.self, forKey: .preferredEra)) ?? "all"
        minRating = (try? c.decode(Double.self, forKey: .minRating)) ?? 0
        moods = (try? c.decode([String].self, forKey: .moods)) ?? []
        dubSubPreference = (try? c.decode(String.self, forKey: .dubSubPreference)) ?? "any"
        seedCategoryKeys = (try? c.decode([String].self, forKey: .seedCategoryKeys)) ?? []
        seedItemIDs = (try? c.decode([String].self, forKey: .seedItemIDs)) ?? []
        boostedCategoryKeys = (try? c.decode([String].self, forKey: .boostedCategoryKeys)) ?? []
        excludedCategoryKeys = (try? c.decode([String].self, forKey: .excludedCategoryKeys)) ?? []
        lovedItemIDs = (try? c.decode([String].self, forKey: .lovedItemIDs)) ?? []
        dislikedItemIDs = (try? c.decode([String].self, forKey: .dislikedItemIDs)) ?? []
        likedDirectors = (try? c.decode([String].self, forKey: .likedDirectors)) ?? []
        likedActors = (try? c.decode([String].self, forKey: .likedActors)) ?? []
        kidsAgeBand = (try? c.decode(String.self, forKey: .kidsAgeBand)) ?? "all"
        kidsWorlds = (try? c.decode([String].self, forKey: .kidsWorlds)) ?? []
        dismissedItemIDs = (try? c.decode([String].self, forKey: .dismissedItemIDs)) ?? []
        downvotedCategoryKeys = (try? c.decode([String: Int].self, forKey: .downvotedCategoryKeys)) ?? [:]
        watchedItemIDs = (try? c.decode([String].self, forKey: .watchedItemIDs)) ?? []
        watchedCategoryKeys = (try? c.decode([String: Int].self, forKey: .watchedCategoryKeys)) ?? [:]
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
        preferencesUpdatedAt = (try? c.decode(Date.self, forKey: .preferencesUpdatedAt)) ?? updatedAt
    }

    /// Returns a copy that keeps all user-configured taste preferences (languages, countries, genres,
    /// moods, era, rating floor, sports, directors/actors, kids settings) while clearing every
    /// provider-scoped item ID and category key.
    func clearingProviderScopedSignals(at now: Date = .now) -> TasteProfile {
        var copy = self
        copy.seedCategoryKeys = []
        copy.seedItemIDs = []
        copy.boostedCategoryKeys = []
        copy.excludedCategoryKeys = []
        copy.lovedItemIDs = []
        copy.dislikedItemIDs = []
        copy.dismissedItemIDs = []
        copy.downvotedCategoryKeys = [:]
        copy.watchedItemIDs = []
        copy.watchedCategoryKeys = [:]
        copy.updatedAt = now
        return copy
    }

    /// True if any explicit preference field (languages, countries, genres, era, rating, moods, studios, sports, kids) differs.
    func hasSameExplicitPreferences(as other: TasteProfile) -> Bool {
        hasCompletedOnboarding == other.hasCompletedOnboarding
            && dismissedOnboardingBanner == other.dismissedOnboardingBanner
            && contentLanguages == other.contentLanguages
            && preferredCountries == other.preferredCountries
            && genres == other.genres
            && excludedGenres == other.excludedGenres
            && contentMix == other.contentMix
            && sports == other.sports
            && recency == other.recency
            && preferredEra == other.preferredEra
            && minRating == other.minRating
            && moods == other.moods
            && dubSubPreference == other.dubSubPreference
            && boostedCategoryKeys == other.boostedCategoryKeys
            && excludedCategoryKeys == other.excludedCategoryKeys
            && kidsAgeBand == other.kidsAgeBand
            && kidsWorlds == other.kidsWorlds
    }
}

nonisolated struct RecommendationItem: Identifiable, Hashable, Sendable {
    let section: LibrarySection
    let item: StreamItem
    let reason: String
    let score: Int

    var id: String { "\(section.id)-\(item.id)" }
}

nonisolated struct RecommendationResult: Equatable, Sendable {
    var pickedForYou: [RecommendationItem] = []
    var becauseYouWatchedTitle: String? = nil
    var becauseIsFavourite: Bool = false
    var becauseYouWatched: [RecommendationItem] = []
    var liveSports: [StreamItem] = []

    static let empty = RecommendationResult()

    var isEmpty: Bool {
        pickedForYou.isEmpty && becauseYouWatched.isEmpty && liveSports.isEmpty
    }
}

nonisolated enum RecommendationEngine {
    struct Option: Identifiable, Hashable, Sendable {
        let id: String
        let titleKey: String
        let icon: String
    }

    static let languageOptions: [Option] = [
        Option(id: "en", titleKey: "English", icon: "globe"),
        Option(id: "ar", titleKey: "Arabic", icon: "globe"),
        Option(id: "tr", titleKey: "Turkish", icon: "globe"),
        Option(id: "fr", titleKey: "French", icon: "globe"),
        Option(id: "es", titleKey: "Spanish", icon: "globe"),
        Option(id: "de", titleKey: "German", icon: "globe"),
        Option(id: "ko", titleKey: "Korean & Asian", icon: "globe"),
        Option(id: "hi", titleKey: "Hindi & Bollywood", icon: "globe")
    ]

    static let countryOptions: [Option] = [
        Option(id: "us", titleKey: "United States", icon: "mappin.and.ellipse"),
        Option(id: "uk", titleKey: "United Kingdom", icon: "mappin.and.ellipse"),
        Option(id: "eg", titleKey: "Egypt", icon: "mappin.and.ellipse"),
        Option(id: "gulf", titleKey: "Saudi & Gulf", icon: "mappin.and.ellipse"),
        Option(id: "levant", titleKey: "Syria & Lebanon", icon: "mappin.and.ellipse"),
        Option(id: "tr", titleKey: "Turkey", icon: "mappin.and.ellipse"),
        Option(id: "fr", titleKey: "France", icon: "mappin.and.ellipse"),
        Option(id: "es", titleKey: "Spain & Latin", icon: "mappin.and.ellipse"),
        Option(id: "kr", titleKey: "Korea & Japan", icon: "mappin.and.ellipse"),
        Option(id: "in", titleKey: "India", icon: "mappin.and.ellipse")
    ]

    static let genreOptions: [Option] = [
        Option(id: "action", titleKey: "Action & Adventure", icon: "flame.fill"),
        Option(id: "drama", titleKey: "Drama", icon: "theatermasks.fill"),
        Option(id: "comedy", titleKey: "Comedy", icon: "face.smiling.fill"),
        Option(id: "thriller", titleKey: "Thriller & Crime", icon: "bolt.shield.fill"),
        Option(id: "scifi", titleKey: "Sci-Fi & Fantasy", icon: "sparkles"),
        Option(id: "horror", titleKey: "Horror", icon: "moon.fill"),
        Option(id: "documentary", titleKey: "Documentary", icon: "globe.americas.fill"),
        Option(id: "romance", titleKey: "Romance", icon: "heart.fill"),
        Option(id: "animation", titleKey: "Animation & Anime", icon: "paintpalette.fill"),
        Option(id: "kids", titleKey: "Kids & Family", icon: "figure.2.and.child.holdinghands")
    ]

    static let sportOptions: [Option] = [
        Option(id: "football", titleKey: "Football / Soccer", icon: "soccerball"),
        Option(id: "basketball", titleKey: "Basketball", icon: "basketball.fill"),
        Option(id: "combat", titleKey: "UFC & Boxing", icon: "figure.boxing"),
        Option(id: "motorsport", titleKey: "Motorsport & F1", icon: "flag.checkered"),
        Option(id: "tennis", titleKey: "Tennis", icon: "tennisball.fill")
    ]

    static let moodOptions: [Option] = [
        Option(id: "smart", titleKey: "Smart & Mind-Bending", icon: "brain.head.profile"),
        Option(id: "adrenaline", titleKey: "Fast & Adrenaline", icon: "bolt.fill"),
        Option(id: "gritty", titleKey: "Dark & Gritty", icon: "moon.stars.fill"),
        Option(id: "feelgood", titleKey: "Cozy & Feel-Good", icon: "sun.max.fill"),
        Option(id: "epic", titleKey: "Epic Cinema", icon: "sparkles.tv.fill"),
        Option(id: "truestory", titleKey: "True Stories", icon: "book.closed.fill")
    ]

    static let kidsWorldOptions: [Option] = [
        Option(id: "disney", titleKey: "Disney & Pixar", icon: "sparkles"),
        Option(id: "superheroes", titleKey: "Superheroes", icon: "bolt.shield.fill"),
        Option(id: "anime", titleKey: "Anime & Cartoons", icon: "paintpalette.fill"),
        Option(id: "nature", titleKey: "Nature & Science", icon: "leaf.fill"),
        Option(id: "arabic_kids", titleKey: "Arabic Kids", icon: "star.fill")
    ]

    struct ProviderStudioBucket: Identifiable, Hashable, Sendable {
        let key: String // "\(section.id)-\(category.id)"
        let section: LibrarySection
        let category: ProviderCategory
        let itemCount: Int

        var id: String { key }
    }

    /// Auto-extracts the most recognizable studio, network, and flagship categories from the user's loaded IPTV playlist.
    static func discoverProviderStudios(
        categories: [LibrarySection: [ProviderCategory]],
        items: [LibrarySection: [StreamItem]],
        hiddenCategoryKeys: Set<String>,
        preferredLanguages: [String],
        kidsMode: Bool,
        limit: Int = 16
    ) -> [ProviderStudioBucket] {
        let studioTokens = [
            "netflix", "apple", "hbo", "max", "disney", "pixar", "marvel", "star wars",
            "amazon", "prime", "paramount", "peacock", "showtime", "shahid", "osn",
            "starz", "a24", "4k", "uhd", "dolby", "oscar", "imdb", "top ", "box office",
            "action", "sci-fi", "comedy", "thriller", "drama", "documentary", "kids", "family", "animation"
        ]
        var countBySectionCat: [LibrarySection: [String: Int]] = [:]
        for sec in [LibrarySection.movies, .series] {
            var counts: [String: Int] = [:]
            for item in items[sec] ?? [] {
                if let cid = item.categoryID { counts[cid, default: 0] += 1 }
            }
            countBySectionCat[sec] = counts
        }

        let unselectedLangs = languageOptions.map(\.id).filter { !preferredLanguages.contains($0) }
        var buckets: [(bucket: ProviderStudioBucket, rank: Int)] = []
        var seenNames: Set<String> = []

        for sec in [LibrarySection.movies, .series] {
            for cat in categories[sec] ?? [] {
                let key = "\(sec.id)-\(cat.id)"
                if hiddenCategoryKeys.contains(key) { continue }
                let lower = cat.name.lowercased()
                if isAdultCategory(lower) { continue }
                if kidsMode && !isKidsCategory(lower) { continue }
                let count = countBySectionCat[sec]?[cat.id] ?? 0
                guard count >= 3 else { continue }
                let matchesPrefLang = !preferredLanguages.isEmpty && matchesAnyLanguage(lower, languages: preferredLanguages)
                let matchesOtherLang = !preferredLanguages.isEmpty && !matchesPrefLang && matchesAnyLanguage(lower, languages: unselectedLangs)
                if matchesOtherLang { continue }

                var rank = min(count / 25, 10)
                if matchesPrefLang { rank += 18 }
                if studioTokens.contains(where: { lower.contains($0) }) { rank += 22 }
                if seenNames.insert(lower).inserted {
                    buckets.append((ProviderStudioBucket(key: key, section: sec, category: cat, itemCount: count), rank))
                }
            }
        }
        return buckets
            .sorted { $0.rank == $1.rank ? $0.bucket.itemCount > $1.bucket.itemCount : $0.rank > $1.rank }
            .prefix(limit)
            .map(\.bucket)
    }

    private static let moodKeywords: [String: [String]] = [
        "smart": ["sci-fi", "scifi", "mystery", "thriller", "mind", "psychological", "noir", "detective", "غموض"],
        "adrenaline": ["action", "adventure", "superhero", "spy", "heist", "war", "martial", "fast", "أكشن"],
        "gritty": ["crime", "thriller", "horror", "noir", "dark", "mafia", "gangster", "جريم", "رعب"],
        "feelgood": ["comedy", "family", "romance", "animation", "musical", "feel", "كوميد", "عائلي"],
        "epic": ["4k", "uhd", "imax", "dolby", "fantasy", "sci-fi", "epic", "blockbuster", "marvel", "star wars", "history"],
        "truestory": ["docu", "documentary", "biography", "biopic", "history", "true", "crime", "وثائق", "تاريخ"]
    ]

    private static let kidsWorldKeywords: [String: [String]] = [
        "disney": ["disney", "pixar", "ديزني"],
        "superheroes": ["marvel", "dc", "batman", "spider", "avengers", "superhero", "أبطال"],
        "anime": ["anime", "cartoon", "animation", "أنمي", "كرتون", "رسوم"],
        "nature": ["nature", "nat geo", "national geographic", "science", "animal", "planet", "وثائق"],
        "arabic_kids": ["أطفال", "اطفال", "كرتون", "سبيستون", "spacetoon", "mbc3", "عائلي", "مدبلج"]
    ]

    private static let languageKeywords: [String: [String]] = [
        "en": [
            "english", " usa ", " uk ", "hollywood", "american", "british",
            " en|", "|en", " en ", " en:", " en-", "[en]", "(en)", " eng ",
            "اجنبي", "أجنبي", "اجنبية", "أجنبية", "انجليزي", "إنجليزي", "هوليوود", "foreign"
        ],
        "ar": [
            "arab", "arabic", "عربي", "عربى", "عربية", "مصري", "مصرية",
            "خليجي", "خليجية", "شامي", "سوري", "سورية", "لبناني", "لبنانية",
            "مغربي", "تونس", "جزائر", "رمضان", "shahid", "شاهد", "rotana", "روتانا",
            "watchit", "watch it", "weyak", "mbc", " ar|", "|ar", " ar ", " ar:", " ar-", "[ar]", "(ar)", " ara "
        ],
        "tr": ["turk", "turkish", "türk", "ترك", "trkiye", "türkiye", "dublaj", " tr|", "|tr", " tr ", " tr:", " tr-", "[tr]", "(tr)"],
        "fr": ["french", "français", "francais", "vostfr", "فرنسي", "فرنسية", " fr|", "|fr", " fr ", " fr:", " fr-", "[fr]", "(fr)"],
        "es": ["spanish", "español", "espanol", "latino", "castellano", "اسباني", "إسباني", " es|", "|es", " es ", " es:", " es-", "[es]", "(es)"],
        "de": ["german", "deutsch", "ألماني", "الماني", " de|", "|de", " de ", " de:", " de-", "[de]", "(de)"],
        "ko": ["korean", "korea", "k-drama", "kdrama", "asian", "japan", "anime", "كوري", "كورية", "آسيوي", "اسيوي", "ياباني", " ko|", "|ko", " jp|", "|jp"],
        "hi": ["hindi", "bollywood", "indian", "india", "هندي", "هندية", "بوليوود", " in|", "|in", " hi|", "|hi"]
    ]

    /// Global studios that default to English ONLY when no non-English script or language marker is present.
    private static let englishStudioFallbackTokens = [
        "netflix", "apple tv", "hbo", "amazon", "prime", "disney", "pixar",
        "marvel", "paramount", "peacock", "showtime", "starz", "a24", "box office", "oscar", "imdb", "نتفلكس", "نتفليكس"
    ]

    /// Arabic-script IPTV categories that label foreign/English movies with Arabic subtitles (e.g. "افلام اجنبي مترجمة").
    private static let arabicForeignSubtitleTokens = [
        "اجنبي", "أجنبي", "اجنبية", "أجنبية", "مترجم", "مترجمة", "انجليزي", "إنجليزي", "هوليوود"
    ]

    private static let nonEnglishLanguageOrder = ["ar", "tr", "fr", "es", "de", "ko", "hi"]

    private static let arabicFlagshipTokens = [
        "shahid", "شاهد", "watchit", "watch it", "osn", "mbc", "rotana", "روتانا", "رمضان", "netflix", "نتفلكس", "نتفليكس", "4k", "uhd"
    ]

    private static let genreKeywords: [String: [String]] = [
        "action": ["action", "adventure", "أكشن", "اكشن", "مغامر", "aksiyon", "acción"],
        "drama": ["drama", "دراما", "drame"],
        "comedy": ["comedy", "كوميد", "comédie", "comedia", "komedi", "komödie"],
        "thriller": ["thriller", "crime", "mystery", "جريم", "إثارة", "اثارة", "غموض", "gerilim", "krimi"],
        "scifi": ["sci-fi", "scifi", "science fiction", "fantasy", "خيال", "فانتاز", "bilim kurgu", "fantasia"],
        "horror": ["horror", "رعب", "horreur", "terror", "korku"],
        "documentary": ["docu", "documentary", "وثائق", "belgesel", "doku"],
        "romance": ["romance", "romantic", "رومانس", "romantik"],
        "animation": ["animation", "anime", "أنمي", "انمي", "رسوم", "كرتون", "cartoon", "animasyon"],
        "kids": ["kids", "family", "children", "disney", "pixar", "أطفال", "اطفال", "عائل", "çocuk", "kinder", "enfant", "infantil"]
    ]

    private static let sportKeywords: [String: [String]] = [
        "football": ["sport", "football", "soccer", "bein", "ssc", "premier", "champions", "laliga", "la liga", "serie a", "bundesliga", "sky sports", "dazn", "bt sport", "tnt sports", "alkass", "ad sports", "رياض", "كرة"],
        "basketball": ["nba", "basketball", "espn", "bein", "sky sports", "dazn", "sport"],
        "combat": ["ufc", "boxing", "mma", "fight", "ppv", "wwe", "dazn", "espn", "tnt sports"],
        "motorsport": ["f1", "formula", "motogp", "moto gp", "racing", "sky sports f1", "dazn", "bein", "motorsport"],
        "tennis": ["tennis", "eurosport", "bein", "sky sports", "tennis channel", "sport"]
    ]

    private static let adultBlockedTerms = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw", "for adults"]
    private static let kidsSafeTerms = ["kids", "family", "animation", "cartoon", "disney", "children", "pixar", "anime", "أطفال", "اطفال", "عائل", "كرتون", "رسوم", "enfant", "famille", "infantil", "kinder", "çocuk", "aile"]
    private static let dubbedTerms = ["dub", "dubbed", "مدبلج", "مُدبلج", "vf ", " vf", "french audio", "dublaj"]
    private static let subtitledTerms = ["sub", "subbed", "مترجم", "vostfr", "altyaz", "subtitled"]

    private static func scriptLanguage(of text: String) -> String? {
        var arabicCount = 0
        var cjkHangulCount = 0
        var devanagariCount = 0
        var latinCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x0600...0x06FF).contains(v) || (0x0750...0x077F).contains(v)
                || (0x08A0...0x08FF).contains(v) || (0xFB50...0xFDFF).contains(v)
                || (0xFE70...0xFEFF).contains(v) {
                arabicCount += 1
            } else if (0xAC00...0xD7AF).contains(v) || (0x3040...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) {
                cjkHangulCount += 1
            } else if (0x0900...0x097F).contains(v) {
                devanagariCount += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latinCount += 1
            }
        }
        if arabicCount >= 2 && arabicCount >= latinCount / 2 { return "ar" }
        if cjkHangulCount >= 2 { return "ko" }
        if devanagariCount >= 2 { return "hi" }
        return nil
    }

    /// Priority-ordered language classifier for VOD/Series items.
    /// Correctly separates true Arabic titles ("افلام عربي", Arabic script titles, "Netflix Arabic")
    /// from Arabic-labeled foreign/subtitled categories ("افلام اجنبي مترجمة" + Latin title -> "en").
    static func detectLanguage(title: String, categoryName: String? = nil) -> String? {
        let lowerTitle = title.lowercased()
        let lowerCat = (categoryName ?? "").lowercased()
        let paddedCat = " \(lowerCat) "
        let paddedCombined = " \(lowerCat) \(lowerTitle) "

        // 1. Explicit non-Arabic non-English markers (Hindi/Turkish/Korean/French/Spanish/German)
        // Checked early so "افلام هندي مترجمة" -> "hi" and "مسلسلات تركية مدبلجة" -> "tr".
        for code in ["hi", "tr", "ko", "fr", "es", "de"] {
            if let tokens = languageKeywords[code], tokens.contains(where: { paddedCombined.contains($0) }) {
                return code
            }
        }

        // 2. Explicit Arabic markers (checked before English studios so "Netflix Arabic" -> "ar")
        if let arTokens = languageKeywords["ar"], arTokens.contains(where: { paddedCombined.contains($0) }) {
            return "ar"
        }

        // 3. Title Unicode script (Arabic title in a generic folder like "TOP 2024" -> "ar")
        if let titleScript = scriptLanguage(of: title) {
            return titleScript
        }

        // 4. Arabic-labeled foreign/subtitled category with Latin title ("افلام اجنبي 2024" + "Dune" -> "en")
        if arabicForeignSubtitleTokens.contains(where: { paddedCat.contains($0) }) {
            return "en"
        }

        // 5. Explicit English markers or English studio fallbacks
        if let enTokens = languageKeywords["en"], enTokens.contains(where: { paddedCombined.contains($0) }) {
            return "en"
        }
        if englishStudioFallbackTokens.contains(where: { paddedCombined.contains($0) }) {
            return "en"
        }

        // 6. Category-only Arabic script fallback (e.g. "أفلام 2024" with no foreign/subtitled marker)
        if let catScript = scriptLanguage(of: categoryName ?? "") {
            return catScript
        }

        // 7. Unlabeled Latin-script VOD defaults to English so standard IPTV folders ("Action 4K", "Sci-Fi") match "en"
        if title.unicodeScalars.contains(where: { (0x0041...0x005A).contains($0.value) || (0x0061...0x007A).contains($0.value) }) {
            return "en"
        }
        return nil
    }

    static func matchesAnyLanguage(_ lowerText: String, languages: [String]) -> Bool {
        let padded = " \(lowerText) "
        for code in languages {
            if let tokens = languageKeywords[code], tokens.contains(where: { padded.contains($0) }) {
                return true
            }
            if code == "en" {
                let matchesOtherExplicit = nonEnglishLanguageOrder.contains { other in
                    languageKeywords[other]?.contains(where: { padded.contains($0) }) == true
                }
                if !matchesOtherExplicit && englishStudioFallbackTokens.contains(where: { padded.contains($0) }) {
                    return true
                }
            }
        }
        if let script = scriptLanguage(of: lowerText), languages.contains(script) {
            if script == "ar" && arabicForeignSubtitleTokens.contains(where: { padded.contains($0) }) {
                return languages.contains("en")
            }
            return true
        }
        return false
    }

    /// Resolves verified release year from IMDb cache -> Xtream JSON year -> title `(YYYY)` -> explicit category year.
    /// Never treats provider `addedTimestamp` as a release year.
    static func effectiveReleaseYear(
        for item: StreamItem,
        categoryName: String? = nil,
        mediaInfo: MediaInfoDetails? = nil
    ) -> Int? {
        if let raw = mediaInfo?.releaseYear,
           let parsed = Int(raw.prefix(4)),
           (1920...2035).contains(parsed) {
            return parsed
        }
        if let y = item.releaseYear, (1920...2035).contains(y) {
            return y
        }
        if let y = TopShelfEntry.inferReleaseYear(from: item.name) {
            return y
        }
        if let cat = categoryName, let y = TopShelfEntry.inferReleaseYear(from: cat) {
            return y
        }
        return nil
    }

    /// Strictly enforces user's preferred Era. Unknown-year items are excluded whenever an explicit era is selected.
    static func matchesEra(_ year: Int?, preferredEra: String) -> Bool {
        switch preferredEra {
        case "recent":
            guard let year else { return false }
            return year >= 2021
        case "modern":
            guard let year else { return false }
            return year >= 2010
        case "classics":
            guard let year else { return false }
            return year <= 2005
        default:
            return true
        }
    }

    struct BalancedCandidate<Value> {
        let language: String?
        let categoryKey: String
        let canonicalTitle: String
        let value: Value
    }

    /// Selects up to `limit` items with strict equal split across `selectedLanguages` (round-robin interleaved),
    /// canonical-title deduplication, and per-category diversity (relaxing category cap inside a language bucket
    /// only when needed to fulfill that language's equal quota, and spilling over only if a bucket runs empty).
    static func balanceByLanguage<Value>(
        _ candidates: [BalancedCandidate<Value>],
        selectedLanguages: [String],
        limit: Int,
        maxPerCategory: Int = 2,
        rotationOffset: Int = 0,
        initiallySeenTitles: Set<String> = []
    ) -> [Value] {
        guard limit > 0, !candidates.isEmpty else { return [] }
        var seenTitles = initiallySeenTitles

        // Single-language or unspecified-language selection: preserve rank order with strict maxPerCategory diversity cap
        if selectedLanguages.count <= 1 {
            var catCounts: [String: Int] = [:]
            var picked: [Value] = []
            picked.reserveCapacity(limit)
            for cand in candidates where picked.count < limit {
                guard !cand.canonicalTitle.isEmpty, seenTitles.insert(cand.canonicalTitle).inserted else { continue }
                if catCounts[cand.categoryKey, default: 0] >= maxPerCategory { continue }
                catCounts[cand.categoryKey, default: 0] += 1
                picked.append(cand.value)
            }
            return picked
        }

        // Rotate language priority order cleanly so odd Movies + odd Series quotas sum to exact equal split
        let langCount = selectedLanguages.count
        let orderedLangs: [String] = (0..<langCount).map { idx in
            selectedLanguages[(idx + rotationOffset) % langCount]
        }

        var buckets: [String: [BalancedCandidate<Value>]] = [:]
        for lang in orderedLangs { buckets[lang] = [] }
        for cand in candidates {
            if let lang = cand.language, buckets[lang] != nil {
                buckets[lang]?.append(cand)
            }
        }

        let baseQuota = limit / langCount
        let remainder = limit % langCount
        var quotas: [String: Int] = [:]
        for (idx, lang) in orderedLangs.enumerated() {
            quotas[lang] = baseQuota + (idx < remainder ? 1 : 0)
        }

        var selectedPerLang: [String: [Value]] = [:]
        var catCounts: [String: Int] = [:]
        for lang in orderedLangs {
            let target = quotas[lang] ?? 0
            guard target > 0, let pool = buckets[lang], !pool.isEmpty else {
                selectedPerLang[lang] = []
                continue
            }
            var chosen: [Value] = []
            chosen.reserveCapacity(target)
            // Pass 1: honor maxPerCategory diversity
            for cand in pool where chosen.count < target {
                guard !cand.canonicalTitle.isEmpty, !seenTitles.contains(cand.canonicalTitle) else { continue }
                if catCounts[cand.categoryKey, default: 0] >= maxPerCategory { continue }
                seenTitles.insert(cand.canonicalTitle)
                catCounts[cand.categoryKey, default: 0] += 1
                chosen.append(cand.value)
            }
            // Pass 2: if a language lives in 1-2 categories (common for Arabic IPTV), relax category cap to meet equal quota
            if chosen.count < target {
                for cand in pool where chosen.count < target {
                    guard !cand.canonicalTitle.isEmpty, seenTitles.insert(cand.canonicalTitle).inserted else { continue }
                    chosen.append(cand.value)
                }
            }
            selectedPerLang[lang] = chosen
        }

        // Interleave round-robin across languages (EN, AR, EN, AR...)
        var result: [Value] = []
        result.reserveCapacity(limit)
        var cursors: [String: Int] = [:]
        var progressed = true
        while result.count < limit && progressed {
            progressed = false
            for lang in orderedLangs where result.count < limit {
                let list = selectedPerLang[lang] ?? []
                let idx = cursors[lang, default: 0]
                if idx < list.count {
                    result.append(list[idx])
                    cursors[lang] = idx + 1
                    progressed = true
                }
            }
        }

        // Spillover ONLY if one or more language buckets genuinely had fewer eligible items than their quota
        if result.count < limit {
            for cand in candidates where result.count < limit {
                guard let lang = cand.language, buckets[lang] != nil else { continue }
                guard !cand.canonicalTitle.isEmpty, seenTitles.insert(cand.canonicalTitle).inserted else { continue }
                result.append(cand.value)
            }
        }
        return result
    }

    static func displayLanguageName(for code: String) -> String {
        languageOptions.first(where: { $0.id == code })?.titleKey ?? code.uppercased()
    }

    static func displayCountryName(for code: String) -> String {
        countryOptions.first(where: { $0.id == code })?.titleKey ?? code.uppercased()
    }

    private static let explicitCountryTokens: [(id: String, tokens: [String])] = [
        ("eg", ["egypt", "egyptian", "مصر", "مصري", "مصرية", " eg ", ",eg,", " eg,"]),
        ("gulf", ["saudi", "emirates", "uae", "kuwait", "qatar", "bahrain", "oman", "gulf", "خليجي", "خليجية", "سعودي", "سعودية", "كويتي", "إماراتي", "اماراتي", "قطري", " sa ", " ae ", " kw ", " qa "]),
        ("levant", ["syria", "syrian", "lebanon", "lebanese", "jordan", "jordanian", "levant", "شامي", "شامية", "سوري", "سورية", "لبناني", "لبنانية", "أردني", "اردني", " sy ", " lb ", " jo "]),
        ("us", ["united states", "u.s.", " usa ", "american", "hollywood", " us ", ",us,", " us,"]),
        ("uk", ["united kingdom", "britain", "british", "england", " uk ", " gb ", ",gb,", " uk,"]),
        ("tr", ["turkey", "türkiye", "turkiye", "turkish", "تركي", "تركية", "تركيا", " tr "]),
        ("fr", ["france", "french", "فرنسا", "فرنسي", "فرنسية", " fr "]),
        ("es", ["spain", "spanish", "mexico", "mexican", "argentina", "colombia", "latino", "اسباني", "إسباني", " es ", " mx "]),
        ("kr", ["korea", "korean", "japan", "japanese", "كوري", "كورية", "ياباني", "يابانية", " kr ", " jp "]),
        ("in", ["india", "indian", "bollywood", "هندي", "هندية", "بوليوود", " in "])
    ]

    private static let folderCountryTokens: [(id: String, tokens: [String])] = [
        ("eg", ["مصري", "مصرية", "egypt", "egyptian", " eg|", "|eg", "[eg]", "(eg)"]),
        ("gulf", ["خليجي", "خليجية", "سعودي", "كويتي", "إماراتي", "اماراتي", "gulf", "saudi", "kuwait", " sa|", "|sa", " ae|", "|ae", " kw|", "|kw"]),
        ("levant", ["شامي", "شامية", "سوري", "سورية", "لبناني", "لبنانية", "أردني", "syria", "lebanon", "levant", " sy|", "|sy", " lb|", "|lb"]),
        ("us", [" usa ", " us|", "|us", "[us]", "(us)", " us:", " us-", "hollywood", "هوليوود"]),
        ("uk", [" uk ", " uk|", "|uk", "[uk]", "(uk)", " uk:", " uk-", "british", "bbc"]),
        ("tr", ["ترك", "turk", "türk", " tr|", "|tr", "[tr]", "(tr)"]),
        ("fr", ["فرنسي", "french", "français", "francais", "vostfr", " fr|", "|fr", "[fr]", "(fr)"]),
        ("es", ["اسباني", "إسباني", "spanish", "español", "espanol", "latino", " es|", "|es", "[es]", "(es)"]),
        ("kr", ["كوري", "ياباني", "korean", "k-drama", "kdrama", "japan", "anime", " kr|", "|kr", " ko|", "|ko", " jp|", "|jp"]),
        ("in", ["هندي", "بوليوود", "hindi", "bollywood", "indian", "india", " in|", "|in", " hi|", "|hi"])
    ]

    /// Detects canonical origin country/region from explicit metadata (`mediaInfo.country` / `item.country`)
    /// first, then from regional IPTV category/title markers. Returns `nil` when genuinely unknown/generic.
    static func detectCountry(
        title: String,
        categoryName: String? = nil,
        itemCountry: String? = nil,
        mediaInfoCountry: String? = nil
    ) -> String? {
        for raw in [mediaInfoCountry, itemCountry] {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
            let padded = " \(trimmed.lowercased().replacingOccurrences(of: ",", with: " , ")) "
            for entry in explicitCountryTokens {
                if entry.tokens.contains(where: { padded.contains($0) }) {
                    return entry.id
                }
            }
        }
        let paddedFolder = " \((categoryName ?? "").lowercased()) \(title.lowercased()) "
        for entry in folderCountryTokens {
            if entry.tokens.contains(where: { paddedFolder.contains($0) }) {
                return entry.id
            }
        }
        return nil
    }

    static func matchedGenre(in lowerText: String, preferredGenres: [String]) -> String? {
        for genre in preferredGenres {
            guard let tokens = genreKeywords[genre] else { continue }
            if tokens.contains(where: { lowerText.contains($0) }) {
                return genre
            }
        }
        return nil
    }

    static func displayTitleKey(forGenre id: String) -> String {
        genreOptions.first(where: { $0.id == id })?.titleKey ?? id.capitalized
    }

    static func isAdultCategory(_ lower: String) -> Bool {
        adultBlockedTerms.contains { lower.contains($0) }
    }

    static func isKidsCategory(_ lower: String) -> Bool {
        kidsSafeTerms.contains { lower.contains($0) }
    }

    private static func stableHash(_ text: String, seed: Int) -> Int {
        var h = 2166136261 ^ seed
        for byte in text.utf8 {
            h ^= Int(byte)
            h = h &* 16777619
        }
        return abs(h)
    }

    static func recencyMultiplier(ageSeconds: TimeInterval) -> Double {
        let days = max(0, ageSeconds) / 86_400.0
        if days <= 14 { return 1.0 }
        if days <= 60 { return 0.60 }
        return 0.25
    }

    /// Normalizes a title down to its franchise base (e.g. "Dune: Part Two (2024)" -> "dune", "ولاد رزق 3" -> "ولاد رزق")
    /// so sequels and franchise entries strongly link in "Because You Watched".
    static func franchiseBaseKey(for rawTitle: String) -> String {
        var base = TopShelfEntry.cleanDisplayTitle(rawTitle).lowercased()
        // Strip subtitles after ":" or " - " when the leading stem is substantial
        if let colonIdx = base.firstIndex(of: ":") {
            let stem = base[..<colonIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            if stem.count >= 4 { base = stem }
        }
        // Strip trailing sequel markers like "part 2", "chapter 3", "ii", "iii", "2", "3"
        let sequelPatterns = [
            #"\s+(?:part|pt\.?|chapter|vol\.?|volume|season|book|الجزء)\s*(?:\d+|one|two|three|four|five|i{1,3}|iv|v)$"#,
            #"\s+(?:ii|iii|iv|v|vi|\d{1,2})$"#
        ]
        for pattern in sequelPatterns {
            base = base.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return base.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func curate(
        profile: TasteProfile,
        watchHistory: [WatchHistoryEntry],
        favourites: [FavouriteEntry],
        watchLater: [WatchLaterEntry] = [],
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        restrictToFamilySafe: Bool = false,
        mediaInfoCache: [String: MediaInfoDetails] = [:],
        impressionCounts: [String: Int] = [:],
        pickedLimit: Int = 14,
        becauseLimit: Int = 10,
        sportsLimit: Int = 12,
        now: Date = .now
    ) -> RecommendationResult {
        var catNames: [LibrarySection: [String: String]] = [:]
        var catLowerNames: [LibrarySection: [String: String]] = [:]
        for (section, cats) in categories {
            catNames[section] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name) })
            catLowerNames[section] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name.lowercased()) })
        }

        // Build implicit affinity maps & canonical-title exclusion set from watch history, favourites, watch later, and onboarding seeds
        var positiveCatWeights: [String: Int] = [:]
        var favouriteCatKeys: Set<String> = []
        var negativeCatWeights: [String: Int] = profile.downvotedCategoryKeys
        let excludedLiveIDs: Set<String> = Set(profile.dismissedItemIDs)
            .union(profile.watchedItemIDs)
            .union(profile.dislikedItemIDs)
        var excludedVODIDs: Set<String> = excludedLiveIDs
            .union(profile.lovedItemIDs)
        var excludedCanonicalTitles: Set<String> = []
        let excludedCatKeySet = Set(profile.excludedCategoryKeys)
        let boostedCatKeySet = Set(profile.boostedCategoryKeys)

        var inferredFavLanguages: Set<String> = []
        var inferredFavGenres: Set<String> = []
        var inferredFavSports: Set<String> = []
        let allKnownLangs = languageOptions.map(\.id)
        let allKnownGenres = genreOptions.map(\.id)

        for key in profile.seedCategoryKeys {
            positiveCatWeights[key, default: 0] += 24
        }
        for key in profile.boostedCategoryKeys {
            positiveCatWeights[key, default: 0] += 32
        }
        for (key, count) in profile.watchedCategoryKeys where count > 0 {
            positiveCatWeights[key, default: 0] += min(count * 22, 34)
            for section in [LibrarySection.movies, .series] {
                let prefix = "\(section.id)-"
                if key.hasPrefix(prefix) {
                    let catID = String(key.dropFirst(prefix.count))
                    if let catName = catNames[section]?[catID] {
                        let catLower = catName.lowercased()
                        if let detected = detectLanguage(title: "", categoryName: catName) {
                            inferredFavLanguages.insert(detected)
                        }
                        for genreID in allKnownGenres {
                            if let tokens = genreKeywords[genreID], tokens.contains(where: { catLower.contains($0) }) {
                                inferredFavGenres.insert(genreID)
                            }
                        }
                    }
                }
            }
        }
        for fav in favourites {
            let favCatName = fav.item.categoryID.flatMap { catNames[fav.section]?[$0] } ?? ""
            let favCatLower = favCatName.lowercased()
            let favCombined = "\(favCatLower) \(fav.item.name.lowercased()) \(fav.item.genreText?.lowercased() ?? "")"
            if let detected = detectLanguage(title: fav.item.name, categoryName: favCatName) {
                inferredFavLanguages.insert(detected)
            }
            if fav.section == .movies || fav.section == .series {
                excludedVODIDs.insert(fav.id)
                let canon = TopShelfEntry.cleanDisplayTitle(fav.item.name).lowercased()
                if !canon.isEmpty { excludedCanonicalTitles.insert("\(fav.section.id)-\(canon)") }
                if let catID = fav.item.categoryID {
                    let key = "\(fav.section.id)-\(catID)"
                    favouriteCatKeys.insert(key)
                    positiveCatWeights[key, default: 0] += 28
                }
                for genreID in allKnownGenres {
                    if let tokens = genreKeywords[genreID], tokens.contains(where: { favCombined.contains($0) }) {
                        inferredFavGenres.insert(genreID)
                    }
                }
            } else if fav.section == .live {
                for sport in sportOptions {
                    if let tokens = sportKeywords[sport.id], tokens.contains(where: { favCombined.contains($0) }) {
                        inferredFavSports.insert(sport.id)
                    }
                }
            }
        }
        for entry in watchHistory where entry.section == .movies || entry.section == .series {
            excludedVODIDs.insert(entry.id)
            let canon = TopShelfEntry.cleanDisplayTitle(entry.item.name).lowercased()
            if !canon.isEmpty { excludedCanonicalTitles.insert("\(entry.section.id)-\(canon)") }
            guard let catID = entry.item.categoryID else { continue }
            let key = "\(entry.section.id)-\(catID)"
            let prog = entry.progress ?? 0
            let age = max(0, now.timeIntervalSince(entry.watchedAt))
            let decay = recencyMultiplier(ageSeconds: age)
            let isStrongCompletion = entry.isCompleted || prog >= 0.80 || (entry.section == .series && entry.episode != nil && prog >= 0.50)
            let isSolidWatch = prog >= 0.50 || (entry.durationSeconds <= 0 && entry.positionSeconds >= 1800)
            let isAbandoned = prog >= 0.05 && prog <= 0.25 && age > 86_400

            if isStrongCompletion {
                positiveCatWeights[key, default: 0] += max(4, Int((26.0 * decay).rounded()))
            } else if isSolidWatch {
                positiveCatWeights[key, default: 0] += max(3, Int((18.0 * decay).rounded()))
            } else if isAbandoned {
                // Started and abandoned early -> negative weight (stronger if abandoned recently)
                negativeCatWeights[key, default: 0] += (age <= 30 * 86_400) ? 2 : 1
            }
        }
        for saved in watchLater where saved.section == .movies || saved.section == .series {
            excludedVODIDs.insert(saved.id)
            let canon = TopShelfEntry.cleanDisplayTitle(saved.item.name).lowercased()
            if !canon.isEmpty { excludedCanonicalTitles.insert("\(saved.section.id)-\(canon)") }
            let savedCatName = saved.item.categoryID.flatMap { catNames[saved.section]?[$0] } ?? ""
            let savedCombined = "\(savedCatName.lowercased()) \(saved.item.name.lowercased()) \(saved.item.genreText?.lowercased() ?? "")"
            if let detected = detectLanguage(title: saved.item.name, categoryName: savedCatName) {
                inferredFavLanguages.insert(detected)
            }
            for genreID in allKnownGenres {
                if let tokens = genreKeywords[genreID], tokens.contains(where: { savedCombined.contains($0) }) {
                    inferredFavGenres.insert(genreID)
                }
            }
            if let catID = saved.item.categoryID {
                positiveCatWeights["\(saved.section.id)-\(catID)", default: 0] += 20
            }
        }
        // Also collect canonical titles of dismissed/watched/disliked/loved items in the library so duplicate streams are excluded
        for sec in [LibrarySection.movies, .series] {
            for item in libraryItems[sec] ?? [] {
                let entryID = "\(sec.id)-\(item.id)"
                if excludedVODIDs.contains(entryID) {
                    let canon = TopShelfEntry.cleanDisplayTitle(item.name).lowercased()
                    if !canon.isEmpty { excludedCanonicalTitles.insert("\(sec.id)-\(canon)") }
                }
            }
        }

        // Preserve user's explicit language & country selections strictly; only fall back to inferred languages when none selected
        let explicitLangs = profile.contentLanguages
        let explicitLangSet = Set(explicitLangs)
        let preferredCountrySet = Set(profile.preferredCountries)
        let effectiveLanguages = explicitLangs.isEmpty ? Array(inferredFavLanguages) : explicitLangs
        let inferredOnlyFavLangs = explicitLangs.isEmpty ? Array(inferredFavLanguages) : []
        let inferredOnlyFavGenres = Array(inferredFavGenres.subtracting(profile.genres))
        let effectiveSports = Array(Set(profile.sports).union(inferredFavSports))

        let currentYear = Calendar(identifier: .gregorian).component(.year, from: now)
        let daySeed = max(0, Int(now.timeIntervalSince1970 / 86_400))

        struct CategoryFeatures {
            let isAllowed: Bool
            let matchedGenreID: String?
            let matchedFavGenreID: String?
            let isDubbed: Bool
            let isSubtitled: Bool
            let name: String
            let lowerName: String
            let inferredYear: Int?
        }

        func precomputeCategories(for section: LibrarySection) -> [String: CategoryFeatures] {
            var map: [String: CategoryFeatures] = [:]
            for (catID, lower) in catLowerNames[section] ?? [:] {
                let rawName = catNames[section]?[catID] ?? ""
                let isHidden = HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: catID)
                let allowed = !isHidden && !isAdultCategory(lower) && (!restrictToFamilySafe || isKidsCategory(lower))
                let genreID = profile.genres.isEmpty ? nil : matchedGenre(in: lower, preferredGenres: profile.genres)
                let favGenreID = inferredOnlyFavGenres.isEmpty ? nil : matchedGenre(in: lower, preferredGenres: inferredOnlyFavGenres)
                let isDubbed = dubbedTerms.contains { lower.contains($0) }
                let isSubtitled = subtitledTerms.contains { lower.contains($0) }
                map[catID] = CategoryFeatures(
                    isAllowed: allowed,
                    matchedGenreID: genreID,
                    matchedFavGenreID: favGenreID,
                    isDubbed: isDubbed,
                    isSubtitled: isSubtitled,
                    name: rawName,
                    lowerName: lower,
                    inferredYear: TopShelfEntry.inferReleaseYear(from: rawName)
                )
            }
            return map
        }

        struct ScoredEntry {
            let rec: RecommendationItem
            let language: String?
            let categoryKey: String
            let canonicalTitle: String
            let rating: Double
        }

        func scoreSection(_ section: LibrarySection) -> [ScoredEntry] {
            let items = libraryItems[section] ?? []
            guard !items.isEmpty else { return [] }
            let catMap = precomputeCategories(for: section)

            // Pre-pass: measure per-language rating density so sparse-rating catalogs (e.g. Arabic) aren't penalized vs IMDb-dense English
            var totalPerLang: [String: Int] = [:]
            var ratedPerLang: [String: Int] = [:]
            struct EligibleDraft {
                let item: StreamItem
                let entryID: String
                let catKey: String?
                let catFeat: CategoryFeatures?
                let detectedLang: String?
                let detectedCountry: String?
                let year: Int?
                let effectiveRating: Double?
                let lowerTitle: String
                let combinedLower: String
                let canonicalTitle: String
                let cachedInfo: MediaInfoDetails?
            }
            var drafts: [EligibleDraft] = []
            drafts.reserveCapacity(min(items.count, 512))

            for item in items {
                let entryID = "\(section.id)-\(item.id)"
                if excludedVODIDs.contains(entryID) { continue }
                let canonicalTitle = TopShelfEntry.cleanDisplayTitle(item.name).lowercased()
                if !canonicalTitle.isEmpty && excludedCanonicalTitles.contains("\(section.id)-\(canonicalTitle)") { continue }
                let catKey = item.categoryID.map { "\(section.id)-\($0)" }
                if let catKey, excludedCatKeySet.contains(catKey) { continue }
                let catFeat = item.categoryID.flatMap { catMap[$0] }
                if let catFeat, !catFeat.isAllowed { continue }
                if catFeat == nil, let catID = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: catID) {
                    continue
                }

                let lowerTitle = item.name.lowercased()
                if isAdultCategory(lowerTitle) { continue }
                let cachedInfo = mediaInfoCache[entryID]
                let extraGenreLower = "\(item.genreText?.lowercased() ?? "") \(cachedInfo?.genre?.lowercased() ?? "")"
                let combinedLower = "\(catFeat?.lowerName ?? "") \(lowerTitle) \(extraGenreLower)"

                // Hard-No Genres (checks category, title, Xtream genre, and cached IMDb genre)
                if !profile.excludedGenres.isEmpty,
                   matchedGenre(in: combinedLower, preferredGenres: profile.excludedGenres) != nil {
                    continue
                }

                // Strict Language Gate when user selected explicit contentLanguages
                let detectedLang = detectLanguage(title: item.name, categoryName: catFeat?.name)
                if !explicitLangSet.isEmpty {
                    guard let detectedLang, explicitLangSet.contains(detectedLang) else { continue }
                } else if !inferredOnlyFavLangs.isEmpty, let detectedLang,
                          !inferredOnlyFavLangs.contains(detectedLang),
                          detectedLang != "en" || !inferredOnlyFavLangs.isEmpty {
                    // When only inferred languages exist (no explicit choice), keep items matching inferred or neutral categories
                    if !matchesAnyLanguage(catFeat?.lowerName ?? "", languages: inferredOnlyFavLangs) &&
                       matchesAnyLanguage(catFeat?.lowerName ?? "", languages: allKnownLangs.filter { !inferredOnlyFavLangs.contains($0) }) {
                        continue
                    }
                }

                // Strict Country Gate: reject titles explicitly tagged with a different country than preferredCountries
                let detectedCountry = detectCountry(
                    title: item.name,
                    categoryName: catFeat?.name,
                    itemCountry: item.country,
                    mediaInfoCountry: cachedInfo?.country
                )
                if !preferredCountrySet.isEmpty, let detectedCountry, !preferredCountrySet.contains(detectedCountry) {
                    continue
                }

                // Strict Era Gate (explicit preferredEra strictly excludes out-of-era AND unknown-year items)
                let resolvedYear: Int? = {
                    if let raw = cachedInfo?.releaseYear, let parsed = Int(raw.prefix(4)), (1920...2035).contains(parsed) {
                        return parsed
                    }
                    if let y = item.releaseYear, (1920...2035).contains(y) { return y }
                    if let y = TopShelfEntry.inferReleaseYear(from: item.name) { return y }
                    return catFeat?.inferredYear
                }()
                if !matchesEra(resolvedYear, preferredEra: profile.preferredEra) {
                    continue
                }

                // Minimum IMDb quality bar (filters out known low-rated items)
                let effRating: Double? = {
                    if let r = item.rating, r > 0 { return r }
                    if let s = cachedInfo?.rating, let r = Double(s), r > 0 { return r }
                    return nil
                }()
                if profile.minRating > 0, let effRating, effRating < profile.minRating {
                    continue
                }

                if let langKey = detectedLang {
                    totalPerLang[langKey, default: 0] += 1
                    if effRating != nil { ratedPerLang[langKey, default: 0] += 1 }
                }
                drafts.append(EligibleDraft(
                    item: item,
                    entryID: entryID,
                    catKey: catKey,
                    catFeat: catFeat,
                    detectedLang: detectedLang,
                    detectedCountry: detectedCountry,
                    year: resolvedYear,
                    effectiveRating: effRating,
                    lowerTitle: lowerTitle,
                    combinedLower: combinedLower,
                    canonicalTitle: canonicalTitle,
                    cachedInfo: cachedInfo
                ))
            }

            // Identify languages whose catalog has sparse rating coverage (< 35% rated)
            var sparseRatingLangs: Set<String> = []
            for (langKey, total) in totalPerLang where total > 0 {
                let ratedRatio = Double(ratedPerLang[langKey, default: 0]) / Double(total)
                if ratedRatio < 0.35 {
                    sparseRatingLangs.insert(langKey)
                }
            }

            var scored: [ScoredEntry] = []
            scored.reserveCapacity(drafts.count)

            for d in drafts {
                var score = 0
                var reason = ""
                var hasPositiveTasteMatch = false

                // 1. Language & Country signals
                if !explicitLangSet.isEmpty, let lang = d.detectedLang, explicitLangSet.contains(lang) {
                    score += 24
                    hasPositiveTasteMatch = true
                } else if !inferredOnlyFavLangs.isEmpty, let lang = d.detectedLang, inferredOnlyFavLangs.contains(lang) {
                    score += 18
                    hasPositiveTasteMatch = true
                }
                if !preferredCountrySet.isEmpty, let country = d.detectedCountry, preferredCountrySet.contains(country) {
                    score += 28
                    hasPositiveTasteMatch = true
                    if reason.isEmpty {
                        reason = displayCountryName(for: country)
                    }
                }

                // 2. Genre signal (checks category, title, Xtream genre, and cached IMDb genre)
                if !profile.genres.isEmpty {
                    let matchedG = d.catFeat?.matchedGenreID ?? matchedGenre(in: d.combinedLower, preferredGenres: profile.genres)
                    if let matchedG {
                        score += 28
                        hasPositiveTasteMatch = true
                        reason = displayTitleKey(forGenre: matchedG)
                    }
                }
                if !inferredOnlyFavGenres.isEmpty {
                    let matchedFG = d.catFeat?.matchedFavGenreID ?? matchedGenre(in: d.combinedLower, preferredGenres: inferredOnlyFavGenres)
                    if let matchedFG {
                        score += 18
                        hasPositiveTasteMatch = true
                        if reason.isEmpty {
                            reason = displayTitleKey(forGenre: matchedFG)
                        }
                    }
                }

                // 2b. Mood & Kids World affinity
                if !profile.moods.isEmpty {
                    for moodID in profile.moods {
                        if let tokens = moodKeywords[moodID], tokens.contains(where: { d.combinedLower.contains($0) }) {
                            score += 18
                            hasPositiveTasteMatch = true
                            if reason.isEmpty, let opt = moodOptions.first(where: { $0.id == moodID }) {
                                reason = opt.titleKey
                            }
                            break
                        }
                    }
                }
                if !profile.kidsWorlds.isEmpty {
                    for worldID in profile.kidsWorlds {
                        if let tokens = kidsWorldKeywords[worldID], tokens.contains(where: { d.combinedLower.contains($0) }) {
                            score += 24
                            hasPositiveTasteMatch = true
                            if reason.isEmpty, let opt = kidsWorldOptions.first(where: { $0.id == worldID }) {
                                reason = opt.titleKey
                            }
                            break
                        }
                    }
                }

                // 3. Seeded / Boosted Studio / Favourite / Completed category affinity
                if let catKey = d.catKey {
                    if let pos = positiveCatWeights[catKey], pos > 0 {
                        score += min(pos, 38)
                        hasPositiveTasteMatch = true
                        if reason.isEmpty {
                            if boostedCatKeySet.contains(catKey), let cname = d.catFeat?.name, !cname.isEmpty {
                                reason = cname
                            } else if favouriteCatKeys.contains(catKey) {
                                reason = "Similar to Favourites"
                            } else if let cname = d.catFeat?.name, !cname.isEmpty {
                                reason = cname
                            }
                        }
                    }
                    if let neg = negativeCatWeights[catKey], neg > 0 {
                        score -= min(neg * 14, 42)
                    }
                }

                // 3b. Cached IMDb director & cast affinity from previously loved titles
                if (!profile.likedDirectors.isEmpty || !profile.likedActors.isEmpty),
                   let cachedInfo = d.cachedInfo {
                    if let dir = cachedInfo.director?.lowercased(),
                       let matchedDir = profile.likedDirectors.first(where: { !$0.isEmpty && dir.contains($0.lowercased()) }) {
                        score += 24
                        hasPositiveTasteMatch = true
                        reason = "Directed by \(matchedDir)"
                    } else if let cast = cachedInfo.cast?.lowercased(),
                              let matchedActor = profile.likedActors.first(where: { !$0.isEmpty && cast.contains($0.lowercased()) }) {
                        score += 20
                        hasPositiveTasteMatch = true
                        reason = "Featuring \(matchedActor)"
                    }
                }

                let hasPositivePreference = !profile.contentLanguages.isEmpty || !profile.preferredCountries.isEmpty || !profile.genres.isEmpty
                    || !profile.moods.isEmpty || !profile.kidsWorlds.isEmpty
                    || !profile.seedCategoryKeys.isEmpty || !profile.boostedCategoryKeys.isEmpty
                if hasPositivePreference && !hasPositiveTasteMatch {
                    continue
                }

                // 4. Dub / Sub preference
                if profile.dubSubPreference != "any" {
                    let itemDub = (d.catFeat?.isDubbed == true) || dubbedTerms.contains { d.lowerTitle.contains($0) }
                    let itemSub = (d.catFeat?.isSubtitled == true) || subtitledTerms.contains { d.lowerTitle.contains($0) }
                    if profile.dubSubPreference == "dubbed" {
                        if itemDub { score += 10 } else if itemSub { score -= 8 }
                    } else if profile.dubSubPreference == "subtitled" {
                        if itemSub { score += 10 } else if itemDub { score -= 8 }
                    }
                }

                // 5. Fair Per-Language Quality Score
                let isSparseLang = d.detectedLang.map { sparseRatingLangs.contains($0) } ?? false
                if let rating = d.effectiveRating {
                    if rating >= 8.0 { score += 24 }
                    else if rating >= 7.0 { score += 17 }
                    else if rating >= 6.0 { score += 8 }
                    else if rating < 5.5 { score -= 10 }
                } else if isSparseLang {
                    // Unrated items in sparse-rating catalogs (e.g. Arabic IPTV) get a fair baseline instead of 0
                    score += 14
                    if d.detectedLang == "ar", arabicFlagshipTokens.contains(where: { d.combinedLower.contains($0) }) {
                        score += 6
                    }
                } else if profile.minRating >= 7.5 {
                    score -= 6
                }

                // 6. Era precision bonus (already hard-filtered by matchesEra above)
                let isRecentYear = d.year.map { $0 >= currentYear - 2 } ?? false
                switch profile.preferredEra {
                case "recent":
                    if let y = d.year {
                        if y >= 2024 { score += 15 }
                        else if y >= 2022 { score += 10 }
                        else { score += 6 }
                    }
                case "modern":
                    if let y = d.year {
                        if y >= 2020 { score += 12 }
                        else { score += 6 }
                    }
                case "classics":
                    if let y = d.year, y <= 2005 { score += 14 }
                default:
                    if profile.recency == "new" {
                        if isRecentYear { score += 16 }
                        else if let y = d.year, y < currentYear - 8 { score -= 8 }
                    } else if isRecentYear {
                        score += 6
                    }
                }

                // 7. Artwork + multi-day rotation jitter + unclicked impression fatigue
                if d.item.artwork?.scheme?.lowercased() == "https" {
                    score += 8
                } else if d.item.artwork != nil {
                    score += 4
                } else {
                    score -= 6
                }
                score += stableHash(d.entryID, seed: daySeed) % 10
                if let shownDays = impressionCounts[d.entryID], shownDays >= 2 {
                    score -= min((shownDays - 1) * 8, 28)
                }

                // 8. Clear reason badge
                if reason.isEmpty {
                    if explicitLangs.count >= 2, let lang = d.detectedLang {
                        let langName = displayLanguageName(for: lang)
                        reason = d.year.map { "\(langName) · \($0)" } ?? langName
                    } else if let rating = d.effectiveRating, rating >= 7.5 {
                        reason = "Top Rated"
                    } else if isRecentYear, let y = d.year {
                        reason = "New · \(y)"
                    } else {
                        reason = "For You"
                    }
                } else if explicitLangs.count >= 2, let lang = d.detectedLang,
                          !reason.hasPrefix("Directed by "), !reason.hasPrefix("Featuring ") {
                    let langName = displayLanguageName(for: lang)
                    if !reason.localizedCaseInsensitiveContains(langName) {
                        reason = "\(langName) · \(reason)"
                    }
                }

                let rec = RecommendationItem(section: section, item: d.item, reason: reason, score: score)
                scored.append(ScoredEntry(
                    rec: rec,
                    language: d.detectedLang,
                    categoryKey: d.catKey ?? "\(section.id)-none",
                    canonicalTitle: d.canonicalTitle,
                    rating: d.effectiveRating ?? 0
                ))
            }

            return scored.sorted { lhs, rhs in
                if lhs.rec.score != rhs.rec.score { return lhs.rec.score > rhs.rec.score }
                if abs(lhs.rating - rhs.rating) >= 0.2 { return lhs.rating > rhs.rating }
                return (lhs.rec.item.addedTimestamp ?? 0) > (rhs.rec.item.addedTimestamp ?? 0)
            }
        }

        let scoredMovies = scoreSection(.movies)
        let scoredSeries = scoreSection(.series)
        let rankedMovies = scoredMovies.map(\.rec)
        let rankedSeries = scoredSeries.map(\.rec)

        // Blend Movies + Series according to contentMix with strict equal split across selected contentLanguages
        let (targetMovies, targetSeries): (Int, Int) = switch profile.contentMix {
        case "movies":
            (Int(round(Double(pickedLimit) * 0.75)), pickedLimit - Int(round(Double(pickedLimit) * 0.75)))
        case "series":
            (pickedLimit - Int(round(Double(pickedLimit) * 0.75)), Int(round(Double(pickedLimit) * 0.75)))
        default:
            (pickedLimit / 2, pickedLimit - (pickedLimit / 2))
        }

        let movieCandidates = scoredMovies.map {
            BalancedCandidate(language: $0.language, categoryKey: $0.categoryKey, canonicalTitle: $0.canonicalTitle, value: $0.rec)
        }
        let seriesCandidates = scoredSeries.map {
            BalancedCandidate(language: $0.language, categoryKey: $0.categoryKey, canonicalTitle: $0.canonicalTitle, value: $0.rec)
        }

        var pickedMovies = balanceByLanguage(
            movieCandidates,
            selectedLanguages: explicitLangs,
            limit: targetMovies,
            maxPerCategory: 2,
            rotationOffset: 0
        )
        let seenMovieTitles = Set(pickedMovies.map { TopShelfEntry.cleanDisplayTitle($0.item.name).lowercased() })
        var pickedSeries = balanceByLanguage(
            seriesCandidates,
            selectedLanguages: explicitLangs,
            limit: targetSeries,
            maxPerCategory: 2,
            rotationOffset: 1,
            initiallySeenTitles: seenMovieTitles
        )

        // Top up from the other section if one section had fewer matches (preserving language balance)
        if pickedMovies.count + pickedSeries.count < pickedLimit {
            let remaining = pickedLimit - (pickedMovies.count + pickedSeries.count)
            let allSeen = Set((pickedMovies + pickedSeries).map { TopShelfEntry.cleanDisplayTitle($0.item.name).lowercased() })
            if pickedMovies.count < targetMovies {
                let extra = balanceByLanguage(
                    seriesCandidates,
                    selectedLanguages: explicitLangs,
                    limit: remaining,
                    maxPerCategory: 2,
                    rotationOffset: 0,
                    initiallySeenTitles: allSeen
                )
                pickedSeries.append(contentsOf: extra)
            } else {
                let extra = balanceByLanguage(
                    movieCandidates,
                    selectedLanguages: explicitLangs,
                    limit: remaining,
                    maxPerCategory: 2,
                    rotationOffset: 1,
                    initiallySeenTitles: allSeen
                )
                pickedMovies.append(contentsOf: extra)
            }
        }

        // Interleave Movies & Series for visual variety
        var pickedForYou: [RecommendationItem] = []
        var mIdx = 0
        var sIdx = 0
        let preferSeriesFirst = profile.contentMix == "series"
        while pickedForYou.count < pickedLimit && (mIdx < pickedMovies.count || sIdx < pickedSeries.count) {
            if preferSeriesFirst {
                if sIdx < pickedSeries.count { pickedForYou.append(pickedSeries[sIdx]); sIdx += 1 }
                if mIdx < pickedMovies.count && pickedForYou.count < pickedLimit { pickedForYou.append(pickedMovies[mIdx]); mIdx += 1 }
            } else {
                if mIdx < pickedMovies.count { pickedForYou.append(pickedMovies[mIdx]); mIdx += 1 }
                if sIdx < pickedSeries.count && pickedForYou.count < pickedLimit { pickedForYou.append(pickedSeries[sIdx]); sIdx += 1 }
            }
        }

        // "Because You Watched <Title>" or "Because You Liked <Favourite>" based on most recent history/favourite
        var becauseTitle: String?
        var becauseIsFavourite = false
        var becauseItems: [RecommendationItem] = []
        let pickedIDs = Set(pickedForYou.map(\.id))

        let latestHistory = watchHistory.first(where: { $0.section == .movies || $0.section == .series })
        let latestFavourite = favourites
            .filter { $0.section == .movies || $0.section == .series }
            .max(by: { $0.addedAt < $1.addedAt })

        let anchorCandidates: [(section: LibrarySection, item: StreamItem, isFav: Bool)] = {
            switch (latestHistory, latestFavourite) {
            case let (h?, f?):
                if f.addedAt > h.watchedAt {
                    return [(f.section, f.item, true), (h.section, h.item, false)]
                }
                return [(h.section, h.item, false), (f.section, f.item, true)]
            case let (h?, nil):
                return [(h.section, h.item, false)]
            case let (nil, f?):
                return [(f.section, f.item, true)]
            case (nil, nil):
                return []
            }
        }()

        for anchor in anchorCandidates where becauseItems.isEmpty {
            let pool = anchor.section == .movies ? rankedMovies : rankedSeries
            let anchorEntryID = "\(anchor.section.id)-\(anchor.item.id)"
            let anchorInfo = mediaInfoCache[anchorEntryID]
            let anchorCatID = anchor.item.categoryID
            let anchorCatName = anchorCatID.flatMap { catNames[anchor.section]?[$0] } ?? ""
            let anchorCatLower = anchorCatName.lowercased()
            let anchorGenreText = "\(anchorCatLower) \(anchor.item.name.lowercased()) \(anchor.item.genreText?.lowercased() ?? "") \(anchorInfo?.genre?.lowercased() ?? "")"
            let anchorGenres = Set(allKnownGenres.filter { g in
                genreKeywords[g]?.contains(where: { anchorGenreText.contains($0) }) == true
            })
            let anchorDirector = anchorInfo?.director?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let anchorCredits = Set((anchorInfo?.creditedNames ?? []).map { $0.lowercased() }.filter { $0.count >= 4 })
            let anchorFranchise = franchiseBaseKey(for: anchor.item.name)
            let anchorLang = detectLanguage(title: anchor.item.name, categoryName: anchorCatName)
            let anchorCountry = detectCountry(title: anchor.item.name, categoryName: anchorCatName, itemCountry: anchor.item.country, mediaInfoCountry: anchorInfo?.country)
            let anchorYear = effectiveReleaseYear(for: anchor.item, categoryName: anchorCatName, mediaInfo: anchorInfo)

            var scoredSimilar: [(rec: RecommendationItem, sim: Int)] = []
            for rec in pool where !pickedIDs.contains(rec.id) {
                let candCatName = rec.item.categoryID.flatMap { catNames[anchor.section]?[$0] } ?? ""
                let candInfo = mediaInfoCache[rec.id]
                var sim = 0

                // Franchise / sequel link (e.g. "Dune" -> "Dune: Part Two", "ولاد رزق 2" -> "ولاد رزق 3")
                let candFranchise = franchiseBaseKey(for: rec.item.name)
                if anchorFranchise.count >= 4 && !candFranchise.isEmpty && candFranchise == anchorFranchise {
                    sim += 55
                }

                // Shared director or cast from persisted mediaInfoCache
                if let anchorDirector, !anchorDirector.isEmpty,
                   let candDir = candInfo?.director?.lowercased(), candDir.contains(anchorDirector) {
                    sim += 36
                }
                if !anchorCredits.isEmpty, let candCredits = candInfo?.creditedNames {
                    let hits = candCredits.filter { anchorCredits.contains($0.lowercased()) }.count
                    sim += min(hits, 2) * 22
                }

                // Same provider category
                if let anchorCatID, rec.item.categoryID == anchorCatID {
                    sim += 22
                }

                // Shared genre (category + title + Xtream genre + cached IMDb genre)
                if !anchorGenres.isEmpty {
                    let candHay = "\(candCatName.lowercased()) \(rec.item.name.lowercased()) \(rec.item.genreText?.lowercased() ?? "") \(candInfo?.genre?.lowercased() ?? "")"
                    let genreHits = anchorGenres.filter { g in
                        genreKeywords[g]?.contains(where: { candHay.contains($0) }) == true
                    }.count
                    sim += min(genreHits, 2) * 16
                }

                // Language, country & era closeness bonuses (only on top of an actual content link)
                guard sim >= 16 else { continue }
                if let anchorLang, detectLanguage(title: rec.item.name, categoryName: candCatName) == anchorLang {
                    sim += 10
                }
                if let anchorCountry,
                   detectCountry(title: rec.item.name, categoryName: candCatName, itemCountry: rec.item.country, mediaInfoCountry: candInfo?.country) == anchorCountry {
                    sim += 10
                }
                if let ay = anchorYear,
                   let cy = effectiveReleaseYear(for: rec.item, categoryName: candCatName, mediaInfo: candInfo),
                   abs(ay - cy) <= 4 {
                    sim += 6
                }
                scoredSimilar.append((rec, sim))
            }

            scoredSimilar.sort { lhs, rhs in
                if lhs.sim != rhs.sim { return lhs.sim > rhs.sim }
                return lhs.rec.score > rhs.rec.score
            }

            var seenBecauseTitles: Set<String> = [TopShelfEntry.cleanDisplayTitle(anchor.item.name).lowercased()]
            for entry in scoredSimilar where becauseItems.count < becauseLimit {
                let norm = TopShelfEntry.cleanDisplayTitle(entry.rec.item.name).lowercased()
                guard seenBecauseTitles.insert(norm).inserted else { continue }
                becauseItems.append(entry.rec)
            }
            if !becauseItems.isEmpty {
                becauseTitle = TopShelfEntry.cleanDisplayTitle(anchor.item.name)
                becauseIsFavourite = anchor.isFav
            }
        }

        // Live Sports row (when user picked sports OR favourited live sports channels)
        var liveSports: [StreamItem] = []
        if !effectiveSports.isEmpty {
            let sportTokens = effectiveSports.flatMap { sportKeywords[$0] ?? [] }
            let liveList = libraryItems[.live] ?? []
            let liveCatLower = catLowerNames[.live] ?? [:]
            var scoredLive: [(item: StreamItem, score: Int)] = []
            for ch in liveList {
                let liveEntryID = "\(LibrarySection.live.id)-\(ch.id)"
                if excludedLiveIDs.contains(liveEntryID) { continue }
                if let catID = ch.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .live, categoryID: catID) {
                    continue
                }
                let catLower = ch.categoryID.flatMap { liveCatLower[$0] } ?? ""
                if isAdultCategory(catLower) { continue }
                let lowerName = ch.name.lowercased()
                let combined = "\(catLower) \(lowerName)"
                guard sportTokens.contains(where: { combined.contains($0) }) else { continue }
                var s = 10
                if favourites.contains(where: { $0.section == .live && $0.item.id == ch.id }) { s += 25 }
                if !effectiveLanguages.isEmpty && matchesAnyLanguage(combined, languages: effectiveLanguages) { s += 15 }
                if ch.artwork != nil { s += 5 }
                if LowDataVariantMatcher.qualityTier(of: ch.name) == .fhd || LowDataVariantMatcher.qualityTier(of: ch.name) == .hd { s += 3 }
                scoredLive.append((ch, s))
            }
            scoredLive.sort { $0.score > $1.score }
            var seenNames: Set<String> = []
            for entry in scoredLive where liveSports.count < sportsLimit {
                let key = LowDataVariantMatcher.normalizedBaseKey(for: entry.item.name)
                guard !key.isEmpty, seenNames.insert(key).inserted else { continue }
                liveSports.append(entry.item)
            }
        }

        return RecommendationResult(
            pickedForYou: pickedForYou,
            becauseYouWatchedTitle: becauseTitle,
            becauseIsFavourite: becauseIsFavourite,
            becauseYouWatched: becauseItems,
            liveSports: liveSports
        )
    }

    struct CalibrationRound: Equatable, Sendable {
        let index: Int
        let total: Int
        let title: String
        let subtitle: String
        let items: [RecommendationItem]
    }

    /// Generates one adaptive calibration screen (`roundIndex` 1...totalRounds) testing a distinct
    /// combination from the live recommendation engine, excluding titles already shown in prior rounds.
    static func calibrationBatch(
        for draftProfile: TasteProfile,
        roundIndex: Int,
        totalRounds: Int = 3,
        excludingIDs: Set<String> = [],
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        limit: Int = 12,
        now: Date = .now
    ) -> CalibrationRound {
        var tuned = draftProfile
        // Exclude titles shown in prior rounds (plus already-disliked items), while preserving prior touchups
        tuned.dismissedItemIDs = Array(Set(draftProfile.dismissedItemIDs).union(excludingIDs))
        if roundIndex == 1 && excludingIDs.isEmpty {
            // On Round 1 allow previously loved titles to stay visible if re-editing an existing profile
            tuned.lovedItemIDs = []
            tuned.dislikedItemIDs = []
            tuned.dismissedItemIDs = []
        }

        let title: String
        let subtitle: String
        let shiftedNow: Date

        switch roundIndex {
        case 1:
            title = "Your Balanced Mix"
            subtitle = "Movies & Series matched to your languages, countries, and era"
            shiftedNow = now
        case 2:
            if draftProfile.contentMix == "series" {
                tuned.contentMix = "series"
                title = "Series Deep Dive"
                subtitle = "Fresh TV shows tuned with your Round 1 feedback"
            } else {
                tuned.contentMix = "movies"
                title = "Movies Spotlight"
                subtitle = "Fresh films tuned with your Round 1 feedback"
            }
            shiftedNow = now.addingTimeInterval(86_400)
        default:
            if draftProfile.contentMix == "movies" {
                tuned.contentMix = "movies"
                title = "Hidden Gems & More Movies"
                subtitle = "A fresh combination across your genres and regions"
            } else if draftProfile.contentMix == "series" {
                tuned.contentMix = "movies"
                title = "Movies & Cross-Genre Mix"
                subtitle = "Testing complementary films to round out your profile"
            } else {
                tuned.contentMix = "series"
                title = "Series & Hidden Gems"
                subtitle = "More shows and discoveries tuned to your feedback"
            }
            shiftedNow = now.addingTimeInterval(172_800)
        }

        var picks = curate(
            profile: tuned,
            watchHistory: [],
            favourites: [],
            libraryItems: libraryItems,
            categories: categories,
            hiddenCategoryKeys: hiddenCategoryKeys,
            pickedLimit: limit,
            becauseLimit: 0,
            sportsLimit: 0,
            now: shiftedNow
        ).pickedForYou

        // Gentle relaxation only if a round runs too thin after excluding earlier rounds
        if picks.count < min(4, limit) && tuned.minRating > 0 {
            tuned.minRating = 0
            picks = curate(
                profile: tuned,
                watchHistory: [],
                favourites: [],
                libraryItems: libraryItems,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                pickedLimit: limit,
                becauseLimit: 0,
                sportsLimit: 0,
                now: shiftedNow
            ).pickedForYou
        }
        if picks.count < min(4, limit) && (!tuned.genres.isEmpty || !tuned.moods.isEmpty) {
            tuned.genres = []
            tuned.moods = []
            picks = curate(
                profile: tuned,
                watchHistory: [],
                favourites: [],
                libraryItems: libraryItems,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                pickedLimit: limit,
                becauseLimit: 0,
                sportsLimit: 0,
                now: shiftedNow
            ).pickedForYou
        }

        return CalibrationRound(
            index: roundIndex,
            total: totalRounds,
            title: title,
            subtitle: subtitle,
            items: picks
        )
    }

    /// Translates a completed/skipped calibration round into concrete TasteProfile engine touchups.
    /// Skipping a round with no dislikes is treated as approval and softly reinforces that mix's categories
    /// without marking unseen titles as watched/loved.
    @discardableResult
    static func applyCalibrationRoundFeedback(
        to profile: inout TasteProfile,
        roundItems: [RecommendationItem],
        categories: [LibrarySection: [ProviderCategory]]
    ) -> String {
        guard !roundItems.isEmpty else { return "" }

        var catNames: [LibrarySection: [String: String]] = [:]
        for (sec, list) in categories {
            catNames[sec] = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.name) })
        }

        var lovedCatCounts: [String: Int] = [:]
        var dislikedCatCounts: [String: Int] = [:]
        var lovedGenreCounts: [String: Int] = [:]
        var totalLovedInRound = 0
        var totalDislikedInRound = 0
        let allKnownGenres = genreOptions.map(\.id)

        for rec in roundItems {
            let catKey = rec.item.categoryID.map { "\(rec.section.id)-\($0)" }
            let catName = rec.item.categoryID.flatMap { catNames[rec.section]?[$0] } ?? ""
            let hay = "\(catName.lowercased()) \(rec.item.name.lowercased()) \(rec.item.genreText?.lowercased() ?? "")"

            if profile.lovedItemIDs.contains(rec.id) {
                totalLovedInRound += 1
                if let catKey { lovedCatCounts[catKey, default: 0] += 1 }
                if let g = matchedGenre(in: hay, preferredGenres: allKnownGenres) {
                    lovedGenreCounts[g, default: 0] += 1
                }
            } else if profile.dislikedItemIDs.contains(rec.id) {
                totalDislikedInRound += 1
                if let catKey { dislikedCatCounts[catKey, default: 0] += 1 }
            }
        }

        var boostedDelta = 0
        var mutedDelta = 0

        // 1. Loved signals -> seed & boost categories, clear downvotes, reinforce strong genre affinity
        for (catKey, count) in lovedCatCounts {
            if !profile.seedCategoryKeys.contains(catKey) {
                profile.seedCategoryKeys.append(catKey)
            }
            profile.downvotedCategoryKeys.removeValue(forKey: catKey)
            profile.excludedCategoryKeys.removeAll { $0 == catKey }
            if count >= 2 && dislikedCatCounts[catKey, default: 0] == 0 {
                if !profile.boostedCategoryKeys.contains(catKey) {
                    profile.boostedCategoryKeys.append(catKey)
                    boostedDelta += 1
                }
            }
        }
        for (genreID, count) in lovedGenreCounts where count >= 2 {
            if !profile.excludedGenres.contains(genreID) && !profile.genres.contains(genreID) {
                profile.genres.append(genreID)
            }
        }

        // 2. Disliked signals -> downvote categories, and mute category if >= 2 disliked with 0 loved
        for (catKey, count) in dislikedCatCounts {
            guard lovedCatCounts[catKey, default: 0] == 0 else { continue }
            profile.downvotedCategoryKeys[catKey, default: 0] += count * 2
            if count >= 2 {
                profile.boostedCategoryKeys.removeAll { $0 == catKey }
                profile.seedCategoryKeys.removeAll { $0 == catKey }
                if !profile.excludedCategoryKeys.contains(catKey) {
                    profile.excludedCategoryKeys.append(catKey)
                    mutedDelta += 1
                }
            }
        }

        // 3. Skip / no dislikes on this round -> implicit approval: softly reinforce top 2 categories shown
        // without adding unseen titles to lovedItemIDs so they still surface as fresh picks on Home.
        if totalLovedInRound == 0 && totalDislikedInRound == 0 {
            var reinforced = 0
            for rec in roundItems where reinforced < 2 {
                guard let cid = rec.item.categoryID else { continue }
                let catKey = "\(rec.section.id)-\(cid)"
                if !profile.excludedCategoryKeys.contains(catKey) && !profile.seedCategoryKeys.contains(catKey) {
                    profile.seedCategoryKeys.append(catKey)
                    reinforced += 1
                }
            }
            return "Approved mix"
        }

        var notes: [String] = []
        if totalLovedInRound > 0 { notes.append("❤️ \(totalLovedInRound)") }
        if totalDislikedInRound > 0 { notes.append("👎 \(totalDislikedInRound)") }
        if boostedDelta > 0 { notes.append("Boosted \(boostedDelta)") }
        if mutedDelta > 0 { notes.append("Muted \(mutedDelta)") }
        return notes.isEmpty ? "Engine tuned" : "Engine tuned (\(notes.joined(separator: " · ")))"
    }
}
