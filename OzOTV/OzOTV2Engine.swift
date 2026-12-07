import Foundation

// MARK: - Phase B: "One Title, One Card" Deduplication & Auto-Failover

nonisolated struct StreamVariant: Identifiable, Hashable, Sendable {
    let item: StreamItem
    let qualityLabel: String
    let qualityRank: Int // Higher is better: 5=4K/UHD, 4=FHD/1080p, 3=HD/720p, 2=Standard, 1=SD/LOW/Backup

    var id: String { item.id }
}

nonisolated struct StackedStreamGroup: Identifiable, Hashable, Sendable {
    let canonicalKey: String
    let displayTitle: String
    let primary: StreamItem
    let variants: [StreamVariant]

    var id: String { primary.id }
    var hasMultipleSources: Bool { variants.count > 1 }
}

nonisolated enum TitleDeduplicator {
    private static let leadingPrefixRegex = try? NSRegularExpression(
        pattern: #"^(?:(?:\[[^\]]{1,16}\]|\([^\)]{1,16}\)|[A-Z]{2,4}\s*[:|\-–—])\s*)+"#,
        options: [.caseInsensitive]
    )
    private static let qualityTokenRegex = try? NSRegularExpression(
        pattern: #"\b(?:8K|4K|UHD|2160P|FHD|FULL\s*HD|1080P|HD|720P|SD|480P|360P|LOW|LQ|HQ|HEVC|H\.?265|H\.?264|X265|X264|HDR10\+?|HDR|DV|DOLBY\s*VISION|ATMOS|60FPS|50FPS|RAW|BACKUP|BK|ALT|VIP|MULTI|SUB|DUB|H265|H264|WEB[\-\s]?DL|BLURAY|WEBRIP)\b"#,
        options: [.caseInsensitive]
    )
    private static let trailingDecorRegex = try? NSRegularExpression(
        pattern: #"[\|\-–—:•·]+$"#
    )
    private static let multiSpaceRegex = try? NSRegularExpression(
        pattern: #"\s{2,}"#
    )

    static func canonicalKey(for rawName: String) -> String {
        var text = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = leadingPrefixRegex {
            text = r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        if let r = qualityTokenRegex {
            text = r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        text = text.replacingOccurrences(of: #"[\[\]\(\)\|]+"#, with: " ", options: .regularExpression)
        if let r = multiSpaceRegex {
            text = r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = trailingDecorRegex {
            text = r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cleaned.isEmpty ? rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : cleaned
    }

    static func qualityDescriptor(for rawName: String) -> (label: String, rank: Int) {
        let upper = rawName.uppercased()
        if upper.range(of: #"\b(?:BACKUP|BK|ALT)\b"#, options: .regularExpression) != nil {
            return ("Backup", 1)
        }
        if upper.range(of: #"\b(?:8K|4K|UHD|2160P)\b"#, options: .regularExpression) != nil {
            return ("4K", 5)
        }
        if upper.range(of: #"\b(?:FHD|FULL\s*HD|1080P)\b"#, options: .regularExpression) != nil {
            return ("FHD", 4)
        }
        if upper.range(of: #"\b(?:SD|480P|360P|LOW|LQ)\b"#, options: .regularExpression) != nil {
            return ("SD", 1)
        }
        if upper.range(of: #"\b(?:HD|720P|HEVC|H265)\b"#, options: .regularExpression) != nil {
            return ("HD", 3)
        }
        return ("Auto", 2)
    }

    static func deduplicate(_ items: [StreamItem]) -> [StackedStreamGroup] {
        var groupsByKey: [String: [StreamVariant]] = [:]
        var keyOrder: [String] = []
        keyOrder.reserveCapacity(items.count)

        for item in items {
            let key = canonicalKey(for: item.name)
            let q = qualityDescriptor(for: item.name)
            let variant = StreamVariant(item: item, qualityLabel: q.label, qualityRank: q.rank)
            if groupsByKey[key] == nil {
                keyOrder.append(key)
                groupsByKey[key] = [variant]
            } else {
                groupsByKey[key]?.append(variant)
            }
        }

        return keyOrder.compactMap { key in
            guard let rawVariants = groupsByKey[key], !rawVariants.isEmpty else { return nil }
            let sorted = rawVariants.sorted { lhs, rhs in
                if lhs.qualityRank != rhs.qualityRank { return lhs.qualityRank > rhs.qualityRank }
                let lArt = lhs.item.artwork != nil ? 1 : 0
                let rArt = rhs.item.artwork != nil ? 1 : 0
                if lArt != rArt { return lArt > rArt }
                return (lhs.item.rating ?? 0) > (rhs.item.rating ?? 0)
            }
            var primary = sorted[0].item
            // Borrow artwork, backdrop, rating, or EPG ID from siblings if missing on primary
            if primary.artwork == nil {
                primary.artwork = sorted.compactMap(\.item.artwork).first
            }
            if primary.backdrop == nil {
                primary.backdrop = sorted.compactMap(\.item.backdrop).first
            }
            if primary.rating == nil {
                primary.rating = sorted.compactMap(\.item.rating).first
            }
            if primary.epgChannelID == nil {
                primary.epgChannelID = sorted.compactMap(\.item.epgChannelID).first
            }
            if primary.tvArchive != true, let archiveSource = sorted.first(where: { $0.item.supportsCatchUp })?.item {
                primary.tvArchive = archiveSource.tvArchive
                primary.tvArchiveDurationDays = archiveSource.tvArchiveDurationDays
                primary.catchupSourceTemplate = archiveSource.catchupSourceTemplate
            }
            let cleanTitle = TopShelfEntry.cleanDisplayTitle(primary.name)
            return StackedStreamGroup(
                canonicalKey: key,
                displayTitle: cleanTitle.isEmpty ? primary.name : cleanTitle,
                primary: primary,
                variants: sorted
            )
        }
    }

    static func variants(for target: StreamItem, in allItems: [StreamItem]) -> [StreamVariant] {
        let key = canonicalKey(for: target.name)
        var seen: Set<String> = []
        var matches: [StreamVariant] = []
        for item in allItems {
            guard canonicalKey(for: item.name) == key, seen.insert(item.id).inserted else { continue }
            let q = qualityDescriptor(for: item.name)
            matches.append(StreamVariant(item: item, qualityLabel: q.label, qualityRank: q.rank))
        }
        if !seen.contains(target.id) {
            let q = qualityDescriptor(for: target.name)
            matches.append(StreamVariant(item: target, qualityLabel: q.label, qualityRank: q.rank))
        }
        return matches.sorted { lhs, rhs in
            if lhs.qualityRank != rhs.qualityRank { return lhs.qualityRank > rhs.qualityRank }
            return lhs.item.name.localizedStandardCompare(rhs.item.name) == .orderedAscending
        }
    }
}

// MARK: - Phase B: Disney+-Style Smart Visual Hubs

nonisolated struct SmartHub: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let icon: String
    let accentHex: String
    let primarySection: LibrarySection
    let keywords: [String]
    let kidsSafe: Bool
}

nonisolated struct SmartHubMatch: Identifiable, Sendable {
    let hub: SmartHub
    let items: [(section: LibrarySection, item: StreamItem)]

    var id: String { hub.id }
    var count: Int { items.count }
}

nonisolated enum SmartHubCatalog {
    static let allHubs: [SmartHub] = [
        SmartHub(
            id: "cinema-4k",
            title: "4K Cinema",
            icon: "sparkles.tv.fill",
            accentHex: "38BDF8",
            primarySection: .movies,
            keywords: ["4k", "uhd", "2160p", "dolby", "hdr", "imax", "cinema"],
            kidsSafe: false
        ),
        SmartHub(
            id: "live-sports",
            title: "Sports",
            icon: "sportscourt.fill",
            accentHex: "22C55E",
            primarySection: .live,
            keywords: ["sport", "bein", "espn", "sky sports", "dazn", "tnt sports", "ssc", "nba", "nfl", "ufc", "f1", "football", "soccer", "رياض"],
            kidsSafe: true
        ),
        SmartHub(
            id: "arabic",
            title: "Arabic",
            icon: "moon.stars.fill",
            accentHex: "F59E0B",
            primarySection: .movies,
            keywords: ["arabic", "arab", "mbc", "osn", "shahid", "rotana", "عرب", "مسلسل", "أفلام", "مصري", "خليجي", "رمضان"],
            kidsSafe: true
        ),
        SmartHub(
            id: "kids-family",
            title: "Kids & Family",
            icon: "figure.and.child.holdinghands",
            accentHex: "FB923C",
            primarySection: .movies,
            keywords: ["kids", "family", "disney", "pixar", "animation", "cartoon", "anime", "nickelodeon", "أطفال", "كرتون", "عائل", "enfant", "kinder"],
            kidsSafe: true
        ),
        SmartHub(
            id: "action-thriller",
            title: "Action & Thriller",
            icon: "flame.fill",
            accentHex: "EF4444",
            primarySection: .movies,
            keywords: ["action", "thriller", "adventure", "sci-fi", "scifi", "marvel", "dc", "أكشن", "إثارة", "مغامرة"],
            kidsSafe: false
        ),
        SmartHub(
            id: "comedy",
            title: "Comedy",
            icon: "face.smiling.inverse",
            accentHex: "EAB308",
            primarySection: .series,
            keywords: ["comedy", "sitcom", "standup", "stand-up", "كوميديا", "comédie", "comedia"],
            kidsSafe: true
        ),
        SmartHub(
            id: "documentaries",
            title: "Documentaries",
            icon: "globe.americas.fill",
            accentHex: "14B8A6",
            primarySection: .movies,
            keywords: ["documentary", "documentaries", "nat geo", "national geographic", "discovery", "history", "bbc earth", "وثائق"],
            kidsSafe: true
        ),
        SmartHub(
            id: "news",
            title: "News",
            icon: "newspaper.fill",
            accentHex: "60A5FA",
            primarySection: .live,
            keywords: ["news", "cnn", "bbc", "al jazeera", "sky news", "cnbc", "bloomberg", "france 24", "أخبار", "الجزيرة", "العربية"],
            kidsSafe: true
        )
    ]

    static func buildMatches(
        items: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default,
        maxPerHub: Int = 40
    ) -> [SmartHubMatch] {
        let hubs = kidsMode ? allHubs.filter(\.kidsSafe) : allHubs
        var catNamesBySection: [LibrarySection: [String: String]] = [:]
        for (sec, cats) in categories {
            catNamesBySection[sec] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name.lowercased()) })
        }

        let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
        let excludedCatSet = Set(tasteProfile.excludedCategoryKeys)
        let boostedCatSet = Set(tasteProfile.boostedCategoryKeys)
        let prefLangs = tasteProfile.contentLanguages
        let unselectedLangs = RecommendationEngine.languageOptions.map(\.id).filter { !prefLangs.contains($0) }

        return hubs.compactMap { hub in
            let sectionsToScan: [LibrarySection] = switch hub.primarySection {
            case .live: [.live]
            case .movies: [.movies, .series]
            case .series: [.series, .movies]
            }

            var matched: [(section: LibrarySection, item: StreamItem, tasteBonus: Int)] = []
            var seenKeys: Set<String> = []

            for sec in sectionsToScan {
                let secItems = items[sec] ?? []
                let catMap = catNamesBySection[sec] ?? [:]
                for item in secItems {
                    let catKey = item.categoryID.map { "\(sec.id)-\($0)" }
                    if let cid = item.categoryID,
                       HiddenCategories.contains(hiddenCategoryKeys, section: sec, categoryID: cid) {
                        continue
                    }
                    if let catKey, excludedCatSet.contains(catKey) { continue }
                    let catLower = item.categoryID.flatMap { catMap[$0] } ?? ""
                    let nameLower = item.name.lowercased()
                    if adultTokens.contains(where: { catLower.contains($0) || nameLower.contains($0) }) {
                        continue
                    }
                    let haystack = "\(catLower) \(nameLower)"
                    guard hub.keywords.contains(where: { haystack.contains($0) }) else { continue }

                    if sec != .live {
                        if kidsMode && !RecommendationEngine.isKidsCategory(haystack) { continue }
                        if !tasteProfile.excludedGenres.isEmpty,
                           RecommendationEngine.matchedGenre(in: haystack, preferredGenres: tasteProfile.excludedGenres) != nil {
                            continue
                        }
                        if tasteProfile.minRating > 0, let rating = item.rating, rating > 0, rating < tasteProfile.minRating {
                            continue
                        }
                        if !prefLangs.isEmpty {
                            let matchesPref = RecommendationEngine.matchesAnyLanguage(haystack, languages: prefLangs)
                            let matchesOther = !matchesPref && RecommendationEngine.matchesAnyLanguage(catLower, languages: unselectedLangs)
                            if matchesOther { continue }
                        }
                    }

                    let dedupKey = "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"
                    guard seenKeys.insert(dedupKey).inserted else { continue }

                    var bonus = 0
                    if let catKey, boostedCatSet.contains(catKey) { bonus += 4 }
                    if !prefLangs.isEmpty && RecommendationEngine.matchesAnyLanguage(haystack, languages: prefLangs) { bonus += 3 }
                    if !tasteProfile.genres.isEmpty && RecommendationEngine.matchedGenre(in: haystack, preferredGenres: tasteProfile.genres) != nil { bonus += 2 }
                    matched.append((sec, item, bonus))
                    if matched.count >= maxPerHub * 3 { break }
                }
            }

            guard !matched.isEmpty else { return nil }
            let ranked = matched.sorted { lhs, rhs in
                if lhs.tasteBonus != rhs.tasteBonus { return lhs.tasteBonus > rhs.tasteBonus }
                let lr = lhs.item.rating ?? 0
                let rr = rhs.item.rating ?? 0
                if abs(lr - rr) > 0.05 { return lr > rr }
                let lt = lhs.item.addedTimestamp ?? 0
                let rt = rhs.item.addedTimestamp ?? 0
                if lt != rt { return lt > rt }
                let lArt = lhs.item.artwork != nil ? 1 : 0
                let rArt = rhs.item.artwork != nil ? 1 : 0
                return lArt > rArt
            }
            return SmartHubMatch(hub: hub, items: Array(ranked.prefix(maxPerHub).map { ($0.section, $0.item) }))
        }
    }
}

// MARK: - Phase C: Netflix "Play Something" Lean-Back Queue Engine

nonisolated struct PlaySomethingResult: Sendable {
    let section: LibrarySection
    let primary: StreamItem
    let queue: [StreamItem]
    let reason: String
}

nonisolated enum PlaySomethingEngine {
    static func pick(
        items: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        watchHistory: [WatchHistoryEntry],
        favourites: [FavouriteEntry],
        watchLater: [WatchLaterEntry],
        hiddenCategoryKeys: Set<String>,
        tasteProfile: TasteProfile,
        kidsMode: Bool,
        vibe: ConciergeVibe = .surprise,
        excludingIDs: Set<String> = [],
        mediaInfoCache: [String: MediaInfoDetails] = [:]
    ) -> PlaySomethingResult? {
        let allMovies = items[.movies] ?? []
        guard !allMovies.isEmpty else { return nil }

        let section = LibrarySection.movies
        let excludedEntryIDs = Set(watchHistory.map(\.id))
            .union(favourites.map(\.id))
            .union(watchLater.map(\.id))
            .union(tasteProfile.dismissedItemIDs)
            .union(tasteProfile.watchedItemIDs)
            .union(tasteProfile.dislikedItemIDs)
            .union(tasteProfile.lovedItemIDs)
            .union(excludingIDs.map { "\(section.id)-\($0)" })

        // A saved, watched, or dismissed source can have another stream ID for the same title.
        let excludedMovies = watchHistory.filter { $0.section == section }.map(\.item)
            + favourites.filter { $0.section == section }.map(\.item)
            + watchLater.filter { $0.section == section }.map(\.item)
            + allMovies.filter { excludedEntryIDs.contains("\(section.id)-\($0.id)") }
        let excludedTitles = Set(excludedMovies.map { TitleDeduplicator.canonicalKey(for: $0.name) })
        let excludedCategories = Set(tasteProfile.excludedCategoryKeys)
        let catMap = Dictionary(uniqueKeysWithValues: (categories[section] ?? []).map { ($0.id, $0.name.lowercased()) })

        let eligible = allMovies.filter { item in
            if let cid = item.categoryID,
               HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: cid)
                || excludedCategories.contains("\(section.id)-\(cid)") {
                return false
            }
            let category = item.categoryID.flatMap { catMap[$0] } ?? ""
            let info = mediaInfoCache["\(section.id)-\(item.id)"]
            let text = "\(category) \(item.name.lowercased())"
            let genreText = "\(text) \(info?.genre?.lowercased() ?? "")"
            guard !RecommendationEngine.isAdultCategory(text),
                  !kidsMode || RecommendationEngine.isKidsCategory(text),
                  !excludedTitles.contains(TitleDeduplicator.canonicalKey(for: item.name)),
                  RecommendationEngine.matchedGenre(in: genreText, preferredGenres: tasteProfile.excludedGenres) == nil,
                  vibe.matches(item: item, categoryLower: category) else { return false }
            if let rating = item.rating, rating > 0, rating < tasteProfile.minRating { return false }
            return true
        }
        let candidates = TitleDeduplicator.deduplicate(eligible).map(\.primary)
        guard !candidates.isEmpty else { return nil }

        var movieProfile = tasteProfile
        movieProfile.contentMix = "movies"
        let curated = RecommendationEngine.curate(
            profile: movieProfile,
            watchHistory: watchHistory,
            favourites: favourites,
            watchLater: watchLater,
            libraryItems: [section: candidates],
            categories: categories,
            hiddenCategoryKeys: hiddenCategoryKeys,
            restrictToFamilySafe: kidsMode,
            mediaInfoCache: mediaInfoCache,
            pickedLimit: 48,
            becauseLimit: 24,
            sportsLimit: 0
        )

        var seen: Set<String> = []
        let ranked = (curated.pickedForYou + curated.becauseYouWatched).filter { seen.insert($0.item.id).inserted }
        let pool = ranked.isEmpty
            ? candidates.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
            : ranked.map(\.item)
        let queue = Array(pool.prefix(24).shuffled().prefix(16))
        guard let first = queue.first else { return nil }
        let matchReason = ranked.first(where: { $0.item.id == first.id })?.reason
        let reason = matchReason.flatMap { $0.isEmpty ? nil : $0 }
            ?? (ranked.isEmpty ? "Random movie discovery" : "Matched to your taste")
        return PlaySomethingResult(
            section: section,
            primary: first,
            queue: queue,
            reason: vibe == .surprise ? reason : "\(vibe.title) · \(reason)"
        )
    }
}

