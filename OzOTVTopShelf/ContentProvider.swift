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
        let rawEntries = Array((snapshot?.items ?? []).prefix(18))

        // tvOS HeadBoard enforces ATS (HTTPS) for remote images and reads local files only from Bundle.main.
        let bundledFallbackURL = Bundle.main.url(forResource: "TopShelfWelcome", withExtension: "jpg")
        let bundledLiveFallbackURL = Bundle.main.url(forResource: "TopShelfLiveFallback", withExtension: "jpg") ?? bundledFallbackURL

        // Empty / First-Run state: render crisp branded Quick Jump cards instead of a single generic slide
        if rawEntries.isEmpty {
            if let quickSection = Self.makeQuickJumpCollection(language: language, isKids: isKids, fallbackURL: bundledFallbackURL) {
                return TVTopShelfSectionedContent(sections: [quickSection])
            }
            return nil
        }

        // Self-healing HTTPS artwork rescue inside the extension so even cold/un-enriched snapshots render real title posters
        let resolved = await TopShelfArtworkResolver.shared.enrichEntries(rawEntries)
        let entries = resolved.entries
        if resolved.didChange, var updatedSnapshot = snapshot {
            updatedSnapshot.items = entries
            updatedSnapshot.updatedAt = Date()
            SharedTopShelfStore.save(updatedSnapshot)
        }

        let hour = Calendar.current.component(.hour, from: Date())
        let isDaytime = (6..<18).contains(hour)

        if style == "poster" {
            return Self.makeAdaptiveSectionedContent(
                entries: entries,
                language: language,
                isDaytime: isDaytime,
                isKids: isKids,
                fallbackURL: bundledFallbackURL,
                liveFallbackURL: bundledLiveFallbackURL
            )
        }

        return Self.makeCinematicSpotlightContent(
            entries: entries,
            language: language,
            isDaytime: isDaytime,
            fallbackURL: bundledFallbackURL
        )
    }

    // MARK: - Mode 1 (Default): "Up Next Shelf" — Time-Adaptive Mixed-Shape Sectioned Shelf

    private static func makeAdaptiveSectionedContent(
        entries: [TopShelfEntry],
        language: AppLanguage,
        isDaytime: Bool,
        isKids: Bool,
        fallbackURL: URL?,
        liveFallbackURL: URL?
    ) -> TVTopShelfSectionedContent? {
        enum SectionKind {
            case upNext
            case picked
            case liveNow
            case quickJump
            case watchLater
            case favourites
        }

        // Smart Adaptive Time-of-Day + Profile Ordering
        let order: [SectionKind]
        if isKids {
            order = isDaytime
                ? [.upNext, .picked, .quickJump, .watchLater, .favourites]
                : [.upNext, .picked, .watchLater, .favourites, .quickJump]
        } else if isDaytime {
            // Daytime: quick resume, live channels/news, instant Quick Jump, then picks
            order = [.upNext, .liveNow, .quickJump, .picked, .watchLater, .favourites]
        } else {
            // Prime Time / Evening: Up Next + New Episodes → Taste Movie Night Picks → Live Now → Quick Jump
            order = [.upNext, .picked, .liveNow, .quickJump, .watchLater, .favourites]
        }

        var sections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = []
        for kind in order {
            switch kind {
            case .upNext:
                let matched = entries.filter { ($0.group ?? "") == "continue" && $0.isLive != true }
                let allHaveBackdrops = !matched.isEmpty && matched.allSatisfy { TopShelfEntry.headBoardSafeImageURL($0.backdropURL) != nil }
                if let col = makeCollection(
                    title: L10n.t("Up Next", language: language),
                    entries: matched,
                    shape: allHaveBackdrops ? .hdtv : .poster,
                    preferBackdrop: allHaveBackdrops,
                    filterToHTTPSWhenPossible: false,
                    fallbackURL: fallbackURL
                ) {
                    sections.append(col)
                }

            case .picked:
                let matched = entries.filter {
                    let g = $0.group ?? "featured"
                    return g == "picked" || g == "featured"
                }
                if let col = makeCollection(
                    title: L10n.t("Picked for You", language: language),
                    entries: matched,
                    shape: .poster,
                    preferBackdrop: false,
                    filterToHTTPSWhenPossible: true,
                    fallbackURL: fallbackURL
                ) {
                    sections.append(col)
                }

            case .liveNow:
                let matched = entries.filter { ($0.group ?? "") == "live" || $0.isLive == true }
                if let col = makeCollection(
                    title: L10n.t("Live Now", language: language),
                    entries: matched,
                    shape: .hdtv,
                    preferBackdrop: true,
                    filterToHTTPSWhenPossible: false,
                    fallbackURL: liveFallbackURL
                ) {
                    sections.append(col)
                }

            case .quickJump:
                if let quickCol = makeQuickJumpCollection(language: language, isKids: isKids, fallbackURL: fallbackURL) {
                    sections.append(quickCol)
                }

            case .watchLater:
                let matched = entries.filter { ($0.group ?? "") == "watchLater" }
                if let col = makeCollection(
                    title: L10n.t("Watch Later", language: language),
                    entries: matched,
                    shape: .poster,
                    preferBackdrop: false,
                    filterToHTTPSWhenPossible: true,
                    fallbackURL: fallbackURL
                ) {
                    sections.append(col)
                }

            case .favourites:
                let matched = entries.filter { ($0.group ?? "") == "favourites" && $0.isLive != true }
                if let col = makeCollection(
                    title: L10n.t("Favourites", language: language),
                    entries: matched,
                    shape: .poster,
                    preferBackdrop: false,
                    filterToHTTPSWhenPossible: true,
                    fallbackURL: fallbackURL
                ) {
                    sections.append(col)
                }
            }
        }

        guard !sections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: sections)
    }

    private static func makeCollection(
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
                TopShelfEntry.headBoardSafeImageURL($0.artworkURL) != nil
                    || TopShelfEntry.headBoardSafeImageURL($0.backdropURL) != nil
            }
            guard !withHTTPS.isEmpty else { return nil }
            resolvedEntries = withHTTPS
        } else {
            resolvedEntries = entries
        }

        let items: [TVTopShelfSectionedItem] = resolvedEntries.map { entry in
            let preferredImage: URL?
            if preferBackdrop {
                preferredImage = TopShelfEntry.headBoardSafeImageURL(entry.backdropURL)
                    ?? TopShelfEntry.headBoardSafeImageURL(entry.artworkURL)
            } else {
                preferredImage = TopShelfEntry.headBoardSafeImageURL(entry.artworkURL)
                    ?? TopShelfEntry.headBoardSafeImageURL(entry.backdropURL)
            }
            let effectiveImage = preferredImage ?? fallbackURL
            // Include a deterministic image-URL hash in the item identifier so tvOS HeadBoard immediately invalidates any previously cached fallback bitmap
            let itemID = effectiveImage.map { "\(entry.id)#\(Self.imageCacheToken(for: $0))" } ?? entry.id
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
        fallbackURL: URL?
    ) -> TVTopShelfItemCollection<TVTopShelfSectionedItem>? {
        struct QuickSpec {
            let id: String
            let title: String
            let resource: String
            let action: TopShelfPlayPayload.Action
            let hubID: String?
        }

        var specs: [QuickSpec] = [
            QuickSpec(
                id: "quick-play-something",
                title: L10n.t("Play Something", language: language),
                resource: "TopShelfQuickPlaySomething",
                action: .playSomething,
                hubID: nil
            )
        ]
        if !isKids {
            specs.append(
                QuickSpec(
                    id: "quick-tv-guide",
                    title: L10n.t("TV Guide", language: language),
                    resource: "TopShelfQuickTVGuide",
                    action: .openTVGuide,
                    hubID: nil
                )
            )
            specs.append(
                QuickSpec(
                    id: "quick-4k-hub",
                    title: "4K Cinema",
                    resource: "TopShelfQuick4KHub",
                    action: .openHub,
                    hubID: "cinema-4k"
                )
            )
        }
        specs.append(
            QuickSpec(
                id: "quick-search",
                title: L10n.t("Search", language: language),
                resource: "TopShelfQuickSearch",
                action: .openSearch,
                hubID: nil
            )
        )

        let items: [TVTopShelfSectionedItem] = specs.compactMap { spec in
            guard let url = TopShelfPlayPayload.makeQuickURL(action: spec.action, hubID: spec.hubID) else { return nil }
            let item = TVTopShelfSectionedItem(identifier: spec.id)
            item.title = spec.title
            item.imageShape = .square
            item.playAction = TVTopShelfAction(url: url)
            item.displayAction = TVTopShelfAction(url: url)
            if let imgURL = Bundle.main.url(forResource: spec.resource, withExtension: "jpg") ?? fallbackURL {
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
        isDaytime: Bool,
        fallbackURL: URL?
    ) -> TVTopShelfCarouselContent? {
        // Time-of-day prioritized 7-slide showcase, preferring verified HTTPS 16:9 backdrops first
        let groupRank: (TopShelfEntry) -> Int = { entry in
            let g = entry.group ?? "featured"
            if isDaytime {
                switch g {
                case "continue": return 0
                case "live": return 1
                case "picked", "featured": return 2
                case "watchLater": return 3
                default: return 4
                }
            } else {
                switch g {
                case "continue": return 0
                case "picked", "featured": return 1
                case "live": return 2
                case "watchLater": return 3
                default: return 4
                }
            }
        }

        let ordered = entries.sorted { lhs, rhs in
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

        let httpsSlides = ordered.filter {
            TopShelfEntry.headBoardSafeImageURL($0.backdropURL) != nil
                || TopShelfEntry.headBoardSafeImageURL($0.artworkURL) != nil
        }
        let chosenSlides = Array((httpsSlides.isEmpty ? ordered : httpsSlides).prefix(7))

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
        // FNV-1a 32-bit hash so identifier changes whenever an entry upgrades from fallback to real title art
        var hash: UInt32 = 2_166_136_261
        for byte in url.absoluteString.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16_777_619
        }
        return String(hash, radix: 16)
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
