import Foundation

/// Checks the Android sync format against the code the iPhone and Apple TV apps use. Run by check_sync_with_apple.sh.
@main
enum SyncInterop {
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    static let credentials = ProviderCredentials(server: "http://TV.example.com:8080", username: "Alice", password: "x")
    static let show = StreamItem(id: "55", name: "Show", streamID: "55", categoryID: "9", artwork: URL(string: "https://img.example.com/a.jpg"), rating: 8.5)
    static let e1 = StreamItem(id: "551", name: "One", streamID: "551", containerExtension: "mkv", episodeNumber: 1)
    static let e2 = StreamItem(id: "552", name: "Two", streamID: "552", containerExtension: "mkv", episodeNumber: 2)
    static let movie = StreamItem(id: "77", name: "Movie", streamID: "77")

    static func main() throws {
        let path = URL(fileURLWithPath: CommandLine.arguments[2])
        CommandLine.arguments[1] == "write" ? try write(to: path) : try read(from: path)
    }

    static func write(to path: URL) throws {
        var series = WatchHistoryEntry(section: .series, item: show, episode: e2, seasonNumber: "1", positionSeconds: 0, durationSeconds: 0, watchedAt: t0)
        series.completedEpisodeIDs = ["551"]
        series.episodeWatchedDates = ["551": t0]
        series.isQueuedNextEpisode = true
        series.queuedAt = t0.addingTimeInterval(60)
        let film = WatchHistoryEntry(section: .movies, item: movie, episode: nil, seasonNumber: nil, positionSeconds: 900, durationSeconds: 5400, watchedAt: t0)
        var taste = TasteProfile.default
        taste.watchedItemIDs = ["Series-90"]
        let snapshot = ProfileSyncSnapshot(
            taste: taste, watchHistory: [series, film], deletedHistoryIDs: ["Series-91": t0],
            favourites: .init(updatedAt: t0, value: [FavouriteEntry(section: .movies, item: movie, addedAt: t0)]),
            recentLive: .init(updatedAt: t0, value: LastChannelRecall(currentChannelID: "4", recentChannelIDs: ["4", "3"], channelTunedAt: ["4": t0, "3": t0.addingTimeInterval(-60)])),
            newEpisodeAlerts: .init(updatedAt: t0, value: [NewEpisodeAlert(seriesID: "55", seriesName: "Show", knownEpisodeCount: 1, latestEpisodeCount: 2, detectedAt: t0, episodeID: "552")])
        )
        var sara = UserProfile.mainDefault
        sara.id = "sara"
        sara.name = "Sara"
        var settings = SyncedSharedSettings()
        settings.updatedAt = t0
        settings.subtitleColor = "yellow"
        settings.appLanguage = "tr"
        let bundle = OzSyncBundle(
            accountKey: OzSyncAccountKey.make(from: credentials), deviceID: "tv", deviceName: "Living Room", generatedAt: t0,
            profiles: [.mainDefault, sara], profilesUpdatedAt: t0, deletedProfileIDs: [:],
            profileData: ["default": snapshot, "sara": ProfileSyncSnapshot()], sharedSettings: settings, epgConfig: SyncedEPGConfig()
        )
        print("Account key:", bundle.accountKey)
        // M3UParser's IDs, which SyncBundleTest.usesTheAppleIDsForPlaylists expects.
        let playlist = "#EXTM3U\n#EXTINF:-1 group-title=\"News é\",One\nhttp://x/1.ts\n#EXTINF:-1 group-title=\"VOD\",Film\nhttp://x/2.mp4\n"
        let parsed = M3UParser.parse(playlist)
        let ids = [parsed.live[0].id, parsed.liveCategories[0].id, parsed.movies[0].id, parsed.movieCategories[0].id]
        precondition(ids == ["m3u-1-db87b49a66d271f2", "m3u-Live-2ed651486569b650", "m3u-2-e377d14b50e5077f", "m3u-Movies-841cf551695969cc"], "Playlist IDs are \(ids)")
        try OzSyncFrameCodec.encode(NearbySyncEnvelope.encode(.syncExchange(OzSyncSeal.seal(bundle, for: credentials)!))!)!.write(to: path)
    }

