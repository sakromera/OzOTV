import Foundation
import TVServices

@objc(ContentProvider)
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        Self.cleanupLegacyCacheFiles()

        let snapshot = SharedTopShelfStore.load()
        let language = (snapshot?.languageCode.flatMap(AppLanguage.init(rawValue:)) ?? .system).resolved()
        let style = snapshot?.style ?? "poster"

        let entries: [TopShelfEntry]
        if let items = snapshot?.items, !items.isEmpty {
            entries = Array(items.prefix(12))
        } else if let fallbackURL = URL(string: "ozotv://open") {
            entries = [
                TopShelfEntry(
                    id: "ozotv-welcome",
                    title: "OzOTV",
                    contextTitle: "\(L10n.t("Live TV", language: language)) · \(L10n.t("Movies", language: language)) · \(L10n.t("Series", language: language))",
                    summary: "Stream your channels, cinema movies, and series with instant resume, live previews, and 6 languages.",
                    artworkURL: nil,
                    previewVideoURL: nil,
                    playURL: fallbackURL,
                    displayURL: nil,
                    snapshotJPEG: nil
                )
            ]
        } else {
            return nil
        }

        // tvOS HeadBoard cannot read file:// URLs inside an extension's Library/Caches sandbox
        // and enforces HTTPS (ATS) for remote images; always prefer HTTPS backdrops/artwork or Bundle.main fallback.
        let bundledFallbackURL = Bundle.main.url(forResource: "TopShelfWelcome", withExtension: "jpg")

        if style == "poster" && entries.first?.id != "ozotv-welcome" {
            return Self.makeSectionedContent(entries: entries, language: language, fallbackURL: bundledFallbackURL)
        }

        var carouselItems: [TVTopShelfCarouselItem] = []
        for entry in entries {
            let item = TVTopShelfCarouselItem(identifier: entry.id)
            item.title = entry.title
            item.contextTitle = entry.contextTitle
            item.summary = entry.summary
            item.genre = entry.genre ?? entry.categoryName
            if let duration = entry.durationSeconds, duration > 0 {
                item.duration = duration
            }
            if let year = entry.releaseYear {
                var comps = DateComponents()
                comps.year = year
                comps.month = 1
                comps.day = 1
                item.creationDate = Calendar(identifier: .gregorian).date(from: comps)
            }
            item.mediaOptions = Self.mediaOptions(from: entry.qualityTags)
            item.namedAttributes = Self.namedAttributes(for: entry, language: language)
            item.playAction = TVTopShelfAction(url: entry.playURL)
            if let displayURL = entry.displayURL {
                item.displayAction = TVTopShelfAction(url: displayURL)
            }
            // Do not set previewVideoURL to raw IPTV streams (AVPlayer renders black on non-HLS/cleartext streams and consumes provider slots)

            let imageURL = Self.headBoardSafeImageURL(entry.backdropURL)
                ?? Self.headBoardSafeImageURL(entry.artworkURL)
                ?? bundledFallbackURL
            if let imageURL {
                item.setImageURL(imageURL, for: .screenScale1x)
                item.setImageURL(imageURL, for: .screenScale2x)
            }
            carouselItems.append(item)
        }

        guard !carouselItems.isEmpty else { return nil }
        return TVTopShelfCarouselContent(style: .details, items: carouselItems)
    }

    private static func makeSectionedContent(
        entries: [TopShelfEntry],
        language: AppLanguage,
        fallbackURL: URL?
    ) -> TVTopShelfSectionedContent? {
        let groupOrder: [(key: String, title: String)] = [
            ("continue", L10n.t("Continue Watching", language: language)),
            ("watchLater", L10n.t("Watch Later", language: language)),
            ("favourites", L10n.t("Favourites", language: language)),
            ("featured", L10n.t("Featured", language: language))
        ]

        var sections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = []
        for group in groupOrder {
            let matched = entries.filter { ($0.group ?? "featured") == group.key }
            guard !matched.isEmpty else { continue }
            let items: [TVTopShelfSectionedItem] = matched.map { entry in
                let item = TVTopShelfSectionedItem(identifier: entry.id)
                item.title = entry.title
                item.imageShape = (entry.isLive == true) ? .hdtv : .poster
                if let progress = entry.playbackProgress, progress > 0.02, progress < 0.98 {
                    item.playbackProgress = progress
                }
                item.playAction = TVTopShelfAction(url: entry.playURL)
                item.displayAction = TVTopShelfAction(url: entry.displayURL ?? entry.playURL)
                // Poster Shelf uses crisp 2:3 vertical posters first (16:9 backdrop for Live TV)
                let preferredImage = (entry.isLive == true)
                    ? (Self.headBoardSafeImageURL(entry.backdropURL) ?? Self.headBoardSafeImageURL(entry.artworkURL))
                    : (Self.headBoardSafeImageURL(entry.artworkURL) ?? Self.headBoardSafeImageURL(entry.backdropURL))
                if let imageURL = preferredImage ?? fallbackURL {
                    item.setImageURL(imageURL, for: .screenScale1x)
                    item.setImageURL(imageURL, for: .screenScale2x)
                }
                return item
            }
            let collection = TVTopShelfItemCollection(items: items)
            collection.title = group.title
            sections.append(collection)
        }

        guard !sections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: sections)
    }

    private static func headBoardSafeImageURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        if scheme == "https" { return url }
        if scheme == "http" {
            // HeadBoard enforces ATS (HTTPS); upgrade known HTTPS-capable image CDNs
            if host.contains("tmdb.org")
                || host.contains("media-amazon.com")
                || host.contains("imdb.com")
                || host.contains("imgur.com")
                || host.contains("wikimedia.org")
                || host.contains("wikipedia.org") {
                var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                comps?.scheme = "https"
                return comps?.url
            }
        }
        return nil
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

    private static func namedAttributes(for entry: TopShelfEntry, language: AppLanguage) -> [TVTopShelfNamedAttribute] {
        var attributes: [TVTopShelfNamedAttribute] = []
        if let rating = entry.ratingText, !rating.isEmpty {
            attributes.append(TVTopShelfNamedAttribute(name: L10n.t("Rating", language: language), values: [rating]))
        }
        if let cast = entry.cast, !cast.isEmpty {
            attributes.append(TVTopShelfNamedAttribute(name: L10n.t("Starring", language: language), values: Array(cast.prefix(3))))
        }
        if let director = entry.director, !director.isEmpty {
            attributes.append(TVTopShelfNamedAttribute(name: L10n.t("Director", language: language), values: [director]))
        }
        if let status = entry.statusText, !status.isEmpty {
            let label = L10n.t(entry.isLive == true ? "Broadcast" : "Progress", language: language)
            attributes.append(TVTopShelfNamedAttribute(name: label, values: [status]))
        } else if let category = entry.categoryName, !category.isEmpty, category != entry.genre {
            attributes.append(TVTopShelfNamedAttribute(name: L10n.t("Category", language: language), values: [category]))
        }
        return Array(attributes.prefix(4))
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
