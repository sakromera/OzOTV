import Foundation
import TVServices

@objc(ContentProvider)
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        Self.cleanupLegacyCacheFiles()

        let snapshot = SharedTopShelfStore.load()
        let language = (snapshot?.languageCode.flatMap(AppLanguage.init(rawValue:)) ?? .system).resolved()
        let style = snapshot?.style ?? "poster"
        let isKids = snapshot?.isKidsProfile ?? false
        let showSmartRecs = snapshot?.showSmartRecommendations ?? false
        let showTVGuide = snapshot?.showTVGuide ?? false
        let rawEntries = Array((snapshot?.items ?? []).prefix(24))

        // tvOS HeadBoard enforces ATS (HTTPS) for remote images and reads local files only from Bundle.main.
        let bundledFallbackURL = Bundle.main.url(forResource: "TopShelfWelcome", withExtension: "jpg")
        let bundledLiveFallbackURL = Bundle.main.url(forResource: "TopShelfLiveFallback", withExtension: "jpg") ?? bundledFallbackURL

        // Empty / First-Run state: render crisp branded Quick Jump cards only when personal shelves are empty
        if rawEntries.isEmpty {
            if let quickSection = Self.makeQuickJumpCollection(
                language: language,
                isKids: isKids,
                showSmartRecs: showSmartRecs,
                showTVGuide: showTVGuide,
                fallbackURL: bundledFallbackURL,
                liveFallbackURL: bundledLiveFallbackURL
            ) {
                return TVTopShelfSectionedContent(sections: [quickSection])
            }
            return nil
        }

        // Self-healing HTTPS artwork rescue inside the extension (strictly read-only on SharedTopShelfStore
        // so the extension can never write back or resurrect a snapshot cleared by a provider switch/sign-out)
        let resolved = await TopShelfArtworkResolver.shared.enrichEntries(rawEntries)
        let entries = resolved.entries

        if style == "poster" {
            return Self.makeFixedSectionedContent(
                entries: entries,
                language: language,
                isKids: isKids,
                showSmartRecs: showSmartRecs,
                showTVGuide: showTVGuide,
                fallbackURL: bundledFallbackURL,
                liveFallbackURL: bundledLiveFallbackURL
            )
        }

        if let carousel = Self.makeCinematicSpotlightContent(
            entries: entries,
            language: language,
            showSmartRecs: showSmartRecs,
            fallbackURL: bundledFallbackURL
        ) {
            return carousel
        }
        if let quickSection = Self.makeQuickJumpCollection(
            language: language,
            isKids: isKids,
            showSmartRecs: showSmartRecs,
            showTVGuide: showTVGuide,
            fallbackURL: bundledFallbackURL,
            liveFallbackURL: bundledLiveFallbackURL
        ) {
            return TVTopShelfSectionedContent(sections: [quickSection])
        }
        return nil
    }

    // MARK: - Mode 1 (Default): "Up Next Shelf" — Fixed Activity-First Sectioned Shelf (Uniform `.poster` Cards)

    private static func makeFixedSectionedContent(
        entries: [TopShelfEntry],
        language: AppLanguage,
        isKids: Bool,
        showSmartRecs: Bool,
        showTVGuide: Bool,
        fallbackURL: URL?,
        liveFallbackURL: URL?
    ) -> TVTopShelfSectionedContent? {
        var sections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = []

        // 1. Up Next (Continue Watching + New Episodes)
        let upNext = entries.filter { ($0.group ?? "") == "continue" && $0.isLive != true }
        if let col = makeCollection(
            sectionKey: "upnext",
            title: L10n.t("Up Next", language: language),
            entries: upNext,
            shape: .poster,
            preferBackdrop: false,
            filterToHTTPSWhenPossible: false,
            fallbackURL: fallbackURL
        ) {
            sections.append(col)
        }

        // 2. Live Now (Recently Played Live + Favourite Live — `.square` 608x608pt matches `.poster` height and fits 1:1 network icons with zero zoom)
        let liveNow = entries.filter { ($0.group ?? "") == "live" || $0.isLive == true }
        if let col = makeCollection(
            sectionKey: "live",
            title: L10n.t("Live Now", language: language),
            entries: liveNow,
            shape: .square,
            preferBackdrop: false,
            filterToHTTPSWhenPossible: false,
            fallbackURL: liveFallbackURL
        ) {
            sections.append(col)
        }

        // 3. My List (merged Watch Later + non-live Favourites, deduped preserving order — never drop saved items lacking HTTPS art)
        var seenMyList: Set<String> = []
        let myList = entries.filter { entry in
            let g = entry.group ?? ""
            guard (g == "watchLater" || g == "favourites"), entry.isLive != true else { return false }
            return seenMyList.insert(entry.id).inserted
        }
        if let col = makeCollection(
            sectionKey: "mylist",
            title: L10n.t("My List", language: language),
            entries: myList,
            shape: .poster,
            preferBackdrop: false,
            filterToHTTPSWhenPossible: false,
            fallbackURL: fallbackURL
        ) {
            sections.append(col)
        }

        // 4. Picked for You (opt-in only when Smart Recommendations is enabled)
        if showSmartRecs {
            let picked = entries.filter {
                let g = $0.group ?? "featured"
                return g == "picked" || g == "featured"
            }
            if let col = makeCollection(
                sectionKey: "picked",
                title: L10n.t("Picked for You", language: language),
                entries: picked,
                shape: .poster,
                preferBackdrop: false,
                filterToHTTPSWhenPossible: true,
                fallbackURL: fallbackURL
            ) {
                sections.append(col)
            }
        }

        // 5. Quick Jump only when personal shelves are empty
        if sections.isEmpty,
           let quickCol = makeQuickJumpCollection(
               language: language,
               isKids: isKids,
               showSmartRecs: showSmartRecs,
               showTVGuide: showTVGuide,
               fallbackURL: fallbackURL,
               liveFallbackURL: liveFallbackURL
           ) {
            sections.append(quickCol)
        }

        guard !sections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: sections)
    }

    private static func makeCollection(
        sectionKey: String,
        title: String,
        entries: [TopShelfEntry],
        shape: TVTopShelfSectionedItem.ImageShape,
        preferBackdrop: Bool,
        filterToHTTPSWhenPossible: Bool,
        fallbackURL: URL?
    ) -> TVTopShelfItemCollection<TVTopShelfSectionedItem>? {
        guard !entries.isEmpty else { return nil }

        // Avoid showing generic blue play-button placeholders on Top Shelf when verified HTTPS posters exist
        let resolvedEntries: [TopShelfEntry]
        if filterToHTTPSWhenPossible {
            let withHTTPS = entries.filter {
                if preferBackdrop {
                    return TopShelfEntry.headBoardSafeImageURL($0.backdropURL) != nil
                        || TopShelfEntry.headBoardSafeImageURL($0.artworkURL) != nil
                }
                return TopShelfEntry.headBoardSafeImageURL($0.artworkURL) != nil
            }
            guard !withHTTPS.isEmpty else { return nil }
            resolvedEntries = withHTTPS
        } else {
            resolvedEntries = entries
        }

        let items: [TVTopShelfSectionedItem] = resolvedEntries.map { entry in
            // Never drop a 16:9 backdrop into a 2:3 `.poster` or 1:1 `.square` card — HeadBoard's scaleAspectFill would zoom it 1.8x–2.7x
            let preferredImage: URL?
            if preferBackdrop {
                preferredImage = TopShelfEntry.headBoardSafeImageURL(entry.backdropURL)
                    ?? TopShelfEntry.headBoardSafeImageURL(entry.artworkURL)
            } else {
                preferredImage = TopShelfEntry.headBoardSafeImageURL(entry.artworkURL)
            }
            let effectiveImage = preferredImage ?? fallbackURL
            // Prefix with sectionKey so an item in both Up Next & My List never collides in HeadBoard, and hash image URL for instant cache busting
            let baseID = "\(sectionKey)::\(entry.id)"
            let itemID = effectiveImage.map { "\(baseID)#\(Self.imageCacheToken(for: $0))" } ?? baseID
            let item = TVTopShelfSectionedItem(identifier: itemID)
            if entry.isLive == true,
               let liveShow = entry.statusText,
               !liveShow.isEmpty,
               liveShow.uppercased() != "LIVE NOW" {
                item.title = "\(entry.title) · \(liveShow)"
            } else if let status = entry.statusText, !status.isEmpty, entry.group == "continue", entry.playbackProgress == nil {
                // New Episode Radar badge (e.g. "Andor · +2 NEW")
                item.title = "\(entry.title) · \(status)"
            } else {
                item.title = entry.title
            }
            item.imageShape = shape
            if let progress = entry.playbackProgress, progress > 0.02, progress < 0.98 {
                item.playbackProgress = progress
            }
            item.playAction = TVTopShelfAction(url: entry.playURL)
            item.displayAction = TVTopShelfAction(url: entry.displayURL ?? entry.playURL)

            if let imageURL = effectiveImage {
                item.setImageURL(imageURL, for: .screenScale1x)
                item.setImageURL(imageURL, for: .screenScale2x)
            }
            return item
        }

        let collection = TVTopShelfItemCollection(items: items)
        collection.title = title
        return collection
    }

    private static func makeQuickJumpCollection(
        language: AppLanguage,
        isKids: Bool,
        showSmartRecs: Bool,
        showTVGuide: Bool,
        fallbackURL: URL?,
        liveFallbackURL: URL?
    ) -> TVTopShelfItemCollection<TVTopShelfSectionedItem>? {
        struct QuickSpec {
            let id: String
            let title: String
            let resource: String
            let action: TopShelfPlayPayload.Action
            let section: LibrarySection?
            let hubID: String?
        }

        var specs: [QuickSpec] = [
            QuickSpec(
                id: "quick-live-tv",
                title: L10n.t("Live TV", language: language),
                resource: "TopShelfLiveFallback",
                action: .openSection,
                section: .live,
                hubID: nil
            ),
            QuickSpec(
                id: "quick-movies",
                title: L10n.t("Movies", language: language),
                resource: "TopShelfWelcome",
                action: .openSection,
                section: .movies,
                hubID: nil
            ),
            QuickSpec(
                id: "quick-series",
                title: L10n.t("Series", language: language),
                resource: "TopShelfWelcome",
                action: .openSection,
                section: .series,
                hubID: nil
            )
        ]
        if showTVGuide && !isKids {
            specs.append(
                QuickSpec(
                    id: "quick-tv-guide",
                    title: L10n.t("TV Guide", language: language),
                    resource: "TopShelfQuickTVGuide",
                    action: .openTVGuide,
                    section: nil,
                    hubID: nil
                )
            )
        }
        specs.append(
            QuickSpec(
                id: "quick-search",
                title: L10n.t("Search", language: language),
                resource: "TopShelfQuickSearch",
                action: .openSearch,
                section: nil,
                hubID: nil
            )
        )
        if showSmartRecs {
            specs.append(
                QuickSpec(
                    id: "quick-play-something",
                    title: L10n.t("Play Something", language: language),
                    resource: "TopShelfQuickPlaySomething",
                    action: .playSomething,
                    section: nil,
                    hubID: nil
                )
            )
        }

        let items: [TVTopShelfSectionedItem] = specs.compactMap { spec in
            guard let url = TopShelfPlayPayload.makeQuickURL(
                action: spec.action,
                section: spec.section,
                hubID: spec.hubID
            ) else { return nil }
            let item = TVTopShelfSectionedItem(identifier: spec.id)
            item.title = spec.title
            item.imageShape = .square
            item.playAction = TVTopShelfAction(url: url)
            item.displayAction = TVTopShelfAction(url: url)
            let imgURL = Bundle.main.url(forResource: spec.resource, withExtension: "jpg")
                ?? (spec.section == .live ? liveFallbackURL : fallbackURL)
            if let imgURL {
                item.setImageURL(imgURL, for: .screenScale1x)
                item.setImageURL(imgURL, for: .screenScale2x)
            }
            return item
        }
        guard !items.isEmpty else { return nil }
        let collection = TVTopShelfItemCollection(items: items)
        collection.title = L10n.t("Quick Jump", language: language)
        return collection
    }

    // MARK: - Mode 2: "Cinematic Spotlight" — Clean Full-Bleed `.actions` Hero Carousel

    private static func makeCinematicSpotlightContent(
        entries: [TopShelfEntry],
        language: AppLanguage,
        showSmartRecs: Bool,
        fallbackURL: URL?
    ) -> TVTopShelfCarouselContent? {
        let filteredEntries = showSmartRecs
            ? entries
            : entries.filter {
                let g = $0.group ?? "featured"
                return g != "picked" && g != "featured"
            }
        guard !filteredEntries.isEmpty else { return nil }

        // Fixed priority order: Up Next → Live Now → My List → Picked for You
        let groupRank: (TopShelfEntry) -> Int = { entry in
            switch entry.group ?? "featured" {
            case "continue": return 0
            case "live": return 1
            case "watchLater", "favourites": return 2
            default: return 3
            }
        }

        let ordered = filteredEntries.sorted { lhs, rhs in
            let lg = groupRank(lhs)
            let rg = groupRank(rhs)
            if lg != rg { return lg < rg }
            let lbd = TopShelfEntry.headBoardSafeImageURL(lhs.backdropURL) != nil ? 1 : 0
            let rbd = TopShelfEntry.headBoardSafeImageURL(rhs.backdropURL) != nil ? 1 : 0
            if lbd != rbd { return lbd > rbd }
            let lart = TopShelfEntry.headBoardSafeImageURL(lhs.artworkURL) != nil ? 1 : 0
            let rart = TopShelfEntry.headBoardSafeImageURL(rhs.artworkURL) != nil ? 1 : 0
            return lart > rart
        }

        var seenCarouselIDs: Set<String> = []
        let dedupedOrdered = ordered.filter { seenCarouselIDs.insert($0.id).inserted }
        let httpsSlides = dedupedOrdered.filter {
            TopShelfEntry.headBoardSafeImageURL($0.backdropURL) != nil
                || TopShelfEntry.headBoardSafeImageURL($0.artworkURL) != nil
        }
        let chosenSlides = Array((httpsSlides.isEmpty ? dedupedOrdered : httpsSlides).prefix(7))

        var carouselItems: [TVTopShelfCarouselItem] = []
        for entry in chosenSlides {
            let imageURL = TopShelfEntry.headBoardSafeImageURL(entry.backdropURL)
                ?? TopShelfEntry.headBoardSafeImageURL(entry.artworkURL)
                ?? fallbackURL
            let itemID = imageURL.map { "\(entry.id)#\(Self.imageCacheToken(for: $0))" } ?? entry.id
            let item = TVTopShelfCarouselItem(identifier: itemID)
            item.title = entry.title
            var badgeParts: [String] = [entry.contextTitle]
            if let rating = entry.ratingText, !rating.isEmpty, !entry.contextTitle.contains("★") {
                badgeParts.append(rating)
            }
            item.contextTitle = badgeParts.joined(separator: " · ")
            item.mediaOptions = Self.mediaOptions(from: entry.qualityTags)
            item.playAction = TVTopShelfAction(url: entry.playURL)
            if let displayURL = entry.displayURL {
                item.displayAction = TVTopShelfAction(url: displayURL)
            }

            if let imageURL {
                item.setImageURL(imageURL, for: .screenScale1x)
                item.setImageURL(imageURL, for: .screenScale2x)
            }
            carouselItems.append(item)
        }

        guard !carouselItems.isEmpty else { return nil }
        return TVTopShelfCarouselContent(style: .actions, items: carouselItems)
    }

    private static func mediaOptions(from tags: [String]?) -> TVTopShelfCarouselItem.MediaOptions {
        guard let tags, !tags.isEmpty else { return [] }
        var options: TVTopShelfCarouselItem.MediaOptions = []
        if tags.contains("4K") {
            options.insert(.videoResolution4K)
        } else if tags.contains("HD") {
            options.insert(.videoResolutionHD)
        }
        if tags.contains("DV") {
            options.insert(.videoColorSpaceDolbyVision)
        } else if tags.contains("HDR") {
            options.insert(.videoColorSpaceHDR)
        }
        if tags.contains("ATMOS") {
            options.insert(.audioDolbyAtmos)
        }
        return options
    }

    private static func imageCacheToken(for url: URL) -> String {
        // FNV-1a 32-bit hash + v4 salt so HeadBoard immediately invalidates previously cached grey/zoomed bitmaps
        var hash: UInt32 = 2_166_136_261
        for byte in url.absoluteString.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16_777_619
        }
        return "v4-" + String(hash, radix: 16)
    }

    private static func cleanupLegacyCacheFiles() {
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: cachesDir, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.lastPathComponent.hasPrefix("ozotv-hero-") || file.lastPathComponent == "topshelf-diag.txt" {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