    static func read(from path: URL) throws {
        guard case let .syncExchange(sealed) = NearbySyncEnvelope.decode(from: try Data(contentsOf: path)),
              let bundle = OzSyncSeal.open(sealed, for: credentials) else {
            preconditionFailure("The Apple code can't decode the Android message")
        }
        precondition(bundle.accountKey == OzSyncAccountKey.make(from: credentials), "Account keys differ")
        let data = bundle.profileData["default"]!
        precondition(data.watchHistory.count == 2, "Watch history was dropped: \(data.watchHistory.count)")
        let series = data.watchHistory.first { $0.id == "Series-55" }!
        precondition(series.episode?.id == "552" && series.seasonNumber == "1" && series.isQueuedNextEpisode, "Next episode differs")
        precondition(series.isEpisodeWatched("551") && !series.isEpisodeWatched("552"), "Watched episodes differ")
        precondition(series.item.artwork == show.artwork && series.item.rating == 8.5 && series.item.categoryID == "9", "Item fields differ")
        let film = data.watchHistory.first { $0.id == "Movies-77" }!
        precondition(film.positionSeconds == 900 && film.durationSeconds == 5400, "Position differs")
        precondition(abs(film.watchedAt.timeIntervalSince(t0.addingTimeInterval(180))) < 0.01, "Dates differ")
        precondition(data.favourites.value.map(\.id) == ["Movies-77"] && data.recentLive.value.recentChannelIDs == ["3"], "Lists differ")
        precondition(data.taste.watchedItemIDs == ["Movies-12"], "Watched titles differ")

        // An Apple TV with its own settings, lists and taste must keep them after a first sync with the car.
        var mine = ProfileSyncSnapshot()
        mine.taste.genres = ["Drama"]
        mine.taste.preferencesUpdatedAt = t0
        mine.hiddenCategoryKeys = .init(updatedAt: t0, value: ["Live-3"])
        var settings = SyncedSharedSettings()
        settings.subtitleColor = "yellow"
        settings.updatedAt = t0
        let tv = OzSyncBundle(
            accountKey: bundle.accountKey, deviceID: "tv", deviceName: "TV", generatedAt: t0, profiles: [.mainDefault], profilesUpdatedAt: t0,
            deletedProfileIDs: [:], profileData: ["default": mine], sharedSettings: settings, epgConfig: SyncedEPGConfig(updatedAt: t0, manualOverrides: ["1": "a"])
        )
        let merged = OzSyncMerger.merge(local: tv, remote: bundle).merged
        precondition(merged.sharedSettings == settings && merged.epgConfig == tv.epgConfig && merged.profiles == [.mainDefault], "Apple settings were changed")
        let after = merged.profileData["default"]!
        precondition(after.taste.genres == ["Drama"] && after.hiddenCategoryKeys == mine.hiddenCategoryKeys, "Apple lists were changed")
        precondition(after.watchHistory.count == 2 && after.favourites.value.count == 1, "Android data was not merged")

        guard case let .syncExchange(sealedGreeting) = NearbySyncEnvelope.decode(from: try Data(contentsOf: path.appendingPathExtension("greeting"))),
              let greeting = OzSyncSeal.open(sealedGreeting, for: credentials) else {
            preconditionFailure("The Apple code can't decode the Android greeting")
        }
        let greeted = OzSyncMerger.merge(local: tv, remote: greeting)
        precondition(!greeted.didChangeLocal && greeted.merged.deviceID == "tv" && greeted.merged.profileData == tv.profileData, "The greeting changed Apple data")
        print("The Apple code reads and merges the Android message correctly.")
    }
}
