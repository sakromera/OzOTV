import Foundation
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
        case epgChannelID = "epg_channel_id"
        case tvArchive = "tv_archive"
        case tvArchiveDurationDays = "tv_archive_duration"
        case catchupSourceTemplate = "catchup_source"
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
}

nonisolated struct CachedLibrarySnapshot: Codable, Sendable {
    let accountKey: String
    let savedAt: Date
    let live: [StreamItem]
    let movies: [StreamItem]
    let series: [StreamItem]
    let liveCategories: [ProviderCategory]
    let movieCategories: [ProviderCategory]
    let seriesCategories: [ProviderCategory]
}

nonisolated enum LibraryCacheStore {
    private static let fileName = "ozotv-library-cache-v1.json"

    static func accountKey(server: String, username: String) -> String {
        let normServer = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normUser = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(normServer)|\(normUser)"
    }

    static func cacheFileURL(in directory: URL? = nil) -> URL? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(fileName)
    }

    static func isFresh(savedAt: Date, refreshIntervalHours: Int, now: Date = .now) -> Bool {
        if refreshIntervalHours < 0 { return true }   // Manual only
        if refreshIntervalHours == 0 { return false } // Every launch
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < Double(refreshIntervalHours) * 3600
    }

    static func load(forAccountKey accountKey: String, directory: URL? = nil) -> CachedLibrarySnapshot? {
        guard let url = cacheFileURL(in: directory),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(CachedLibrarySnapshot.self, from: data),
              snapshot.accountKey == accountKey else {
            return nil
        }
        return snapshot
    }

    static func save(_ snapshot: CachedLibrarySnapshot, directory: URL? = nil) {
        guard let url = cacheFileURL(in: directory),
              let data = try? JSONEncoder().encode(snapshot) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    static func clear(directory: URL? = nil) {
        guard let url = cacheFileURL(in: directory) else { return }
        try? FileManager.default.removeItem(at: url)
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

    func seasonNumber(containing episodeID: String) -> String? {
        seasons.first { season in
            (episodes[season] ?? []).contains { $0.id == episodeID }
        }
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
        imdbID: String? = nil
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
    }

    private static func decodeFlexibleString(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
        if let s = try? c.decode(String.self, forKey: key) { return s }
        if let d = try? c.decode(Double.self, forKey: key) { return String(format: "%.1f", d) }
        if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
        return nil
    }
}

nonisolated struct ParentsGuideInfo: Equatable, Sendable {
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

nonisolated struct MediaInfoDetails: Equatable, Sendable {
    var title: String
    var originalTitle: String? = nil
    var plot: String?
    var cast: String?
    var director: String?
    var genre: String?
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
        let releaseDate: String?
        let rating: String?
        let duration: String?
        let coverBig: String?
        let movieImage: String?
        let backdropURL: URL?

        enum CodingKeys: String, CodingKey {
            case name, plot, description, cast, actors, director, genre, rating, duration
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

    static func cleanTitleForLookup(_ rawTitle: String) -> String {
        var cleaned = rawTitle
        // Country/provider prefix must stay case-sensitive so Title Case words like "Dune: Part Two" or "Thor: Ragnarok" aren't stripped.
        cleaned = cleaned.replacingOccurrences(
            of: #"^\s*(?:[A-Z0-9]{2,4}\s*[\|\-–—:]\s*|\|[A-Z0-9\s-]{1,10}\|\s*)"#,
            with: " ",
            options: .regularExpression
        )
        let patterns = [
            #"\bS\d{1,2}\s*E\d{1,3}\b.*$"#,
            #"[\(\[\{]\s*(?:19|20)\d{2}\s*[\)\]\}]"#,
            #"\b(?:4K|UHD|FHD|HD|1080p|720p|2160p|HDR10?|HEVC|x264|x265|WEB-DL|BluRay|WEBRip|MULTI|AR|EN|SUB|DUB|VIP|NF|AMZN|DSNP|ATVP)\b"#
        ]
        for pattern in patterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // If a bilingual IPTV title combines English + Arabic (e.g. "Dune: Part Two - كثيب الجزء الثاني"),
        // strip the Arabic segment so IMDb / Parents Guide lookup hits the exact English title.
        if containsLatinLetters(cleaned) && containsArabic(cleaned) {
            cleaned = cleaned.replacingOccurrences(
                of: #"[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]+"#,
                with: " ",
                options: .regularExpression
            )
        }
        cleaned = cleaned
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"[\|\-–—:]+\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*[\|\-–—:]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
        preferredType: String = "movie"
    ) -> ScreenwiseSearchHit? {
        guard let envelope = try? JSONDecoder().decode(ScreenwiseSearchEnvelope.self, from: data),
              let results = envelope.results, !results.isEmpty else {
            return nil
        }
        let chosen = results.first { result in
            guard let preferredIMDbID, !preferredIMDbID.isEmpty else { return false }
            return result.media?.externalIds?.imdbId == preferredIMDbID
        } ?? results.first(where: { $0.media?.type == preferredType }) ?? results.first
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

    static func decodeWikipediaSummary(from data: Data, fallbackTitle: String) -> MediaInfoDetails? {
        guard let summary = try? JSONDecoder().decode(WikiSummary.self, from: data),
              let extract = nonEmpty(summary.extract) else {
            return nil
        }
        return MediaInfoDetails(
            title: nonEmpty(summary.title) ?? fallbackTitle,
            plot: extract,
            cast: nil,
            director: nil,
            genre: nonEmpty(summary.description),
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

nonisolated struct WatchHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    let section: LibrarySection
    var item: StreamItem
    var episode: StreamItem?
    var seasonNumber: String?
    var positionSeconds: Double
    var durationSeconds: Double
    var hiddenFromContinueWatching: Bool = false
    var watchedAt: Date

    var id: String { "\(section.id)-\(item.id)" }
    var playableItem: StreamItem { episode ?? item }

    var progress: Double? {
        guard durationSeconds > 0 else { return nil }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    var isCompleted: Bool {
        guard durationSeconds >= 60 else { return false }
        return (positionSeconds / durationSeconds) >= 0.95
    }

    var isContinueWatchingCandidate: Bool {
        !isCompleted && !hiddenFromContinueWatching
    }

    var resumeSeconds: Double {
        guard !isCompleted, positionSeconds >= 3 else { return 0 }
        return positionSeconds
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

        let mergedItem: StreamItem
        if var updated = Optional(item), updated.artwork == nil, let existingArtwork = existing?.item.artwork {
            updated.artwork = existingArtwork
            mergedItem = updated
        } else {
            mergedItem = item
        }

        let updatedEntry = WatchHistoryEntry(
            section: section,
            item: mergedItem,
            episode: section == .series ? episode : nil,
            seasonNumber: section == .series ? (seasonNumber ?? (keepProgress ? existing?.seasonNumber : nil)) : nil,
            positionSeconds: keepProgress ? (existing?.positionSeconds ?? 0) : 0,
            durationSeconds: keepProgress ? (existing?.durationSeconds ?? 0) : 0,
            hiddenFromContinueWatching: false,
            watchedAt: now
        )
        let remaining = entries.filter { $0.id != entryID }
        return Array(([updatedEntry] + remaining).prefix(maxEntries))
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
        entry.positionSeconds = max(0, positionSeconds)
        if durationSeconds > 0 {
            entry.durationSeconds = durationSeconds
        }
        entry.watchedAt = now

        if section == .series, entry.isCompleted, let nextEpisode {
            entry.episode = nextEpisode
            if let nextSeasonNumber {
                entry.seasonNumber = nextSeasonNumber
            }
            entry.positionSeconds = 0
            entry.durationSeconds = 0
            entry.hiddenFromContinueWatching = false
        }

        updated[index] = entry
        return updated
    }

    static func hidingFromContinueWatching(in entries: [WatchHistoryEntry], id: String) -> [WatchHistoryEntry] {
        entries.map { entry in
            guard entry.id == id else { return entry }
            var copy = entry
            copy.hiddenFromContinueWatching = true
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
    let id: String
    let section: LibrarySection
    var item: StreamItem
    var parentSeries: StreamItem?
    var seasonNumber: String?
    var fileName: String
    var artworkFileName: String?
    var fileSizeBytes: Int64
    var downloadedAt: Date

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
    }

    let action: Action
    let section: LibrarySection
    let item: StreamItem
    var episode: StreamItem?
    var seasonNumber: String?
    var resumeSeconds: Double = 0
    var hubID: String? = nil

    static func makeQuickURL(action: Action, hubID: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "ozotv"
        components.host = "open"
        var items = [URLQueryItem(name: "quick", value: action.rawValue)]
        if let hubID, !hubID.isEmpty {
            items.append(URLQueryItem(name: "hub", value: hubID))
        }
        components.queryItems = items
        return components.url
    }

    func makeURL() -> URL? {
        if action == .playSomething || action == .openTVGuide || action == .openSearch || action == .openHub {
            return Self.makeQuickURL(action: action, hubID: hubID)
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
            hubID: hubID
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
            return TopShelfPlayPayload(
                action: quickAction,
                section: .movies,
                item: StreamItem(id: "quick-\(quickRaw)", name: quickRaw),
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

    static func inferQualityTags(from title: String) -> [String] {
        var tags: [String] = []
        let upper = title.uppercased()
        if upper.range(of: #"\b(?:4K|UHD|2160P)\b"#, options: .regularExpression) != nil {
            tags.append("4K")
        } else if upper.range(of: #"\b(?:FHD|HD|1080P|720P)\b"#, options: .regularExpression) != nil {
            tags.append("HD")
        }
        if upper.range(of: #"\b(?:DOLBY\s*VISION|DOVI|DV)\b"#, options: .regularExpression) != nil {
            tags.append("DV")
        } else if upper.range(of: #"\b(?:HDR10\+?|HDR)\b"#, options: .regularExpression) != nil {
            tags.append("HDR")
        }
        if upper.range(of: #"\bATMOS\b"#, options: .regularExpression) != nil {
            tags.append("ATMOS")
        }
        return tags
    }

    static func inferReleaseYear(from title: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(?:[\(\[\s]|^)((?:19|20)\d{2})(?:[\)\]\s]|$)"#) else {
            return nil
        }
        let nsRange = NSRange(title.startIndex..<title.endIndex, in: title)
        let matches = regex.matches(in: title, range: nsRange)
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
        let extraNoise = [
            #"\b(?:DOLBY\s*VISION|DOVI|ATMOS|HDR(?:10\+?)?|2160P|1080P|720P)\b"#,
            #"^\s*[\|\-:]+\s*"#,
            #"\s*[\|\-:]+\s*$"#
        ]
        for pattern in extraNoise {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        cleaned = cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "|-:")))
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
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?,
        maxItems: Int = 18,
        language: AppLanguage = .english,
        topShelfContent: String = "featured",
        restrictToFamilySafe: Bool = false,
        tasteProfile: TasteProfile = .default,
        newEpisodeHints: [TopShelfNewEpisodeHint] = [],
        now: Date = .now
    ) -> TopShelfCuratedResult {
        var entries: [TopShelfEntry] = []
        var targets: [TopShelfEnrichmentTarget] = []
        var seenIDs: Set<String> = []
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
        let dismissedSet = Set(tasteProfile.dismissedItemIDs).union(tasteProfile.watchedItemIDs)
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

        if var last = lastPlayed {
            seenIDs.insert(last.id)
            _ = reserveTitle(last.title)
            let inferredLive = (last.isLive == true) || last.id.hasPrefix("\(LibrarySection.live.id)-")
            last.isLive = inferredLive
            last.group = inferredLive ? "live" : "continue"
            if let (sec, item) = lookupItem(entryID: last.id) {
                if let catID = item.categoryID {
                    preferredCategoryKeys.insert("\(sec.id)-\(catID)")
                }
                if last.artworkURL == nil { last.artworkURL = item.artwork }
                if last.backdropURL == nil { last.backdropURL = item.backdrop }
                if last.categoryName == nil { last.categoryName = categoryName(for: item, in: sec) }
                if last.ratingText == nil { last.ratingText = TopShelfEntry.formatRating(item.rating) }
                last.isLive = (sec == .live)
                last.group = (sec == .live) ? "live" : "continue"
                if last.qualityTags == nil {
                    let tags = TopShelfEntry.inferQualityTags(from: item.name)
                    if !tags.isEmpty { last.qualityTags = tags }
                }
                if last.releaseYear == nil { last.releaseYear = TopShelfEntry.inferReleaseYear(from: item.name) }
                if let matchingHistory = continueWatching.first(where: { $0.id == last.id }) {
                    last.playbackProgress = matchingHistory.progress
                    last.contextTitle = "\(continueLabel) · \(matchingHistory.subtitle.uppercased())"
                } else if sec == .live {
                    last.contextTitle = liveNowLabel
                }
                targets.append(TopShelfEnrichmentTarget(entryID: last.id, section: sec, item: item))
            } else {
                // Ensure cold-start lastPlayed (before catalog finishes loading) is still queued for HTTPS artwork rescue
                let fallbackSec: LibrarySection = inferredLive ? .live : (last.id.hasPrefix("\(LibrarySection.series.id)-") ? .series : .movies)
                let rawID = String(last.id.dropFirst("\(fallbackSec.id)-".count))
                targets.append(TopShelfEnrichmentTarget(
                    entryID: last.id,
                    section: fallbackSec,
                    item: StreamItem(id: rawID, name: last.title, streamID: rawID, artwork: last.artworkURL, backdrop: last.backdropURL)
                ))
            }
            entries.append(last)
        }

        let personalOnly = topShelfContent == "personal"
        let continueLimit = min(4, maxItems)

        // 1. Up Next — Continue Watching + New Episode Radar alerts
        for entry in continueWatching where entries.count < continueLimit {
            guard seenIDs.insert(entry.id).inserted else { continue }
            _ = reserveTitle(entry.item.name)
            let payload = TopShelfPlayPayload(
                action: .play,
                section: entry.section,
                item: entry.item,
                episode: entry.episode,
                seasonNumber: entry.seasonNumber,
                resumeSeconds: entry.resumeSeconds
            )
            guard let playURL = payload.makeURL() else { continue }
            let displayURL: URL? = switch entry.section {
            case .series:
                TopShelfPlayPayload(action: .openSeries, section: .series, item: entry.item).makeURL()
            case .movies:
                TopShelfPlayPayload(action: .openMovie, section: .movies, item: entry.item).makeURL()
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
        }

        // 1a. New Episode Radar alerts promoted into Up Next
        let newEpBadge = L10n.t("NEW EPISODE", language: language)
        for hint in newEpisodeHints where entries.count < maxItems {
            let entryID = "\(LibrarySection.series.id)-\(hint.seriesID)"
            guard let seriesItem = (libraryItems[.series] ?? []).first(where: { $0.id == hint.seriesID }) else { continue }
            guard seenIDs.insert(entryID).inserted else { continue }
            _ = reserveTitle(seriesItem.name)
            let payload = TopShelfPlayPayload(action: .openSeries, section: .series, item: seriesItem)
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
        }

        // 1b. Live Now — Favourite Live TV channels (always shown in live group with EPG enrichment)
        let liveFavs = favourites.filter { $0.section == .live }
        var addedLive = 0
        let liveLimit = 4
        for fav in liveFavs where entries.count < maxItems && addedLive < liveLimit {
            guard seenIDs.insert(fav.id).inserted else { continue }
            _ = reserveTitle(fav.item.name)
            let payload = TopShelfPlayPayload(action: .play, section: .live, item: fav.item)
            guard let primaryURL = payload.makeURL() else { continue }
            let catName = categoryName(for: fav.item, in: .live)
            let tags = TopShelfEntry.inferQualityTags(from: fav.item.name)
            entries.append(
                TopShelfEntry(
                    id: fav.id,
                    title: TopShelfEntry.cleanDisplayTitle(fav.item.name),
                    contextTitle: "\(liveNowLabel) · \(yourListLabel)",
                    summary: catName ?? L10n.t("Live TV", language: language),
                    artworkURL: fav.item.artwork,
                    backdropURL: fav.item.backdrop,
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
            targets.append(TopShelfEnrichmentTarget(entryID: fav.id, section: .live, item: fav.item))
            addedLive += 1
        }

        // 1c. Watch Later
        let watchLaterLimit = personalOnly ? min(6, maxItems) : min(3, maxItems)
        var addedWatchLater = 0
        for saved in watchLater where entries.count < maxItems && addedWatchLater < watchLaterLimit {
            guard seenIDs.insert(saved.id).inserted else { continue }
            _ = reserveTitle(saved.item.name)
            let action: TopShelfPlayPayload.Action = saved.section == .series ? .openSeries : .openMovie
            let payload = TopShelfPlayPayload(action: action, section: saved.section, item: saved.item)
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

        // 2. Non-Live Favourites
        let favouriteLimit = personalOnly ? min(6, maxItems) : min(3, maxItems)
        var addedFavourites = 0
        for fav in favourites where fav.section != .live && entries.count < maxItems && addedFavourites < favouriteLimit {
            guard seenIDs.insert(fav.id).inserted else { continue }
            _ = reserveTitle(fav.item.name)
            let action: TopShelfPlayPayload.Action = fav.section == .series ? .openSeries : .play
            let payload = TopShelfPlayPayload(action: action, section: fav.section, item: fav.item)
            guard let primaryURL = payload.makeURL() else { continue }
            let displayURL: URL? = switch fav.section {
            case .series: primaryURL
            case .movies: TopShelfPlayPayload(action: .openMovie, section: .movies, item: fav.item).makeURL()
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
            let payload = TopShelfPlayPayload(action: action, section: section, item: candidate)
            guard let primaryURL = payload.makeURL() else { return nil }
            let displayURL: URL? = section == .series
                ? primaryURL
                : TopShelfPlayPayload(action: .openMovie, section: .movies, item: candidate).makeURL()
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
}

nonisolated enum SharedTopShelfStore {
    private static let service = "com.sakromera.ozotv.topshelf"
    private static let account = "snapshot.v1"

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
    static func carryForwardVerifiedArtwork(into entries: [TopShelfEntry], from previous: TopShelfSnapshot?) -> [TopShelfEntry] {
        guard let previous, !previous.items.isEmpty else { return entries }
        let prevByID = Dictionary(uniqueKeysWithValues: previous.items.map { ($0.id, $0) })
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

    private var urlValidityCache: [String: Bool] = [:]
    private var rescuedPosterCache: [String: URL] = [:]

    private struct TVMazeShowResponse: Decodable {
        struct ImageSet: Decodable {
            let original: String?
            let medium: String?
        }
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

    func verifyReachableHTTPS(_ rawURL: URL?, session: URLSession = .shared) async -> URL? {
        guard let safe = TopShelfEntry.headBoardSafeImageURL(rawURL) else { return nil }
        let key = safe.absoluteString
        if let cached = urlValidityCache[key] {
            return cached ? safe : nil
        }
        var req = URLRequest(url: safe, timeoutInterval: 2.2)
        req.setValue("bytes=0-63", forHTTPHeaderField: "Range")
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
        urlValidityCache[key] = true
        return safe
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
               let verified = await verifyReachableHTTPS(parsed.artwork, session: session) {
                rescuedPosterCache[cacheKey] = verified
                return verified
            }
        }

        // 2. TVMaze Show Lookup (strong coverage for English & international series)
        if isSeries || !MediaInfoParser.containsArabic(clean) {
            var comps = URLComponents(string: "https://api.tvmaze.com/singlesearch/shows")
            comps?.queryItems = [URLQueryItem(name: "q", value: clean)]
            if let mazeURL = comps?.url {
                var req = URLRequest(url: mazeURL, timeoutInterval: 2.5)
                req.setValue("OzOTV/3.0", forHTTPHeaderField: "User-Agent")
                if let (data, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
                   let show = try? JSONDecoder().decode(TVMazeShowResponse.self, from: data),
                   let rawImg = show.image?.original ?? show.image?.medium,
                   let verified = await verifyReachableHTTPS(URL(string: rawImg), session: session) {
                    rescuedPosterCache[cacheKey] = verified
                    return verified
                }
            }
        }

        // 3. Wikipedia MediaWiki `pageimages` with `pilicense=any` (covers Arabic series/movies like الحشاشين & ولاد رزق + global titles)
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
                if let thumb = page.thumbnail?.source,
                   let parsedURL = StreamItem.parseArtworkURL(thumb),
                   let verified = await verifyReachableHTTPS(parsedURL, session: session) {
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
                    let validBackdrop = await self.verifyReachableHTTPS(entry.backdropURL, session: session)
                    var validArtwork = await self.verifyReachableHTTPS(entry.artworkURL, session: session)

                    let isLive = (entry.isLive == true) || entry.group == "live" || entry.id.hasPrefix("\(LibrarySection.live.id)-")
                    if isLive {
                        if validArtwork == nil,
                           let logo = ChannelLogoCatalog.lookup(name: entry.title, in: logoIndex) {
                            validArtwork = await self.verifyReachableHTTPS(logo, session: session)
                        }
                        return (idx, validArtwork, validBackdrop)
                    }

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
            return !clean.server.isEmpty && (clean.server.hasPrefix("http://") || clean.server.hasPrefix("https://") || clean.server.hasPrefix("file://") || clean.server.hasPrefix("#EXTM3U"))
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
        setICloudSyncEnabled(syncWithICloud, defaults: defaults)
        let clean = credentials.normalized
        guard clean.isComplete else {
            clear(defaults: defaults)
            return true
        }
        guard let data = try? JSONEncoder().encode(clean) else { return false }

        var status: OSStatus
        if syncWithICloud {
            writeUbiquitous(data: data)
            deleteAllKeychainCopies()
            status = addKeychain(data: data, synchronizable: true)
            if status != errSecSuccess {
                status = addKeychain(data: data, synchronizable: false)
            }
        } else {
            // Keep other devices' iCloud copy intact while storing strictly device-local credentials here
            deleteKeychainCopy(synchronizable: false)
            status = addKeychain(data: data, synchronizable: false)
        }
        if status == errSecSuccess {
            clearLegacy(from: defaults)
            return true
        }
        return false
    }

    static func clear(defaults: UserDefaults = .standard) {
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

    private static func addKeychain(data: Data, synchronizable: Bool) -> OSStatus {
        let accessibility: CFString = synchronizable
            ? kSecAttrAccessibleAfterFirstUnlock
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecAttrAccessible: accessibility,
            kSecValueData: data
        ]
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
        let creds = ProviderCredentials(
            server: fields["server"] ?? "",
            username: fields["username"] ?? "",
            password: fields["password"] ?? ""
        ).normalized
        return creds.isComplete ? creds : nil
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

    static func renderHTMLPage(current: ProviderCredentials, saved: Bool, token: String) -> String {
        let escapedServer = htmlEscaped(current.server)
        let escapedUser = htmlEscaped(current.username)
        let escapedToken = htmlEscaped(token)
        let banner = saved
            ? #"<div class="ok">Saved! Your Apple TV is connecting now. You can close this page.</div>"#
            : ""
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
        </style>
        </head>
        <body>
        <div class="card">
          <h1>OzOTV</h1>
          <p>Enter or AutoFill your Xtream Codes provider details to send them directly to your Apple TV.</p>
          \(banner)
          <form method="POST" action="/save?t=\(escapedToken)">
            <label for="server">Server URL</label>
            <input id="server" name="server" type="url" autocomplete="url" placeholder="http://example.com:8080" value="\(escapedServer)" required>
            <label for="username">Username</label>
            <input id="username" name="username" type="text" autocomplete="username" autocapitalize="none" autocorrect="off" value="\(escapedUser)" required>
            <label for="password">Password</label>
            <input id="password" name="password" type="password" autocomplete="current-password" required>
            <button type="submit">Send to Apple TV</button>
          </form>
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

nonisolated struct SeriesSkipProfile: Codable, Equatable, Sendable {
    var introEndSeconds: Double?
    var creditsDurationSeconds: Double?
}

nonisolated enum EpisodeSkipAdvisor {
    struct IntroWindow: Equatable, Sendable {
        let startSeconds: Double
        let endSeconds: Double
        let label: String
    }

    private static let introKeywords = ["intro", "opening", "title sequence", "theme"]
    private static let recapKeywords = ["recap", "previously"]
    private static let creditsKeywords = ["credit", "outro", "ending", "preview", "next episode"]

    static func introWindow(
        chapters: [MediaChapter],
        profile: SeriesSkipProfile?,
        isSeries: Bool = false,
        defaultSeriesIntroSeconds: Double = 240
    ) -> IntroWindow? {
        for chapter in chapters where chapter.startSeconds < 420 && chapter.endSeconds > chapter.startSeconds + 5 {
            let lower = chapter.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if recapKeywords.contains(where: { lower.contains($0) }) {
                return IntroWindow(startSeconds: chapter.startSeconds, endSeconds: chapter.endSeconds, label: "Skip Recap")
            }
            if lower == "op" || introKeywords.contains(where: { lower.contains($0) }) {
                return IntroWindow(startSeconds: chapter.startSeconds, endSeconds: chapter.endSeconds, label: "Skip Credits")
            }
        }
        if let learnedEnd = profile?.introEndSeconds, learnedEnd >= 20 {
            return IntroWindow(startSeconds: 0, endSeconds: learnedEnd, label: "Skip Credits")
        }
        if isSeries, defaultSeriesIntroSeconds >= 20 {
            return IntroWindow(startSeconds: 0, endSeconds: defaultSeriesIntroSeconds, label: "Skip Credits")
        }
        return nil
    }

    static func creditsStartSeconds(
        chapters: [MediaChapter],
        durationSeconds: Double,
        profile: SeriesSkipProfile?
    ) -> Double? {
        guard durationSeconds > 0 else { return nil }
        let minCreditsStart = durationSeconds * 0.65
        if let chapter = chapters.last(where: { chapter in
            guard chapter.startSeconds >= minCreditsStart else { return false }
            let lower = chapter.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "ed" || creditsKeywords.contains(where: { lower.contains($0) })
        }) {
            return chapter.startSeconds
        }
        if let learnedCredits = profile?.creditsDurationSeconds,
           learnedCredits >= 15,
           durationSeconds > learnedCredits + 60 {
            return durationSeconds - learnedCredits
        }
        return nil
    }

    static func learnedIntroEnd(fromSeekTarget targetSeconds: Double, startedAt initialSeconds: Double) -> Double? {
        guard initialSeconds < 15, targetSeconds >= 20, targetSeconds <= 360 else { return nil }
        return targetSeconds
    }

    static func learnedCreditsDuration(positionSeconds: Double, durationSeconds: Double) -> Double? {
        guard durationSeconds >= 180, positionSeconds > 0 else { return nil }
        let remaining = durationSeconds - positionSeconds
        guard remaining >= 15, remaining <= 300 else { return nil }
        return remaining
    }
}

nonisolated enum UpNextTrigger {
    static let leadTimeSeconds: Double = 240
    static let autoAdvanceLeadSeconds: Double = 15
    static let minimumDurationSeconds: Double = 300

    static func shouldPrompt(
        positionSeconds: Double,
        durationSeconds: Double,
        isEnded: Bool,
        isDismissed: Bool,
        hasNext: Bool,
        creditsStartSeconds: Double? = nil,
        leadTimeSeconds: Double = UpNextTrigger.leadTimeSeconds
    ) -> Bool {
        guard hasNext, !isDismissed else { return false }
        if isEnded { return true }
        guard durationSeconds >= minimumDurationSeconds, positionSeconds > 0 else { return false }
        if let creditsStartSeconds, positionSeconds >= creditsStartSeconds {
            return true
        }
        guard leadTimeSeconds > 0 else { return false }
        return (durationSeconds - positionSeconds) <= leadTimeSeconds
    }

    static func shouldAutoAdvance(
        positionSeconds: Double,
        durationSeconds: Double,
        isEnded: Bool
    ) -> Bool {
        if isEnded { return true }
        guard durationSeconds >= minimumDurationSeconds, positionSeconds > 0 else { return false }
        return (durationSeconds - positionSeconds) <= autoAdvanceLeadSeconds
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
    var livePreviewEnabled: Bool = true
    var livePreviewMuted: Bool = false
    var liveCachingMs: Int = 1500
    var hudAutoHideSeconds: Int = 6
    var defaultPlaybackSpeed: Double = 1.0
    var hardwareDecoding: Bool = true
    var audioDelayMs: Int = 0
    var sleepTimerMinutes: Int = 0
    var openingCreditsSeconds: Int = 240
    var endCreditsLeadSeconds: Int = 240
    var autoPlayNextEpisode: Bool = true
    var skipCardDismissSeconds: Int = 30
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
        case preferredSubtitleLanguage, subtitleSize, livePreviewEnabled, livePreviewMuted, liveCachingMs
        case hudAutoHideSeconds, defaultPlaybackSpeed, hardwareDecoding, audioDelayMs, sleepTimerMinutes
        case openingCreditsSeconds, endCreditsLeadSeconds, autoPlayNextEpisode
        case skipCardDismissSeconds, showMovieDetailsScreen, parentalPIN, maxMovieRating
        case topShelfStyle, topShelfContent, libraryRefreshHours, lowDataMode, downloadOverCellular
        case subtitleColor, subtitleBackgroundOpacity, rememberTrackLanguages
        case deinterlaceMode, audioNormalization, audioBoostPercent, showStreamStats, showProfilePickerOnLaunch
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
        livePreviewEnabled = (try? c.decode(Bool.self, forKey: .livePreviewEnabled)) ?? true
        livePreviewMuted = (try? c.decode(Bool.self, forKey: .livePreviewMuted)) ?? false
        liveCachingMs = (try? c.decode(Int.self, forKey: .liveCachingMs)) ?? 1500
        hudAutoHideSeconds = (try? c.decode(Int.self, forKey: .hudAutoHideSeconds)) ?? 6
        defaultPlaybackSpeed = (try? c.decode(Double.self, forKey: .defaultPlaybackSpeed)) ?? 1.0
        hardwareDecoding = (try? c.decode(Bool.self, forKey: .hardwareDecoding)) ?? true
        audioDelayMs = (try? c.decode(Int.self, forKey: .audioDelayMs)) ?? 0
        sleepTimerMinutes = (try? c.decode(Int.self, forKey: .sleepTimerMinutes)) ?? 0
        openingCreditsSeconds = (try? c.decode(Int.self, forKey: .openingCreditsSeconds)) ?? 240
        endCreditsLeadSeconds = (try? c.decode(Int.self, forKey: .endCreditsLeadSeconds)) ?? 240
        autoPlayNextEpisode = (try? c.decode(Bool.self, forKey: .autoPlayNextEpisode)) ?? true
        skipCardDismissSeconds = (try? c.decode(Int.self, forKey: .skipCardDismissSeconds)) ?? 30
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

    static func load(defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    static func save(_ settings: AppSettings, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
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

nonisolated struct SyncedHistoryPayload: Codable, Sendable {
    var updatedAt: Date
    var clearedAt: Date?
    var entries: [WatchHistoryEntry]
}

nonisolated enum UserLibrarySyncMerger {
    /// Merges local and remote watch history by entry ID (newest watchedAt wins),
    /// honoring clearedAt so "Clear History" propagates across devices without resurrecting old items.
    static func mergeHistory(
        local: [WatchHistoryEntry],
        localClearedAt: Date?,
        remote: SyncedHistoryPayload,
        limit: Int = 50
    ) -> (entries: [WatchHistoryEntry], clearedAt: Date?) {
        let effectiveClear: Date? = switch (localClearedAt, remote.clearedAt) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }

        var byID: [String: WatchHistoryEntry] = [:]
        for entry in local + remote.entries {
            if let clearDate = effectiveClear, entry.watchedAt <= clearDate {
                continue
            }
            if let existing = byID[entry.id] {
                if entry.watchedAt > existing.watchedAt {
                    byID[entry.id] = entry
                } else if entry.watchedAt == existing.watchedAt && entry.positionSeconds > existing.positionSeconds {
                    byID[entry.id] = entry
                }
            } else {
                byID[entry.id] = entry
            }
        }

        let sorted = byID.values
            .sorted { $0.watchedAt > $1.watchedAt }
            .prefix(limit)
        return (Array(sorted), effectiveClear)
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

// MARK: - Saved Multi-Provider Profiles

nonisolated struct SavedProviderProfile: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var credentials: ProviderCredentials
    var addedAt: Date

    static func profileID(for credentials: ProviderCredentials) -> String {
        let clean = credentials.normalized
        return "\(clean.server.lowercased())|\(clean.username.lowercased())"
    }

    static func defaultName(for credentials: ProviderCredentials) -> String {
        let clean = credentials.normalized
        if let host = URL(string: clean.server)?.host, !host.isEmpty {
            return host
        }
        return clean.server
    }
}

nonisolated enum SavedProvidersStore {
    private static let localKey = "ozotv.savedProviders.v1"
    private static let ubiquitousKey = "ozotv.savedProviders.icloud.v1"

    static func load(defaults: UserDefaults = .standard, includeICloud: Bool = true) -> [SavedProviderProfile] {
        var merged: [String: SavedProviderProfile] = [:]
        if let data = defaults.data(forKey: localKey),
           let local = try? JSONDecoder().decode([SavedProviderProfile].self, from: data) {
            for p in local { merged[p.id] = p }
        }
        if includeICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults) {
            let store = NSUbiquitousKeyValueStore.default
            store.synchronize()
            if let data = store.data(forKey: ubiquitousKey),
               let remote = try? JSONDecoder().decode([SavedProviderProfile].self, from: data) {
                for p in remote {
                    if let existing = merged[p.id] {
                        if p.addedAt > existing.addedAt { merged[p.id] = p }
                    } else {
                        merged[p.id] = p
                    }
                }
            }
        }
        return merged.values.sorted { $0.addedAt > $1.addedAt }
    }

    static func save(
        _ profiles: [SavedProviderProfile],
        defaults: UserDefaults = .standard,
        syncToICloud: Bool = true
    ) {
        let trimmed = Array(profiles.prefix(12))
        guard let data = try? JSONEncoder().encode(trimmed) else { return }
        defaults.set(data, forKey: localKey)
        if syncToICloud && ProviderCredentialsStore.isICloudSyncEnabled(defaults: defaults) {
            let store = NSUbiquitousKeyValueStore.default
            store.set(data, forKey: ubiquitousKey)
            store.synchronize()
        }
    }

    @discardableResult
    static func upsert(
        credentials: ProviderCredentials,
        name: String? = nil,
        defaults: UserDefaults = .standard,
        syncToICloud: Bool = true
    ) -> [SavedProviderProfile] {
        let clean = credentials.normalized
        guard clean.isComplete else { return load(defaults: defaults, includeICloud: syncToICloud) }
        var list = load(defaults: defaults, includeICloud: syncToICloud)
        let id = SavedProviderProfile.profileID(for: clean)
        let resolvedName: String
        if let explicit = name?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            resolvedName = explicit
        } else if let existing = list.first(where: { $0.id == id }), !existing.name.isEmpty {
            resolvedName = existing.name
        } else {
            resolvedName = SavedProviderProfile.defaultName(for: clean)
        }
        list.removeAll { $0.id == id }
        list.insert(SavedProviderProfile(id: id, name: resolvedName, credentials: clean, addedAt: .now), at: 0)
        save(list, defaults: defaults, syncToICloud: syncToICloud)
        return list
    }

    @discardableResult
    static func remove(
        id: String,
        defaults: UserDefaults = .standard,
        syncToICloud: Bool = true
    ) -> [SavedProviderProfile] {
        var list = load(defaults: defaults, includeICloud: syncToICloud)
        list.removeAll { $0.id == id }
        save(list, defaults: defaults, syncToICloud: syncToICloud)
        return list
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

    static let `default` = TasteProfile()

    var hasAnyPreferences: Bool {
        !contentLanguages.isEmpty || !genres.isEmpty || !excludedGenres.isEmpty || !sports.isEmpty
            || !seedCategoryKeys.isEmpty || !boostedCategoryKeys.isEmpty || !excludedCategoryKeys.isEmpty
            || !moods.isEmpty || !kidsWorlds.isEmpty || !watchedCategoryKeys.isEmpty
            || minRating > 0 || preferredEra != "all" || contentMix != "balanced" || recency != "all" || dubSubPreference != "any"
    }

    func summaryText(language: AppLanguage) -> String {
        var parts: [String] = []
        if !contentLanguages.isEmpty {
            let names = contentLanguages.prefix(3).compactMap { code in
                RecommendationEngine.languageOptions.first(where: { $0.id == code }).map { L10n.t($0.titleKey, language: language) }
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
        case hasCompletedOnboarding, dismissedOnboardingBanner, contentLanguages, genres, excludedGenres
        case contentMix, sports, recency, preferredEra, minRating, moods, dubSubPreference
        case seedCategoryKeys, seedItemIDs, boostedCategoryKeys, excludedCategoryKeys
        case lovedItemIDs, dislikedItemIDs, likedDirectors, likedActors
        case kidsAgeBand, kidsWorlds
        case dismissedItemIDs, downvotedCategoryKeys, watchedItemIDs, watchedCategoryKeys, updatedAt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasCompletedOnboarding = (try? c.decode(Bool.self, forKey: .hasCompletedOnboarding)) ?? false
        dismissedOnboardingBanner = (try? c.decode(Bool.self, forKey: .dismissedOnboardingBanner)) ?? false
        contentLanguages = (try? c.decode([String].self, forKey: .contentLanguages)) ?? []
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
        "en": ["english", " usa ", " uk ", "hollywood", "netflix", "apple tv", "hbo", "amazon", "disney", " en|", "|en", " en ", " en:", " en-", "[en]", "(en)", " eng "],
        "ar": ["arab", "arabic", "عربي", "عربى", "مصري", "خليجي", "شامي", "رمضان", "shahid", "شاهد", "osn", " ar|", "|ar", " ar ", " ar:", " ar-", "[ar]", "(ar)"],
        "tr": ["turk", "turkish", "türk", "ترك", " tr|", "|tr", " tr ", " tr:", " tr-", "[tr]", "(tr)"],
        "fr": ["french", "français", "francais", "vostfr", " fr|", "|fr", " fr ", " fr:", " fr-", "[fr]", "(fr)"],
        "es": ["spanish", "español", "espanol", "latino", " es|", "|es", " es ", " es:", " es-", "[es]", "(es)"],
        "de": ["german", "deutsch", " de|", "|de", " de ", " de:", " de-", "[de]", "(de)"],
        "ko": ["korean", "korea", "k-drama", "kdrama", "asian", "japan", "anime", "كوري", "آسيوي", " ko|", "|ko", " jp|", "|jp"],
        "hi": ["hindi", "bollywood", "indian", "india", "هندي", "بوليوود", " in|", "|in", " hi|", "|hi"]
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

    static func matchesAnyLanguage(_ lowerText: String, languages: [String]) -> Bool {
        let padded = " \(lowerText) "
        for code in languages {
            guard let tokens = languageKeywords[code] else { continue }
            if tokens.contains(where: { padded.contains($0) }) {
                return true
            }
        }
        return false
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

        // Build implicit affinity maps from watch history, favourites, already-watched picks, and onboarding seeds
        var positiveCatWeights: [String: Int] = [:]
        var favouriteCatKeys: Set<String> = []
        var negativeCatWeights: [String: Int] = profile.downvotedCategoryKeys
        let excludedLiveIDs: Set<String> = Set(profile.dismissedItemIDs)
            .union(profile.watchedItemIDs)
            .union(profile.dislikedItemIDs)
        var excludedVODIDs: Set<String> = excludedLiveIDs
            .union(profile.lovedItemIDs)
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
            // Also infer language & genre affinity from watched categories
            for section in [LibrarySection.movies, .series] {
                let prefix = "\(section.id)-"
                if key.hasPrefix(prefix) {
                    let catID = String(key.dropFirst(prefix.count))
                    if let catLower = catLowerNames[section]?[catID] {
                        for code in allKnownLangs where matchesAnyLanguage(catLower, languages: [code]) {
                            inferredFavLanguages.insert(code)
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
            let favCatLower = fav.item.categoryID.flatMap { catLowerNames[fav.section]?[$0] } ?? ""
            let favCombined = "\(favCatLower) \(fav.item.name.lowercased())"
            for code in allKnownLangs where matchesAnyLanguage(favCombined, languages: [code]) {
                inferredFavLanguages.insert(code)
            }
            if fav.section == .movies || fav.section == .series {
                // Exclude already-favourited VOD titles so recommendations always surface fresh discoveries
                excludedVODIDs.insert(fav.id)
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
            guard let catID = entry.item.categoryID else { continue }
            let key = "\(entry.section.id)-\(catID)"
            let prog = entry.progress ?? 0
            if entry.isCompleted || prog >= 0.65 || entry.positionSeconds >= 1200 {
                positiveCatWeights[key, default: 0] += 20
            } else if prog > 0 && prog < 0.10 && now.timeIntervalSince(entry.watchedAt) > 86_400 {
                // Started and abandoned early -> mild negative weight
                negativeCatWeights[key, default: 0] += 1
            }
        }
        for saved in watchLater where saved.section == .movies || saved.section == .series {
            // Already queued in Watch Later -> exclude duplicate from Picked for You, but boost similar titles
            excludedVODIDs.insert(saved.id)
            let savedCatLower = saved.item.categoryID.flatMap { catLowerNames[saved.section]?[$0] } ?? ""
            let savedCombined = "\(savedCatLower) \(saved.item.name.lowercased())"
            for code in allKnownLangs where matchesAnyLanguage(savedCombined, languages: [code]) {
                inferredFavLanguages.insert(code)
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

        let effectiveLanguages = Array(Set(profile.contentLanguages).union(inferredFavLanguages))
        let inferredOnlyFavLangs = Array(inferredFavLanguages.subtracting(profile.contentLanguages))
        let inferredOnlyFavGenres = Array(inferredFavGenres.subtracting(profile.genres))
        let effectiveSports = Array(Set(profile.sports).union(inferredFavSports))

        let currentYear = Calendar(identifier: .gregorian).component(.year, from: now)
        let daySeed = max(0, Int(now.timeIntervalSince1970 / 86_400))

        struct CategoryFeatures {
            let isAllowed: Bool
            let matchesLang: Bool
            let matchesFavLang: Bool
            let hasOtherLang: Bool
            let matchedGenreID: String?
            let matchedFavGenreID: String?
            let isDubbed: Bool
            let isSubtitled: Bool
            let name: String
        }

        let unselectedLangs = allKnownLangs.filter { !effectiveLanguages.contains($0) }

        func precomputeCategories(for section: LibrarySection) -> [String: CategoryFeatures] {
            var map: [String: CategoryFeatures] = [:]
            for (catID, lower) in catLowerNames[section] ?? [:] {
                let isHidden = HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: catID)
                let allowed = !isHidden && !isAdultCategory(lower) && (!restrictToFamilySafe || isKidsCategory(lower))
                let matchesLang = !profile.contentLanguages.isEmpty && matchesAnyLanguage(lower, languages: profile.contentLanguages)
                let matchesFavLang = !inferredOnlyFavLangs.isEmpty && matchesAnyLanguage(lower, languages: inferredOnlyFavLangs)
                let hasOtherLang = !effectiveLanguages.isEmpty && !matchesLang && !matchesFavLang && matchesAnyLanguage(lower, languages: unselectedLangs)
                let genreID = profile.genres.isEmpty ? nil : matchedGenre(in: lower, preferredGenres: profile.genres)
                let favGenreID = inferredOnlyFavGenres.isEmpty ? nil : matchedGenre(in: lower, preferredGenres: inferredOnlyFavGenres)
                let isDubbed = dubbedTerms.contains { lower.contains($0) }
                let isSubtitled = subtitledTerms.contains { lower.contains($0) }
                map[catID] = CategoryFeatures(
                    isAllowed: allowed,
                    matchesLang: matchesLang,
                    matchesFavLang: matchesFavLang,
                    hasOtherLang: hasOtherLang,
                    matchedGenreID: genreID,
                    matchedFavGenreID: favGenreID,
                    isDubbed: isDubbed,
                    isSubtitled: isSubtitled,
                    name: catNames[section]?[catID] ?? ""
                )
            }
            return map
        }

        func scoreSection(_ section: LibrarySection) -> [RecommendationItem] {
            let items = libraryItems[section] ?? []
            guard !items.isEmpty else { return [] }
            let catMap = precomputeCategories(for: section)
            var scored: [RecommendationItem] = []
            scored.reserveCapacity(min(items.count, 512))

            for item in items {
                let entryID = "\(section.id)-\(item.id)"
                if excludedVODIDs.contains(entryID) { continue }
                let catKey = item.categoryID.map { "\(section.id)-\($0)" }
                if let catKey, excludedCatKeySet.contains(catKey) { continue }
                let catFeat = item.categoryID.flatMap { catMap[$0] }
                if let catFeat, !catFeat.isAllowed { continue }
                if catFeat == nil, let catID = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: catID) {
                    continue
                }

                let lowerTitle = item.name.lowercased()
                if isAdultCategory(lowerTitle) { continue }
                let combinedLower = "\(catFeat?.name.lowercased() ?? "") \(lowerTitle)"

                // Hard-No Genres (user explicitly blocked these genres)
                if !profile.excludedGenres.isEmpty,
                   matchedGenre(in: combinedLower, preferredGenres: profile.excludedGenres) != nil {
                    continue
                }

                // Minimum IMDb quality bar (filter out low-rated IPTV filler when user set a floor)
                if profile.minRating > 0, let rating = item.rating, rating > 0, rating < profile.minRating {
                    continue
                }

                var score = 0
                var reason = ""

                // 1. Language signal (explicit preferences + inferred from favourites)
                var hasPositiveTasteMatch = false
                if !effectiveLanguages.isEmpty {
                    let titleMatchesLang = !profile.contentLanguages.isEmpty && matchesAnyLanguage(lowerTitle, languages: profile.contentLanguages)
                    let titleMatchesFavLang = !inferredOnlyFavLangs.isEmpty && matchesAnyLanguage(lowerTitle, languages: inferredOnlyFavLangs)
                    if (catFeat?.matchesLang == true) || titleMatchesLang {
                        score += 34
                        hasPositiveTasteMatch = true
                    } else if (catFeat?.matchesFavLang == true) || titleMatchesFavLang {
                        score += 22
                        hasPositiveTasteMatch = true
                    } else if catFeat?.hasOtherLang == true {
                        // Never surface explicitly different-language categories when user selected specific languages
                        continue
                    }
                }

                // 2. Genre signal (explicit preferences + inferred from favourites)
                if !profile.genres.isEmpty {
                    let matchedG = catFeat?.matchedGenreID ?? matchedGenre(in: lowerTitle, preferredGenres: profile.genres)
                    if let matchedG {
                        score += 28
                        hasPositiveTasteMatch = true
                        reason = displayTitleKey(forGenre: matchedG)
                    }
                }
                if !inferredOnlyFavGenres.isEmpty {
                    let matchedFG = catFeat?.matchedFavGenreID ?? matchedGenre(in: lowerTitle, preferredGenres: inferredOnlyFavGenres)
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
                        if let tokens = moodKeywords[moodID], tokens.contains(where: { combinedLower.contains($0) }) {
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
                        if let tokens = kidsWorldKeywords[worldID], tokens.contains(where: { combinedLower.contains($0) }) {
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
                if let catKey {
                    if let pos = positiveCatWeights[catKey], pos > 0 {
                        score += min(pos, 42)
                        hasPositiveTasteMatch = true
                        if reason.isEmpty {
                            if boostedCatKeySet.contains(catKey), let cname = catFeat?.name, !cname.isEmpty {
                                reason = cname
                            } else if favouriteCatKeys.contains(catKey) {
                                reason = "Similar to Favourites"
                            } else if let cname = catFeat?.name, !cname.isEmpty {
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
                   let cachedInfo = mediaInfoCache[entryID] {
                    if let dir = cachedInfo.director?.lowercased(),
                       let matchedDir = profile.likedDirectors.first(where: { !$0.isEmpty && dir.contains($0.lowercased()) }) {
                        score += 22
                        hasPositiveTasteMatch = true
                        reason = "Directed by \(matchedDir)"
                    } else if let cast = cachedInfo.cast?.lowercased(),
                              let matchedActor = profile.likedActors.first(where: { !$0.isEmpty && cast.contains($0.lowercased()) }) {
                        score += 18
                        hasPositiveTasteMatch = true
                        reason = "Featuring \(matchedActor)"
                    }
                }

                // When user has explicit positive preferences, skip unrelated filler titles
                let hasPositivePreference = !profile.contentLanguages.isEmpty || !profile.genres.isEmpty
                    || !profile.moods.isEmpty || !profile.kidsWorlds.isEmpty
                    || !profile.seedCategoryKeys.isEmpty || !profile.boostedCategoryKeys.isEmpty
                if hasPositivePreference && !hasPositiveTasteMatch {
                    continue
                }

                // 4. Dub / Sub preference
                if profile.dubSubPreference != "any" {
                    let itemDub = (catFeat?.isDubbed == true) || dubbedTerms.contains { lowerTitle.contains($0) }
                    let itemSub = (catFeat?.isSubtitled == true) || subtitledTerms.contains { lowerTitle.contains($0) }
                    if profile.dubSubPreference == "dubbed" {
                        if itemDub { score += 10 } else if itemSub { score -= 8 }
                    } else if profile.dubSubPreference == "subtitled" {
                        if itemSub { score += 10 } else if itemDub { score -= 8 }
                    }
                }

                // 5. Rating quality
                if let rating = item.rating, rating > 0 {
                    if rating >= 8.0 {
                        score += 20
                    } else if rating >= 7.0 {
                        score += 14
                    } else if rating >= 6.0 {
                        score += 5
                    } else if rating < 5.0 {
                        score -= 10
                    }
                } else if profile.minRating >= 7.5 {
                    score -= 6
                }

                // 6. Era & Recency (release year + addedTimestamp)
                let year = TopShelfEntry.inferReleaseYear(from: item.name)
                let isRecentYear = year.map { $0 >= currentYear - 2 } ?? false
                let isRecentAdded = item.addedTimestamp.map { now.timeIntervalSince1970 - Double($0) < 90 * 86_400 } ?? false
                switch profile.preferredEra {
                case "recent":
                    if let year {
                        if year >= 2021 { score += 16 } else if year < 2015 { score -= 10 }
                    } else if isRecentAdded {
                        score += 10
                    }
                case "modern":
                    if let year {
                        if year >= 2010 { score += 12 } else if year < 2000 { score -= 8 }
                    }
                case "classics":
                    if let year {
                        if year <= 2005 { score += 16 } else if year >= currentYear - 2 { score -= 4 }
                    }
                default:
                    if profile.recency == "new" {
                        if isRecentYear { score += 16 }
                        else if isRecentAdded { score += 10 }
                        else if let year, year < currentYear - 8 { score -= 8 }
                    } else if isRecentYear || isRecentAdded {
                        score += 6
                    }
                }

                // 7. Artwork + daily deterministic jitter
                if item.artwork?.scheme?.lowercased() == "https" {
                    score += 10
                } else if item.artwork != nil {
                    score += 4
                }
                score += stableHash(entryID, seed: daySeed) % 7

                if reason.isEmpty {
                    if let rating = item.rating, rating >= 7.5 {
                        reason = "Top Rated"
                    } else if isRecentYear {
                        reason = "New Release"
                    } else {
                        reason = "For You"
                    }
                }

                scored.append(RecommendationItem(section: section, item: item, reason: reason, score: score))
            }

            return scored.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                let lr = lhs.item.rating ?? 0
                let rr = rhs.item.rating ?? 0
                if abs(lr - rr) >= 0.2 { return lr > rr }
                return (lhs.item.addedTimestamp ?? 0) > (rhs.item.addedTimestamp ?? 0)
            }
        }

        let rankedMovies = scoreSection(.movies)
        let rankedSeries = scoreSection(.series)

        // Blend Movies + Series according to contentMix with max 2 per category diversity cap
        let (targetMovies, targetSeries): (Int, Int) = switch profile.contentMix {
        case "movies":
            (Int(round(Double(pickedLimit) * 0.75)), pickedLimit - Int(round(Double(pickedLimit) * 0.75)))
        case "series":
            (pickedLimit - Int(round(Double(pickedLimit) * 0.75)), Int(round(Double(pickedLimit) * 0.75)))
        default:
            (pickedLimit / 2, pickedLimit - (pickedLimit / 2))
        }

        var catCounts: [String: Int] = [:]
        var seenNormTitles: Set<String> = []
        var pickedMovies: [RecommendationItem] = []
        var pickedSeries: [RecommendationItem] = []

        func takeDiverse(from list: [RecommendationItem], limit: Int, into dest: inout [RecommendationItem]) {
            for rec in list where dest.count < limit {
                let normTitle = TopShelfEntry.cleanDisplayTitle(rec.item.name).lowercased()
                guard seenNormTitles.insert(normTitle).inserted else { continue }
                let catKey = "\(rec.section.id)-\(rec.item.categoryID ?? "none")"
                if catCounts[catKey, default: 0] >= 2 { continue }
                catCounts[catKey, default: 0] += 1
                dest.append(rec)
            }
        }

        takeDiverse(from: rankedMovies, limit: targetMovies, into: &pickedMovies)
        takeDiverse(from: rankedSeries, limit: targetSeries, into: &pickedSeries)
        // Top up from the other section if one section had fewer matches
        if pickedMovies.count + pickedSeries.count < pickedLimit {
            let remaining = pickedLimit - (pickedMovies.count + pickedSeries.count)
            if pickedMovies.count < targetMovies {
                takeDiverse(from: rankedSeries, limit: pickedSeries.count + remaining, into: &pickedSeries)
            } else {
                takeDiverse(from: rankedMovies, limit: pickedMovies.count + remaining, into: &pickedMovies)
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
            let anchorCatID = anchor.item.categoryID
            let anchorCatLower = anchorCatID.flatMap { catLowerNames[anchor.section]?[$0] } ?? ""
            let anchorGenre = matchedGenre(in: "\(anchorCatLower) \(anchor.item.name.lowercased())", preferredGenres: allKnownGenres)

            var seenBecauseTitles: Set<String> = [TopShelfEntry.cleanDisplayTitle(anchor.item.name).lowercased()]
            let sameCat = pool.filter { rec in
                rec.item.categoryID != nil && rec.item.categoryID == anchorCatID && !pickedIDs.contains(rec.id)
            }
            for rec in sameCat where becauseItems.count < becauseLimit {
                let norm = TopShelfEntry.cleanDisplayTitle(rec.item.name).lowercased()
                guard seenBecauseTitles.insert(norm).inserted else { continue }
                becauseItems.append(rec)
            }
            if becauseItems.count < becauseLimit, let anchorGenre {
                let sameGenre = pool.filter { rec in
                    guard !pickedIDs.contains(rec.id) else { return false }
                    let rCatLower = rec.item.categoryID.flatMap { catLowerNames[anchor.section]?[$0] } ?? ""
                    return matchedGenre(in: "\(rCatLower) \(rec.item.name.lowercased())", preferredGenres: [anchorGenre]) != nil
                }
                for rec in sameGenre where becauseItems.count < becauseLimit {
                    let norm = TopShelfEntry.cleanDisplayTitle(rec.item.name).lowercased()
                    guard seenBecauseTitles.insert(norm).inserted else { continue }
                    becauseItems.append(rec)
                }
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

    /// Returns a diverse grid of high-rated Movies & Series from the user's own catalog for Step 3 ("Pick 3+ titles you like").
    static func onboardingSeedCandidates(
        for draftProfile: TasteProfile,
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        limit: Int = 18
    ) -> [RecommendationItem] {
        // Keep previously calibrated titles visible when editing an existing profile's taste
        var cleanDraft = draftProfile
        cleanDraft.seedCategoryKeys = []
        cleanDraft.dismissedItemIDs = []
        cleanDraft.lovedItemIDs = []
        cleanDraft.dislikedItemIDs = []

        var picks = curate(
            profile: cleanDraft,
            watchHistory: [],
            favourites: [],
            libraryItems: libraryItems,
            categories: categories,
            hiddenCategoryKeys: hiddenCategoryKeys,
            pickedLimit: limit,
            becauseLimit: 0,
            sportsLimit: 0
        ).pickedForYou

        // Relax strict rating floor / narrow genres if provider catalog lacks ratings so Step 5 is never empty
        if picks.count < min(6, limit) && cleanDraft.minRating > 0 {
            cleanDraft.minRating = 0
            picks = curate(
                profile: cleanDraft,
                watchHistory: [],
                favourites: [],
                libraryItems: libraryItems,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                pickedLimit: limit,
                becauseLimit: 0,
                sportsLimit: 0
            ).pickedForYou
        }
        if picks.count < min(6, limit) {
            cleanDraft.genres = []
            cleanDraft.moods = []
            picks = curate(
                profile: cleanDraft,
                watchHistory: [],
                favourites: [],
                libraryItems: libraryItems,
                categories: categories,
                hiddenCategoryKeys: hiddenCategoryKeys,
                pickedLimit: limit,
                becauseLimit: 0,
                sportsLimit: 0
            ).pickedForYou
        }
        return picks
    }
}