// MARK: - Phase C: New Episode Radar (Apple TV+ "Up Next")

nonisolated struct NewEpisodeAlert: Identifiable, Codable, Equatable, Hashable, Sendable {
    var seriesID: String
    var seriesName: String
    var knownEpisodeCount: Int
    var latestEpisodeCount: Int
    var detectedAt: Date

    var id: String { seriesID }
    var newCount: Int { max(0, latestEpisodeCount - knownEpisodeCount) }
}

nonisolated enum NewEpisodeRadarStore {
    private static let countsKey = "ozotv.seriesKnownEpCounts.v1"
    private static let alertsKey = "ozotv.newEpisodeAlerts.v1"

    static func loadKnownCounts(profilePrefix: String = "", defaults: UserDefaults = .standard) -> [String: Int] {
        guard let data = defaults.data(forKey: profilePrefix + countsKey),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return [:]
        }
        return decoded
    }

    static func saveKnownCounts(_ counts: [String: Int], profilePrefix: String = "", defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(counts) else { return }
        defaults.set(data, forKey: profilePrefix + countsKey)
    }

    static func loadAlerts(profilePrefix: String = "", defaults: UserDefaults = .standard) -> [NewEpisodeAlert] {
        guard let data = defaults.data(forKey: profilePrefix + alertsKey),
              let decoded = try? JSONDecoder().decode([NewEpisodeAlert].self, from: data) else {
            return []
        }
        return decoded.filter { $0.newCount > 0 }
    }

    static func saveAlerts(_ alerts: [NewEpisodeAlert], profilePrefix: String = "", defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(alerts) else { return }
        defaults.set(data, forKey: profilePrefix + alertsKey)
    }

    static func evaluate(
        seriesID: String,
        seriesName: String,
        fetchedEpisodeCount: Int,
        knownCounts: inout [String: Int],
        alerts: inout [NewEpisodeAlert]
    ) -> NewEpisodeAlert? {
        guard fetchedEpisodeCount > 0 else { return nil }
        if let previous = knownCounts[seriesID] {
            if fetchedEpisodeCount > previous {
                let alert = NewEpisodeAlert(
                    seriesID: seriesID,
                    seriesName: seriesName,
                    knownEpisodeCount: previous,
                    latestEpisodeCount: fetchedEpisodeCount,
                    detectedAt: .now
                )
                alerts.removeAll { $0.seriesID == seriesID }
                alerts.insert(alert, at: 0)
                return alert
            }
        } else {
            knownCounts[seriesID] = fetchedEpisodeCount
        }
        return nil
    }
}

