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
        addedTimestamp: Int? = nil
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
    }

    enum CodingKeys: String, CodingKey {
        case name, title, streamID = "stream_id", artwork = "stream_icon"
        case id, seriesID = "series_id", cover, categoryID = "category_id"
        case containerExtension = "container_extension", directSource = "direct_source"
        case episodeNumber = "episode_num", info
        case backdropPath = "backdrop_path", rating, rating5 = "rating_5based"
        case added, lastModified = "last_modified"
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
        let image = [
            try? values.decodeIfPresent(String.self, forKey: .artwork),
            try? values.decodeIfPresent(String.self, forKey: .cover),
            episodeInfo?.movieImage,
            episodeInfo?.coverBig
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }
        artwork = image.flatMap(URL.init(string:))
        backdrop = values.firstBackdropURL(forKey: .backdropPath)
        if let r = values.doubleValue(forKey: .rating), r > 0 {
            rating = r
        } else if let r5 = values.doubleValue(forKey: .rating5), r5 > 0 {
            rating = r5 * 2.0
        } else {
            rating = nil
        }
        addedTimestamp = values.intValue(forKey: .added) ?? values.intValue(forKey: .lastModified)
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
    }

    func episodeTitle(fallbackNumber: Int? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != "Untitled" { return trimmed }
        if let number = episodeNumber ?? fallbackNumber { return "Episode \(number)" }
        return "Episode"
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
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                continue
            }
            return url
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
        episodeRunTime: String? = nil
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
    }

    enum CodingKeys: String, CodingKey {
        case name, plot, cover, cast, director, genre, rating
        case backdropPath = "backdrop_path"
        case releaseDate = "releaseDate"
        case releaseDateLower = "releasedate"
        case episodeRunTime = "episode_run_time"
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

    static func fromSeriesMetadata(_ meta: SeriesMetadata?, fallbackTitle: String, fallbackArtwork: URL?) -> MediaInfoDetails {
        let rawYear = meta?.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let year = rawYear.flatMap { $0.count >= 4 ? String($0.prefix(4)) : ($0.isEmpty ? nil : $0) }
        let runtime = meta?.episodeRunTime.flatMap { $0.isEmpty ? nil : "\($0) min" }
        return MediaInfoDetails(
            title: MediaInfoParser.nonEmpty(meta?.name) ?? fallbackTitle,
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
            imdbID: nil,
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
            case releaseDate = "releasedate"
            case releaseDateCamel = "releaseDate"
            case coverBig = "cover_big"
            case movieImage = "movie_image"
            case backdropPath = "backdrop_path"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try? c.decode(String.self, forKey: .name)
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
        let title: String?
        let extract: String?
        let description: String?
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

    static func cleanRating(_ value: String?) -> String? {
        guard let raw = nonEmpty(value), raw != "0", raw != "0.0", raw != "N/A" else { return nil }
        return raw
    }

    static func cleanTitleForLookup(_ rawTitle: String) -> String {
        var cleaned = rawTitle
        let patterns = [
            #"^\s*(?:[A-Z]{2,4}\s*[-|:]\s*|\|[A-Z0-9\s-]{1,10}\|\s*)"#,
            #"\bS\d{1,2}\s*E\d{1,3}\b.*$"#,
            #"[\(\[\{]\s*(?:19|20)\d{2}\s*[\)\]\}]"#,
            #"\b(?:4K|UHD|FHD|HD|1080p|720p|2160p|HDR10?|HEVC|x264|x265|WEB-DL|BluRay|WEBRip|MULTI|AR|EN|SUB)\b"#
        ]
        for pattern in patterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        cleaned = cleaned
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? rawTitle.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    static func decodeVODInfo(from data: Data, fallbackTitle: String, fallbackArtwork: URL?) -> MediaInfoDetails? {
        guard let envelope = try? JSONDecoder().decode(VODInfoEnvelope.self, from: data),
              let info = envelope.info else {
            return nil
        }
        let rawYear = nonEmpty(info.releaseDate)
        let year = rawYear.map { $0.count >= 4 ? String($0.prefix(4)) : $0 }
        let artworkURL = [info.coverBig, info.movieImage]
            .compactMap(nonEmpty)
            .compactMap(URL.init(string:))
            .first ?? fallbackArtwork
        return MediaInfoDetails(
            title: nonEmpty(info.name) ?? fallbackTitle,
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
            imdbID: nil,
            parentsGuide: nil,
            sources: ["Provider"]
        )
    }

    static func decodeIMDbSuggestion(from data: Data, fallbackTitle: String) -> MediaInfoDetails? {
        guard let response = try? JSONDecoder().decode(IMDbResponse.self, from: data),
              let entries = response.d else {
            return nil
        }
        guard let best = entries.first(where: { ($0.id ?? "").hasPrefix("tt") }) ?? entries.first,
              let title = nonEmpty(best.l) else {
            return nil
        }
        return MediaInfoDetails(
            title: title,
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
            artwork: nil,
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
        return MediaInfoDetails(
            title: nonEmpty(primary.title) ?? fallback.title,
            plot: nonEmpty(primary.plot) ?? fallback.plot,
            cast: nonEmpty(primary.cast) ?? fallback.cast,
            director: nonEmpty(primary.director) ?? fallback.director,
            genre: nonEmpty(primary.genre) ?? fallback.genre,
            releaseYear: nonEmpty(primary.releaseYear) ?? fallback.releaseYear,
            rating: cleanRating(primary.rating) ?? cleanRating(fallback.rating),
            imdbVotes: primary.imdbVotes ?? fallback.imdbVotes,
            rottenTomatoesScore: primary.rottenTomatoesScore ?? fallback.rottenTomatoesScore,
            duration: nonEmpty(primary.duration) ?? fallback.duration,
            artwork: primary.artwork ?? fallback.artwork,
            backdropURL: primary.backdropURL ?? fallback.backdropURL,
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
        items: [LibrarySection: [StreamItem]]
    ) -> [LibrarySearchResult] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let sections: [LibrarySection] = switch self {
        case .library: LibrarySection.allCases
        case .section(let section): [section]
        }

        return sections.flatMap { section in
            (items[section] ?? [])
                .filter { $0.name.localizedStandardContains(query) }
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

nonisolated struct TopShelfPlayPayload: Codable, Hashable, Sendable {
    enum Action: String, Codable, Hashable, Sendable {
        case play
        case openSeries
        case openMovie
    }

    let action: Action
    let section: LibrarySection
    let item: StreamItem
    var episode: StreamItem?
    var seasonNumber: String?
    var resumeSeconds: Double = 0

    func makeURL() -> URL? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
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
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var encoded = components.queryItems?.first(where: { $0.name == "payload" })?.value,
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
    var group: String? = nil // "continue", "favourites", "featured"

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
        if let backdrop = info.backdropURL {
            backdropURL = backdrop
        }
        if artworkURL == nil, let art = info.artwork {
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

nonisolated enum TopShelfCurator {
    static func curate(
        lastPlayed: TopShelfEntry?,
        continueWatching: [WatchHistoryEntry],
        favourites: [FavouriteEntry],
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        playbackURLProvider: (StreamItem, LibrarySection) -> URL?,
        maxItems: Int = 8,
        language: AppLanguage = .english,
        topShelfContent: String = "featured",
        restrictToFamilySafe: Bool = false,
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
        let yourListLabel = L10n.t("YOUR LIST", language: language)
        let featuredMovieLabel = L10n.t("FEATURED MOVIE", language: language)
        let featuredSeriesLabel = L10n.t("FEATURED SERIES", language: language)
        let liveNowLabel = L10n.t("LIVE NOW", language: language)

        // Taste affinity: categories the user already watches or favourites
        var preferredCategoryKeys: Set<String> = []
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

        if var last = lastPlayed {
            seenIDs.insert(last.id)
            _ = reserveTitle(last.title)
            last.group = "continue"
            if let (sec, item) = lookupItem(entryID: last.id) {
                if let catID = item.categoryID {
                    preferredCategoryKeys.insert("\(sec.id)-\(catID)")
                }
                if last.artworkURL == nil { last.artworkURL = item.artwork }
                if last.backdropURL == nil { last.backdropURL = item.backdrop }
                if last.categoryName == nil { last.categoryName = categoryName(for: item, in: sec) }
                if last.ratingText == nil { last.ratingText = TopShelfEntry.formatRating(item.rating) }
                if last.isLive == nil { last.isLive = (sec == .live) }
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
            }
            entries.append(last)
        }

        let personalOnly = topShelfContent == "personal"
        let continueLimit = personalOnly ? min(5, maxItems) : min(3, maxItems)

        // 1. Continue Watching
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

        // 2. Favourites
        let favouriteLimit = personalOnly ? maxItems : 2
        var addedFavourites = 0
        for fav in favourites where entries.count < maxItems && addedFavourites < favouriteLimit {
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
                    contextTitle: fav.section == .live ? "\(yourListLabel) · \(liveNowLabel)" : "\(yourListLabel) · \(sectionLabel)",
                    summary: fav.section == .live ? L10n.t("Live TV", language: language) : (catName ?? L10n.t(fav.section.rawValue, language: language)),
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
                    statusText: fav.section == .live ? liveNowLabel : nil,
                    qualityTags: tags.isEmpty ? nil : tags,
                    isLive: fav.section == .live,
                    group: "favourites"
                )
            )
            targets.append(TopShelfEnrichmentTarget(entryID: fav.id, section: fav.section, item: fav.item))
            addedFavourites += 1
        }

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
                let catName = categoryName(for: item, in: section)
                guard isFamilySafeCategory(catName) else { return false }
                if restrictToFamilySafe && !isKidsOrFamilyCategory(catName) { return false }
                return isHTTPS(item.backdrop) || isHTTPS(item.artwork)
            }

            let sorted = candidates.sorted { lhs, rhs in
                let lhsCatKey = lhs.categoryID.map { "\(section.id)-\($0)" }
                let rhsCatKey = rhs.categoryID.map { "\(section.id)-\($0)" }
                let lhsCatName = categoryName(for: lhs, in: section)
                let rhsCatName = categoryName(for: rhs, in: section)

                let lhsScore =
                    (lhsCatKey.map { preferredCategoryKeys.contains($0) ? 6 : 0 } ?? 0) +
                    ((lhs.rating ?? 0) >= 6.5 ? 4 : 0) +
                    (isHTTPS(lhs.backdrop) ? 3 : 0) +
                    (matchesLanguage(lhs, catName: lhsCatName) ? 2 : 0)
                let rhsScore =
                    (rhsCatKey.map { preferredCategoryKeys.contains($0) ? 6 : 0 } ?? 0) +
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

        func makeFeaturedEntry(for candidate: StreamItem, in section: LibrarySection) -> TopShelfEntry? {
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
            return TopShelfEntry(
                id: entryID,
                title: TopShelfEntry.cleanDisplayTitle(candidate.name),
                contextTitle: section == .movies ? featuredMovieLabel : featuredSeriesLabel,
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
                group: "featured"
            )
        }

        var movieQueue = rankedFeatured(in: .movies)[...]
        var seriesQueue = rankedFeatured(in: .series)[...]
        var pickMovieNext = true

        while entries.count < maxItems && (!movieQueue.isEmpty || !seriesQueue.isEmpty) {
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
        }

        // Up to 4 backup movie candidates so background enrichment can promote movies that have true 16:9 HTTPS backdrops
        var backupMovies: [(entry: TopShelfEntry, item: StreamItem)] = []
        while backupMovies.count < 4, let m = movieQueue.popFirst() {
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
}

nonisolated enum SharedTopShelfStore {
    private static let service = "com.sakromera.ozotv.topshelf"
    private static let account = "snapshot.v1"

    static func save(_ snapshot: TopShelfSnapshot) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        if write(snapshot, query: query) == errSecSuccess {
            return
        }
        if snapshot.items.contains(where: { $0.snapshotJPEG != nil }) {
            var slim = snapshot
            slim.items = slim.items.map { item in
                var copy = item
                copy.snapshotJPEG = nil
                return copy
            }
            _ = write(slim, query: query)
        }
    }

    private static func write(_ snapshot: TopShelfSnapshot, query: [CFString: Any]) -> OSStatus {
        guard let data = try? JSONEncoder().encode(snapshot) else { return errSecParam }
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
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(TopShelfSnapshot.self, from: data)
    }
}

nonisolated struct ProviderCredentials: Codable, Equatable, Hashable, Sendable {
    var server: String
    var username: String
    var password: String

    static let empty = ProviderCredentials(server: "", username: "", password: "")

    var normalized: ProviderCredentials {
        ProviderCredentials(
            server: server.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
    }

    var isComplete: Bool {
        let clean = normalized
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

nonisolated struct EPGProgram: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String
    let start: Date
    let end: Date

    func progress(at now: Date = .now) -> Double? {
        let duration = end.timeIntervalSince(start)
        guard duration > 0, now >= start, now < end else { return nil }
        return min(max(now.timeIntervalSince(start) / duration, 0), 1)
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
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        return listings.compactMap { raw in
            let title = decodeMaybeBase64(raw.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }

            let startDate: Date? = raw.startTimestamp.map(Date.init(timeIntervalSince1970:))
                ?? raw.start.flatMap(formatter.date(from:))
            let endDate: Date? = raw.stopTimestamp.map(Date.init(timeIntervalSince1970:))
                ?? raw.end.flatMap(formatter.date(from:))
            guard let start = startDate, let end = endDate, end > start else { return nil }

            let description = decodeMaybeBase64(raw.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let programID = raw.id ?? "\(Int(start.timeIntervalSince1970))-\(title)"
            return EPGProgram(id: programID, title: title, description: description, start: start, end: end)
        }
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
                return idx
            }.value
            return built
        } catch {
            return [:]
        }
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

    enum CodingKeys: String, CodingKey {
        case appLanguage, accentTheme, startScreen, defaultSortAlphabetically, showContinueWatchingOnHome
        case skipStepSeconds, defaultAspectRatio, preferredAudioLanguage
        case preferredSubtitleLanguage, subtitleSize, livePreviewEnabled, livePreviewMuted, liveCachingMs
        case hudAutoHideSeconds, defaultPlaybackSpeed, hardwareDecoding, audioDelayMs, sleepTimerMinutes
        case openingCreditsSeconds, endCreditsLeadSeconds, autoPlayNextEpisode
        case skipCardDismissSeconds, showMovieDetailsScreen, parentalPIN, maxMovieRating
        case topShelfStyle, topShelfContent, libraryRefreshHours, lowDataMode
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
    static func matchingIndex(in trackNames: [String], languageCode: String) -> Int? {
        let tokens: [String]
        switch languageCode.lowercased() {
        case "ar":
            tokens = ["arabic", "عربي", "العربية", "[ar]", "(ar)", " ara", "ar "]
        case "en":
            tokens = ["english", "[en]", "(en)", " eng", "en "]
        default:
            return nil
        }
        return trackNames.firstIndex { raw in
            let lower = " \(raw.lowercased()) "
            return tokens.contains { lower.contains($0) }
        }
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
            containerExtension: "mp4",
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/BigBuckBunny.jpg"),
            backdrop: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/BigBuckBunny.jpg"),
            rating: 8.2
        ),
        StreamItem(
            id: "demo-movie-sintel",
            name: "Sintel",
            streamID: "demo-movie-sintel",
            categoryID: "demo-movies",
            containerExtension: "mp4",
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/Sintel.jpg"),
            backdrop: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/Sintel.jpg"),
            rating: 8.5
        ),
        StreamItem(
            id: "demo-movie-tos",
            name: "Tears of Steel",
            streamID: "demo-movie-tos",
            categoryID: "demo-movies",
            containerExtension: "mp4",
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/TearsOfSteel.jpg"),
            backdrop: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/TearsOfSteel.jpg"),
            rating: 7.9
        )
    ]

    static let seriesItems: [StreamItem] = [
        StreamItem(
            id: "demo-series-blender",
            name: "Blender Open Shorts",
            streamID: "demo-series-blender",
            categoryID: "demo-series",
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/ElephantsDream.jpg"),
            backdrop: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/ElephantsDream.jpg"),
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
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/ElephantsDream.jpg")
        )
        let ep2 = StreamItem(
            id: "demo-ep-2",
            name: "E02 · Big Buck Bunny",
            streamID: "demo-ep-2",
            categoryID: "demo-series",
            containerExtension: "mp4",
            episodeNumber: 2,
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/BigBuckBunny.jpg")
        )
        let ep3 = StreamItem(
            id: "demo-ep-3",
            name: "E03 · Sintel",
            streamID: "demo-ep-3",
            categoryID: "demo-series",
            containerExtension: "mp4",
            episodeNumber: 3,
            directSource: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4"),
            artwork: URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/images/Sintel.jpg")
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
