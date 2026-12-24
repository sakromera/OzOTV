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
    private static let bracketPipeRegex = try? NSRegularExpression(
        pattern: #"[\[\]\(\)\|]+"#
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
        if let r = bracketPipeRegex {
            text = r.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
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
        var catLowerBySection: [LibrarySection: [String: String]] = [:]
        var catYearsBySection: [LibrarySection: [String: Int]] = [:]
        for (sec, cats) in categories {
            catNamesBySection[sec] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name) })
            catLowerBySection[sec] = Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.name.lowercased()) })
            catYearsBySection[sec] = Dictionary(uniqueKeysWithValues: cats.compactMap { cat -> (String, Int)? in
                guard let y = TopShelfEntry.inferReleaseYear(from: cat.name) else { return nil }
                return (cat.id, y)
            })
        }

        let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
        let excludedCatSet = Set(tasteProfile.excludedCategoryKeys)
        let boostedCatSet = Set(tasteProfile.boostedCategoryKeys)
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        let hiddenCanonicals = OzStorefrontEngine.hiddenCanonicalKeys(
            for: [.movies, .series],
            items: items,
            tasteProfile: tasteProfile
        )
        let prefLangs = tasteProfile.contentLanguages
        let prefLangSet = Set(prefLangs)
        let prefCountrySet = Set(tasteProfile.preferredCountries)

        return hubs.compactMap { hub in
            let sectionsToScan: [LibrarySection] = switch hub.primarySection {
            case .live: [.live]
            case .movies: [.movies, .series]
            case .series: [.series, .movies]
            }

            struct HubCandidate {
                let section: LibrarySection
                let item: StreamItem
                let language: String?
                let categoryKey: String
                let canonical: String
                let tasteBonus: Int
            }
            var matched: [HubCandidate] = []
            var seenKeys: Set<String> = []

            for sec in sectionsToScan {
                let secItems = items[sec] ?? []
                let catNameMap = catNamesBySection[sec] ?? [:]
                let catLowerMap = catLowerBySection[sec] ?? [:]
                let catYearMap = catYearsBySection[sec] ?? [:]
                for item in secItems {
                    let catKey = item.categoryID.map { "\(sec.id)-\($0)" }
                    if let cid = item.categoryID,
                       HiddenCategories.contains(hiddenCategoryKeys, section: sec, categoryID: cid) {
                        continue
                    }
                    if let catKey, excludedCatSet.contains(catKey) { continue }
                    let catName = item.categoryID.flatMap { catNameMap[$0] } ?? ""
                    let catLower = item.categoryID.flatMap { catLowerMap[$0] } ?? ""
                    let nameLower = item.name.lowercased()
                    if adultTokens.contains(where: { catLower.contains($0) || nameLower.contains($0) }) {
                        continue
                    }
                    let haystack = "\(catLower) \(nameLower) \(item.genreText?.lowercased() ?? "")"
                    guard hub.keywords.contains(where: { haystack.contains($0) }) else { continue }

                    var detectedLang: String?
                    var bonus = 0
                    let dedupKey = "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"
                    if sec != .live {
                        if hiddenIDs.contains("\(sec.id)-\(item.id)") || hiddenCanonicals.contains(dedupKey) {
                            continue
                        }
                        if kidsMode && !RecommendationEngine.isKidsCategory(haystack) { continue }
                        if !tasteProfile.excludedGenres.isEmpty,
                           RecommendationEngine.matchedGenre(in: haystack, preferredGenres: tasteProfile.excludedGenres) != nil {
                            continue
                        }
                        if tasteProfile.minRating > 0, let rating = item.rating, rating > 0, rating < tasteProfile.minRating {
                            continue
                        }
                        detectedLang = RecommendationEngine.detectLanguage(title: item.name, categoryName: catName)
                        if !prefLangSet.isEmpty {
                            guard let lang = detectedLang, prefLangSet.contains(lang) else { continue }
                            bonus += 3
                        }
                        if !prefCountrySet.isEmpty,
                           let country = RecommendationEngine.detectCountry(title: item.name, categoryName: catName, itemCountry: item.country) {
                            if !prefCountrySet.contains(country) { continue }
                            bonus += 5
                        }
                        let year = item.releaseYear
                            ?? TopShelfEntry.inferReleaseYear(from: item.name)
                            ?? item.categoryID.flatMap { catYearMap[$0] }
                        guard RecommendationEngine.matchesEra(year, preferredEra: tasteProfile.preferredEra) else { continue }
                    }

                    guard seenKeys.insert(dedupKey).inserted else { continue }

                    if let catKey, boostedCatSet.contains(catKey) { bonus += 4 }
                    if !tasteProfile.genres.isEmpty && RecommendationEngine.matchedGenre(in: haystack, preferredGenres: tasteProfile.genres) != nil { bonus += 2 }
                    matched.append(HubCandidate(
                        section: sec,
                        item: item,
                        language: detectedLang,
                        categoryKey: catKey ?? "\(sec.id)-none",
                        canonical: dedupKey,
                        tasteBonus: bonus
                    ))
                    if matched.count >= maxPerHub * 6 { break }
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
            let selectedLangs = hub.primarySection == .live ? [] : prefLangs
            let balanced = RecommendationEngine.balanceByLanguage(
                ranked.map {
                    RecommendationEngine.BalancedCandidate(
                        language: $0.language,
                        categoryKey: $0.categoryKey,
                        canonicalTitle: $0.canonical,
                        value: ($0.section, $0.item)
                    )
                },
                selectedLanguages: selectedLangs,
                limit: maxPerHub,
                maxPerCategory: .max
            )
            return SmartHubMatch(hub: hub, items: balanced)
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
        let catNameMap = Dictionary(uniqueKeysWithValues: (categories[section] ?? []).map { ($0.id, $0.name) })
        let catMap = Dictionary(uniqueKeysWithValues: (categories[section] ?? []).map { ($0.id, $0.name.lowercased()) })
        let explicitLangSet = Set(tasteProfile.contentLanguages)
        let preferredCountrySet = Set(tasteProfile.preferredCountries)

        let eligible = allMovies.filter { item in
            if let cid = item.categoryID,
               HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: cid)
                || excludedCategories.contains("\(section.id)-\(cid)") {
                return false
            }
            let rawCatName = item.categoryID.flatMap { catNameMap[$0] } ?? ""
            let category = item.categoryID.flatMap { catMap[$0] } ?? ""
            let info = mediaInfoCache["\(section.id)-\(item.id)"]
            let text = "\(category) \(item.name.lowercased())"
            let genreText = "\(text) \(item.genreText?.lowercased() ?? "") \(info?.genre?.lowercased() ?? "")"
            guard !RecommendationEngine.isAdultCategory(text),
                  !kidsMode || RecommendationEngine.isKidsCategory(text),
                  !excludedTitles.contains(TitleDeduplicator.canonicalKey(for: item.name)),
                  RecommendationEngine.matchedGenre(in: genreText, preferredGenres: tasteProfile.excludedGenres) == nil,
                  vibe.matches(item: item, categoryLower: category) else { return false }
            if !explicitLangSet.isEmpty {
                guard let lang = RecommendationEngine.detectLanguage(title: item.name, categoryName: rawCatName),
                      explicitLangSet.contains(lang) else { return false }
            }
            if !preferredCountrySet.isEmpty,
               let country = RecommendationEngine.detectCountry(
                    title: item.name,
                    categoryName: rawCatName,
                    itemCountry: item.country,
                    mediaInfoCountry: info?.country
               ),
               !preferredCountrySet.contains(country) {
                return false
            }
            let year = RecommendationEngine.effectiveReleaseYear(for: item, categoryName: rawCatName, mediaInfo: info)
            guard RecommendationEngine.matchesEra(year, preferredEra: tasteProfile.preferredEra) else { return false }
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
    /// Set when this episode is queued in Up Next; the alert then stays until it is played, marked watched or removed.
    var episodeID: String? = nil

    var id: String { seriesID }
    var newCount: Int { max(0, latestEpisodeCount - knownEpisodeCount) }

    /// Whether the queued episode was played, marked watched or removed, possibly on another device.
    func isResolved(by entry: WatchHistoryEntry?) -> Bool {
        guard let episodeID else { return false }
        guard let entry, !entry.hiddenFromContinueWatching, !entry.isEpisodeWatched(episodeID) else { return true }
        return entry.playableItem.id == episodeID && entry.positionSeconds >= 10
    }

    /// Stays out of the way while the user is partway through another episode of the same series.
    func isVisible(with entry: WatchHistoryEntry?) -> Bool {
        guard let episodeID else { return true }
        guard !isResolved(by: entry) else { return false }
        return entry?.playableItem.id == episodeID || entry?.isContinueWatchingCandidate != true
    }
}

nonisolated struct HomeUpNext {
    struct NewEpisode: Identifiable {
        let alert: NewEpisodeAlert
        let series: StreamItem
        var id: String { alert.id }
    }

    /// What the user is watching; stays first and resumable even when its own series gains an episode.
    let current: WatchHistoryEntry?
    let newEpisodes: [NewEpisode]
    let continueEntries: [WatchHistoryEntry]
    var isEmpty: Bool { current == nil && newEpisodes.isEmpty && continueEntries.isEmpty }

    init(
        alerts: [NewEpisodeAlert],
        continueEntries: [WatchHistoryEntry],
        watchHistory: [WatchHistoryEntry],
        findSeries: (String) -> StreamItem?
    ) {
        let announcedSeriesIDs = Set(alerts.filter { $0.episodeID != nil }.map(\.seriesID))
        let current = continueEntries.first { $0.section != .series || !announcedSeriesIDs.contains($0.item.id) }
        self.current = current
        newEpisodes = alerts.compactMap { alert in
            if current?.section == .series, current?.item.id == alert.seriesID { return nil }
            let series = findSeries(alert.seriesID)
                ?? watchHistory.first { $0.section == .series && $0.item.id == alert.seriesID }?.item
            return series.map { NewEpisode(alert: alert, series: $0) }
        }
        let featuredSeriesIDs = Set(newEpisodes.map(\.series.id))
        self.continueEntries = continueEntries.filter {
            guard $0.id != current?.id else { return false }
            return $0.section != .series || !featuredSeriesIDs.contains($0.item.id)
        }
    }
}

nonisolated struct SeriesEpisodeCheck: Codable, Equatable, Sendable {
    var attemptedAt: Date
    /// Whether the series already counted as watched when its known episode count was recorded.
    var wasMarkedWatched: Bool?
}

nonisolated enum NewEpisodeRadarStore {
    private static let countsKey = "ozotv.seriesKnownEpCounts.v1"
    private static let alertsKey = "ozotv.newEpisodeAlerts.v1"
    private static let checksKey = "ozotv.seriesEpisodeChecks.v1"

    enum Review: Equatable {
        /// A finished series gained these unwatched episodes.
        case finishedSeriesHasNew([StreamItem])
        /// An unfinished or favourited series has `count` episodes the user hasn't seen. `queuedEpisodeID` is set when
        /// one of them is already next in Up Next.
        case grew(count: Int, queuedEpisodeID: String?)
        /// The series was marked watched as a whole, but which episodes that covered isn't recorded yet.
        case needsWatchedSnapshot
        case upToDate
    }

    static func review(
        entry: WatchHistoryEntry?,
        isMarkedWatched: Bool,
        allEpisodes: [StreamItem],
        knownCount: Int?,
        check: SeriesEpisodeCheck? = nil,
        alert: NewEpisodeAlert? = nil
    ) -> Review {
        // Removing a series from Up Next covers the episodes it had then, even if this device hasn't counted them yet.
        let removedAt = entry.flatMap { $0.hiddenFromContinueWatching ? $0.removedAtEpisodeCount : nil }
        let seenCount = [knownCount, removedAt].compactMap { $0 }.max()
        let growth = seenCount.map { max(0, allEpisodes.count - $0) } ?? 0
        let newest = Array(allEpisodes.suffix(growth))

        guard let entry else {
            guard growth > 0 else { return .upToDate }
            guard isMarkedWatched else { return .grew(count: growth, queuedEpisodeID: nil) }
            // With no history left, a count from before the series was marked (perhaps on another device) can't tell
            // which episodes the user already covered.
            return check?.wasMarkedWatched == true ? .finishedSeriesHasNew(newest) : .upToDate
        }

        if entry.manuallyMarkedWatched {
            guard let covered = entry.markedWatchedEpisodeIDs, allEpisodes.contains(where: { covered.contains($0.id) }) else {
                return .needsWatchedSnapshot
            }
            let added = allEpisodes.filter { !covered.contains($0.id) }
            return added.isEmpty ? .upToDate : .finishedSeriesHasNew(added)
        }

        if entry.isCompleted, !entry.hiddenFromContinueWatching, isMarkedWatched || growth > 0 {
            let unwatched = allEpisodes.filter { !entry.isEpisodeWatched($0.id) }
            if let last = allEpisodes.firstIndex(where: { $0.id == entry.playableItem.id }) {
                let later = allEpisodes[(last + 1)...].filter { !entry.isEpisodeWatched($0.id) }
                if !later.isEmpty { return .finishedSeriesHasNew(later) }
            }
            // Added earlier in the list, such as a missing episode or a special. Skip if older history is incomplete.
            if !unwatched.isEmpty, unwatched.count <= growth { return .finishedSeriesHasNew(unwatched) }
        }

        guard growth > 0 else { return .upToDate }
        let current = entry.playableItem.id
        let currentIsUnstarted = entry.isQueuedNextEpisode && entry.isContinueWatchingCandidate && entry.positionSeconds < 10
        // Another device may have already started or finished some of the new episodes.
        var unseen = newest.filter { !entry.isEpisodeWatched($0.id) && ($0.id != current || currentIsUnstarted) }.map(\.id)
        if currentIsUnstarted, alert?.episodeID == current, !unseen.contains(current) {
            unseen.append(current) // Announced earlier but not last in the list, e.g. a missing episode the provider added.
        }
        guard !unseen.isEmpty else { return .upToDate }
        return .grew(count: unseen.count, queuedEpisodeID: unseen.contains(current) ? current : nil)
    }

    /// The newest list wins, plus queued episodes only the older list knew about. History decides which are still pending,
    /// so an episode played or removed on one device can't be re-announced by another.
    static func mergeAlerts(
        local: [NewEpisodeAlert],
        localUpdatedAt: Date,
        remote: SyncedCollectionEnvelope<[NewEpisodeAlert]>,
        history: [WatchHistoryEntry]
    ) -> SyncedCollectionEnvelope<[NewEpisodeAlert]> {
        let remoteIsNewer = remote.updatedAt > localUpdatedAt
        var merged = remoteIsNewer ? remote.value : local
        let listed = Set(merged.map(\.seriesID))
        let olderQueued = (remoteIsNewer ? local : remote.value).filter { $0.episodeID != nil }
        for index in merged.indices where merged[index].episodeID == nil {
            guard let queued = olderQueued.first(where: { $0.seriesID == merged[index].seriesID }),
                  !queued.isResolved(by: history.first { $0.section == .series && $0.item.id == queued.seriesID }) else { continue }
            merged[index].episodeID = queued.episodeID
        }
        merged += olderQueued.filter { !listed.contains($0.seriesID) }
        merged.removeAll { alert in
            alert.isResolved(by: history.first { $0.section == .series && $0.item.id == alert.seriesID })
        }
        return SyncedCollectionEnvelope(updatedAt: max(localUpdatedAt, remote.updatedAt), value: merged)
    }

    /// Always includes the most recent series and rotates through the rest so older finished series get a turn.
    /// Ordered by longest wait, so a batch cut short by a provider limit still moves the rotation forward.
    static func scanBatch(
        candidateIDs: [String],
        checks: [String: SeriesEpisodeCheck],
        limit: Int = 6,
        alwaysRecent: Int = 2
    ) -> [String] {
        func longestWaitFirst(_ ids: [String]) -> [String] {
            ids.enumerated().sorted { lhs, rhs in
                let left = checks[lhs.element]?.attemptedAt ?? .distantPast
                let right = checks[rhs.element]?.attemptedAt ?? .distantPast
                return left == right ? lhs.offset < rhs.offset : left < right
            }.map(\.element)
        }
        let recent = Array(candidateIDs.prefix(min(alwaysRecent, limit)))
        let rotating = longestWaitFirst(Array(candidateIDs.dropFirst(recent.count)))
        return longestWaitFirst(recent + rotating.prefix(limit - recent.count))
    }

    static func loadChecks(profilePrefix: String = "", defaults: UserDefaults = .standard) -> [String: SeriesEpisodeCheck] {
        guard let data = defaults.data(forKey: profilePrefix + checksKey) else { return [:] }
        return (try? JSONDecoder().decode([String: SeriesEpisodeCheck].self, from: data)) ?? [:]
    }

    static func saveChecks(_ checks: [String: SeriesEpisodeCheck], profilePrefix: String = "", defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(checks) else { return }
        defaults.set(data, forKey: profilePrefix + checksKey)
    }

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

    static func clearAll(profilePrefix: String = "", defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: profilePrefix + countsKey)
        defaults.removeObject(forKey: profilePrefix + alertsKey)
        defaults.removeObject(forKey: profilePrefix + checksKey)
    }

    static func evaluate(
        seriesID: String,
        seriesName: String,
        fetchedEpisodeCount: Int,
        queuedEpisodeID: String? = nil,
        knownCounts: inout [String: Int],
        alerts: inout [NewEpisodeAlert]
    ) -> NewEpisodeAlert? {
        guard fetchedEpisodeCount > 0 else { return nil }
        if let previous = knownCounts[seriesID] {
            if fetchedEpisodeCount > previous {
                if let existing = alerts.first(where: { $0.seriesID == seriesID }),
                   existing.latestEpisodeCount == fetchedEpisodeCount,
                   queuedEpisodeID == nil || existing.episodeID == queuedEpisodeID {
                    return nil
                }
                let alert = NewEpisodeAlert(
                    seriesID: seriesID,
                    seriesName: seriesName,
                    knownEpisodeCount: previous,
                    latestEpisodeCount: fetchedEpisodeCount,
                    detectedAt: .now,
                    episodeID: queuedEpisodeID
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
    // Multi-device Sync & Initial Setup metadata
    var needsInitialSetup: Bool? = nil
    var syncAccountKey: String? = nil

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

        if !tasteProfile.contentLanguages.isEmpty {
            if let detectedLang = RecommendationEngine.detectLanguage(title: item.name, categoryName: categoryName) {
                if tasteProfile.contentLanguages.contains(detectedLang) {
                    score += 5
                } else {
                    score -= 10
                }
            }
        }
        if !tasteProfile.preferredCountries.isEmpty,
           let detectedCountry = RecommendationEngine.detectCountry(
                title: item.name,
                categoryName: categoryName,
                itemCountry: item.country,
                mediaInfoCountry: mediaInfo?.country
           ) {
            if tasteProfile.preferredCountries.contains(detectedCountry) {
                score += 6
            } else {
                score -= 12
            }
        }
        if !tasteProfile.genres.isEmpty,
           RecommendationEngine.matchedGenre(in: "\(hay) \(item.genreText?.lowercased() ?? "")", preferredGenres: tasteProfile.genres) != nil {
            score += 7
        }
        if !tasteProfile.excludedGenres.isEmpty,
           RecommendationEngine.matchedGenre(in: "\(hay) \(item.genreText?.lowercased() ?? "")", preferredGenres: tasteProfile.excludedGenres) != nil {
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

        let year = RecommendationEngine.effectiveReleaseYear(for: item, categoryName: categoryName, mediaInfo: mediaInfo)
        if tasteProfile.preferredEra != "all" {
            if RecommendationEngine.matchesEra(year, preferredEra: tasteProfile.preferredEra) {
                score += 4
            } else {
                score -= 16
            }
        } else if let year, year >= 2023 {
            score += 2
        }

        // Deterministic +/- 1% jitter from item ID so adjacent unrated catalog items don't all read identically
        let hashJitter = Double(abs(item.id.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }) % 3) - 1.0
        let clamped = min(max(Int((score + hashJitter).rounded()), 55), 99)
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
                if let prog = progressFraction, prog > 0.02, prog < WatchHistoryEntry.completionThreshold {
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

nonisolated enum OzStorefrontEngine {
    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsTokens = ["kids", "family", "animation", "cartoon", "disney", "pixar", "nickelodeon", "أطفال", "كرتون", "عائل"]

    /// Collects canonical title keys (`"\(section.id)-\(canonicalKey)"`) for every watched, dismissed, or disliked
    /// VOD title so duplicate streams (e.g. 4K + FHD copies) are hidden uniformly across charts, hubs, shelves, and folders.
    static func hiddenCanonicalKeys(
        for sections: [LibrarySection],
        items: [LibrarySection: [StreamItem]],
        tasteProfile: TasteProfile
    ) -> Set<String> {
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        guard !hiddenIDs.isEmpty else { return [] }
        var keys: Set<String> = []
        for sec in sections where sec != .live {
            for item in items[sec] ?? [] {
                if hiddenIDs.contains("\(sec.id)-\(item.id)") {
                    let canon = TitleDeduplicator.canonicalKey(for: item.name)
                    if !canon.isEmpty { keys.insert("\(sec.id)-\(canon)") }
                }
            }
        }
        return keys
    }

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

    /// Builds a Netflix / Max style Top 10 ranked list enforcing Taste Era & strict equal Language balance.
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
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        let hiddenCanonicals = OzStorefrontEngine.hiddenCanonicalKeys(for: sections, items: items, tasteProfile: tasteProfile)
        let explicitLangs = tasteProfile.contentLanguages
        let explicitLangSet = Set(explicitLangs)
        let preferredCountrySet = Set(tasteProfile.preferredCountries)

        struct TopCandidate {
            let section: LibrarySection
            let item: StreamItem
            let language: String?
            let categoryKey: String
            let canonicalTitle: String
            let score: Double
        }

        var rawEligible: [(section: LibrarySection, item: StreamItem, catName: String, catLower: String, lang: String?, country: String?, year: Int?, hay: String)] = []
        var totalPerLang: [String: Int] = [:]
        var ratedPerLang: [String: Int] = [:]

        for sec in sections where sec != .live {
            let catNameMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name) })
            let catLowerMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name.lowercased()) })
            let catYearMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).compactMap { cat -> (String, Int)? in
                guard let y = TopShelfEntry.inferReleaseYear(from: cat.name) else { return nil }
                return (cat.id, y)
            })
            let raw = items[sec] ?? []

            for item in raw {
                let entryID = "\(sec.id)-\(item.id)"
                if hiddenIDs.contains(entryID) { continue }
                if !hiddenCanonicals.isEmpty,
                   hiddenCanonicals.contains("\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))") {
                    continue
                }
                let catName = item.categoryID.flatMap { catNameMap[$0] } ?? ""
                let catLower = item.categoryID.flatMap { catLowerMap[$0] } ?? ""
                guard isSafe(
                    item: item,
                    section: sec,
                    catLower: catLower,
                    hiddenCategoryKeys: hiddenCategoryKeys,
                    excludedCategoryKeys: excludedCats,
                    kidsMode: kidsMode
                ) else { continue }

                let lang = RecommendationEngine.detectLanguage(title: item.name, categoryName: catName)
                if !explicitLangSet.isEmpty {
                    guard let lang, explicitLangSet.contains(lang) else { continue }
                }

                let country = RecommendationEngine.detectCountry(title: item.name, categoryName: catName, itemCountry: item.country)
                if !preferredCountrySet.isEmpty, let country, !preferredCountrySet.contains(country) {
                    continue
                }

                let year = item.releaseYear
                    ?? TopShelfEntry.inferReleaseYear(from: item.name)
                    ?? item.categoryID.flatMap { catYearMap[$0] }
                guard RecommendationEngine.matchesEra(year, preferredEra: tasteProfile.preferredEra) else { continue }

                if tasteProfile.minRating > 0, let r = item.rating, r > 0, r < tasteProfile.minRating {
                    continue
                }

                let hay = "\(catLower) \(item.name.lowercased()) \(item.genreText?.lowercased() ?? "")"
                if !tasteProfile.excludedGenres.isEmpty,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.excludedGenres) != nil {
                    continue
                }

                if let lang {
                    totalPerLang[lang, default: 0] += 1
                    if let r = item.rating, r > 0 { ratedPerLang[lang, default: 0] += 1 }
                }
                rawEligible.append((sec, item, catName, catLower, lang, country, year, hay))
            }
        }

        var sparseRatingLangs: Set<String> = []
        for (lang, total) in totalPerLang where total > 0 {
            if Double(ratedPerLang[lang, default: 0]) / Double(total) < 0.35 {
                sparseRatingLangs.insert(lang)
            }
        }

        var candidates: [TopCandidate] = []
        candidates.reserveCapacity(min(rawEligible.count, 1024))
        for e in rawEligible {
            let isSparse = e.lang.map { sparseRatingLangs.contains($0) } ?? false
            let rating = e.item.rating ?? 0
            var score = rating > 0 ? rating * 10.0 : (isSparse ? 68.0 : 0.0)
            if e.item.artwork != nil { score += 12 }
            if e.item.backdrop != nil { score += 6 }
            if let year = e.year {
                if year >= 2024 { score += 18 }
                else if year >= 2022 { score += 10 }
                else if year >= 2021 { score += 6 }
            }
            if !preferredCountrySet.isEmpty, let c = e.country, preferredCountrySet.contains(c) {
                score += 18
            }
            if let cid = e.item.categoryID, boostedCats.contains("\(e.section.id)-\(cid)") {
                score += 14
            }
            if !tasteProfile.genres.isEmpty,
               RecommendationEngine.matchedGenre(in: e.hay, preferredGenres: tasteProfile.genres) != nil {
                score += 10
            }
            let canonical = "\(e.section.id)-\(TitleDeduplicator.canonicalKey(for: e.item.name))"
            candidates.append(TopCandidate(
                section: e.section,
                item: e.item,
                language: e.lang,
                categoryKey: "\(e.section.id)-\(e.item.categoryID ?? "none")",
                canonicalTitle: canonical,
                score: score
            ))
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return (lhs.item.addedTimestamp ?? 0) > (rhs.item.addedTimestamp ?? 0)
        }

        let balanced = RecommendationEngine.balanceByLanguage(
            candidates.map {
                RecommendationEngine.BalancedCandidate(
                    language: $0.language,
                    categoryKey: $0.categoryKey,
                    canonicalTitle: $0.canonicalTitle,
                    value: ($0.section, $0.item)
                )
            },
            selectedLanguages: explicitLangs,
            limit: 10,
            maxPerCategory: .max
        )
        return balanced.enumerated().map { idx, pair in
            TopTenEntry(rank: idx + 1, section: pair.0, item: pair.1)
        }
    }

    /// Builds curated Home / Storefront micro-collections enforcing Taste Era & strict equal Language balance.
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
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        let hiddenCanonicals = OzStorefrontEngine.hiddenCanonicalKeys(for: sections, items: items, tasteProfile: tasteProfile)
        let explicitLangs = tasteProfile.contentLanguages
        let explicitLangSet = Set(explicitLangs)
        let preferredCountrySet = Set(tasteProfile.preferredCountries)

        struct ShelfCandidate {
            let section: LibrarySection
            let item: StreamItem
            let language: String?
            let countryMatched: Bool
            let categoryKey: String
            let canonical: String
            let rating: Double
            let year: Int
            let added: Int
        }

        var acclaimed: [ShelfCandidate] = []
        var ultraHD: [ShelfCandidate] = []
        var freshReleases: [ShelfCandidate] = []
        var thrillersAndSciFi: [ShelfCandidate] = []
        var arabicSpotlight: [ShelfCandidate] = []

        var seenAcclaimed: Set<String> = []
        var seenUHD: Set<String> = []
        var seenFresh: Set<String> = []
        var seenThrill: Set<String> = []
        var seenArabic: Set<String> = []

        for sec in sections where sec != .live {
            let catNameMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name) })
            let catLowerMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name.lowercased()) })
            let catYearMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).compactMap { cat -> (String, Int)? in
                guard let y = TopShelfEntry.inferReleaseYear(from: cat.name) else { return nil }
                return (cat.id, y)
            })
            let raw = items[sec] ?? []

            for item in raw {
                let entryID = "\(sec.id)-\(item.id)"
                if hiddenIDs.contains(entryID) { continue }
                let canonical = "\(sec.id)-\(TitleDeduplicator.canonicalKey(for: item.name))"
                if !hiddenCanonicals.isEmpty && hiddenCanonicals.contains(canonical) { continue }
                let catName = item.categoryID.flatMap { catNameMap[$0] } ?? ""
                let catLower = item.categoryID.flatMap { catLowerMap[$0] } ?? ""
                guard isSafe(
                    item: item,
                    section: sec,
                    catLower: catLower,
                    hiddenCategoryKeys: hiddenCategoryKeys,
                    excludedCategoryKeys: excludedCats,
                    kidsMode: kidsMode
                ) else { continue }

                let lang = RecommendationEngine.detectLanguage(title: item.name, categoryName: catName)
                if !explicitLangSet.isEmpty {
                    guard let lang, explicitLangSet.contains(lang) else { continue }
                }

                let country = RecommendationEngine.detectCountry(title: item.name, categoryName: catName, itemCountry: item.country)
                if !preferredCountrySet.isEmpty, let country, !preferredCountrySet.contains(country) {
                    continue
                }
                let countryMatched = !preferredCountrySet.isEmpty && (country.map { preferredCountrySet.contains($0) } ?? false)

                let resolvedYear = item.releaseYear
                    ?? TopShelfEntry.inferReleaseYear(from: item.name)
                    ?? item.categoryID.flatMap { catYearMap[$0] }
                guard RecommendationEngine.matchesEra(resolvedYear, preferredEra: tasteProfile.preferredEra) else { continue }

                if tasteProfile.minRating > 0, let r = item.rating, r > 0, r < tasteProfile.minRating {
                    continue
                }

                let hay = "\(catLower) \(item.name.lowercased()) \(item.genreText?.lowercased() ?? "")"
                if !tasteProfile.excludedGenres.isEmpty,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: tasteProfile.excludedGenres) != nil {
                    continue
                }

                let catKey = "\(sec.id)-\(item.categoryID ?? "none")"
                let rating = item.rating ?? 0
                let cand = ShelfCandidate(
                    section: sec,
                    item: item,
                    language: lang,
                    countryMatched: countryMatched,
                    categoryKey: catKey,
                    canonical: canonical,
                    rating: rating,
                    year: resolvedYear ?? 0,
                    added: item.addedTimestamp ?? 0
                )

                if rating >= 8.0, seenAcclaimed.insert(canonical).inserted {
                    acclaimed.append(cand)
                }
                let tags = TopShelfEntry.inferQualityTags(from: hay)
                if tags.contains(where: { $0 == "4K" || $0 == "DV" || $0 == "ATMOS" }),
                   seenUHD.insert(canonical).inserted {
                    ultraHD.append(cand)
                }
                if let y = resolvedYear, y >= 2024, seenFresh.insert(canonical).inserted {
                    freshReleases.append(cand)
                }
                if !kidsMode,
                   RecommendationEngine.matchedGenre(in: hay, preferredGenres: ["scifi", "thriller", "action", "mystery"]) != nil,
                   seenThrill.insert(canonical).inserted {
                    thrillersAndSciFi.append(cand)
                }
                if lang == "ar", seenArabic.insert(canonical).inserted {
                    arabicSpotlight.append(cand)
                }
            }
        }

        func pickBalanced(_ list: [ShelfCandidate], sortBy: (ShelfCandidate, ShelfCandidate) -> Bool, balanceLanguages: Bool = true) -> [(LibrarySection, StreamItem)] {
            let sorted = list.sorted(by: sortBy)
            let langs = balanceLanguages ? explicitLangs : []
            return RecommendationEngine.balanceByLanguage(
                sorted.map {
                    RecommendationEngine.BalancedCandidate(
                        language: $0.language,
                        categoryKey: $0.categoryKey,
                        canonicalTitle: $0.canonical,
                        value: ($0.section, $0.item)
                    )
                },
                selectedLanguages: langs,
                limit: maxPerShelf,
                maxPerCategory: .max
            )
        }

        let freshPicked = pickBalanced(freshReleases, sortBy: {
            if $0.added != $1.added { return $0.added > $1.added }
            if $0.year != $1.year { return $0.year > $1.year }
            return $0.rating > $1.rating
        })
        let acclaimedPicked = pickBalanced(acclaimed, sortBy: {
            if $0.countryMatched != $1.countryMatched { return $0.countryMatched }
            if abs($0.rating - $1.rating) >= 0.1 { return $0.rating > $1.rating }
            return $0.year > $1.year
        })
        let uhdPicked = pickBalanced(ultraHD, sortBy: {
            if $0.countryMatched != $1.countryMatched { return $0.countryMatched }
            if abs($0.rating - $1.rating) >= 0.2 { return $0.rating > $1.rating }
            return $0.year > $1.year
        })
        let thrillPicked = pickBalanced(thrillersAndSciFi, sortBy: {
            if $0.countryMatched != $1.countryMatched { return $0.countryMatched }
            if abs($0.rating - $1.rating) >= 0.2 { return $0.rating > $1.rating }
            return $0.year > $1.year
        })
        let arabicPicked = pickBalanced(arabicSpotlight, sortBy: {
            if $0.countryMatched != $1.countryMatched { return $0.countryMatched }
            if $0.year != $1.year { return $0.year > $1.year }
            if abs($0.rating - $1.rating) >= 0.2 { return $0.rating > $1.rating }
            return $0.added > $1.added
        }, balanceLanguages: false)

        var shelves: [EditorialShelf] = []
        if freshPicked.count >= 4 {
            shelves.append(EditorialShelf(
                id: "fresh-releases",
                title: "New & Trending Releases",
                subtitle: "2024–2026 highlights",
                icon: "sparkles",
                items: freshPicked
            ))
        }
        if acclaimedPicked.count >= 4 {
            shelves.append(EditorialShelf(
                id: "acclaimed",
                title: "Critically Acclaimed ★ 8.0+",
                subtitle: "Highest-rated crowd pleasers",
                icon: "trophy.fill",
                items: acclaimedPicked
            ))
        }
        if uhdPicked.count >= 4 {
            shelves.append(EditorialShelf(
                id: "ultra-hd",
                title: "4K & Dolby Cinema",
                subtitle: "Ultra HD showcase",
                icon: "4k.tv.fill",
                items: uhdPicked
            ))
        }
        if !kidsMode && thrillPicked.count >= 4 {
            shelves.append(EditorialShelf(
                id: "edge-of-seat",
                title: "Edge-of-Your-Seat Thrillers & Sci-Fi",
                subtitle: "High-stakes picks for tonight",
                icon: "bolt.fill",
                items: thrillPicked
            ))
        }
        let allowArabicShelf = explicitLangSet.isEmpty || explicitLangSet.contains("ar")
        if allowArabicShelf && (explicitLangSet.contains("ar") || arabicPicked.count >= 8) && arabicPicked.count >= 4 {
            shelves.append(EditorialShelf(
                id: "arabic-spotlight",
                title: "Arabic Cinema & Drama",
                subtitle: "Top regional hits",
                icon: "moon.stars.fill",
                items: arabicPicked
            ))
        }
        return shelves
    }

    static func visibleCategories(
        for section: LibrarySection,
        from categories: [ProviderCategory],
        pinnedCategoryKeys: Set<String> = [],
        hiddenCategoryKeys: Set<String>,
        includeHidden: Bool = false,
        kidsMode: Bool
    ) -> [ProviderCategory] {
        let base = HiddenCategories.visibleCategories(
            from: categories,
            in: section,
            hiddenKeys: hiddenCategoryKeys,
            includeHidden: includeHidden
        )
        let filtered = base.filter { cat in
            let lower = cat.name.lowercased()
            if RecommendationEngine.isAdultCategory(lower) { return false }
            if kidsMode && !RecommendationEngine.isKidsCategory(lower) { return false }
            return true
        }
        return filtered.sorted { lhs, rhs in
            let lp = pinnedCategoryKeys.contains(HiddenCategories.key(section: section, categoryID: lhs.id))
            let rp = pinnedCategoryKeys.contains(HiddenCategories.key(section: section, categoryID: rhs.id))
            if lp != rp { return lp }
            return false
        }
    }

    /// Finds related Movies or Series for the "More Like This" shelf on Details screens using category, genre, cast/director, and era affinity.
    static func moreLikeThis(
        for anchor: StreamItem,
        section: LibrarySection,
        anchorInfo: MediaInfoDetails? = nil,
        items: [StreamItem],
        categories: [ProviderCategory],
        mediaInfoCache: [String: MediaInfoDetails] = [:],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        tasteProfile: TasteProfile = .default,
        limit: Int = 14
    ) -> [StreamItem] {
        guard section != .live, !items.isEmpty, limit > 0 else { return [] }
        let anchorCanonical = TitleDeduplicator.canonicalKey(for: anchor.name)
        let hiddenIDs = tasteProfile.hiddenVODEntryIDs
        let hiddenCanonicals = OzStorefrontEngine.hiddenCanonicalKeys(
            for: [section],
            items: [section: items],
            tasteProfile: tasteProfile
        )
        let catMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name.lowercased()) })
        let anchorCatLower = anchor.categoryID.flatMap { catMap[$0] } ?? ""
        let anchorGenreRaw = (anchorInfo?.genre ?? "").lowercased()
        let anchorGenres: Set<String> = Set(
            anchorGenreRaw
                .split(whereSeparator: { $0 == "," || $0 == "/" || $0 == "|" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 3 }
        )
        let anchorCredits = Set((anchorInfo?.creditedNames ?? []).map { $0.lowercased() })
        let anchorYear = anchorInfo?.releaseYear.flatMap(Int.init) ?? RecommendationEngine.effectiveReleaseYear(for: anchor, categoryName: anchorCatLower)
        let anchorLang = RecommendationEngine.detectLanguage(title: anchor.name, categoryName: anchorCatLower)

        // Bounded candidate scan: all same-category items + a high-rated/recent sample so 40k catalogs stay <15ms
        let sameCat = anchor.categoryID.map { cid in items.filter { $0.categoryID == cid } } ?? []
        let pool: [StreamItem] = {
            if items.count <= 1800 { return items }
            let extra = items.prefix(900) + items.suffix(700)
            return sameCat + extra
        }()

        var scored: [(item: StreamItem, score: Double)] = []
        var seenIDs: Set<String> = [anchor.id]

        for candidate in pool {
            guard seenIDs.insert(candidate.id).inserted else { continue }
            if hiddenIDs.contains("\(section.id)-\(candidate.id)") { continue }
            let catLower = candidate.categoryID.flatMap { catMap[$0] } ?? ""
            guard isSafe(
                item: candidate,
                section: section,
                catLower: catLower,
                hiddenCategoryKeys: hiddenCategoryKeys,
                excludedCategoryKeys: Set(tasteProfile.excludedCategoryKeys),
                kidsMode: kidsMode
            ) else { continue }

            let candCanonical = TitleDeduplicator.canonicalKey(for: candidate.name)
            guard !candCanonical.isEmpty, candCanonical != anchorCanonical,
                  !hiddenCanonicals.contains("\(section.id)-\(candCanonical)") else { continue }

            var score = 0.0
            if let anchorCID = anchor.categoryID, candidate.categoryID == anchorCID {
                score += 24
            }
            let candInfo = mediaInfoCache["\(section.id)-\(candidate.id)"]
            let candHay = "\(catLower) \(candInfo?.genre?.lowercased() ?? "") \(candidate.name.lowercased())"

            if !anchorGenres.isEmpty {
                let genreHits = anchorGenres.filter { candHay.contains($0) }.count
                score += Double(min(genreHits, 3)) * 12
            }
            if !anchorCredits.isEmpty, let candCredits = candInfo?.creditedNames {
                let creditHits = candCredits.filter { anchorCredits.contains($0.lowercased()) }.count
                score += Double(min(creditHits, 2)) * 22
            }
            if let anchorLang, RecommendationEngine.detectLanguage(title: candidate.name, categoryName: catLower) == anchorLang {
                score += 6
            }
            if let ay = anchorYear, let cy = TopShelfEntry.inferReleaseYear(from: candidate.name), abs(ay - cy) <= 5 {
                score += 6
            }
            guard score >= 12 else { continue }
            if let r = candidate.rating, r > 0 { score += min(r, 10) * 1.4 }
            if candidate.artwork != nil { score += 5 }
            scored.append((candidate, score))
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.05 { return lhs.score > rhs.score }
            return (lhs.item.rating ?? 0) > (rhs.item.rating ?? 0)
        }

        var seenTitles: Set<String> = [anchorCanonical]
        var result: [StreamItem] = []
        for pair in scored {
            let key = TitleDeduplicator.canonicalKey(for: pair.item.name)
            guard seenTitles.insert(key).inserted else { continue }
            result.append(pair.item)
            if result.count >= limit { break }
        }
        return result
    }
}