// MARK: - Phase C: True Second-Screen Companion Protocol (iPhone <-> Apple TV)

nonisolated struct CompanionNowPlayingState: Codable, Equatable, Sendable {
    var deviceName: String
    var title: String
    var subtitle: String
    var section: LibrarySection
    var isPlaying: Bool
    var isMuted: Bool
    var positionSeconds: Double
    var durationSeconds: Double
    var artworkURLString: String?
    var updatedAt: Date
    // OzOTV 3.0 InSight Second-Screen metadata (optional for backward compatibility)
    var plot: String? = nil
    var cast: [String]? = nil
    var director: String? = nil
    var rating: String? = nil
    var ageRating: String? = nil
    var endsAtText: String? = nil
    var sourceLabel: String? = nil

    var artworkURL: URL? { artworkURLString.flatMap(URL.init(string:)) }
}

nonisolated struct CompanionCommand: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable {
        case playPause
        case seekDelta
        case seekTo
        case zapNext
        case zapPrevious
        case toggleMute
        case playItem
        case queueNext
        case switchSource
        case cycleAudioTrack
        case cycleSubtitles
        case requestStatus
    }

    var id: String = UUID().uuidString
    var action: Action
    var seconds: Double?
    var payload: HandoffPlaybackPayload?
    var senderName: String
    var sentAt: Date = .now
}

// MARK: - OzOTV 3.0: Tonight's Concierge Vibes

nonisolated enum ConciergeVibe: String, CaseIterable, Identifiable, Hashable, Sendable {
    case surprise
    case quickWatch
    case mindBender
    case adrenaline
    case acclaimed
    case arabic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .surprise: return "Surprise Me"
        case .quickWatch: return "Fast & Fun"
        case .mindBender: return "Mind-Bender"
        case .adrenaline: return "High-Octane"
        case .acclaimed: return "★ 7.5+ Acclaimed"
        case .arabic: return "Arabic"
        }
    }

    var icon: String {
        switch self {
        case .surprise: return "dice.fill"
        case .quickWatch: return "face.smiling.inverse"
        case .mindBender: return "brain.head.profile"
        case .adrenaline: return "flame.fill"
        case .acclaimed: return "star.fill"
        case .arabic: return "moon.stars.fill"
        }
    }

    func matches(item: StreamItem, categoryLower: String) -> Bool {
        let hay = "\(categoryLower) \(item.name.lowercased())"
        switch self {
        case .surprise:
            return true
        case .quickWatch:
            return RecommendationEngine.matchedGenre(in: hay, preferredGenres: ["comedy", "animation", "family"]) != nil
        case .mindBender:
            return RecommendationEngine.matchedGenre(in: hay, preferredGenres: ["scifi", "mystery", "thriller"]) != nil
        case .adrenaline:
            return RecommendationEngine.matchedGenre(in: hay, preferredGenres: ["action", "thriller", "crime"]) != nil
        case .acclaimed:
            return (item.rating ?? 0) >= 7.5
        case .arabic:
            return RecommendationEngine.matchesAnyLanguage(hay, languages: ["ar"])
        }
    }
}

// MARK: - OzOTV 3.0: Personal Match % & "Ends At" Clock Engine

nonisolated enum OzMatchAndClockEngine {
    /// Computes a deterministic 68%–99% Netflix-style personal taste match score.
    static func matchPercentage(
        for item: StreamItem,
        section: LibrarySection,
        categoryName: String? = nil,
        mediaInfo: MediaInfoDetails? = nil,
        tasteProfile: TasteProfile
    ) -> Int {
        if section == .live {
            return 92
        }
        let entryID = "\(section.id)-\(item.id)"
        if tasteProfile.lovedItemIDs.contains(entryID) || tasteProfile.seedItemIDs.contains(entryID) {
            return 99
        }

        var score = 74.0
        let catKey = item.categoryID.map { "\(section.id)-\($0)" }
        let catLower = (categoryName ?? "").lowercased()
        let genreLower = (mediaInfo?.genre ?? "").lowercased()
        let hay = "\(catLower) \(genreLower) \(item.name.lowercased())"

        if let catKey {
            if tasteProfile.boostedCategoryKeys.contains(catKey) || tasteProfile.seedCategoryKeys.contains(catKey) {
                score += 9
            }
            if let watchedCount = tasteProfile.watchedCategoryKeys[catKey], watchedCount > 0 {
                score += Double(min(watchedCount * 2, 6))
            }
            if let downvotes = tasteProfile.downvotedCategoryKeys[catKey], downvotes > 0 {
                score -= Double(min(downvotes * 4, 10))
            }
        }

        if !tasteProfile.contentLanguages.isEmpty,
           RecommendationEngine.matchesAnyLanguage(hay, languages: tasteProfile.contentLanguages) {
            score += 5
        }
        if !tasteProfile.genres.isEmpty,
           RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.genres) != nil {
            score += 7
        }
        if !tasteProfile.excludedGenres.isEmpty,
           RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.excludedGenres) != nil {
            score -= 14
        }

        if let info = mediaInfo {
            let dirLower = (info.director ?? "").lowercased()
            let castLower = (info.cast ?? "").lowercased()
            if tasteProfile.likedDirectors.contains(where: { !$0.isEmpty && dirLower.contains($0.lowercased()) }) {
                score += 6
            }
            if tasteProfile.likedActors.contains(where: { !$0.isEmpty && castLower.contains($0.lowercased()) }) {
                score += 5
            }
        }

        let effectiveRating: Double? = {
            if let r = item.rating, r > 0 { return r }
            if let str = mediaInfo?.rating, let parsed = Double(str), parsed > 0 { return parsed }
            return nil
        }()
        if let r = effectiveRating {
            if r >= 8.2 { score += 7 }
            else if r >= 7.4 { score += 5 }
            else if r >= 6.6 { score += 2 }
            else if r < 5.2 { score -= 5 }
        }

        let year: Int? = {
            if let yStr = mediaInfo?.releaseYear, let y = Int(yStr.prefix(4)) { return y }
            return TopShelfEntry.inferReleaseYear(from: item.name)
        }()
        if let year, year >= 2023 {
            score += 2
        }

        // Deterministic +/- 1% jitter from item ID so adjacent unrated catalog items don't all read identically
        let hashJitter = Double(abs(item.id.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }) % 3) - 1.0
        let clamped = min(max(Int((score + hashJitter).rounded()), 68), 99)
        return clamped
    }

    /// Parses runtime minutes from provider/IMDb strings like `"142 min"`, `"2h 22m"`, `"2 hr 10 min"`, or `"02:15:00"`.
    static func parseRuntimeMinutes(from durationText: String?) -> Int? {
        guard let raw = durationText?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }

        let minutes: Int
        if raw.contains(":") {
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
            let values = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard (2...3).contains(parts.count), values.count == parts.count,
                  (0...10).contains(values[0]), values.dropFirst().allSatisfy({ (0..<60).contains($0) }) else {
                return nil
            }
            minutes = values[0] * 60 + values[1]
        } else if let plain = Int(raw) {
            minutes = plain
        } else if let match = raw.wholeMatch(of: #/(?:(\d{1,2})\s*(?:hours?|hrs?|h)\s*)?(?:(\d{1,3})\s*(?:minutes?|mins?|m))?/#) {
            minutes = (match.1.flatMap { Int($0) } ?? 0) * 60 + (match.2.flatMap { Int($0) } ?? 0)
        } else {
            return nil
        }
        return (5...600).contains(minutes) ? minutes : nil
    }

    /// Formats a clean `"Ends at 10:48 PM"` finish-time string from remaining player seconds or static runtime minutes.
    static func endsAtClockString(
        remainingSeconds: Double? = nil,
        runtimeMinutes: Int? = nil,
        progressFraction: Double? = nil,
        now: Date = .now,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        let effectiveSeconds: Double? = {
            if let rem = remainingSeconds, rem > 60, rem < 36_000 {
                return rem
            }
            if let mins = runtimeMinutes, mins >= 10 {
                let full = Double(mins) * 60.0
                if let prog = progressFraction, prog > 0.02, prog < 0.96 {
                    return max(60, full * (1.0 - prog))
                }
                return full
            }
            return nil
        }()
        guard let seconds = effectiveSeconds else { return nil }
        let finishDate = now.addingTimeInterval(seconds)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: finishDate)
    }

    static func remainingMinutesLabel(durationSeconds: Double?, progress: Double?, runtimeMinutes: Int?) -> String? {
        if let dur = durationSeconds, dur > 120, let prog = progress, prog > 0.01, prog < 0.98,
           let minutes = Int(exactly: (dur * (1.0 - prog) / 60).rounded()) {
            return "\(max(1, minutes))m left"
        }
        if let rt = runtimeMinutes, rt >= 10, let prog = progress, prog > 0.01, prog < 0.98 {
            let mins = max(1, Int((Double(rt) * (1.0 - prog)).rounded()))
            return "\(mins)m left"
        }
        return nil
    }
}

