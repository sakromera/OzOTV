import Foundation

nonisolated enum UITestLaunchConfig {
    static var isEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-UITestMode")
        #else
        false
        #endif
    }

    static var enableDiscover: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("-UITestEnableDiscover")
    }

    static var simulateLaunchSplash: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("-UITestWithSplash")
    }

    static var slowDiscover: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("-UITestSlowDiscover")
    }

    static var skipContinueWatching: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("-UITestNoHistory")
    }

    static var finishedSeriesGainsEpisode: Bool {
        isEnabled && ProcessInfo.processInfo.arguments.contains("-UITestFinishedSeriesGainsEpisode")
    }
}

nonisolated enum UITestCatalog {
    static var providerName: String { "UI Test TV" }

    static let liveCategories = makeCategories(prefix: "live", name: "Live")
    static let movieCategories = makeCategories(prefix: "movie", name: "Movies")
    static let seriesCategories = makeCategories(prefix: "series", name: "Series")

    static let liveItems = makeItems(perCategory: 6) { category, item, index in
        let id = "uitest-live-ch-\(category)-\(item)"
        let source = DemoCatalog.liveItems[index % DemoCatalog.liveItems.count]
        return StreamItem(
            id: id,
            name: "Cat \(category) Channel \(item)",
            streamID: id,
            categoryID: "uitest-live-cat-\(category)",
            directSource: source.directSource
        )
    }

    static let movieItems = makeItems(perCategory: 10) { category, item, index in
        let id = "uitest-movie-\(category)-\(item)"
        let source = DemoCatalog.movieItems[index % DemoCatalog.movieItems.count]
        return StreamItem(
            id: id,
            name: "Cat \(category) Movie \(item) (2024)",
            streamID: id,
            categoryID: "uitest-movie-cat-\(category)",
            containerExtension: source.containerExtension,
            directSource: source.directSource,
            artwork: nil,
            backdrop: nil,
            rating: 7.5 + Double(index % 20) * 0.1,
            releaseYear: 2024
        )
    }

    static let seriesItems = makeItems(perCategory: 8) { category, item, index in
        let id = "uitest-series-\(category)-\(item)"
        return StreamItem(
            id: id,
            name: "Cat \(category) Series \(item) (2024)",
            streamID: id,
            categoryID: "uitest-series-cat-\(category)",
            rating: 8.0 + Double(index % 15) * 0.1,
            releaseYear: 2024
        )
    }

    static func seriesDetails(for seriesID: String) -> SeriesDetails? {
        guard let series = seriesItems.first(where: { $0.id == seriesID }) else { return nil }
        let episodes = (1...3).map { number in
            let id = "\(seriesID)-ep-\(twoDigits(number))"
            let source = DemoCatalog.movieItems[(number - 1) % DemoCatalog.movieItems.count]
            return StreamItem(
                id: id,
                name: "Episode \(twoDigits(number))",
                streamID: id,
                categoryID: series.categoryID,
                containerExtension: source.containerExtension,
                episodeNumber: number,
                directSource: source.directSource
            )
        }
        return SeriesDetails(
            info: SeriesMetadata(
                name: series.name,
                plot: "A team of explorers investigates strange signals from a distant planet.",
                genre: "Action, Sci-Fi",
                releaseDate: "2024"
            ),
            episodes: ["1": episodes]
        )
    }

    static func movieDetails(for movieID: String) -> MediaInfoDetails? {
        guard let movie = movieItems.first(where: { $0.id == movieID }) else { return nil }
        return MediaInfoDetails(
            title: movie.name,
            plot: "A pilot races to bring a research crew home before their ship loses power.",
            genre: "Action, Sci-Fi",
            releaseYear: "2024",
            rating: "8.4",
            duration: "1h 45m",
            sources: [providerName]
        )
    }

    static var seedWatchHistory: [WatchHistoryEntry] {
        [1800.0, 1080.0].enumerated().map { index, position in
            WatchHistoryEntry(
                section: .movies,
                item: movieItems[index],
                episode: nil,
                seasonNumber: nil,
                positionSeconds: position,
                durationSeconds: 5400,
                watchedAt: seedDate.addingTimeInterval(-60 * Double(index))
            )
        }
    }

    static let finishedSeries = seriesItems[8]

    /// Watched through episode 2 back when that was the last one; the catalog now has 3 episodes.
    static var seedFinishedSeriesEntry: WatchHistoryEntry {
        let episodes = seriesDetails(for: finishedSeries.id)?.allEpisodes ?? []
        return WatchHistoryEntry(
            section: .series,
            item: finishedSeries,
            episode: episodes[1],
            seasonNumber: "1",
            positionSeconds: 2600,
            durationSeconds: 2700,
            watchedAt: seedDate.addingTimeInterval(-600),
            completedEpisodeIDs: [episodes[0].id, episodes[1].id]
        )
    }

    static var seedFavourites: [FavouriteEntry] {
        [
            FavouriteEntry(section: .live, item: liveItems[0], addedAt: seedDate),
            FavouriteEntry(section: .movies, item: movieItems[2], addedAt: seedDate.addingTimeInterval(-60)),
            FavouriteEntry(section: .series, item: seriesItems[0], addedAt: seedDate.addingTimeInterval(-120))
        ]
    }

    private static let seedDate = Date(timeIntervalSince1970: 1_704_067_200)
    private static let categoryNumbers = 1...15

    private static func makeCategories(prefix: String, name: String) -> [ProviderCategory] {
        categoryNumbers.map { number in
            let suffix = twoDigits(number)
            return ProviderCategory(id: "uitest-\(prefix)-cat-\(suffix)", name: "\(name) Cat \(suffix)")
        }
    }

    private static func makeItems(
        perCategory: Int,
        _ build: (_ category: String, _ item: String, _ index: Int) -> StreamItem
    ) -> [StreamItem] {
        categoryNumbers.flatMap { category in
            let categorySuffix = twoDigits(category)
            return (1...perCategory).map { item in
                build(categorySuffix, twoDigits(item), (category - 1) * perCategory + item - 1)
            }
        }
    }

    private static func twoDigits(_ number: Int) -> String {
        number < 10 ? "0\(number)" : "\(number)"
    }
}