// MARK: - OzOTV 3.0: Peacock × YouTube TV "Live Broadcast Desk" Engine

nonisolated struct LiveDeskPill: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case allChannels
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
    static let categoriesID = "categories"
    static let allChannelsID = "all"
    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsKeywords = ["kids", "cartoon", "disney", "nick", "baby", "spacetoon", "mbc3", "أطفال", "كرتون"]

    private static func categoryNames(_ categories: [ProviderCategory]) -> [String: String] {
        Dictionary(categories.map { ($0.id, $0.name.lowercased()) }, uniquingKeysWith: { first, _ in first })
    }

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

    static func buildPills(
        allLive: [StreamItem] = [],
        liveCategories: [ProviderCategory],
        favourites: [FavouriteEntry],
        customLists: [CustomChannelList],
        recentChannelIDs: [String] = [],
        lastChannelID: String? = nil,
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [LiveDeskPill] {
        let catMap = categoryNames(liveCategories)
        func allowed(_ item: StreamItem) -> Bool {
            isChannelAllowed(item, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: false, kidsMode: kidsMode)
        }

        let recentIDs = recentChannelIDs.isEmpty ? [lastChannelID].compactMap { $0 } : recentChannelIDs
        let hasVisibleRecent: Bool = {
            guard !recentIDs.isEmpty, !allLive.isEmpty else { return false }
            let set = Set(recentIDs)
            return allLive.contains { ch in
                let idHit = set.contains(ch.id) || (ch.streamID.map { set.contains($0) } ?? false)
                return idHit && allowed(ch)
            }
        }()
        let hasVisibleFavs = favourites.contains { $0.section == .live && allowed($0.item) }

        var pills = [LiveDeskPill(id: categoriesID, title: "Categories", icon: "square.grid.2x2.fill", kind: .categories)]
        if hasVisibleFavs {
            pills.append(LiveDeskPill(id: "favs", title: "Favourites", icon: "heart.fill", kind: .favourites))
        }
        if hasVisibleRecent {
            pills.append(LiveDeskPill(id: "recent", title: "Recently Played", icon: "clock.arrow.circlepath", kind: .recentlyPlayed))
        }
        pills.append(LiveDeskPill(id: allChannelsID, title: "All Channels", icon: "tv", kind: .allChannels))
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
        let catMap = categoryNames(liveCategories)
        var kidsAllowedCatIDs: Set<String> = []
        if kidsMode {
            for ch in allLive where isChannelAllowed(ch, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: includeHidden, kidsMode: true) {
                if let cid = ch.categoryID { kidsAllowedCatIDs.insert(cid) }
            }
        }
        var seenIDs: Set<String> = []
        let filtered = base.filter { cat in
            guard seenIDs.insert(cat.id).inserted else { return false }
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
        let catMap = categoryNames(liveCategories)
        return allLive.filter { ch in
            ch.categoryID == categoryID
                && isChannelAllowed(ch, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: includeHidden, kidsMode: kidsMode)
        }
    }

    static func allChannels(
        _ items: [StreamItem],
        liveCategories: [ProviderCategory],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool
    ) -> [StreamItem] {
        let names = categoryNames(liveCategories)
        var seenIDs: Set<String> = []
        return items.filter {
            isChannelAllowed($0, catMap: names, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
                && seenIDs.insert($0.id).inserted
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
        let catMap = categoryNames(liveCategories)
        func allowed(_ item: StreamItem) -> Bool {
            isChannelAllowed(item, catMap: catMap, hiddenCategoryKeys: hiddenCategoryKeys, includeHidden: false, kidsMode: kidsMode)
        }

        switch pill.kind {
        case .allChannels:
            return allChannels(allLive, liveCategories: liveCategories, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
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

actor PersonFilmographyResolver {
    static let shared = PersonFilmographyResolver()

    private static let userAgent = "OzOTV/3.0 (https://github.com/sakromera/OzOTV; contact@ozotv.app)"
    private static let rxWikiDisambig = try! NSRegularExpression(
        pattern: #"\s*\((?:[^)]*(?:film|movie|series|miniseries|television|tv|show|special|franchise|فيلم|فلم|مسلسل)[^)]*)\)$"#,
        options: [.caseInsensitive]
    )
    private static let rxPureDigits = try! NSRegularExpression(pattern: #"^\d{3,4}(?:s)?$"#)

    private var cache: [String: [String]] = [:]

    private struct WikiSearchResponse: Decodable {
        struct Query: Decodable {
            struct Hit: Decodable { let title: String }
            let search: [Hit]?
        }
        let query: Query?
    }

    private struct WikiParseSectionsResponse: Decodable {
        struct Parse: Decodable {
            struct Section: Decodable {
                let index: String?
                let line: String?
            }
            let sections: [Section]?
        }
        let parse: Parse?
    }

    private struct WikiParseLinksResponse: Decodable {
        struct Parse: Decodable {
            struct Link: Decodable {
                let ns: Int?
                let title: String?
                enum CodingKeys: String, CodingKey {
                    case ns
                    case title = "*"
                }
            }
            let links: [Link]?
        }
        let parse: Parse?
    }

    private struct TVMazePersonSearchHit: Decodable {
        struct Person: Decodable {
            let id: Int
            let name: String
        }
        let person: Person
    }

    private struct TVMazeCredit: Decodable {
        struct Embedded: Decodable {
            struct Show: Decodable { let name: String? }
            let show: Show?
        }
        let embedded: Embedded?
        enum CodingKeys: String, CodingKey {
            case embedded = "_embedded"
        }
    }

    static func cleanWikipediaLinkTitle(_ raw: String, personName: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        let lower = trimmed.lowercased()
        if lower == personName.lowercased() { return nil }
        if lower.hasPrefix("list of ")
            || lower.hasPrefix("academy award")
            || lower.hasPrefix("golden globe")
            || lower.hasPrefix("bafta ")
            || lower.hasPrefix("screen actors guild")
            || lower.hasPrefix("primetime emmy")
            || lower.hasPrefix("critics' choice")
            || lower.hasPrefix("cannes film festival")
            || lower.contains(" award")
            || lower.contains(" film festival")
            || lower.contains(" in film")
            || lower.contains(" in television")
            || lower.hasPrefix("قائمة ")
            || lower.hasPrefix("جائزة ")
            || lower.hasPrefix("مهرجان ") {
            return nil
        }
        if rxPureDigits.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
            return nil
        }
        let cleaned = rxWikiDisambig.stringByReplacingMatches(
            in: trimmed,
            range: NSRange(trimmed.startIndex..., in: trimmed),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.count >= 2 ? cleaned : nil
    }

    func fetchFilmographyTitles(for personName: String, session: URLSession = .shared) async -> [String] {
        let cleanName = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanName.count >= 2 else { return [] }
        let cacheKey = cleanName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if let cached = cache[cacheKey] {
            return cached
        }

        async let wikiTitles = fetchWikipediaFilmography(personName: cleanName, session: session)
        async let mazeTitles = fetchTVMazeCredits(personName: cleanName, session: session)

        let combined = await wikiTitles + mazeTitles
        var seen: Set<String> = []
        var deduped: [String] = []
        for title in combined {
            let key = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if seen.insert(key).inserted {
                deduped.append(title)
            }
        }
        if !deduped.isEmpty {
            cache[cacheKey] = deduped
        }
        return deduped
    }

    private func fetchJSONData(from url: URL, session: URLSession) async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true else {
            return nil
        }
        return data
    }

    private func fetchWikipediaFilmography(personName: String, session: URLSession) async -> [String] {
        let isArabic = MediaInfoParser.containsArabic(personName)
        let host = isArabic ? "ar.wikipedia.org" : "en.wikipedia.org"
        let nameTokens = personName
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        let lastToken = nameTokens.last ?? personName.lowercased()

        // 1. Look for a dedicated filmography / performances page first (e.g. "Russell Crowe filmography", "List of Timothée Chalamet performances", "قائمة أعمال كريم عبد العزيز")
        let filmQuery = isArabic ? "قائمة أعمال \(personName)" : "\(personName) filmography"
        if let filmSearchURL = wikiAPIURL(host: host, items: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: filmQuery),
            URLQueryItem(name: "srlimit", value: "3"),
            URLQueryItem(name: "format", value: "json")
        ]),
           let data = await fetchJSONData(from: filmSearchURL, session: session),
           let decoded = try? JSONDecoder().decode(WikiSearchResponse.self, from: data),
           let hits = decoded.query?.search {
            let dedicatedPage = hits.first { hit in
                let folded = hit.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                let isFilmList = folded.contains("filmography")
                    || folded.contains("performances")
                    || folded.contains("acting credits")
                    || hit.title.contains("قائمة أعمال")
                return isFilmList && folded.contains(lastToken)
            }?.title

            if let dedicatedPage {
                let links = await fetchWikiLinks(host: host, pageTitle: dedicatedPage, section: nil, session: session)
                let cleaned = links.compactMap { Self.cleanWikipediaLinkTitle($0, personName: personName) }
                if !cleaned.isEmpty { return cleaned }
            }
        }

        // 2. Fall back to the person's main Wikipedia article -> Filmography / Works / Career sections
        guard let personSearchURL = wikiAPIURL(host: host, items: [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: personName),
            URLQueryItem(name: "srlimit", value: "3"),
            URLQueryItem(name: "format", value: "json")
        ]),
              let sData = await fetchJSONData(from: personSearchURL, session: session),
              let sDecoded = try? JSONDecoder().decode(WikiSearchResponse.self, from: sData),
              let mainPage = sDecoded.query?.search?.first(where: {
                  $0.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(lastToken)
              })?.title ?? sDecoded.query?.search?.first?.title else {
            return []
        }

        guard let secURL = wikiAPIURL(host: host, items: [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "page", value: mainPage),
            URLQueryItem(name: "prop", value: "sections"),
            URLQueryItem(name: "format", value: "json")
        ]),
              let secData = await fetchJSONData(from: secURL, session: session),
              let secDecoded = try? JSONDecoder().decode(WikiParseSectionsResponse.self, from: secData),
              let sections = secDecoded.parse?.sections else {
            return []
        }

        let preferredCues = ["filmography", "performances", "acting credits", "credits", "works", "أعمال", "أفلام", "مسلسلات", "سينما"]
        let secondaryCues = ["career", "مشواره", "حياته الفنية"]
        var matchingIndices = sections.compactMap { sec -> String? in
            guard let idx = sec.index, let line = sec.line?.lowercased() else { return nil }
            return preferredCues.contains(where: { line.contains($0) }) ? idx : nil
        }
        if matchingIndices.isEmpty {
            matchingIndices = sections.compactMap { sec -> String? in
                guard let idx = sec.index, let line = sec.line?.lowercased() else { return nil }
                return secondaryCues.contains(where: { line.contains($0) }) ? idx : nil
            }
        }

        var collected: [String] = []
        for secIdx in matchingIndices.prefix(2) {
            let links = await fetchWikiLinks(host: host, pageTitle: mainPage, section: secIdx, session: session)
            collected.append(contentsOf: links.compactMap { Self.cleanWikipediaLinkTitle($0, personName: personName) })
        }
        return collected
    }

    private func wikiAPIURL(host: String, items: [URLQueryItem]) -> URL? {
        var comps = URLComponents(string: "https://\(host)/w/api.php")
        comps?.queryItems = items
        return comps?.url
    }

    private func fetchWikiLinks(host: String, pageTitle: String, section: String?, session: URLSession) async -> [String] {
        var items = [
            URLQueryItem(name: "action", value: "parse"),
            URLQueryItem(name: "page", value: pageTitle),
            URLQueryItem(name: "prop", value: "links"),
            URLQueryItem(name: "format", value: "json")
        ]
        if let section {
            items.append(URLQueryItem(name: "section", value: section))
        }
        guard let url = wikiAPIURL(host: host, items: items),
              let data = await fetchJSONData(from: url, session: session),
              let decoded = try? JSONDecoder().decode(WikiParseLinksResponse.self, from: data) else {
            return []
        }
        return (decoded.parse?.links ?? []).compactMap { link in
            guard (link.ns ?? 0) == 0, let t = link.title, !t.isEmpty else { return nil }
            return t
        }
    }

    private func fetchTVMazeCredits(personName: String, session: URLSession) async -> [String] {
        guard !MediaInfoParser.containsArabic(personName) else { return [] }
        var comps = URLComponents(string: "https://api.tvmaze.com/search/people")
        comps?.queryItems = [URLQueryItem(name: "q", value: personName)]
        guard let searchURL = comps?.url,
              let data = await fetchJSONData(from: searchURL, session: session),
              let hits = try? JSONDecoder().decode([TVMazePersonSearchHit].self, from: data) else {
            return []
        }
        let targetFolded = personName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard let best = hits.first(where: {
            $0.person.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == targetFolded
        }) ?? hits.first else {
            return []
        }
        guard let castURL = URL(string: "https://api.tvmaze.com/people/\(best.person.id)/castcredits?embed=show"),
              let crewURL = URL(string: "https://api.tvmaze.com/people/\(best.person.id)/crewcredits?embed=show") else {
            return []
        }
        async let castData = fetchJSONData(from: castURL, session: session)
        async let crewData = fetchJSONData(from: crewURL, session: session)

        var shows: [String] = []
        for maybeData in await [castData, crewData] {
            if let d = maybeData, let credits = try? JSONDecoder().decode([TVMazeCredit].self, from: d) {
                for c in credits {
                    if let name = c.embedded?.show?.name, !name.isEmpty {
                        shows.append(name)
                    }
                }
            }
        }
        return shows
    }
}

nonisolated enum InSightEngine {
    private static let genericStopTitles: Set<String> = [
        "film", "movie", "television", "actor", "actress", "director", "producer", "screenwriter",
        "united states", "united kingdom", "canada", "france", "egypt", "australia", "new zealand",
        "new york", "new york city", "los angeles", "london", "paris", "cairo", "hollywood",
        "drama", "comedy", "action", "thriller", "documentary", "animation", "netflix", "hbo", "bbc", "nbc", "cbs", "abc"
    ]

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

    /// Finds other Movies & Series in the user's library matching cached credits OR resolved filmography titles (Wikipedia + TVMaze).
    static func relatedTitles(
        for personName: String,
        excludingItemID: String? = nil,
        items: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]] = [:],
        mediaInfoCache: [String: MediaInfoDetails],
        filmographyTitles: [String] = [],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool = false,
        limit: Int = 36
    ) -> [(section: LibrarySection, item: StreamItem)] {
        let needle = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, limit > 0 else { return [] }

        // Exclude not only the exact item ID but also sibling 4K/FHD/HD copies of the currently open title
        var excludedCanonicalKeys: Set<String> = []
        if let excludingItemID {
            for sec in [LibrarySection.movies, .series] {
                if let excludedItem = (items[sec] ?? []).first(where: { $0.id == excludingItemID }) {
                    let k = LiveEPGDiscoveryEngine.vodTitleKey(for: excludedItem.name)
                    if !k.isEmpty { excludedCanonicalKeys.insert("\(sec.id)-\(k)") }
                }
            }
        }

        var filmographyKeySet: Set<String> = []
        filmographyKeySet.reserveCapacity(filmographyTitles.count * 2)
        for rawTitle in filmographyTitles {
            let exact = TitleDeduplicator.canonicalKey(for: rawTitle)
            let yearless = LiveEPGDiscoveryEngine.vodTitleKey(for: rawTitle)
            for k in [exact, yearless] where k.count >= 3 && !genericStopTitles.contains(k) {
                filmographyKeySet.insert(k)
            }
        }

        var bestByCanonical: [String: (section: LibrarySection, item: StreamItem, score: Int)] = [:]

        for sec in [LibrarySection.movies, .series] {
            let catMap = Dictionary(uniqueKeysWithValues: (categories[sec] ?? []).map { ($0.id, $0.name.lowercased()) })
            for item in items[sec] ?? [] {
                if item.id == excludingItemID { continue }
                if let cid = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: sec, categoryID: cid) {
                    continue
                }
                let catLower = item.categoryID.flatMap { catMap[$0] } ?? ""
                let hay = "\(catLower) \(item.name.lowercased())"
                if RecommendationEngine.isAdultCategory(hay) { continue }
                if kidsMode && !RecommendationEngine.isKidsCategory(hay) { continue }

                let cacheKey = "\(sec.id)-\(item.id)"
                let creditMatched = mediaInfoCache[cacheKey]?.creditedNames.contains(where: {
                    $0.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                }) == true

                let yearlessKey = LiveEPGDiscoveryEngine.vodTitleKey(for: item.name)
                let exactKey = TitleDeduplicator.canonicalKey(for: item.name)
                let dedupKey = "\(sec.id)-\(yearlessKey.isEmpty ? exactKey : yearlessKey)"
                if excludedCanonicalKeys.contains(dedupKey) { continue }

                let filmographyMatched = !filmographyKeySet.isEmpty
                    && ((yearlessKey.count >= 3 && filmographyKeySet.contains(yearlessKey))
                        || (exactKey.count >= 3 && filmographyKeySet.contains(exactKey)))

                guard creditMatched || filmographyMatched else { continue }

                let score = (creditMatched ? 100 : 60)
                    + LiveEPGDiscoveryEngine.streamQualityRank(item) * 2
                    + Int((item.rating ?? 0) * 2)
                if let existing = bestByCanonical[dedupKey] {
                    if score > existing.score {
                        bestByCanonical[dedupKey] = (sec, item, score)
                    }
                } else {
                    bestByCanonical[dedupKey] = (sec, item, score)
                }
            }
        }

        let sorted = bestByCanonical.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return (lhs.item.rating ?? 0) > (rhs.item.rating ?? 0)
        }
        return Array(sorted.prefix(limit).map { (section: $0.section, item: $0.item) })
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
        let currentYear = String(Calendar.current.component(.year, from: .now))
        var tiles: [ZeroQueryPromptTile] = kidsMode ? [
            ZeroQueryPromptTile(id: "disney", label: "Disney & Pixar", query: "Disney", icon: "sparkles", accentHex: "38BDF8"),
            ZeroQueryPromptTile(id: "cartoon", label: "Animation", query: "Animation", icon: "tv.and.mediabox", accentHex: "FB923C"),
            ZeroQueryPromptTile(id: "family", label: "Family Night", query: "Family", icon: "figure.and.child.holdinghands", accentHex: "22C55E"),
            ZeroQueryPromptTile(id: "year-\(currentYear)", label: "New Releases", query: currentYear, icon: "calendar", accentHex: "A855F7")
        ] : [
            ZeroQueryPromptTile(id: "4k", label: "4K Ultra HD", query: "4K", icon: "4k.tv.fill", accentHex: "38BDF8"),
            ZeroQueryPromptTile(id: "year-\(currentYear)", label: "\(currentYear) Releases", query: currentYear, icon: "sparkles", accentHex: "A855F7"),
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

nonisolated struct MatchdaySchedule: Sendable {
    struct ChannelSchedule: Sendable {
        let channel: StreamItem
        let programmes: [EPGProgram]
    }

    struct Feed: Identifiable, Sendable {
        let channel: StreamItem
        let programme: EPGProgram
        var id: String { "\(channel.id)|\(programme.id)" }
    }

    struct Event: Identifiable, Sendable {
        let id: String
        let title: String
        let kickoff: Date
        var feeds: [Feed]
    }

    var live: [Event] = []
    var upcoming: [Event] = []
    var replays: [Feed] = []

    var isEmpty: Bool { live.isEmpty && upcoming.isEmpty && replays.isEmpty }

    static func build(from schedules: [ChannelSchedule], now: Date = .now) -> Self {
        let horizon = now.addingTimeInterval(24 * 3600)
        var events: [String: Event] = [:]
        var replayIDs: Set<String> = []
        var result = Self()

        for schedule in schedules {
            if Task.isCancelled { return Self() }
            for programme in schedule.programmes where programme.start <= horizon && programme.isSportsProgram {
                let feed = Feed(channel: schedule.channel, programme: programme)
                if programme.end <= now {
                    if CatchUpURLBuilder.isEligible(programme, for: schedule.channel, now: now),
                       replayIDs.insert(feed.id).inserted {
                        result.replays.append(feed)
                    }
                    continue
                }

                let title = programme.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = title.lowercased()
                let isSpecificMatch = [" vs ", " vs. ", " v ", " @ "].contains(where: key.contains)
                let identity = isSpecificMatch ? key : "\(schedule.channel.id)|\(programme.id)"
                let id = "\(programme.start.timeIntervalSince1970)|\(identity)"
                if events[id] == nil {
                    events[id] = Event(id: id, title: title, kickoff: programme.start, feeds: [])
                }
                if events[id]?.feeds.contains(where: { $0.channel.id == schedule.channel.id }) == false {
                    events[id]?.feeds.append(feed)
                }
            }
        }
        let ordered = events.values.sorted {
            $0.kickoff == $1.kickoff ? $0.id < $1.id : $0.kickoff < $1.kickoff
        }
        result.live = Array(ordered.lazy.filter { $0.kickoff <= now }.prefix(16))
        result.upcoming = Array(ordered.lazy.filter { $0.kickoff > now }.prefix(16))
        result.replays = Array(result.replays.sorted { lhs, rhs in
            lhs.programme.end == rhs.programme.end ? lhs.id < rhs.id : lhs.programme.end > rhs.programme.end
        }.prefix(16))
        return result
    }
}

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
        let catMap = Dictionary(liveCategories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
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
        shiftedProgrammes: [String: [Int: [EPGProgram]]]? = nil,
        providerOffsetMinutes: Int = 0,
        channelOffsets: [String: Int] = [:],
        hiddenCategoryKeys: Set<String> = [],
        kidsMode: Bool = false,
        now: Date = .now,
        limit: Int = 24
    ) -> [LiveBroadcastMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0, trimmed.count >= 2, !xmltvPrograms.isEmpty, !primaries.isEmpty else { return [] }
        let queryFolded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let queryWords = queryFolded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !queryWords.isEmpty else { return [] }

        let visiblePrimaries = filterPrimaries(primaries, hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode)
        let maxHorizon = now.addingTimeInterval(24 * 3600)
        var scored: [(match: LiveBroadcastMatch, score: Int)] = []

        for entry in visiblePrimaries {
            guard !Task.isCancelled else { return [] }
            let channelOffset = ManualEPGOverrideStore.resolveOffset(
                for: entry.channel,
                categoryName: entry.categoryLower,
                in: channelOffsets
            )
            guard let rawPrograms = shiftedProgrammes?[entry.epgID]?[channelOffset] ?? xmltvPrograms[entry.epgID],
                  !rawPrograms.isEmpty else { continue }
            let totalOffset = providerOffsetMinutes + channelOffset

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

                if scored.count == limit, let last = scored.last,
                   matchScore < last.score || (matchScore == last.score && prog.start >= last.match.program.start) {
                    continue
                }
                let rank = scored.firstIndex {
                    $0.score < matchScore || ($0.score == matchScore && prog.start < $0.match.program.start)
                } ?? scored.endIndex
                guard rank < limit else { continue }
                let vodHit = matchingVODMovie(for: prog, in: vodLookup)
                scored.insert((
                    LiveBroadcastMatch(
                        channel: entry.channel,
                        program: prog,
                        isAiringNow: isLiveNow,
                        matchedVODMovie: vodHit
                    ),
                    matchScore
                ), at: rank)
                if scored.count > limit { scored.removeLast() }
            }
        }

        return scored.map(\.match)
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
}

/// Trust-gated "New Movies" / "New Series" builder for Home: requires valid Xtream `added` dates, skips bulk re-upload spikes (>500 items on one day), filters hidden/adult/kids categories, deduplicates variants by clean title, and hides the row unless at least 6 distinct titles pass.
nonisolated enum HomeFreshReleases {
    static let minimumTimestamp = 946_684_800 // 2000-01-01 UTC
    static let maxItemsPerSingleDay = 500
    static let minimumShelfCount = 6

    private static let adultTokens = ["xxx", "adult", "18+", "+18", "porn", "erotic", "nsfw"]
    private static let kidsTokens = ["kids", "cartoon", "animation", "family", "disney", "pixar", "nick", "أطفال", "كرتون"]

    static func items(
        in section: LibrarySection,
        from rawItems: [StreamItem],
        categories: [ProviderCategory],
        hiddenCategoryKeys: Set<String>,
        kidsMode: Bool,
        limit: Int = 16
    ) -> [StreamItem] {
        guard section == .movies || section == .series, limit > 0, !rawItems.isEmpty else { return [] }

        let catNames = Dictionary(
            categories.map { ($0.id, $0.name.lowercased()) },
            uniquingKeysWith: { first, _ in first }
        )

        var dated: [StreamItem] = []
        dated.reserveCapacity(min(rawItems.count, 4096))
        var countsByDay: [Int: Int] = [:]

        for item in rawItems {
            guard let ts = item.addedTimestamp, ts >= minimumTimestamp else { continue }
            guard item.artwork != nil || item.backdrop != nil else { continue }
            if let cid = item.categoryID, HiddenCategories.contains(hiddenCategoryKeys, section: section, categoryID: cid) {
                continue
            }
            let catLower = item.categoryID.flatMap { catNames[$0] } ?? ""
            let hay = "\(catLower) \(item.name.lowercased())"
            if adultTokens.contains(where: { hay.contains($0) }) { continue }
            if kidsMode && !kidsTokens.contains(where: { hay.contains($0) }) { continue }

            dated.append(item)
            countsByDay[ts / 86_400, default: 0] += 1
        }

        // Ignore days where the provider bulk-reimported >500 titles at once
        let genuine = dated.filter { item in
            guard let ts = item.addedTimestamp else { return false }
            return (countsByDay[ts / 86_400] ?? 0) <= maxItemsPerSingleDay
        }
        guard genuine.count >= minimumShelfCount else { return [] }

        let sorted = genuine.sorted { lhs, rhs in
            let lt = lhs.addedTimestamp ?? 0
            let rt = rhs.addedTimestamp ?? 0
            if lt != rt { return lt > rt }
            let lr = lhs.rating ?? 0
            let rr = rhs.rating ?? 0
            if lr != rr { return lr > rr }
            return lhs.id < rhs.id
        }

        var seenTitles = Set<String>()
        var result: [StreamItem] = []
        result.reserveCapacity(limit)
        for item in sorted {
            let key = TopShelfEntry.cleanDisplayTitle(item.name)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, seenTitles.insert(key).inserted else { continue }
            result.append(item)
            if result.count >= limit { break }
        }

        return result.count >= minimumShelfCount ? result : []
    }
}