// MARK: - OzOTV 3.0: Multi-Shape Editorial Shelves & Curated Storefront Engine (Movies & Series)

nonisolated struct TopTenEntry: Identifiable, Hashable, Sendable {
    let rank: Int
    let section: LibrarySection
    let item: StreamItem

    var id: String { "\(rank)-\(section.id)-\(item.id)" }
}

nonisolated struct EditorialShelf: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let icon: String
    let items: [(section: LibrarySection, item: StreamItem)]
}

nonisolated struct StorefrontFilterPill: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case featured
        case topTen
        case quality4K
        case genre(id: String, keywords: [String])
        case language(code: String)
        case studioCategory(categoryID: String)
        case allFolders
    }

    let id: String
    let title: String
    let icon: String
    let kind: Kind
}

nonisolated enum OzStorefrontEngine {
    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsTokens = ["kids", "family", "animation", "cartoon", "disney", "pixar", "nickelodeon", "أطفال", "كرتون", "عائل"]

    private static func isSafe(
        item: StreamItem,
        section: LibrarySection,
        catLower: String,
        hiddenCategoryKeys: Set<String>,
        excludedCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> Bool {
        if let cid = item.categoryID {
            let key = "\(section.id)-\(cid)"
            if HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: cid)
                || excludedCategoryKeys.contains(key) {
                return false
            }
        }
        let lowerName = item.name.lowercased()
        if adultTokens.contains(where: { catLower.contains($0) || lowerName.contains($0) }) {
            return false
        }
        if kidsMode && !kidsTokens.contains(where: { catLower.contains($0) || lowerName.contains($0) }) {
            return false
        }
        return true
    }

    /// Builds a Netflix / Max style Top 10 ranked list from deduplicated catalog items.
    static func buildTopTen(
        sections: [LibrarySection],
        items: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile
    ) -> [TopTenEntry] {
        let excludedCats = Set(tasteProfile.excludedCategoryKeys)
        let boostedCats = Set(tasteProfile.boostedCategoryKeys)
        let dismissed = Set(tasteProfile.dismissedItemIDs)
        var candidates: [(section: LibrarySection, item: StreamItem, score: Double)] = []

        for sec in sections where sec != .live {
            let catMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name.lowercased()) })
            let raw = items[sec] ?? []
            // Bounded scan over top-rated + newest slice so 40k catalogs stay sub-20ms
            let sortedSample: [StreamItem] = {
                if raw.count <= 1400 { return raw }
                let byRating = raw.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.prefix(700)
                let byNewest = raw.sorted { ($0.addedTimestamp ?? 0) > ($1.addedTimestamp ?? 0) }.prefix(700)
                return Array(byRating) + Array(byNewest)
            }()

            for item in sortedSample {
                let entryID = "\(sec.id)-\(item.id)"
                if dismissed.contains(entryID) { continue }
                let catLower = item.categoryID.flatMap { catMap[$0] } ?? ""
                guard isSafe(
                    item: item,
                    section: sec,
                    catLower: catLower,
                    hiddenCategoryKeys: hiddenCategoryKeys,
                    excludedCategoryKeys: excludedCats,
                    kidsMode: kidsMode
                ) else { continue }

                let hay = "\(catLower) \(item.name.lowercased())"
                if !tasteProfile.excludedGenres.isEmpty,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.excludedGenres) != nil {
                    continue
                }

                let rating = item.rating ?? 0
                var score = rating * 10.0
                if item.artwork != nil { score += 12 }
                if item.backdrop != nil { score += 6 }
                if let year = TopShelfEntry.inferReleaseYear(from: item.name) {
                    if year >= 2024 { score += 18 }
                    else if year >= 2022 { score += 10 }
                }
                if let cid = item.categoryID, boostedCats.contains("\(sec.id)-\(cid)") {
                    score += 14
                }
                if !tasteProfile.contentLanguages.isEmpty {
                    if RecommendationEngine.matchesAnyLanguage(hay, languages: tasteProfile.contentLanguages) {
                        score += 12
                    }
                }
                if !tasteProfile.genres.isEmpty,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.genres) != nil {
                    score += 9
                }
                candidates.append((sec, item, score))
            }
        }

        candidates.sort { $0.score > $1.score }
        var seenCanonical: Set<String> = []
        var winners: [TopTenEntry] = []
        for entry in candidates {
            let title = TitleDeduplicator.canonicalKey(for: entry.item.name)
            guard !title.isEmpty, seenCanonical.insert("\(entry.section.id)-\(title)").inserted else { continue }
            winners.append(TopTenEntry(rank: winners.count + 1, section: entry.section, item: entry.item))
            if winners.count == 10 { break }
        }
        return winners
    }

    /// Builds curated Home / Storefront micro-collections (Critically Acclaimed, 4K Cinema, Fresh Arrivals, Spotlight).
    static func buildEditorialShelves(
        sections: [LibrarySection],
        items: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile,
        maxPerShelf: Int = 16
    ) -> [EditorialShelf] {
        let excludedCats = Set(tasteProfile.excludedCategoryKeys)
        let dismissed = Set(tasteProfile.dismissedItemIDs)
        var acclaimed: [(LibrarySection, StreamItem)] = []
        var ultraHD: [(LibrarySection, StreamItem)] = []
        var freshReleases: [(LibrarySection, StreamItem)] = []
        var thrillersAndSciFi: [(LibrarySection, StreamItem)] = []
        var arabicSpotlight: [(LibrarySection, StreamItem)] = []

        var seenAcclaimed: Set<String> = []
        var seenUHD: Set<String> = []
        var seenFresh: Set<String> = []
        var seenThrill: Set<String> = []
        var seenArabic: Set<String> = []

        for sec in sections where sec != .live {
            let catMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name.lowercased()) })
            let raw = items[sec] ?? []
            let sample = raw.count > 2200 ? Array(raw.prefix(1200) + raw.suffix(1000)) : raw

            for item in sample {
                let entryID = "\(sec.id)-\(item.id)"
                if dismissed.contains(entryID) { continue }
                let catLower = item.categoryID.flatMap { catMap[$0] } ?? ""
                guard isSafe(
                    item: item,
                    section: sec,
                    catLower: catLower,
                    hiddenCategoryKeys: hiddenCategoryKeys,
                    excludedCategoryKeys: excludedCats,
                    kidsMode: kidsMode
                ) else { continue }

                let hay = "\(catLower) \(item.name.lowercased())"
                if !tasteProfile.excludedGenres.isEmpty,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.excludedGenres) != nil {
                    continue
                }
                let canonical = "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"

                if let r = item.rating, r >= 8.0, acclaimed.count < maxPerShelf * 2, seenAcclaimed.insert(canonical).inserted {
                    acclaimed.append((sec, item))
                }
                if ultraHD.count < maxPerShelf * 2 {
                    let tags = TopShelfEntry.inferQualityTags(from: hay)
                    if tags.contains(where: { $0 == "4K" || $0 == "DV" || $0 == "ATMOS" }),
                       seenUHD.insert(canonical).inserted {
                        ultraHD.append((sec, item))
                    }
                }
                if let year = TopShelfEntry.inferReleaseYear(from: item.name), year >= 2024,
                   freshReleases.count < maxPerShelf * 2,
                   seenFresh.insert(canonical).inserted {
                    freshReleases.append((sec, item))
                }
                if !kidsMode,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: ["scifi", "thriller", "action", "mystery"]) != nil,
                   thrillersAndSciFi.count < maxPerShelf * 2,
                   seenThrill.insert(canonical).inserted {
                    thrillersAndSciFi.append((sec, item))
                }
                if RecommendationEngine.matchesAnyLanguage(hay, languages: ["ar"]),
                   arabicSpotlight.count < maxPerShelf * 2,
                   seenArabic.insert(canonical).inserted {
                    arabicSpotlight.append((sec, item))
                }
            }
        }

        acclaimed.sort { ($0.1.rating ?? 0) > ($1.1.rating ?? 0) }
        ultraHD.sort { ($0.1.rating ?? 0) > ($1.1.rating ?? 0) }
        freshReleases.sort { ($0.1.addedTimestamp ?? 0) > ($1.1.addedTimestamp ?? 0) }
        thrillersAndSciFi.sort { ($0.1.rating ?? 0) > ($1.1.rating ?? 0) }
        arabicSpotlight.sort { ($0.1.rating ?? 0) > ($1.1.rating ?? 0) }

        var shelves: [EditorialShelf] = []
        if freshReleases.count >= 4 {
            shelves.append(EditorialShelf(
                id: "fresh-releases",
                title: "New & Trending Releases",
                subtitle: "2024–2026 highlights",
                icon: "sparkles",
                items: Array(freshReleases.prefix(maxPerShelf))
            ))
        }
        if acclaimed.count >= 4 {
            shelves.append(EditorialShelf(
                id: "acclaimed",
                title: "Critically Acclaimed ★ 8.0+",
                subtitle: "Highest-rated crowd pleasers",
                icon: "trophy.fill",
                items: Array(acclaimed.prefix(maxPerShelf))
            ))
        }
        if ultraHD.count >= 4 {
            shelves.append(EditorialShelf(
                id: "ultra-hd",
                title: "4K & Dolby Cinema",
                subtitle: "Ultra HD showcase",
                icon: "4k.tv.fill",
                items: Array(ultraHD.prefix(maxPerShelf))
            ))
        }
        if !kidsMode && thrillersAndSciFi.count >= 4 {
            shelves.append(EditorialShelf(
                id: "edge-of-seat",
                title: "Edge-of-Your-Seat Thrillers & Sci-Fi",
                subtitle: "High-stakes picks for tonight",
                icon: "bolt.fill",
                items: Array(thrillersAndSciFi.prefix(maxPerShelf))
            ))
        }
        if (tasteProfile.contentLanguages.contains("ar") || arabicSpotlight.count >= 8), arabicSpotlight.count >= 4 {
            shelves.append(EditorialShelf(
                id: "arabic-spotlight",
                title: "Arabic Cinema & Drama",
                subtitle: "Top regional hits",
                icon: "moon.stars.fill",
                items: Array(arabicSpotlight.prefix(maxPerShelf))
            ))
        }
        return shelves
    }

    /// Generates smart Storefront filter pills for `Movies` or `Series`, always ending with `All Folders`.
    static func filterPills(
        for section: LibrarySection,
        categories: [ProviderCategory],
        items: [StreamItem],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [StorefrontFilterPill] {
        var pills: [StorefrontFilterPill] = [
            StorefrontFilterPill(id: "featured", title: "Featured", icon: "sparkles", kind: .featured),
            StorefrontFilterPill(id: "top10", title: "Top 10", icon: "trophy.fill", kind: .topTen)
        ]

        if kidsMode {
            pills.append(StorefrontFilterPill(
                id: "kids-anim",
                title: "Animation",
                icon: "sparkles.tv.fill",
                kind: .genre(id: "animation", keywords: ["animation", "cartoon", "anime", "pixar", "disney", "كرتون"])
            ))
            pills.append(StorefrontFilterPill(
                id: "kids-family",
                title: "Family",
                icon: "figure.and.child.holdinghands",
                kind: .genre(id: "family", keywords: ["family", "kids", "عائل", "أطفال"])
            ))
        } else {
            pills.append(StorefrontFilterPill(id: "4k", title: "4K UHD", icon: "4k.tv.fill", kind: .quality4K))
            let genreDefs: [(String, String, String, [String])] = [
                ("action", "Action", "flame.fill", ["action", "adventure", "أكشن", "مغامر"]),
                ("scifi", "Sci-Fi", "atom", ["sci-fi", "scifi", "science fiction", "fantasy", "خيال"]),
                ("comedy", "Comedy", "face.smiling.inverse", ["comedy", "sitcom", "كوميدي"]),
                ("drama", "Drama & Crime", "theatermasks.fill", ["drama", "crime", "thriller", "دراما", "إثارة"]),
                ("arabic", "Arabic", "moon.stars.fill", ["arabic", "arab", "عرب", "مصري", "خليجي", "شاهد", "shahid"])
            ]
            let allHay = categories.map { $0.name.lowercased() }.joined(separator: " ")
            for (gid, title, icon, kws) in genreDefs {
                if gid == "arabic" {
                    if kws.contains(where: { allHay.contains($0) }) {
                        pills.append(StorefrontFilterPill(id: gid, title: title, icon: icon, kind: .language(code: "ar")))
                    }
                } else {
                    pills.append(StorefrontFilterPill(id: gid, title: title, icon: icon, kind: .genre(id: gid, keywords: kws)))
                }
            }
        }

        // Surface up to 4 marquee studio/network provider categories (Netflix, Apple TV+, HBO/Max, Disney/Marvel, Shahid/OSN)
        let marqueeStudios: [(label: String, tokens: [String])] = [
            ("Netflix", ["netflix"]),
            ("Apple TV+", ["apple tv", "apple+"]),
            ("HBO · Max", ["hbo", "max "]),
            ("Disney · Marvel", ["disney", "marvel"]),
            ("Shahid · OSN", ["shahid", "شاهد", "osn"])
        ]
        for studio in marqueeStudios {
            if let matchedCat = categories.first(where: { cat in
                guard !HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: cat.id) else { return false }
                let lower = cat.name.lowercased()
                if adultTokens.contains(where: { lower.contains($0) }) { return false }
                return studio.tokens.contains(where: { lower.contains($0) })
            }) {
                pills.append(StorefrontFilterPill(
                    id: "studio-\(matchedCat.id)",
                    title: studio.label,
                    icon: "play.square.stack.fill",
                    kind: .studioCategory(categoryID: matchedCat.id)
                ))
            }
            if pills.count >= 10 { break }
        }

        let visibleFolderCount = HiddenCategories.visibleCategories(from: categories, in: section, hiddenKeys: hiddenCategoryKeys).count
        pills.append(StorefrontFilterPill(
            id: "all-folders",
            title: "All Folders (\(visibleFolderCount))",
            icon: "folder.fill",
            kind: .allFolders
        ))
        return pills
    }

    static func itemsMatchingPill(
        _ pill: StorefrontFilterPill,
        section: LibrarySection,
        items: [StreamItem],
        categories: [ProviderCategory],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile,
        limit: Int = 180
    ) -> [StreamItem] {
        let catMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name.lowercased()) })
        let excludedCats = Set(tasteProfile.excludedCategoryKeys)

        func allowed(_ item: StreamItem, category: String) -> Bool {
            isSafe(
                item: item, section: section, catLower: category, hiddenCategoryKeys: hiddenCategoryKeys,
                excludedCategoryKeys: excludedCats, kidsMode: kidsMode
            ) && RecommendationEngine.matchedGenre(
                in: "\(category) \(item.name.lowercased())", preferredGenres: tasteProfile.excludedGenres
            ) == nil
        }

        switch pill.kind {
        case .featured, .allFolders:
            return []
        case .topTen:
            return buildTopTen(
                sections: [section],
                items: [section: items],
                categories: [section: categories],
                hiddenCategoryKeys: hiddenCategoryKeys,
                kidsMode: kidsMode,
                tasteProfile: tasteProfile
            ).map(\.item)
        case .studioCategory(let categoryID):
            let category = catMap[categoryID] ?? ""
            let raw = items.filter { $0.categoryID == categoryID && allowed($0, category: category) }
            return Array(TitleDeduplicator.deduplicate(raw).map(\.primary).prefix(limit))
        case .quality4K, .genre, .language:
            var matched: [StreamItem] = []
            var seen: Set<String> = []
            for item in items {
                let catLower = item.categoryID.flatMap { catMap[$0] } ?? ""
                guard allowed(item, category: catLower) else { continue }
                let hay = "\(catLower) \(item.name.lowercased())"
                let hits: Bool = switch pill.kind {
                case .quality4K:
                    TopShelfEntry.inferQualityTags(from: hay).contains("4K")
                case .genre(_, let keywords):
                    keywords.contains(where: { hay.contains($0) })
                case .language(let code):
                    RecommendationEngine.matchesAnyLanguage(hay, languages: [code])
                default:
                    false
                }
                guard hits else { continue }
                let canonical = TitleDeduplicator.canonicalKey(for: item.name)
                if seen.insert(canonical).inserted {
                    matched.append(item)
                    if matched.count >= limit * 2 { break }
                }
            }
            matched.sort { lhs, rhs in
                let lr = lhs.rating ?? 0
                let rr = rhs.rating ?? 0
                if abs(lr - rr) > 0.05 { return lr > rr }
                return (lhs.addedTimestamp ?? 0) > (rhs.addedTimestamp ?? 0)
            }
            return Array(matched.prefix(limit))
        }
    }
}

// MARK: - OzOTV 3.0: Peacock × YouTube TV "Live Broadcast Desk" Engine

nonisolated struct LiveDeskPill: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case recentlyPlayed
        case favourites
        case categories
        case customList(id: String)
    }

    let id: String
    let title: String
    let icon: String
    let kind: Kind
}

nonisolated enum LiveBroadcastDeskEngine {
    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsKeywords = ["kids", "cartoon", "disney", "nick", "baby", "spacetoon", "mbc3", "أطفال", "كرتون"]

    private static func isChannelAllowed(
        _ item: StreamItem,
        catMap: [String: String],
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool = false,
        kidsMode: Bool
    ) -> Bool {
        if LiveChannelCleaner.isSeparatorOrPlaceholder(item.name) { return false }
        if !includeHidden, let cid = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .live, categoryID: cid) {
            return false
        }
        let hay = "\(item.categoryID.flatMap { catMap[$0] } ?? "") \(item.name.lowercased())"
        if adultTokens.contains(where: { hay.contains($0) }) { return false }
        if kidsMode && !kidsKeywords.contains(where: { hay.contains($0) }) { return false }
        return true
    }

    /// Resolves the top autoplay channel across tab & inline-category switches so browsing Categories never interrupts playback.
    static func stageChannel(
        preferredID: String?,
        allLive: [StreamItem],
        liveCategories: [ProviderCategory],
        favourites: [FavouriteEntry],
        lastChannelID: String?,
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool = false,
        kidsMode: Bool
    ) -> StreamItem? {
        let catMap = Dictionary(uniqueKeysWithValues: liveCategories.map { ($0.id, $0.name.lowercased()) })
        func allowed(_ item: StreamItem) -> Bool {
            isChannelAllowed(item, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: includeHidden, kidsMode: kidsMode)
        }

        if let preferredID,
           let current = allLive.first(where: { ($0.id == preferredID || $0.streamID == preferredID) && allowed($0) }) {
            return current
        }
        if let lastID = lastChannelID,
           let last = allLive.first(where: { ($0.id == lastID || $0.streamID == lastID) && allowed($0) }) {
            return last
        }
        if let firstFav = favourites.first(where: { $0.section == .live && allowed($0.item) })?.item {
            return firstFav
        }
        return allLive.first(where: allowed)
    }

    static func buildPills(
        liveCategories: [ProviderCategory],
        favourites: [FavouriteEntry],
        customLists: [CustomChannelList],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [LiveDeskPill] {
        _ = liveCategories
        _ = favourites
        _ = hiddenCategoryKeys
        _ = kidsMode
        var pills: [LiveDeskPill] = [
            LiveDeskPill(id: "recent", title: "Recently Played", icon: "clock.arrow.circlepath", kind: .recentlyPlayed),
            LiveDeskPill(id: "favs", title: "Favourites", icon: "heart.fill", kind: .favourites),
            LiveDeskPill(id: "categories", title: "Categories", icon: "square.grid.2x2.fill", kind: .categories)
        ]
        for list in customLists.prefix(4) {
            pills.append(LiveDeskPill(id: "list-\(list.id)", title: list.name, icon: "list.star", kind: .customList(id: list.id)))
        }
        return pills
    }

    static func visibleCategories(
        from liveCategories: [ProviderCategory],
        allLive: [StreamItem],
        pinnedCategoryKeys: Set<String> = [],
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool = false,
        kidsMode: Bool
    ) -> [ProviderCategory] {
        let base = HiddenCategories.visibleCategories(
            from: liveCategories,
            in: .live,
            hiddenKeys: hiddenCategoryKeys,
            includeHidden: includeHidden
        )
        let catMap = Dictionary(uniqueKeysWithValues: liveCategories.map { ($0.id, $0.name.lowercased()) })
        var kidsAllowedCatIDs: Set<String> = []
        if kidsMode {
            for ch in allLive where isChannelAllowed(ch, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: includeHidden, kidsMode: true) {
                if let cid = ch.categoryID { kidsAllowedCatIDs.insert(cid) }
            }
        }
        let filtered = base.filter { cat in
            let lower = cat.name.lowercased()
            if adultTokens.contains(where: { lower.contains($0) }) { return false }
            if kidsMode {
                return kidsKeywords.contains(where: { lower.contains($0) }) || kidsAllowedCatIDs.contains(cat.id)
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            let lp = pinnedCategoryKeys.contains(HiddenCategories.key(section: .live, categoryID: lhs.id))
            let rp = pinnedCategoryKeys.contains(HiddenCategories.key(section: .live, categoryID: rhs.id))
            if lp != rp { return lp }
            return false
        }
    }

    static func channelsInCategory(
        _ categoryID: String,
        allLive: [StreamItem],
        liveCategories: [ProviderCategory],
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool = false,
        kidsMode: Bool
    ) -> [StreamItem] {
        let catMap = Dictionary(uniqueKeysWithValues: liveCategories.map { ($0.id, $0.name.lowercased()) })
        return allLive.filter { ch in
            ch.categoryID == categoryID
                && isChannelAllowed(ch, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: includeHidden, kidsMode: kidsMode)
        }
    }

    static func channels(
        for pill: LiveDeskPill,
        allLive: [StreamItem],
        liveCategories: [ProviderCategory],
        favourites: [FavouriteEntry],
        customLists: [CustomChannelList],
        recentChannelIDs: [String] = [],
        lastChannelID: String?,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile,
        limit: Int = 240
    ) -> [StreamItem] {
        _ = tasteProfile
        let catMap = Dictionary(uniqueKeysWithValues: liveCategories.map { ($0.id, $0.name.lowercased()) })
        func allowed(_ item: StreamItem) -> Bool {
            isChannelAllowed(item, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: false, kidsMode: kidsMode)
        }

        switch pill.kind {
        case .categories:
            // Flat M3U / single-folder fallback: skip an extra folder click when <= 1 visible category exists
            let visCats = visibleCategories(
                from: liveCategories,
                allLive: allLive,
                hiddenCategoryKeys: hiddenCategoryKeys,
                kidsMode: kidsMode
            )
            guard visCats.count <= 1 else { return [] }
            if let singleCat = visCats.first {
                return channelsInCategory(
                    singleCat.id,
                    allLive: allLive,
                    liveCategories: liveCategories,
                    hiddenCategoryKeys: hiddenCategoryKeys,
                    kidsMode: kidsMode
                )
            }
            return Array(allLive.lazy.filter(allowed).prefix(limit))
        case .recentlyPlayed:
            let ids = recentChannelIDs.isEmpty ? [lastChannelID].compactMap { $0 } : recentChannelIDs
            guard !ids.isEmpty else { return [] }
            var byKey: [String: StreamItem] = [:]
            byKey.reserveCapacity(allLive.count * 2)
            for ch in allLive {
                if byKey[ch.id] == nil { byKey[ch.id] = ch }
                if let sid = ch.streamID, !sid.isEmpty, byKey[sid] == nil { byKey[sid] = ch }
            }
            var seen: Set<String> = []
            var resolved: [StreamItem] = []
            for rid in ids {
                if let ch = byKey[rid], allowed(ch), seen.insert(ch.id).inserted {
                    resolved.append(ch)
                }
            }
            return resolved
        case .favourites:
            return favourites.filter { $0.section == .live && allowed($0.item) }.map(\.item)
        case .customList(let id):
            guard let list = customLists.first(where: { $0.id == id }) else { return [] }
            return CustomChannelListManager.resolveItems(for: list, allLiveItems: allLive).filter(allowed)
        }
    }
}

// MARK: - OzOTV 3.0: Apple TV+ "InSight" Cast & Cross-Catalog Discovery + Zero-Query Search

nonisolated struct InSightPerson: Identifiable, Hashable, Sendable {
    enum Role: String, Sendable {
        case director = "Director"
        case cast = "Cast"
    }

    let name: String
    let role: Role
    var id: String { "\(role.rawValue)::\(name)" }
}

nonisolated enum InSightEngine {
    static func extractPeople(from info: MediaInfoDetails?) -> [InSightPerson] {
        guard let info else { return [] }
        var people: [InSightPerson] = []
        var seen: Set<String> = []

        if let directorRaw = info.director {
            for part in directorRaw.split(separator: ",").prefix(2) {
                let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.count >= 3, clean.lowercased() != "n/a", seen.insert(clean.lowercased()).inserted else { continue }
                people.append(InSightPerson(name: clean, role: .director))
            }
        }
        if let castRaw = info.cast {
            for part in castRaw.split(separator: ",").prefix(6) {
                let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.count >= 3, clean.lowercased() != "n/a", seen.insert(clean.lowercased()).inserted else { continue }
                people.append(InSightPerson(name: clean, role: .cast))
            }
        }
        return people
    }

    /// Finds other titles with a matching cached cast or director credit.
    static func relatedTitles(
        for personName: String,
        excludingItemID: String? = nil,
        items: [LibrarySection: [StreamItem]],
        mediaInfoCache: [String: MediaInfoDetails],
        hiddenCategoryKeys: Set<String>,
        limit: Int = 24
    ) -> [(section: LibrarySection, item: StreamItem)] {
        let needle = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, limit > 0 else { return [] }

        var results: [(section: LibrarySection, item: StreamItem)] = []
        var seenCanonical: Set<String> = []

        for sec in [LibrarySection.movies, .series] {
            for item in items[sec] ?? [] {
                if item.id == excludingItemID { continue }
                if let cid = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: sec, categoryID: cid) {
                    continue
                }
                let cacheKey = "\(sec.id)-\(item.id)"
                guard mediaInfoCache[cacheKey]?.creditedNames.contains(where: {
                    $0.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                }) == true else { continue }

                let canonical = "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"
                if seenCanonical.insert(canonical).inserted {
                    results.append((sec, item))
                    if results.count >= limit { return results }
                }
            }
        }
        return results
    }
}

nonisolated struct ZeroQueryPromptTile: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let query: String
    let icon: String
    let accentHex: String
}

nonisolated enum ZeroQueryDiscoveryEngine {
    static func quickPromptTiles(tasteProfile: TasteProfile, kidsMode: Bool) -> [ZeroQueryPromptTile] {
        var tiles: [ZeroQueryPromptTile] = kidsMode ? [
            ZeroQueryPromptTile(id: "disney", label: "Disney & Pixar", query: "Disney", icon: "sparkles", accentHex: "38BDF8"),
            ZeroQueryPromptTile(id: "cartoon", label: "Animation", query: "Animation", icon: "tv.and.mediabox", accentHex: "FB923C"),
            ZeroQueryPromptTile(id: "family", label: "Family Night", query: "Family", icon: "figure.and.child.holdinghands", accentHex: "22C55E"),
            ZeroQueryPromptTile(id: "2025", label: "New Releases", query: "2025", icon: "calendar", accentHex: "A855F7")
        ] : [
            ZeroQueryPromptTile(id: "4k", label: "4K Ultra HD", query: "4K", icon: "4k.tv.fill", accentHex: "38BDF8"),
            ZeroQueryPromptTile(id: "2025", label: "2025 Releases", query: "2025", icon: "sparkles", accentHex: "A855F7"),
            ZeroQueryPromptTile(id: "imax", label: "IMAX & Dolby", query: "IMAX", icon: "film.stack.fill", accentHex: "F59E0B"),
            ZeroQueryPromptTile(id: "sports", label: "Live Sports", query: "Sport", icon: "sportscourt.fill", accentHex: "22C55E"),
            ZeroQueryPromptTile(id: "thriller", label: "Thrillers", query: "Thriller", icon: "bolt.fill", accentHex: "EF4444"),
            ZeroQueryPromptTile(id: "scifi", label: "Sci-Fi", query: "Sci-Fi", icon: "atom", accentHex: "06B6D4")
        ]

        if tasteProfile.contentLanguages.contains("ar") {
            tiles.insert(
                ZeroQueryPromptTile(id: "arabic", label: "Arabic Hits", query: "Arabic", icon: "moon.stars.fill", accentHex: "EAB308"),
                at: min(2, tiles.count)
            )
        }
        var seenPeople: Set<String> = []
        for person in (tasteProfile.likedDirectors.prefix(2) + tasteProfile.likedActors.prefix(3)) {
            let clean = person.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = clean.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            guard !clean.isEmpty, seenPeople.insert(key).inserted else { continue }
            tiles.append(ZeroQueryPromptTile(
                id: "person-\(clean)",
                label: clean,
                query: clean,
                icon: "person.fill.viewfinder",
                accentHex: "EC4899"
            ))
        }
        return tiles
    }
}

// MARK: - EPG Live & Upcoming Program Search + VOD Cross-Link + "On Now" Shelves

nonisolated struct LiveBroadcastMatch: Identifiable, Equatable, Hashable, Sendable {
    let channel: StreamItem
    let program: EPGProgram
    let isAiringNow: Bool
    let matchedVODMovie: StreamItem?

    var id: String { "\(channel.id)::\(program.id)" }

    var subtitleOrChannelText: String {
        if let sub = program.subtitle, !sub.isEmpty {
            return "\(sub) · \(channel.name)"
        }
        return channel.name
    }
}

nonisolated struct IndexedLiveChannel: Sendable {
    let epgID: String
    let channel: StreamItem
    let categoryLower: String
}

nonisolated enum LiveEPGDiscoveryEngine {
    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsKeywords = ["kids", "cartoon", "disney", "nick", "baby", "spacetoon", "mbc3", "أطفال", "كرتون"]
    private static let rxTrailingYear = try! NSRegularExpression(pattern: #"\s+(?:19\d{2}|20[0-3]\d)$"#)
    private static let genericBroadcastTitles: Set<String> = [
        "live", "news", "sports", "sport", "weather", "highlights", "studio", "movie", "cinema",
        "tobeannounced", "tba", "signoff", "offair", "paidprogramming", "infomercial"
    ]

    static func streamQualityRank(_ item: StreamItem) -> Int {
        let lower = item.name.lowercased()
        var rank = 2
        if lower.contains("4k") || lower.contains("uhd") || lower.contains("2160") { rank = 8 }
        else if lower.contains("fhd") || lower.contains("1080") { rank = 6 }
        else if lower.contains("hd") || lower.contains("720") { rank = 4 }
        else if lower.contains("sd") || lower.contains("low") || lower.contains("lq") { rank = 0 }
        if item.supportsCatchUp { rank += 2 }
        if item.artwork != nil { rank += 1 }
        return rank
    }

    static func vodTitleKey(for rawTitle: String) -> String {
        let base = TitleDeduplicator.canonicalKey(for: rawTitle)
        let stripped = rxTrailingYear.stringByReplacingMatches(
            in: base,
            range: NSRange(base.startIndex..., in: base),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.count >= 4 ? stripped : base
    }

    static func buildVODMovieLookup(
        movies: [StreamItem],
        movieCategories: [ProviderCategory],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [String: StreamItem] {
        guard !movies.isEmpty else { return [:] }
        let catMap = Dictionary(uniqueKeysWithValues: movieCategories.map { ($0.id, $0.name.lowercased()) })
        var map: [String: StreamItem] = [:]
        map.reserveCapacity(min(movies.count * 2, 12000))
        for movie in movies {
            if let cid = movie.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .movies, categoryID: cid) {
                continue
            }
            let catLower = movie.categoryID.flatMap { catMap[$0] } ?? ""
            let hay = "\(catLower) \(movie.name.lowercased())"
            if RecommendationEngine.isAdultCategory(hay) { continue }
            if kidsMode && !RecommendationEngine.isKidsCategory(hay) { continue }
            let exactKey = TitleDeduplicator.canonicalKey(for: movie.name)
            let yearlessKey = vodTitleKey(for: movie.name)
            for key in Set([exactKey, yearlessKey]) where key.count >= 4 && !genericBroadcastTitles.contains(key) {
                if let existing = map[key] {
                    if streamQualityRank(movie) > streamQualityRank(existing) {
                        map[key] = movie
                    }
                } else {
                    map[key] = movie
                }
            }
        }
        return map
    }

    static func matchingVODMovie(
        for program: EPGProgram,
        in vodLookup: [String: StreamItem]
    ) -> StreamItem? {
        guard !vodLookup.isEmpty else { return nil }
        let exact = TitleDeduplicator.canonicalKey(for: program.title)
        if exact.count >= 4, !genericBroadcastTitles.contains(exact), let hit = vodLookup[exact] {
            return hit
        }
        let yearless = vodTitleKey(for: program.title)
        guard yearless.count >= 4, !genericBroadcastTitles.contains(yearless) else { return nil }
        return vodLookup[yearless]
    }

    /// Collapses sibling `4K`/`FHD`/`HD`/`SD` streams linked to the same `epgChannelID` into one primary channel per schedule.
    static func buildPrimaryEPGIndex(
        liveItems: [StreamItem],
        liveCategories: [ProviderCategory],
        linkedByStreamID: [String: String],
        manualOverrides: [String: String],
        hiddenCategoryKeys: Set<String> = [],
        kidsMode: Bool = false
    ) -> [IndexedLiveChannel] {
        let catMap = Dictionary(uniqueKeysWithValues: liveCategories.map { ($0.id, $0.name) })
        var bestByEPG: [String: (channel: StreamItem, catLower: String, rank: Int)] = [:]

        for ch in liveItems {
            guard !LiveChannelCleaner.isSeparatorOrPlaceholder(ch.name) else { continue }
            if !hiddenCategoryKeys.isEmpty, let cid = ch.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .live, categoryID: cid) {
                continue
            }
            let catRaw = ch.categoryID.flatMap { catMap[$0] }
            let catLower = (catRaw ?? "").lowercased()
            let hay = "\(catLower) \(ch.name.lowercased())"
            if adultTokens.contains(where: { hay.contains($0) }) { continue }
            if kidsMode && !kidsKeywords.contains(where: { hay.contains($0) }) { continue }

            guard let epgID = ManualEPGOverrideStore.resolveOverride(for: ch, categoryName: catRaw, in: manualOverrides)
                    ?? linkedByStreamID[ch.id]
                    ?? ch.epgChannelID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !epgID.isEmpty else {
                continue
            }

            let rank = streamQualityRank(ch)
            if let existing = bestByEPG[epgID] {
                if rank > existing.rank {
                    bestByEPG[epgID] = (ch, catLower, rank)
                }
            } else {
                bestByEPG[epgID] = (ch, catLower, rank)
            }
        }
        return bestByEPG.map { IndexedLiveChannel(epgID: $0.key, channel: $0.value.channel, categoryLower: $0.value.catLower) }
    }

    static func filterPrimaries(
        _ primaries: [IndexedLiveChannel],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [IndexedLiveChannel] {
        guard !hiddenCategoryKeys.isEmpty || kidsMode else { return primaries }
        return primaries.filter { entry in
            if let cid = entry.channel.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: .live, categoryID: cid) {
                return false
            }
            if kidsMode {
                let hay = "\(entry.categoryLower) \(entry.channel.name.lowercased())"
                if !kidsKeywords.contains(where: { hay.contains($0) }) { return false }
            }
            return true
        }
    }

    static func searchPrograms(
        query: String,
        primaries: [IndexedLiveChannel],
        vodLookup: [String: StreamItem],
        xmltvPrograms: [String: [EPGProgram]],
        providerOffsetMinutes: Int = 0,
        channelOffsets: [String: Int] = [:],
        hiddenCategoryKeys: Set<String> = [],
        kidsMode: Bool = false,
        now: Date = .now,
        limit: Int = 24
    ) -> [LiveBroadcastMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !xmltvPrograms.isEmpty, !primaries.isEmpty else { return [] }
        let queryFolded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let queryWords = queryFolded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !queryWords.isEmpty else { return [] }

        let visiblePrimaries = filterPrimaries(primaries, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
        let maxHorizon = now.addingTimeInterval(24 * 3600)
        var scored: [(match: LiveBroadcastMatch, score: Int)] = []

        for entry in visiblePrimaries {
            guard let rawPrograms = xmltvPrograms[entry.epgID], !rawPrograms.isEmpty else { continue }
            let totalOffset = providerOffsetMinutes + ManualEPGOverrideStore.resolveOffset(
                for: entry.channel,
                categoryName: entry.categoryLower,
                in: channelOffsets
            )

            for rawProg in rawPrograms {
                let prog = rawProg.shifted(byMinutes: totalOffset)
                guard prog.end > now && prog.start <= maxHorizon else { continue }

                let titleFolded = prog.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                let subFolded = (prog.subtitle ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                let catFolded = (prog.category ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                let combined = "\(titleFolded) \(subFolded) \(catFolded)"

                var matchScore = 0
                if titleFolded == queryFolded {
                    matchScore = 120
                } else if titleFolded.hasPrefix(queryFolded) {
                    matchScore = 95
                } else if titleFolded.contains(queryFolded) || subFolded.contains(queryFolded) {
                    matchScore = 80
                } else if queryWords.count >= 2 && queryWords.allSatisfy({ combined.contains($0) }) {
                    matchScore = 65
                } else if queryWords.count == 1 && queryWords[0].count >= 3 && catFolded.contains(queryWords[0]) {
                    matchScore = 50
                }
                guard matchScore > 0 else { continue }

                let isLiveNow = prog.start <= now && prog.end > now
                if isLiveNow { matchScore += 40 }
                if prog.isLiveBroadcast { matchScore += 10 }

                let vodHit = matchingVODMovie(for: prog, in: vodLookup)
                scored.append((
                    LiveBroadcastMatch(
                        channel: entry.channel,
                        program: prog,
                        isAiringNow: isLiveNow,
                        matchedVODMovie: vodHit
                    ),
                    matchScore
                ))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.match.program.start < rhs.match.program.start
        }
        return Array(scored.prefix(limit).map(\.match))
    }

    /// Searches currently airing and upcoming (`+24h`) EPG programs across all linked Live channels, attaching any matching VOD movie.
    static func searchPrograms(
        query: String,
        liveItems: [StreamItem],
        liveCategories: [ProviderCategory],
        movies: [StreamItem],
        movieCategories: [ProviderCategory],
        xmltvPrograms: [String: [EPGProgram]],
        linkedByStreamID: [String: String],
        manualOverrides: [String: String],
        providerOffsetMinutes: Int = 0,
        channelOffsets: [String: Int] = [:],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        now: Date = .now,
        limit: Int = 24
    ) -> [LiveBroadcastMatch] {
        let primaries = buildPrimaryEPGIndex(
            liveItems: liveItems,
            liveCategories: liveCategories,
            linkedByStreamID: linkedByStreamID,
            manualOverrides: manualOverrides,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode
        )
        let vodLookup = buildVODMovieLookup(
            movies: movies,
            movieCategories: movieCategories,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode
        )
        return searchPrograms(
            query: query,
            primaries: primaries,
            vodLookup: vodLookup,
            xmltvPrograms: xmltvPrograms,
            providerOffsetMinutes: providerOffsetMinutes,
            channelOffsets: channelOffsets,
            hiddenCategoryKeys: [],
            kidsMode: false,
            now: now,
            limit: limit
        )
    }

    static func liveOnNowShelves(
        primaries: [IndexedLiveChannel],
        vodLookup: [String: StreamItem],
        xmltvPrograms: [String: [EPGProgram]],
        providerOffsetMinutes: Int = 0,
        channelOffsets: [String: Int] = [:],
        hiddenCategoryKeys: Set<String> = [],
        kidsMode: Bool = false,
        tasteProfile: TasteProfile,
        now: Date = .now,
        limit: Int = 18
    ) -> (sportsNow: [LiveBroadcastMatch], moviesNow: [LiveBroadcastMatch]) {
        guard !xmltvPrograms.isEmpty, !primaries.isEmpty else { return ([], []) }
        let visiblePrimaries = filterPrimaries(primaries, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
        guard !visiblePrimaries.isEmpty else { return ([], []) }

        var sportsScored: [(LiveBroadcastMatch, Int)] = []
        var moviesScored: [(LiveBroadcastMatch, Int)] = []
        let prefSports = tasteProfile.sports.map { $0.lowercased() }
        let prefLangs = tasteProfile.contentLanguages

        for entry in visiblePrimaries {
            guard let rawPrograms = xmltvPrograms[entry.epgID], !rawPrograms.isEmpty else { continue }
            let totalOffset = providerOffsetMinutes + ManualEPGOverrideStore.resolveOffset(
                for: entry.channel,
                categoryName: entry.categoryLower,
                in: channelOffsets
            )
            guard let rawCurrent = rawPrograms.first(where: {
                let s = $0.start.addingTimeInterval(TimeInterval(totalOffset * 60))
                let e = $0.end.addingTimeInterval(TimeInterval(totalOffset * 60))
                return s <= now && e > now
            }) else { continue }

            let current = rawCurrent.shifted(byMinutes: totalOffset)
            let titleKey = TitleDeduplicator.canonicalKey(for: current.title)
            guard !titleKey.isEmpty, !genericBroadcastTitles.contains(titleKey) else { continue }

            let hay = "\(entry.categoryLower) \(entry.channel.name.lowercased()) \(current.title.lowercased()) \(current.subtitle?.lowercased() ?? "") \(current.category?.lowercased() ?? "")"
            var baseScore = streamQualityRank(entry.channel) * 3
            if !prefLangs.isEmpty && RecommendationEngine.matchesAnyLanguage(hay, languages: prefLangs) {
                baseScore += 18
            }

            if !kidsMode && (current.isSportsProgram || ["sport", "bein", "espn", "sky sport", "dazn", "tnt", "ssc"].contains(where: { entry.categoryLower.contains($0) })) {
                var sportScore = baseScore + (current.isLiveBroadcast ? 20 : 0)
                if prefSports.contains(where: { hay.contains($0) }) {
                    sportScore += 25
                }
                if hay.contains(" vs ") || hay.contains(" v ") || current.subtitle != nil {
                    sportScore += 12
                }
                sportsScored.append((
                    LiveBroadcastMatch(channel: entry.channel, program: current, isAiringNow: true, matchedVODMovie: nil),
                    sportScore
                ))
            } else {
                let vodHit = matchingVODMovie(for: current, in: vodLookup)
                let isCinemaChannel = ["movie", "cinema", "film", "hbo", "showtime", "starz", "sky cinema", "osn movies", "rotana cinema", "أفلام", "سينما"].contains(where: {
                    entry.categoryLower.contains($0) || entry.channel.name.lowercased().contains($0)
                })
                if current.isMovieProgram || vodHit != nil || isCinemaChannel {
                    var movieScore = baseScore + (vodHit != nil ? 25 : 0)
                    if !tasteProfile.genres.isEmpty,
                       RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.genres) != nil {
                        movieScore += 15
                    }
                    moviesScored.append((
                        LiveBroadcastMatch(channel: entry.channel, program: current, isAiringNow: true, matchedVODMovie: vodHit),
                        movieScore
                    ))
                }
            }
        }

        sportsScored.sort { $0.1 > $1.1 }
        moviesScored.sort { $0.1 > $1.1 }

        var seenMovieTitles: Set<String> = []
        let dedupedMovies = moviesScored.compactMap { pair -> LiveBroadcastMatch? in
            let k = TitleDeduplicator.canonicalKey(for: pair.0.program.title)
            guard seenMovieTitles.insert(k).inserted else { return nil }
            return pair.0
        }

        return (
            Array(sportsScored.prefix(limit).map(\.0)),
            Array(dedupedMovies.prefix(limit))
        )
    }

    /// Builds "Live Sports Right Now" and "Movies On TV Right Now" shelves ranked by `TasteProfile`.
    static func liveOnNowShelves(
        liveItems: [StreamItem],
        liveCategories: [ProviderCategory],
        movies: [StreamItem],
        movieCategories: [ProviderCategory],
        xmltvPrograms: [String: [EPGProgram]],
        linkedByStreamID: [String: String],
        manualOverrides: [String: String],
        providerOffsetMinutes: Int = 0,
        channelOffsets: [String: Int] = [:],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile,
        now: Date = .now,
        limit: Int = 18
    ) -> (sportsNow: [LiveBroadcastMatch], moviesNow: [LiveBroadcastMatch]) {
        let primaries = buildPrimaryEPGIndex(
            liveItems: liveItems,
            liveCategories: liveCategories,
            linkedByStreamID: linkedByStreamID,
            manualOverrides: manualOverrides,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode
        )
        let vodLookup = buildVODMovieLookup(
            movies: movies,
            movieCategories: movieCategories,
            hiddenCategoryKeys: hiddenCategoryKeys,
            kidsMode: kidsMode
        )
        return liveOnNowShelves(
            primaries: primaries,
            vodLookup: vodLookup,
            xmltvPrograms: xmltvPrograms,
            providerOffsetMinutes: providerOffsetMinutes,
            channelOffsets: channelOffsets,
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: tasteProfile,
            now: now,
            limit: limit
        )
    }
}

