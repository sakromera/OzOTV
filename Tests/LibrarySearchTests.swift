import Foundation
#if canImport(OzOTVCore)
@testable import OzOTVCore
#endif

// See README.md for the standalone unit test command.
@main
enum LibrarySearchTests {
    static func main() async throws {
        DiscoveryCoverageTests.run()
        try await PlaybackCoverageTests.run()
        try testDefaultProviderPortMigration()

        let live: [StreamItem] = try decode(#"""
        [
            {"stream_id": 1, "name": "Caf\u00e9 News", "category_id": 10},
            {"stream_id": 2, "name": "Other live", "category_id": 11}
        ]
        """#)
        let movies: [StreamItem] = try decode(#"""
        [
            {"stream_id": 1, "name": "Cafe Cinema", "category_id": "10"},
            {"stream_id": 3, "name": "Caf\u00e9 Story", "category_id": 20},
            {"stream_id": 4, "name": "Cafe Deep", "category_id": "30"},
            {"stream_id": 5, "name": "Cafe Sibling", "category_id": "40"},
            {"stream_id": 6, "name": "Unfiled Cafe"},
            {"stream_id": 7, "name": "No match", "category_id": "10"}
        ]
        """#)
        let series: [StreamItem] = try decode(#"""
        [{"series_id": 1, "name": "Cafe Chronicles", "category_id": "10"}]
        """#)
        let items: [LibrarySection: [StreamItem]] = [.live: live, .movies: movies, .series: series]

        func search(_ query: String, in scope: LibrarySearchScope = .library) -> [LibrarySearchResult] {
            scope.results(matching: query, items: items)
        }

        let global = search("cafe")
        precondition(global.count == 7, "Home must search titles in all three sections across all categories.")
        precondition(Set(global.map(\.section)) == Set(LibrarySection.allCases))
        precondition(Set(global.map(\.id)).count == global.count, "Provider IDs may overlap across sections.")
        precondition(search("  CAFE\n").map(\.id) == global.map(\.id), "Matching must ignore case, accents, and surrounding whitespace.")
        precondition(search("no such title").isEmpty)
        precondition(search("").isEmpty)
        precondition(search(" \n\t ").isEmpty)
        precondition(search("cafe", in: .section(.live)).map(\.item.id) == ["1"], "Live section search must include all Live categories.")
        precondition(search("cafe", in: .section(.movies)).map(\.item.id) == ["1", "3", "4", "5", "6"],
                     "Movies section search must include titles across every category in Movies.")
        precondition(search("cafe", in: .section(.series)).map(\.item.id) == ["1"],
                     "Series section search must include titles across every category in Series.")
        precondition(search("Cinema").first?.section == .movies, "Results must retain their section for playback routing.")
        precondition(search("Chronicles").first?.section == .series, "Series results must open series details.")
        precondition(LibrarySearchScope.library.results(matching: "cafe", items: [:]).isEmpty)

        let seriesDetails: SeriesDetails = try decode(#"""
        {
            "info": {"name": "Cafe Chronicles"},
            "episodes": {
                "10": [{"id": "1003", "episode_num": 1, "title": "Finale"}],
                "2": [{"id": "1002", "episode_num": "2"}],
                "1": [{"id": "1001", "episode_num": "1", "title": "Pilot"}]
            }
        }
        """#)
        let allEpisodes = seriesDetails.allEpisodes
        precondition(seriesDetails.seasons == ["1", "2", "10"], "Seasons must sort numerically.")
        precondition(allEpisodes.map(\.id) == ["1001", "1002", "1003"], "All episodes must follow season order.")
        precondition(allEpisodes[0].episodeNumber == 1 && allEpisodes[1].episodeNumber == 2, "Episode numbers may arrive as strings or ints.")
        precondition(allEpisodes[0].episodeTitle(fallbackNumber: 1) == "Pilot")
        precondition(allEpisodes[1].episodeTitle(fallbackNumber: 9) == "Episode 2")

        let firstNeighbors = PlaybackQueue.neighbors(of: allEpisodes[0], in: allEpisodes)
        precondition(firstNeighbors.previous == nil && firstNeighbors.next?.id == "1002")
        let middleNeighbors = PlaybackQueue.neighbors(of: allEpisodes[1], in: allEpisodes)
        precondition(middleNeighbors.previous?.id == "1001" && middleNeighbors.next?.id == "1003")
        let lastNeighbors = PlaybackQueue.neighbors(of: allEpisodes[2], in: allEpisodes)
        precondition(lastNeighbors.previous?.id == "1002" && lastNeighbors.next == nil)
        let singleNeighbors = PlaybackQueue.neighbors(of: allEpisodes[0], in: [allEpisodes[0]])
        precondition(singleNeighbors.previous == nil && singleNeighbors.next == nil)
        let missingNeighbors = PlaybackQueue.neighbors(of: live[1], in: allEpisodes)
        precondition(missingNeighbors.previous == nil && missingNeighbors.next == nil)

        // Codable round-trip
        let encodedMovie = try JSONEncoder().encode(movies[0])
        let decodedMovie = try JSONDecoder().decode(StreamItem.self, from: encodedMovie)
        precondition(decodedMovie == movies[0], "StreamItem must round-trip through JSON.")

        // Watch History + Continue Watching
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var history = WatchHistory.recordingStart(in: [], section: .live, item: live[0], now: t0)
        precondition(history.isEmpty, "Watch history must track movies and series only.")

        history = WatchHistory.recordingStart(in: history, section: .movies, item: movies[0], now: t0)
        history = WatchHistory.updatingProgress(
            in: history,
            section: .movies,
            itemID: movies[0].id,
            positionSeconds: 900,
            durationSeconds: 3600,
            now: t0.addingTimeInterval(10)
        )
        precondition(history.count == 1 && history[0].resumeSeconds == 900)
        precondition(WatchHistory.continueWatching(from: history).map(\.id) == ["Movies-1"])
        precondition(history[0].subtitle == "45m left")

        // Reopening same movie preserves resume position
        history = WatchHistory.recordingStart(in: history, section: .movies, item: movies[0], now: t0.addingTimeInterval(20))
        precondition(history[0].resumeSeconds == 900, "Reopening in-progress movie must keep saved position.")

        // Series episode tracking + auto-advance to next episode on completion
        history = WatchHistory.recordingStart(
            in: history,
            section: .series,
            item: series[0],
            episode: allEpisodes[0],
            seasonNumber: "1",
            now: t0.addingTimeInterval(30)
        )
        precondition(history.map(\.id) == ["Series-1", "Movies-1"], "Most recently watched title must sort first.")
        precondition(history[0].subtitle.contains("S1 · EP 1 · Pilot"))
        history = WatchHistory.updatingProgress(
            in: history,
            section: .series,
            itemID: series[0].id,
            episodeID: allEpisodes[0].id,
            positionSeconds: 2350,
            durationSeconds: 2400,
            nextEpisode: allEpisodes[1],
            nextSeasonNumber: "2",
            now: t0.addingTimeInterval(40)
        )
        precondition(history[0].episode?.id == "1002" && history[0].seasonNumber == "2" && history[0].resumeSeconds == 0,
                     "Completing a series episode must cue the next episode in Continue Watching.")
        precondition(history[0].isEpisodeWatched(allEpisodes[0].id),
                     "Completed episode must stay marked Watched even after advancing to next episode.")
        precondition(!history[0].isEpisodeWatched(allEpisodes[1].id),
                     "Unstarted next episode must not be marked Watched.")

        // Auto-playing into the queued next episode and exiting within the first 10s must keep the series in Continue Watching
        history = WatchHistory.recordingStart(
            in: history,
            section: .series,
            item: series[0],
            episode: allEpisodes[1],
            seasonNumber: "2",
            now: t0.addingTimeInterval(42)
        )
        history = WatchHistory.updatingProgress(
            in: history,
            section: .series,
            itemID: series[0].id,
            episodeID: allEpisodes[1].id,
            positionSeconds: 4,
            durationSeconds: 2400,
            now: t0.addingTimeInterval(44)
        )
        precondition(WatchHistory.continueWatching(from: history).contains(where: { $0.id == "Series-1" }),
                     "Exiting a queued/auto-played next episode under 10s must keep the series in Top Resume & Up Next.")

        // Restarting an in-progress episode and exiting under 10s must also keep the series on Home
        var restartHistory = WatchHistory.recordingStart(in: [], section: .series, item: series[0], episode: allEpisodes[0], seasonNumber: "1", now: t0)
        restartHistory = WatchHistory.updatingProgress(in: restartHistory, section: .series, itemID: series[0].id, episodeID: allEpisodes[0].id, positionSeconds: 120, durationSeconds: 2400, now: t0.addingTimeInterval(10))
        restartHistory = WatchHistory.recordingStart(in: restartHistory, section: .series, item: series[0], episode: allEpisodes[0], seasonNumber: "1", now: t0.addingTimeInterval(20))
        restartHistory = WatchHistory.updatingProgress(in: restartHistory, section: .series, itemID: series[0].id, episodeID: allEpisodes[0].id, positionSeconds: 4, durationSeconds: 2400, now: t0.addingTimeInterval(24))
        precondition(WatchHistory.continueWatching(from: restartHistory).contains(where: { $0.id == "Series-1" }),
                     "Restarting an in-progress episode and exiting under 10s must keep the series in Continue Watching.")

        // Completing a movie at >= 90% (skipped end credits) keeps it in Watch History as Watched and removes it from Continue Watching
        history = WatchHistory.updatingProgress(
            in: history,
            section: .movies,
            itemID: movies[0].id,
            positionSeconds: 3168,
            durationSeconds: 3600,
            now: t0.addingTimeInterval(45)
        )
        precondition(WatchHistory.continueWatching(from: history).contains(where: { $0.id == "Movies-1" }),
                     "Movie at 88% must remain resumable in Continue Watching.")

        history = WatchHistory.updatingProgress(
            in: history,
            section: .movies,
            itemID: movies[0].id,
            positionSeconds: 3276,
            durationSeconds: 3600,
            now: t0.addingTimeInterval(50)
        )
        precondition(history.count == 2, "Completed movie must remain in Watch History.")
        precondition(history.first(where: { $0.id == "Movies-1" })?.isCompleted == true,
                     "Movie watched past 90% (skipped credits) must be marked Watched.")
        precondition(WatchHistory.continueWatching(from: history).map(\.id) == ["Series-1"],
                     "Completed movie must drop out of Continue Watching.")

        // Hiding from Continue Watching keeps Watch History intact
        let hidden = WatchHistory.hidingFromContinueWatching(in: history, id: "Series-1")
        precondition(WatchHistory.continueWatching(from: hidden).isEmpty)
        precondition(hidden.count == 2)

        // Favourites across sections with overlapping provider IDs
        var favourites: [FavouriteEntry] = []
        favourites = FavouriteList.toggling(in: favourites, section: .live, item: live[0], now: t0)
        favourites = FavouriteList.toggling(in: favourites, section: .movies, item: movies[0], now: t0)
        precondition(favourites.count == 2, "Live id=1 and Movie id=1 must not collide in Favourites.")
        precondition(FavouriteList.contains(favourites, section: .live, itemID: "1"))
        precondition(FavouriteList.contains(favourites, section: .movies, itemID: "1"))
        favourites = FavouriteList.toggling(in: favourites, section: .live, item: live[0], now: t0)
        precondition(!FavouriteList.contains(favourites, section: .live, itemID: "1") && favourites.count == 1)

        // Top Shelf deep link + preview URL selection
        let payload = TopShelfPlayPayload(
            action: .play,
            section: .series,
            item: series[0],
            episode: allEpisodes[0],
            seasonNumber: "1",
            resumeSeconds: 420
        )
        let deepLink = payload.makeURL()
        precondition(deepLink != nil)
        let decodedPayload = deepLink.flatMap(TopShelfPlayPayload.decode(from:))
        precondition(decodedPayload == payload, "Top Shelf deep link must round-trip full playback payload.")

        precondition(
            TopShelfEntry.previewVideoURL(
                for: URL(string: "http://example.com/live/u/p/42.ts"),
                section: .live
            )?.absoluteString == "http://example.com/live/u/p/42.m3u8"
        )
        precondition(
            TopShelfEntry.previewVideoURL(
                for: URL(string: "http://example.com/movie/u/p/42.mp4"),
                section: .movies
            )?.absoluteString == "http://example.com/movie/u/p/42.mp4"
        )
        precondition(
            TopShelfEntry.previewVideoURL(
                for: URL(string: "http://example.com/movie/u/p/42.mkv"),
                section: .movies
            ) == nil
        )

        // LiveEdgeTracker: connecting -> live -> paused/cached -> resumed behind -> raw TS without PTS -> reset
        var tracker = LiveEdgeTracker()
        tracker.recordSample(uptimeSeconds: 10, isPlaying: false, isPaused: false, mediaTimeSeconds: nil)
        precondition(!tracker.hasStarted && !tracker.isBehindLive(isPaused: false))

        tracker.recordSample(uptimeSeconds: 11, isPlaying: true, isPaused: false, mediaTimeSeconds: 100)
        precondition(tracker.hasStarted && !tracker.isBehindLive(isPaused: false))

        tracker.recordSample(uptimeSeconds: 21, isPlaying: true, isPaused: false, mediaTimeSeconds: 110)
        precondition(!tracker.isBehindLive(isPaused: false) && tracker.lagSeconds < 1)

        // Pausing immediately flags cached/behind and accumulates lag while paused
        tracker.recordSample(uptimeSeconds: 22, isPlaying: false, isPaused: true, mediaTimeSeconds: 110)
        precondition(tracker.isBehindLive(isPaused: true))
        tracker.recordSample(uptimeSeconds: 30, isPlaying: false, isPaused: true, mediaTimeSeconds: 110)
        // Resuming plays from cached buffer 9s behind real-time
        tracker.recordSample(uptimeSeconds: 32, isPlaying: true, isPaused: false, mediaTimeSeconds: 112)
        precondition(tracker.isBehindLive(isPaused: false) && tracker.lagSeconds >= 8.5,
                     "Resuming after pause must remain marked cached/behind until reset.")

        tracker.reset()
        precondition(!tracker.hasStarted && tracker.lagSeconds == 0)
        // Raw MPEG-TS stream where mediaTimeSeconds is nil must not false-flag while playing smoothly
        tracker.recordSample(uptimeSeconds: 50, isPlaying: true, isPaused: false, mediaTimeSeconds: nil)
        tracker.recordSample(uptimeSeconds: 95, isPlaying: true, isPaused: false, mediaTimeSeconds: nil)
        precondition(!tracker.isBehindLive(isPaused: false) && tracker.lagSeconds == 0)

        // ProviderCredentials normalization & legacy UserDefaults migration helpers
        let dirty = ProviderCredentials(server: "  http://iptv.example.com:8080 \n", username: " alice ", password: "secret")
        precondition(dirty.isComplete)
        precondition(dirty.normalized == ProviderCredentials(server: "http://iptv.example.com:8080", username: "alice", password: "secret"))
        precondition(!ProviderCredentials(server: "   ", username: "alice", password: "secret").isComplete)

        let suiteName = "com.sakromera.ozotv.tests.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        precondition(ProviderCredentialsStore.legacyCredentials(from: isolatedDefaults) == nil)
        isolatedDefaults.set(" http://panel.example.com ", forKey: "iptv.server")
        isolatedDefaults.set(" user1 ", forKey: "iptv.username")
        isolatedDefaults.set("pass1", forKey: "iptv.password")
        precondition(
            ProviderCredentialsStore.legacyCredentials(from: isolatedDefaults)
                == ProviderCredentials(server: "http://panel.example.com", username: "user1", password: "pass1")
        )
        ProviderCredentialsStore.clearLegacy(from: isolatedDefaults)
        precondition(ProviderCredentialsStore.legacyCredentials(from: isolatedDefaults) == nil)
        precondition(ProviderCredentialsStore.isICloudSyncEnabled(defaults: isolatedDefaults))
        ProviderCredentialsStore.setICloudSyncEnabled(false, defaults: isolatedDefaults)
        precondition(!ProviderCredentialsStore.isICloudSyncEnabled(defaults: isolatedDefaults))
        ProviderCredentialsStore.setICloudSyncEnabled(true, defaults: isolatedDefaults)
        precondition(ProviderCredentialsStore.isICloudSyncEnabled(defaults: isolatedDefaults))

        // EPGParser & EPGNowNext resolution
        let now = Date(timeIntervalSince1970: 1_700_001_800)
        let title1 = Data("Evening News".utf8).base64EncodedString()
        let desc1 = Data("Top headlines".utf8).base64EncodedString()
        let title2 = Data("Late Show".utf8).base64EncodedString()
        let epgJSON = """
        {"epg_listings":[
          {"id":"1","title":"\(title1)","description":"\(desc1)","start_timestamp":"1700000000","stop_timestamp":"1700003600"},
          {"id":"2","title":"\(title2)","description":"","start_timestamp":1700003600,"stop_timestamp":1700007200}
        ]}
        """
        let programs = EPGParser.decodeShortEPG(from: Data(epgJSON.utf8))
        precondition(programs.count == 2)
        precondition(programs[0].title == "Evening News" && programs[0].description == "Top headlines")
        let nowNext = EPGNowNext.resolve(from: programs, at: now)
        precondition(nowNext.current?.title == "Evening News")
        precondition(nowNext.next?.title == "Late Show")
        let prog = nowNext.current?.progress(at: now) ?? -1
        precondition(abs(prog - 0.5) < 0.001)

        // HiddenCategories
        let catA: ProviderCategory = try decode(#"{"category_id":"10","category_name":"Sports"}"#)
        let catB: ProviderCategory = try decode(#"{"category_id":"20","category_name":"Adult"}"#)
        var hiddenCats: Set<String> = []
        hiddenCats = HiddenCategories.toggling(in: hiddenCats, section: .live, categoryID: "20")
        precondition(HiddenCategories.contains(hiddenCats, section: .live, categoryID: "20"))
        precondition(!HiddenCategories.contains(hiddenCats, section: .movies, categoryID: "20"))
        precondition(HiddenCategories.visibleCategories(from: [catA, catB], in: .live, hiddenKeys: hiddenCats).map(\.id) == ["10"])
        precondition(HiddenCategories.visibleCategories(from: [catA, catB], in: .live, hiddenKeys: hiddenCats, includeHidden: true).map(\.id) == ["10", "20"])
        hiddenCats = HiddenCategories.toggling(in: hiddenCats, section: .live, categoryID: "20")
        precondition(!HiddenCategories.contains(hiddenCats, section: .live, categoryID: "20"))

        // MediaInfoParser (title cleanup, VOD info, IMDb suggestion & merge)
        precondition(MediaInfoParser.cleanTitleForLookup("AR - Ard.Wa.Talab.S01E04.1080p") == "Ard Wa Talab")
        precondition(MediaInfoParser.cleanTitleForLookup("|EN| Inception (2010) 4K") == "Inception")
        let vodJSON = #"{"info":{"name":"Inception","plot":"Dream heist","actors":"Leonardo DiCaprio","director":"Christopher Nolan","genre":"Sci-Fi","releasedate":"2010-07-16","rating":8.8,"duration":"02:28:00"}}"#
        let vodInfo = MediaInfoParser.decodeVODInfo(from: Data(vodJSON.utf8), fallbackTitle: "Fallback", fallbackArtwork: nil)
        precondition(vodInfo?.title == "Inception" && vodInfo?.releaseYear == "2010" && vodInfo?.rating == "8.8" && vodInfo?.director == "Christopher Nolan")
        let imdbJSON = #"{"d":[{"id":"tt1375666","l":"Inception","s":"Leonardo DiCaprio, Joseph Gordon-Levitt","y":2010,"q":"feature"}]}"#
        let imdbInfo = MediaInfoParser.decodeIMDbSuggestion(from: Data(imdbJSON.utf8), fallbackTitle: "Inception")
        precondition(imdbInfo?.imdbID == "tt1375666" && imdbInfo?.releaseYear == "2010")
        let mergedInfo = MediaInfoParser.merge(primary: vodInfo!, fallback: imdbInfo!)
        precondition(mergedInfo.imdbID == "tt1375666" && mergedInfo.plot == "Dream heist" && mergedInfo.sources == ["Provider", "IMDb"])

        // Episode nested info.movie_image snapshot decoding
        let epWithStill: StreamItem = try decode(#"{"id":"99","title":"Episode 1","episode_num":1,"info":{"movie_image":"https://img.example.com/ep1.jpg"}}"#)
        precondition(epWithStill.artwork?.absoluteString == "https://img.example.com/ep1.jpg")

        // Screenwise IMDb + Parents Guide decoding
        let swSearchJSON = #"{"results":[{"media":{"slug":"inception-movie","type":"movie","externalIds":{"imdbId":"tt1375666"},"wise":{"watchFor":"Brief intense scene"}}}]}"#
        let swHit = MediaInfoParser.decodeScreenwiseSearch(from: Data(swSearchJSON.utf8), preferredIMDbID: "tt1375666")
        precondition(swHit?.slug == "inception-movie" && swHit?.watchFor == "Brief intense scene")
        precondition(MediaInfoParser.decodeScreenwiseSearch(from: Data(swSearchJSON.utf8), preferredIMDbID: "tt9999999", requireIMDbIDMatch: true) == nil,
                     "A known provider IMDb ID must not inherit a different title's parental guidance")
        let swDetailJSON = #"{"title":"Inception","releaseYear":2010,"developer":"Christopher Nolan","genres":["Action","Sci-Fi"],"synopsis":"Dream heist","ageRating":"PG-13","ageRange":{"low":14,"high":18},"externalIds":{"imdbId":"tt1375666"},"externalRatings":{"imdb":{"score":8.8,"votes":2700000},"rottenTomatoes":{"critics":87}},"wise":{"dimensions":{"safe":{"score":62,"reason":"PG-13 action violence"},"wholesome":{"score":68,"reason":"Complex themes"}}}}"#
        let swDetail = MediaInfoParser.decodeScreenwiseDetail(from: Data(swDetailJSON.utf8), watchFor: swHit?.watchFor, fallbackTitle: "Inception")
        precondition(swDetail?.rating == "8.8" && swDetail?.imdbVotes == 2_700_000 && swDetail?.rottenTomatoesScore == 87)
        precondition(swDetail?.parentsGuide?.ageRating == "PG-13" && swDetail?.parentsGuide?.recommendedAge == "14+" && swDetail?.parentsGuide?.safetyScore == 62)

        // PhoneSetupHTTP form parsing & token extraction
        precondition(PhoneSetupHTTP.extractQueryToken(fromRequestTarget: "/save?t=ABCD1234") == "ABCD1234")
        precondition(PhoneSetupHTTP.extractQueryToken(fromRequestTarget: "/") == nil)
        let parsedCreds = PhoneSetupHTTP.parseCredentials(fromFormBody: "server=http%3A%2F%2Fiptv.example.com%3A8080&username=john+doe&password=p%40ss%26word")
        precondition(parsedCreds == ProviderCredentials(server: "http://iptv.example.com:8080", username: "john doe", password: "p@ss&word"))
        precondition(PhoneSetupHTTP.parseCredentials(fromFormBody: "server=http%3A%2F%2Fx&username=&password=123") == nil)
        let phonePlaylist = PhoneSetupHTTP.parseCredentials(
            fromFormBody: "sourceType=m3u&playlist=https%3A%2F%2Ftv.example%2FList.m3u8%3Fkey%3DA%2BB"
        )
        precondition(phonePlaylist?.sourceType == .m3u && phonePlaylist?.server == "https://tv.example/List.m3u8?key=A+B")
        precondition(phonePlaylist?.username == "" && phonePlaylist?.password == "")
        precondition(PhoneSetupHTTP.parseCredentials(fromFormBody: "sourceType=m3u&playlist=file%3A%2F%2F%2Ftest.m3u") == nil,
                     "A phone submission must not point the Apple TV at a local file.")
        precondition(PhoneSetupHTTP.parseCredentials(fromFormBody: "sourceType=m3u&playlist=https%3A%2F%2F") == nil)
        let qrBody = "server=https%3A%2F%2Ftv.example&username=viewer&password=full"
        let qrHeader = "POST /save?t=fixture HTTP/1.1\r\nContent-Length: \(qrBody.utf8.count)\r\n\r\n"
        if case .waiting = PhoneSetupHTTP.decodeRequest(Data((qrHeader + qrBody.dropLast()).utf8)) {
            // A partial password still looks valid to form validation, so only a complete request can be accepted.
        } else {
            preconditionFailure("Incomplete QR submissions must wait for the rest of the form.")
        }
        if case .complete("POST", "/save?t=fixture", let completeBody) = PhoneSetupHTTP.decodeRequest(Data((qrHeader + qrBody).utf8)) {
            precondition(PhoneSetupHTTP.parseCredentials(fromFormBody: completeBody)?.password == "full")
        } else {
            preconditionFailure("A complete QR submission should parse.")
        }

        // AppSettingsStore & TrackLanguageMatcher
        var customSettings = AppSettings.default
        customSettings.skipStepSeconds = 120
        customSettings.showMovieDetailsScreen = false
        customSettings.accentTheme = "amber"
        customSettings.startScreen = "lastChannel"
        customSettings.defaultPlaybackSpeed = 1.25
        customSettings.hardwareDecoding = false
        customSettings.audioDelayMs = 200
        customSettings.sleepTimerMinutes = 30
        customSettings.parentalPIN = "1234"
        customSettings.maxMovieRating = "PG-13"
        AppSettingsStore.save(customSettings, defaults: isolatedDefaults)
        precondition(AppSettingsStore.load(defaults: isolatedDefaults) == customSettings)
        precondition(customSettings.hasParentalPIN)
        precondition(ParentalRatingGuard.isRestricted(ageRating: "R", maxAllowed: "PG-13"))
        precondition(!ParentalRatingGuard.isRestricted(ageRating: "PG-13", maxAllowed: "PG-13"))
        precondition(ParentalRatingGuard.isRestricted(ageRating: "PG-13", maxAllowed: "PG"))
        precondition(!ParentalRatingGuard.isRestricted(ageRating: "R", maxAllowed: "all"))
        precondition(TrackLanguageMatcher.matchingIndex(in: ["Track 1 - [English]", "Track 2 - Arabic"], languageCode: "ar") == 1)
        precondition(TrackLanguageMatcher.matchingIndex(in: ["Track 1 - English", "Track 2 - French"], languageCode: "en") == 0)

        // Localization completeness across all 6 languages (EN, AR+RTL, FR, ES, DE, TR)
        precondition(AppLanguage.arabic.isRTL && !AppLanguage.english.isRTL && !AppLanguage.french.isRTL)
        precondition(AppLanguage.system.resolved(preferredLanguages: ["ar-EG", "en-US"]) == .arabic)
        precondition(AppLanguage.system.resolved(preferredLanguages: ["tr-TR"]) == .turkish)
        precondition(AppLanguage.system.resolved(preferredLanguages: ["ja-JP"]) == .english)
        let keys = L10n.allKeys
        precondition(keys.count > 100)
        for lang in L10n.nonEnglishLanguages {
            for section in LibrarySection.allCases {
                let translated = L10n.tables[lang]?[section.rawValue] ?? ""
                precondition(!translated.isEmpty, "Missing \(lang.rawValue) translation for section '\(section.rawValue)'")
            }
            for key in keys {
                let translated = L10n.tables[lang]?[key] ?? ""
                precondition(!translated.isEmpty, "Missing \(lang.rawValue) translation for '\(key)'")
            }
        }
        precondition(L10n.format("Season {1}", "2", language: .arabic) == "الموسم 2")
        precondition(L10n.format("Season {1}", "2", language: .french) == "Saison 2")

        // CategoryPreviewBuilder counts & deduplicates up to 3 http/https artworks
        let previewItems = [
            StreamItem(id: "p1", name: "A", categoryID: "c1", artwork: URL(string: "https://img.example.com/1.jpg")),
            StreamItem(id: "p2", name: "B", categoryID: "c1", artwork: URL(string: "https://img.example.com/1.jpg")),
            StreamItem(id: "p3", name: "C", categoryID: "c1", artwork: URL(string: "file:///local/bad.png")),
            StreamItem(id: "p4", name: "D", categoryID: "c1", artwork: URL(string: "https://img.example.com/2.jpg")),
            StreamItem(id: "p5", name: "E", categoryID: "c1", artwork: URL(string: "https://img.example.com/3.jpg")),
            StreamItem(id: "p6", name: "F", categoryID: "c1", artwork: URL(string: "https://img.example.com/4.jpg")),
            StreamItem(id: "p7", name: "G", categoryID: "c2", artwork: nil)
        ]
        let previews = CategoryPreviewBuilder.build(from: previewItems)
        precondition(previews["c1"]?.itemCount == 6)
        precondition(previews["c1"]?.artworkURLs.map(\.absoluteString) == [
            "https://img.example.com/1.jpg",
            "https://img.example.com/2.jpg",
            "https://img.example.com/3.jpg"
        ])
        precondition(previews["c2"] == CategoryPreviewSummary(itemCount: 1, artworkURLs: [], sampleTitles: ["G"]))

        // ChannelLogoCatalog normalization, indexing (skipping SVG), lookup & cache
        precondition(ChannelLogoCatalog.normalize("AR | beIN SPORTS 1 FHD H265") == "bein sports 1")
        precondition(ChannelLogoCatalog.normalize("BeIN SD || Family ||") == "bein")
        let sampleChannelsJSON = """
        [
            {"id":"beIN1.qa","name":"beIN Sports 1","alt_names":["beIN 1"]},
            {"id":"rotana.eg","name":"Rotana Cinema Egypt","alt_names":[]},
            {"id":"svgOnly.us","name":"SVG Channel","alt_names":[]}
        ]
        """
        let sampleLogosJSON = """
        [
            {"channel":"beIN1.qa","url":"https://i.imgur.com/Vtk2cGI.png","format":"PNG","in_use":true,"width":512},
            {"channel":"rotana.eg","url":"https://i.imgur.com/dGlKoLW.png","format":"PNG","in_use":true,"width":300},
            {"channel":"svgOnly.us","url":"https://example.com/logo.svg","format":"SVG","in_use":true,"width":500}
        ]
        """
        let logoIndex = ChannelLogoCatalog.buildIndex(
            channelsData: Data(sampleChannelsJSON.utf8),
            logosData: Data(sampleLogosJSON.utf8)
        )
        precondition(ChannelLogoCatalog.lookup(name: "AR: Bein Sport 1 Ultra 4K", in: logoIndex)?.absoluteString == "https://i.imgur.com/Vtk2cGI.png")
        precondition(ChannelLogoCatalog.lookup(name: "Rotana Cinema HD", in: logoIndex)?.absoluteString == "https://i.imgur.com/dGlKoLW.png")
        precondition(ChannelLogoCatalog.lookup(name: "SVG Channel", in: logoIndex) == nil)
        let catFallback = CategoryPreviewBuilder.build(
            from: [StreamItem(id: "x1", name: "Unknown Ch", categoryID: "cat-bein", artwork: nil)],
            categoryNames: ["cat-bein": "Bein Sport 1 HD"],
            logoIndex: logoIndex
        )
        precondition(catFallback["cat-bein"]?.artworkURLs.first?.absoluteString == "https://i.imgur.com/Vtk2cGI.png")
        let tempCacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("ozotv-logo-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempCacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempCacheDir) }
        ChannelLogoCatalog.saveCachedIndex(logoIndex, cacheDirectory: tempCacheDir)
        precondition(ChannelLogoCatalog.loadCachedIndex(cacheDirectory: tempCacheDir) == logoIndex)

        // Enhanced Apple TV+/Netflix Top Shelf curation, backdrop/rating decoding & metadata helpers
        let decodedSeriesWithBackdrop: StreamItem = try decode("""
        {
            "series_id": 77,
            "name": "EN | 4K HDR | Severance (2022)",
            "cover": "https://img.example.com/sev-poster.jpg",
            "backdrop_path": ["https://img.example.com/sev-backdrop.jpg"],
            "rating": "8.7",
            "last_modified": "1710000000",
            "category_id": "cat-drama"
        }
        """)
        precondition(decodedSeriesWithBackdrop.backdrop?.absoluteString == "https://img.example.com/sev-backdrop.jpg")
        precondition(decodedSeriesWithBackdrop.rating == 8.7)
        precondition(decodedSeriesWithBackdrop.addedTimestamp == 1_710_000_000)
        precondition(TopShelfEntry.inferQualityTags(from: decodedSeriesWithBackdrop.name) == ["4K", "HDR"])
        precondition(TopShelfEntry.inferReleaseYear(from: decodedSeriesWithBackdrop.name) == 2022)
        precondition(TopShelfEntry.cleanDisplayTitle(decodedSeriesWithBackdrop.name) == "Severance")
        precondition(MediaInfoParser.parseDurationSeconds("02:14:30") == 8070)
        precondition(MediaInfoParser.parseDurationSeconds("52 min") == 3120)

        let movieItem = StreamItem(
            id: "m1",
            name: "EN | Dune: Part Two 4K Dolby Vision Atmos (2024)",
            streamID: "m1",
            categoryID: "cat-scifi",
            artwork: URL(string: "https://img.example.com/dune.jpg"),
            backdrop: URL(string: "https://img.example.com/dune-wide.jpg"),
            rating: 8.8,
            addedTimestamp: 1_720_000_000
        )
        let hiddenMovie = StreamItem(
            id: "m-hidden",
            name: "Hidden Movie",
            streamID: "m-hidden",
            categoryID: "cat-secret",
            artwork: URL(string: "https://img.example.com/hidden.jpg"),
            rating: 9.9
        )
        let adultMovie = StreamItem(
            id: "m-adult",
            name: "Adult Title",
            streamID: "m-adult",
            categoryID: "cat-adult",
            artwork: URL(string: "https://img.example.com/adult.jpg"),
            rating: 9.5
        )
        let sciFiCat: ProviderCategory = try decode(#"{"category_id":"cat-scifi","category_name":"Sci-Fi"}"#)
        let secretCat: ProviderCategory = try decode(#"{"category_id":"cat-secret","category_name":"Secret"}"#)
        let adultCat: ProviderCategory = try decode(#"{"category_id":"cat-adult","category_name":"18+ Adults"}"#)
        let dramaCat: ProviderCategory = try decode(#"{"category_id":"cat-drama","category_name":"Drama"}"#)
        let curated = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            libraryItems: [.movies: [hiddenMovie, adultMovie, movieItem], .series: [decodedSeriesWithBackdrop]],
            categories: [
                .movies: [sciFiCat, secretCat, adultCat],
                .series: [dramaCat]
            ],
            hiddenCategoryKeys: ["Movies-cat-secret"],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") }
        )
        precondition(curated.entries.count == 2)
        precondition(!curated.entries.contains(where: { $0.title == "Adult Title" }))
        precondition(curated.entries[0].title == "Dune: Part Two")
        precondition(curated.entries[0].backdropURL?.absoluteString == "https://img.example.com/dune-wide.jpg")
        precondition(curated.entries[0].qualityTags == ["4K", "DV", "ATMOS"])
        precondition(curated.entries[0].releaseYear == 2024)
        let movieDisplayPayload = curated.entries[0].displayURL.flatMap(TopShelfPlayPayload.decode(from:))
        precondition(movieDisplayPayload?.action == .openMovie)
        precondition(curated.entries[1].title == "Severance")
        precondition(!curated.entries.contains(where: { $0.title == "Hidden Movie" }))

        var enrichedSample = curated.entries[0]
        enrichedSample.applyMediaInfo(MediaInfoDetails(
            title: "Dune: Part Two",
            plot: "Paul Atreides unites with the Fremen.",
            cast: "Timothée Chalamet, Zendaya, Rebecca Ferguson, Javier Bardem",
            director: "Denis Villeneuve",
            genre: "Sci-Fi, Adventure",
            releaseYear: "2024",
            rating: "8.8",
            imdbVotes: 500_000,
            rottenTomatoesScore: 92,
            duration: "02:46:00",
            artwork: nil,
            backdropURL: URL(string: "https://img.example.com/dune-4k-backdrop.jpg"),
            imdbID: "tt15239678",
            parentsGuide: nil,
            sources: ["Provider", "IMDb"]
        ))
        precondition(enrichedSample.summary == "Paul Atreides unites with the Fremen.")
        precondition(enrichedSample.cast == ["Timothée Chalamet", "Zendaya", "Rebecca Ferguson"])
        precondition(enrichedSample.director == "Denis Villeneuve")
        precondition(enrichedSample.durationSeconds == 9960)
        precondition(enrichedSample.ratingText == "★ 8.8 · 🍅 92%")

        // Top Shelf personalization, daily rotation, parental gate, personal-only mode & localization
        let kidsCat: ProviderCategory = try decode(#"{"category_id":"cat-kids","category_name":"Kids & Family"}"#)
        let kidsMovie = StreamItem(
            id: "m-kids",
            name: "Inside Out 2 (2024)",
            streamID: "m-kids",
            categoryID: "cat-kids",
            artwork: URL(string: "https://img.example.com/insideout2.jpg"),
            rating: 7.9
        )
        let familyRestricted = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            libraryItems: [.movies: [movieItem, kidsMovie]],
            categories: [.movies: [sciFiCat, kidsCat]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") },
            language: .arabic,
            restrictToFamilySafe: true
        )
        precondition(familyRestricted.entries.count == 1)
        precondition(familyRestricted.entries[0].title == "Inside Out 2")
        precondition(familyRestricted.entries[0].contextTitle == "فيلم مميز")

        let personalOnly = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [FavouriteEntry(section: .movies, item: kidsMovie, addedAt: .now)],
            libraryItems: [.movies: [movieItem, kidsMovie]],
            categories: [.movies: [sciFiCat, kidsCat]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") },
            topShelfContent: "personal"
        )
        precondition(personalOnly.entries.count == 1)
        precondition(personalOnly.entries[0].group == "favourites")

        // Daily rotation across >6 movies produces a fresh top pick on consecutive days
        let manyMovies = (1...12).map { i in
            StreamItem(
                id: "rot-\(i)",
                name: "Movie \(i)",
                streamID: "rot-\(i)",
                categoryID: "cat-scifi",
                artwork: URL(string: "https://img.example.com/rot-\(i).jpg"),
                rating: 8.0
            )
        }
        let day1 = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            libraryItems: [.movies: manyMovies],
            categories: [.movies: [sciFiCat]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") },
            now: Date(timeIntervalSince1970: 86_400 * 100)
        )
        let day2 = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            libraryItems: [.movies: manyMovies],
            categories: [.movies: [sciFiCat]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") },
            now: Date(timeIntervalSince1970: 86_400 * 101)
        )
        precondition(day1.entries.first?.id != day2.entries.first?.id)
        precondition(day1.backupMovies.count == 6)

        var topShelfSettings = AppSettings.default
        precondition(topShelfSettings.topShelfStyle == "poster")
        precondition(topShelfSettings.topShelfContent == "featured")
        topShelfSettings.topShelfStyle = "carousel"
        topShelfSettings.topShelfContent = "personal"
        topShelfSettings.libraryRefreshHours = 72
        let topShelfSettingsData = try JSONEncoder().encode(topShelfSettings)
        let decodedTopShelfSettings = try JSONDecoder().decode(AppSettings.self, from: topShelfSettingsData)
        precondition(decodedTopShelfSettings.topShelfStyle == "carousel")
        precondition(decodedTopShelfSettings.topShelfContent == "personal")
        precondition(decodedTopShelfSettings.libraryRefreshHours == 72)
        precondition(AppSettings.default.libraryRefreshHours == 24)
        let legacySettings: AppSettings = try decode(#"{}"#)
        precondition(legacySettings.topShelfStyle == "poster")
        precondition(legacySettings.topShelfContent == "featured")
        precondition(legacySettings.libraryRefreshHours == 24)

        // Library disk cache: freshness intervals, save/load, account scoping, and clear
        let baseNow = Date(timeIntervalSince1970: 1_700_000_000)
        precondition(LibraryCacheStore.isFresh(savedAt: baseNow.addingTimeInterval(-3600), refreshIntervalHours: 24, now: baseNow))
        precondition(!LibraryCacheStore.isFresh(savedAt: baseNow.addingTimeInterval(-25 * 3600), refreshIntervalHours: 24, now: baseNow))
        precondition(!LibraryCacheStore.isFresh(savedAt: baseNow.addingTimeInterval(-5), refreshIntervalHours: 0, now: baseNow))
        precondition(LibraryCacheStore.isFresh(savedAt: baseNow.addingTimeInterval(-999 * 3600), refreshIntervalHours: -1, now: baseNow))
        precondition(!LibraryCacheStore.isFresh(savedAt: baseNow.addingTimeInterval(600), refreshIntervalHours: 24, now: baseNow))

        let cacheTempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ozotv-cache-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cacheTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheTempDir) }

        let keyA = LibraryCacheStore.accountKey(server: " https://TV.Example.com ", username: " Alice ")
        let keyB = LibraryCacheStore.accountKey(server: "https://tv.example.com", username: "bob")
        precondition(keyA == "https://tv.example.com|alice")
        let embeddedGuide = URL(string: "https://epg.example.com/guide.xml.gz")!
        let snapshot = CachedLibrarySnapshot(
            accountKey: keyA,
            savedAt: baseNow,
            live: [],
            movies: [movieItem],
            series: [],
            liveCategories: [],
            movieCategories: [sciFiCat, ProviderCategory(id: sciFiCat.id, name: "Duplicate category")],
            seriesCategories: [],
            embeddedEPGURL: embeddedGuide
        )
        LibraryCacheStore.save(snapshot, directory: cacheTempDir)
        let loadedSnap = LibraryCacheStore.load(forAccountKey: keyA, directory: cacheTempDir)
        precondition(loadedSnap?.movies.count == 1)
        precondition(loadedSnap?.movies.first?.id == movieItem.id)
        precondition(loadedSnap?.movieCategories == [sciFiCat],
                     "Old cached catalogs with duplicate IDs must keep the original category without crashing the browser")
        precondition(loadedSnap?.embeddedEPGURL == embeddedGuide, "An on-demand Guide must remember the playlist's embedded feed across cached launches")
        precondition(LibraryCacheStore.load(forAccountKey: keyB, directory: cacheTempDir) == nil)
        LibraryCacheStore.clear(directory: cacheTempDir)
        precondition(LibraryCacheStore.load(forAccountKey: keyA, directory: cacheTempDir) == nil)

        // Chapter navigation: restart current chapter if >3s in, jump back if <=3s in, advance to next chapter
        let testChapters = [
            MediaChapter(name: "Prologue", startSeconds: 0, endSeconds: 120),
            MediaChapter(name: "Act I", startSeconds: 120, endSeconds: 600),
            MediaChapter(name: "Finale", startSeconds: 600, endSeconds: 1200)
        ]
        precondition(ChapterNavigator.currentChapter(in: testChapters, at: 150)?.name == "Act I")
        precondition(ChapterNavigator.nextChapter(from: testChapters, at: 150)?.name == "Finale")
        precondition(ChapterNavigator.nextChapter(from: testChapters, at: 650) == nil)
        precondition(ChapterNavigator.previousChapter(from: testChapters, at: 150)?.name == "Act I")
        precondition(ChapterNavigator.previousChapter(from: testChapters, at: 122)?.name == "Prologue")
        precondition(ChapterNavigator.previousChapter(from: [testChapters[0]], at: 50) == nil)

        // Responsive tvOS scrubber math: duration-scaled acceleration & velocity-scaled touch pan
        precondition(ScrubCalculator.discreteStep(durationSeconds: 300, streak: 1) == 10)
        precondition(ScrubCalculator.discreteStep(durationSeconds: 300, streak: 10) == 15)
        precondition(ScrubCalculator.discreteStep(durationSeconds: 7200, streak: 1) == 30)
        precondition(ScrubCalculator.discreteStep(durationSeconds: 7200, streak: 4) == 60)
        precondition(ScrubCalculator.discreteStep(durationSeconds: 7200, streak: 10) == 240)
        let slowPan = ScrubCalculator.panDeltaSeconds(deltaX: 200, velocityX: 200, durationSeconds: 7200)
        let fastPan = ScrubCalculator.panDeltaSeconds(deltaX: 200, velocityX: 3000, durationSeconds: 7200)
        precondition(slowPan > 50 && fastPan > slowPan * 4)
        precondition(ScrubCalculator.panDeltaSeconds(deltaX: -100, velocityX: -900, durationSeconds: 2700) < 0)

        // Subtitle size setting & VLC freetype divisor
        var subSettings = AppSettings.default
        precondition(subSettings.subtitleSize == "medium" && subSettings.subtitleFreetypeRelFontSize == 16)
        subSettings.subtitleSize = "small"
        precondition(subSettings.subtitleFreetypeRelFontSize == 20)
        subSettings.subtitleSize = "large"
        precondition(subSettings.subtitleFreetypeRelFontSize == 12)

        // iCloud library sync merge (newest watchedAt wins & clearedAt propagates)
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_500)
        let t3 = Date(timeIntervalSince1970: 1_700_001_000)
        let localOld = WatchHistoryEntry(section: .movies, item: movieItem, episode: nil, seasonNumber: nil, positionSeconds: 120, durationSeconds: 3600, watchedAt: t1)
        let remoteNew = WatchHistoryEntry(section: .movies, item: movieItem, episode: nil, seasonNumber: nil, positionSeconds: 980, durationSeconds: 3600, watchedAt: t2)
        let mergedHist = UserLibrarySyncMerger.mergeHistory(
            local: [localOld],
            localClearedAt: nil,
            remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: nil, entries: [remoteNew])
        )
        precondition(mergedHist.entries.count == 1 && mergedHist.entries.first?.positionSeconds == 980)
        let clearedHist = UserLibrarySyncMerger.mergeHistory(
            local: [localOld],
            localClearedAt: nil,
            remote: SyncedHistoryPayload(updatedAt: t3, clearedAt: t3, entries: [])
        )
        precondition(clearedHist.entries.isEmpty && clearedHist.clearedAt == t3)

        // Reconnect policy
        precondition(StreamReconnectPolicy.maxAttempts == 3)
        precondition(StreamReconnectPolicy.delaySeconds(forAttempt: 1) == 1.5)
        precondition(StreamReconnectPolicy.delaySeconds(forAttempt: 2) == 3.0)
        precondition(StreamReconnectPolicy.delaySeconds(forAttempt: 3) == 6.0)

        // Saved multi-provider profiles
        let provSuite = "com.sakromera.ozotv.providers.test.\(UUID().uuidString)"
        let provDefaults = UserDefaults(suiteName: provSuite)!
        defer { provDefaults.removePersistentDomain(forName: provSuite) }
        let cred1 = ProviderCredentials(server: "https://one.example.com:8080", username: "u1", password: "p1")
        let cred2 = ProviderCredentials(server: "https://two.example.com:8080", username: "u2", password: "p2")
        let after1 = SavedProvidersStore.upsert(credentials: cred1, defaults: provDefaults, syncToICloud: false)
        precondition(after1.count == 1 && after1[0].name == "one.example.com")
        let after2 = SavedProvidersStore.upsert(credentials: cred2, name: "Backup", defaults: provDefaults, syncToICloud: false)
        precondition(after2.count == 2 && after2[0].name == "Backup")
        let afterRemove = try SavedProvidersStore.remove(after2[0], defaults: provDefaults, syncToICloud: false)
        precondition(afterRemove.count == 1 && afterRemove[0].credentials == cred1)

        let paired = PhoneSetupHTTP.parseCredentials(
            fromFormBody: "server=+HTTPS%3A%2F%2FONE.example.com%3A8080%2F+&username=+u1+&password=p1"
        )!
        let legacyManual = SavedProviderProfile(id: "manual-id", name: "Home", credentials: cred1, addedAt: t1)
        let legacyPaired = SavedProviderProfile(id: "paired-id", name: "Home", credentials: paired, addedAt: t2)
        let legacyKey = "ozotv.savedProviders.v1"
        provDefaults.set(try JSONEncoder().encode([legacyManual, legacyPaired]), forKey: legacyKey)
        let migrated = SavedProvidersStore.load(defaults: provDefaults, includeICloud: false)
        let onDisk = try JSONDecoder().decode([SavedProviderProfile].self, from: provDefaults.data(forKey: legacyKey)!)
        precondition(migrated.count == 1 && onDisk == migrated && migrated[0].credentials == paired)
        precondition(SavedProviderProfile.displayName(for: cred1, in: migrated) == "Home",
                     "Home must show the saved provider name even if the active credentials use a different equivalent URL spelling.")
        precondition(SavedProviderProfile.displayName(for: cred2, in: migrated) == "two.example.com",
                     "An unrelated saved provider must not replace the active connection's display name.")
        precondition(SavedProvidersStore.coalesced([legacyManual] + [legacyPaired]) == migrated)
        let afterPairingAgain = SavedProvidersStore.upsert(credentials: cred1, defaults: provDefaults, syncToICloud: false)
        precondition(afterPairingAgain.count == 1 && afterPairingAgain[0].id == migrated[0].id)

        var http = cred1
        http.server = "http://one.example.com:8080"
        var anotherLogin = cred1
        anotherLogin.username = "U1"
        var anotherPlaylist = ProviderCredentials(server: "https://one.example.com/List.m3u?key=A", username: "", password: "", sourceType: .m3u)
        let firstPlaylistID = SavedProviderProfile.profileID(for: anotherPlaylist)
        anotherPlaylist.server = "https://one.example.com/list.m3u?key=A"
        precondition(SavedProviderProfile.profileID(for: anotherPlaylist) != firstPlaylistID)
        anotherPlaylist.server = "https://one.example.com/List.m3u?key=a"
        precondition(SavedProviderProfile.profileID(for: anotherPlaylist) != firstPlaylistID)
        precondition(SavedProviderProfile.profileID(for: cred1) != SavedProviderProfile.profileID(for: http))
        precondition(SavedProviderProfile.profileID(for: cred1) != SavedProviderProfile.profileID(for: anotherLogin))

        let duplicateDraft = SavedProviderDraft(credentials: paired, name: "New Name")
        precondition(duplicateDraft.issue(in: afterPairingAgain) == .duplicate)
        try SavedProvidersStore.commit(.save(SavedProviderDraft(credentials: cred2, name: "Home")), syncToICloud: false, updateSelection: false, defaults: provDefaults)
        let sameName = SavedProvidersStore.load(defaults: provDefaults, includeICloud: false)
        precondition(sameName.count == 2 && sameName.allSatisfy { $0.name == "Home" })
        let current = sameName.first { $0.credentials == cred1 }!
        var editedGuide = SavedProviderDraft(editing: current)
        editedGuide.credentials.xmltvURL = "https://one.example.com/guide.xml"
        editedGuide.credentials.epgOffsetMinutes = 60
        let fromPhone = editedGuide.withConnection(paired, includeGuideSettings: false)
        precondition(fromPhone.original == current && fromPhone.connection.server == paired.server)
        precondition(fromPhone.connection.xmltvURL == editedGuide.credentials.xmltvURL && fromPhone.connection.epgOffsetMinutes == 60,
                     "Phone entry edits the selected provider without overwriting its TV guide settings.")
        var edit = SavedProviderDraft(editing: current)
        edit.credentials.server = "https://"
        let invalid = SavedProviderDraft(credentials: edit.credentials, name: "Keep this name")
        let beforeInvalid = provDefaults.data(forKey: legacyKey)
        do throws(SavedProviderIssue) {
            try SavedProvidersStore.commit(.save(invalid), syncToICloud: false, updateSelection: false, defaults: provDefaults)
            preconditionFailure("Invalid address was saved")
        } catch {
            precondition(error == .server && provDefaults.data(forKey: legacyKey) == beforeInvalid)
        }
        edit.credentials.server = "https://new.example.com"
        precondition(SavedProviderRequest.save(edit).appliesToSelection(paired))
        try SavedProvidersStore.commit(.save(edit), syncToICloud: false, updateSelection: false, defaults: provDefaults)
        let edited = SavedProvidersStore.load(defaults: provDefaults, includeICloud: false)
        precondition(edited.count == 2 && !edited.contains(where: { $0.id == current.id }))
        precondition(edited.first?.credentials.server == "https://new.example.com")
        // A stale local or cloud replica must not bring back the replaced row.
        provDefaults.set(try JSONEncoder().encode(edited + [current]), forKey: legacyKey)
        precondition(SavedProvidersStore.load(defaults: provDefaults, includeICloud: false) == edited)
        precondition(SavedProvidersStore.upsert(credentials: cred1, defaults: provDefaults, syncToICloud: false, onlyIfMissing: true) == edited)
        precondition(SavedProvidersStore.isRemoved(cred1, defaults: provDefaults, includeICloud: false))
        _ = try SavedProvidersStore.remove(edited[0], defaults: provDefaults, syncToICloud: false)
        _ = try SavedProvidersStore.remove(edited[1], defaults: provDefaults, syncToICloud: false)
        precondition(SavedProvidersStore.load(defaults: provDefaults, includeICloud: false).isEmpty)
        try SavedProvidersStore.commit(.save(SavedProviderDraft(credentials: cred1)), syncToICloud: false, updateSelection: false, defaults: provDefaults)
        let reAdded = SavedProvidersStore.load(defaults: provDefaults, includeICloud: false)
        precondition(reAdded.count == 1)
        try SavedProvidersStore.remove(reAdded[0], defaults: provDefaults, syncToICloud: false)
        let rePaired = SavedProvidersStore.upsert(credentials: paired, defaults: provDefaults, syncToICloud: false, allowReAdd: true)
        precondition(rePaired.count == 1 && rePaired[0].id == current.id)
        precondition(!SavedProvidersStore.isRemoved(paired, defaults: provDefaults, includeICloud: false))

        // Legal Demo Catalog
        precondition(!DemoCatalog.liveItems.isEmpty && !DemoCatalog.movieItems.isEmpty && !DemoCatalog.seriesItems.isEmpty)
        precondition(DemoCatalog.liveItems.allSatisfy { $0.directSource != nil })
        precondition(DemoCatalog.movieItems.allSatisfy { $0.directSource != nil && DemoCatalog.movieDetails(for: $0.id) != nil })
        precondition((DemoCatalog.seriesDetails(for: DemoCatalog.seriesItems[0].id)?.allEpisodes.count ?? 0) >= 2)

        // Low Data Mode: settings default/Codable & smart lower-quality variant matching
        var lowDataSettings = AppSettings.default
        precondition(lowDataSettings.lowDataMode == "off")
        lowDataSettings.lowDataMode = "cellular"
        let decodedLowData = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(lowDataSettings))
        precondition(decodedLowData.lowDataMode == "cellular")

        precondition(LowDataVariantMatcher.qualityTier(of: "beIN Sports 1 4K HEVC") == .uhd)
        precondition(LowDataVariantMatcher.qualityTier(of: "beIN Sports 1 FHD") == .fhd)
        precondition(LowDataVariantMatcher.qualityTier(of: "beIN Sports 1 HD") == .hd)
        precondition(LowDataVariantMatcher.qualityTier(of: "beIN Sports 1 SD") == .sd)
        precondition(LowDataVariantMatcher.qualityTier(of: "beIN Sports 1 LOW") == .low)
        precondition(LowDataVariantMatcher.isHighBandwidth(title: "Dune (2021) [4K HDR]"))
        precondition(!LowDataVariantMatcher.isHighBandwidth(title: "Dune (2021) 1080p"))
        precondition(
            LowDataVariantMatcher.normalizedBaseKey(for: "beIN Sports 1 [4K HDR]")
                == LowDataVariantMatcher.normalizedBaseKey(for: "beIN Sports 1 - SD")
        )
        precondition(
            LowDataVariantMatcher.normalizedBaseKey(for: "beIN Sports 1 4K")
                != LowDataVariantMatcher.normalizedBaseKey(for: "beIN Sports 2 SD")
        )

        let ch4K = StreamItem(id: "c1", name: "beIN Sports 1 4K", streamID: "c1", categoryID: "sports")
        let chFHD = StreamItem(id: "c2", name: "beIN Sports 1 FHD", streamID: "c2", categoryID: "sports")
        let chHD = StreamItem(id: "c3", name: "beIN Sports 1 HD", streamID: "c3", categoryID: "sports")
        let chSD = StreamItem(id: "c4", name: "beIN Sports 1 SD", streamID: "c4", categoryID: "sports")
        let chSDOtherCat = StreamItem(id: "c5", name: "beIN Sports 1 SD", streamID: "c5", categoryID: "other")
        let ch2SD = StreamItem(id: "c6", name: "beIN Sports 2 SD", streamID: "c6", categoryID: "sports")
        let chLow = StreamItem(id: "c7", name: "beIN Sports 1 LOW", streamID: "c7", categoryID: "sports")

        // Prefers SD (same category) over LOW/HD/FHD when 4K is selected
        let sdPick = LowDataVariantMatcher.preferredLowDataVariant(for: ch4K, in: [ch4K, chFHD, chHD, chSDOtherCat, chSD, ch2SD, chLow])
        precondition(sdPick?.item.id == "c4" && sdPick?.qualityLabel == "SD")
        // Falls back to HD when no SD/LOW exists
        let hdPick = LowDataVariantMatcher.preferredLowDataVariant(for: ch4K, in: [ch4K, chFHD, chHD, ch2SD])
        precondition(hdPick?.item.id == "c3" && hdPick?.qualityLabel == "HD")
        // Already lowest tier returns nil
        precondition(LowDataVariantMatcher.preferredLowDataVariant(for: chLow, in: [ch4K, chSD, chLow]) == nil)
        // Does not cross-match different channels
        precondition(LowDataVariantMatcher.preferredLowDataVariant(for: ch4K, in: [ch4K, ch2SD]) == nil)

        // Screenwise Parents Guide for Series (prefers type == "show" over "movie" & enforces TV-MA parental guard)
        let mixedScreenwiseJSON = """
        {"results":[
          {"media":{"slug":"fargo-movie","type":"movie","wise":{"watchFor":"Movie warning"}}},
          {"media":{"slug":"fargo-show","type":"show","wise":{"watchFor":"Series warning"}}}
        ]}
        """
        let showHit = MediaInfoParser.decodeScreenwiseSearch(
            from: Data(mixedScreenwiseJSON.utf8),
            preferredIMDbID: nil,
            preferredType: "show"
        )
        precondition(showHit?.slug == "fargo-show" && showHit?.watchFor == "Series warning")
        precondition(ParentalRatingGuard.isRestricted(ageRating: "TV-MA", maxAllowed: "PG-13"))
        precondition(!ParentalRatingGuard.isRestricted(ageRating: "TV-PG", maxAllowed: "PG-13"))

        // TasteProfile Codable & RecommendationEngine scoring, diversity, exclusions, Because You Watched & Live Sports
        var taste = TasteProfile.default
        taste.contentLanguages = ["en"]
        taste.genres = ["scifi", "action"]
        taste.contentMix = "movies"
        taste.sports = ["football"]
        taste.recency = "new"
        taste.dismissedItemIDs = ["\(LibrarySection.movies.id)-m-dismissed"]
        let decodedTaste = try JSONDecoder().decode(TasteProfile.self, from: JSONEncoder().encode(taste))
        precondition(decodedTaste == taste && decodedTaste.hasAnyPreferences)

        let catEnSciFi = ProviderCategory(id: "cat-scifi", name: "EN | Sci-Fi Movies")
        let catTrDrama = ProviderCategory(id: "cat-tr", name: "TR | Turkish Drama")
        let catAdult = ProviderCategory(id: "cat-xxx", name: "Adult 18+")
        let catSeriesAction = ProviderCategory(id: "cat-ser-act", name: "EN | Action Series")
        let catLiveSports = ProviderCategory(id: "cat-live-sp", name: "Sports")
        let m1 = StreamItem(id: "m1", name: "Dune Part Two (2024)", streamID: "m1", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/1.jpg"), rating: 8.7)
        let m2 = StreamItem(id: "m2", name: "Interstellar Horizon (2025)", streamID: "m2", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/2.jpg"), rating: 8.3)
        let m3 = StreamItem(id: "m3", name: "Third SciFi (2025)", streamID: "m3", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/3.jpg"), rating: 8.1)
        let mWatched = StreamItem(id: "m-watched", name: "Already Watched (2025)", streamID: "m-watched", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/w.jpg"), rating: 9.0)
        let mDismissed = StreamItem(id: "m-dismissed", name: "Dismissed Movie (2025)", streamID: "m-dismissed", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/d.jpg"), rating: 9.2)
        let mTr = StreamItem(id: "m-tr", name: "Istanbul Nights (2015)", streamID: "m-tr", categoryID: "cat-tr", artwork: URL(string: "https://example.com/tr.jpg"), rating: 6.5)
        let mAdult = StreamItem(id: "m-xxx", name: "Blocked Title", streamID: "m-xxx", categoryID: "cat-xxx", artwork: URL(string: "https://example.com/x.jpg"), rating: 9.9)
        let s1 = StreamItem(id: "s1", name: "Action Show (2025)", streamID: "s1", categoryID: "cat-ser-act", artwork: URL(string: "https://example.com/s1.jpg"), rating: 8.5)
        let chSport = StreamItem(id: "l1", name: "beIN Sports 1 FHD", streamID: "l1", categoryID: "cat-live-sp", artwork: URL(string: "https://example.com/l1.png"))
        let chNews = StreamItem(id: "l2", name: "World News", streamID: "l2", categoryID: "cat-live-news")

        let recHistory = [
            WatchHistoryEntry(section: .movies, item: mWatched, episode: nil, seasonNumber: nil, positionSeconds: 6000, durationSeconds: 6200, watchedAt: Date())
        ]
        let curatedRecs = RecommendationEngine.curate(
            profile: taste,
            watchHistory: recHistory,
            favourites: [],
            libraryItems: [
                .movies: [m1, m2, m3, mWatched, mDismissed, mTr, mAdult],
                .series: [s1],
                .live: [chSport, chNews]
            ],
            categories: [
                .movies: [catEnSciFi, catTrDrama, catAdult],
                .series: [catSeriesAction],
                .live: [catLiveSports]
            ],
            hiddenCategoryKeys: [],
            now: Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
        )
        let pickedIDs = curatedRecs.pickedForYou.map(\.item.id)
        precondition(!pickedIDs.contains("m-watched"), "Already watched movie must be excluded")
        precondition(!pickedIDs.contains("m-dismissed"), "Dismissed movie must be excluded")
        precondition(!pickedIDs.contains("m-xxx"), "Adult category must be excluded")
        precondition(curatedRecs.pickedForYou.filter { $0.item.categoryID == "cat-scifi" }.count <= 2, "Diversity cap: max 2 per category")
        precondition(curatedRecs.pickedForYou.first?.item.categoryID == "cat-scifi", "Preferred EN Sci-Fi must rank first")
        precondition(curatedRecs.becauseYouWatchedTitle == "Already Watched" && curatedRecs.becauseYouWatched.contains(where: { $0.item.id == "m3" }))
        precondition(curatedRecs.liveSports.map(\.id) == ["l1"])
        let seeds = RecommendationEngine.calibrationBatch(
            for: taste,
            roundIndex: 1,
            totalRounds: 1,
            libraryItems: [.movies: [m1, m2, mTr], .series: [s1]],
            categories: [.movies: [catEnSciFi, catTrDrama], .series: [catSeriesAction]],
            hiddenCategoryKeys: []
        ).items
        precondition(!seeds.isEmpty)

        // Favourites-driven recommendations (even with empty TasteProfile): infers language, genre, sports, excludes favourited VOD, anchors "Because You Liked"
        let m4 = StreamItem(id: "m4", name: "Fourth SciFi (2025)", streamID: "m4", categoryID: "cat-scifi", artwork: URL(string: "https://example.com/4.jpg"), rating: 8.0)
        let favSciFi = FavouriteEntry(section: .movies, item: m1, addedAt: Date())
        let favLiveSport = FavouriteEntry(section: .live, item: chSport, addedAt: Date())
        let favOnlyRecs = RecommendationEngine.curate(
            profile: .default,
            watchHistory: [],
            favourites: [favSciFi, favLiveSport],
            libraryItems: [
                .movies: [m1, m2, m3, m4, mTr],
                .live: [chSport, chNews]
            ],
            categories: [
                .movies: [catEnSciFi, catTrDrama],
                .live: [catLiveSports]
            ],
            hiddenCategoryKeys: []
        )
        precondition(!favOnlyRecs.pickedForYou.contains(where: { $0.item.id == "m1" }), "Already-favourited VOD should not duplicate in Picked for You")
        precondition(favOnlyRecs.pickedForYou.first?.item.categoryID == "cat-scifi", "Favourited category/genre/language must boost siblings to top")
        precondition(favOnlyRecs.becauseIsFavourite && favOnlyRecs.becauseYouWatchedTitle == "Dune Part Two")
        precondition(favOnlyRecs.liveSports.map(\.id) == ["l1"], "Favourited live sports channel must automatically surface Live Sports")

        // Top Shelf uses TasteProfile recommendations directly (ranks preferred language/genre ahead of higher-rated unrelated languages)
        let foreignHighRated = StreamItem(
            id: "tr-hi",
            name: "Turkish Blockbuster (2025)",
            streamID: "tr-hi",
            categoryID: "cat-tr",
            artwork: URL(string: "https://example.com/tr-hi.jpg"),
            backdrop: URL(string: "https://example.com/tr-hi-bd.jpg"),
            rating: 9.5
        )
        let personalizedTopShelf = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            libraryItems: [.movies: [foreignHighRated, m1, m2], .series: [s1]],
            categories: [.movies: [catEnSciFi, catTrDrama], .series: [catSeriesAction]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") },
            maxItems: 2,
            tasteProfile: taste,
            now: Date(timeIntervalSince1970: 1_767_225_600)
        )
        precondition(!personalizedTopShelf.entries.contains(where: { $0.id == "movies-tr-hi" }), "Unrelated language must not beat preferred TasteProfile picks on Top Shelf")
        precondition(personalizedTopShelf.entries.first?.contextTitle.contains("PICKED FOR YOU") == true)

        // "Already Watched" hides the watched movie & live channel while positively boosting similar items
        var watchedProfile = TasteProfile.default
        watchedProfile.sports = ["football"]
        watchedProfile.watchedItemIDs = ["\(LibrarySection.movies.id)-m1", "\(LibrarySection.live.id)-l1"]
        watchedProfile.watchedCategoryKeys = ["\(LibrarySection.movies.id)-cat-scifi": 1]
        let watchedRecs = RecommendationEngine.curate(
            profile: watchedProfile,
            watchHistory: [],
            favourites: [],
            libraryItems: [
                .movies: [m1, m2, mTr],
                .live: [chSport, StreamItem(id: "l3", name: "Sky Sports Football", streamID: "l3", categoryID: "cat-live-sp")]
            ],
            categories: [
                .movies: [catEnSciFi, catTrDrama],
                .live: [catLiveSports]
            ],
            hiddenCategoryKeys: []
        )
        precondition(!watchedRecs.pickedForYou.contains(where: { $0.item.id == "m1" }), "Already-watched movie must be hidden")
        precondition(watchedRecs.pickedForYou.first?.item.id == "m2", "Watched category must positively boost similar Sci-Fi movie")
        precondition(!watchedRecs.liveSports.contains(where: { $0.id == "l1" }) && watchedRecs.liveSports.contains(where: { $0.id == "l3" }), "Already-watched live channel must be hidden from Live Sports")

        // Watch Later: toggling, ignoring Live TV, Top Shelf inclusion, & RecommendationEngine integration
        var wl: [WatchLaterEntry] = []
        wl = WatchLaterList.toggling(in: wl, section: .live, item: chSport)
        precondition(wl.isEmpty, "Live TV must not be added to Watch Later")
        wl = WatchLaterList.toggling(in: wl, section: .movies, item: m1)
        precondition(WatchLaterList.contains(wl, section: .movies, itemID: m1.id))
        let wlTopShelf = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            watchLater: wl,
            libraryItems: [.movies: [m1, m2]],
            categories: [.movies: [catEnSciFi]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { item, _ in URL(string: "https://tv.example.com/movie/\(item.id).mp4") }
        )
        precondition(wlTopShelf.entries.contains(where: { $0.group == "watchLater" && $0.id == "Movies-m1" }))
        precondition(!wlTopShelf.entries.contains(where: { $0.group == "featured" }), "Top Shelf must omit Featured row once personal Watch Later/Continue/Favourites entries exist")
        let wlRecs = RecommendationEngine.curate(
            profile: .default,
            watchHistory: [],
            favourites: [],
            watchLater: wl,
            libraryItems: [.movies: [m1, m2, mTr]],
            categories: [.movies: [catEnSciFi, catTrDrama]],
            hiddenCategoryKeys: []
        )
        precondition(!wlRecs.pickedForYou.contains(where: { $0.item.id == "m1" }), "Watch Later item should not duplicate in Picked for You")
        precondition(wlRecs.pickedForYou.first?.item.id == "m2", "Watch Later item must boost similar Sci-Fi movie")
        wl = WatchLaterList.removing(in: wl, section: .movies, itemID: m1.id)
        precondition(wl.isEmpty)

        // DownloadFilePolicy & DownloadedMediaItem
        precondition(DownloadFilePolicy.isDownloadableURL(URL(string: "https://tv.example.com/movie/u/p/123.mp4")!))
        precondition(DownloadFilePolicy.isDownloadableURL(URL(string: "http://tv.example.com/movie/u/p/123.mkv")!))
        precondition(!DownloadFilePolicy.isDownloadableURL(URL(string: "https://tv.example.com/live/u/p/123.m3u8")!))
        precondition(DownloadFilePolicy.preferredExtension(for: URL(string: "https://tv.example.com/movie/u/p/123.mkv")!, containerExtension: "mp4") == "mkv")
        precondition(DownloadFilePolicy.preferredExtension(for: URL(string: "https://tv.example.com/movie/u/p/123")!, containerExtension: "mp4") == "mp4")
        precondition(DownloadFilePolicy.safeFileName(entryID: "Movies-123/abc", extension: "mp4") == "Movies-123_abc.mp4")
        let dlItem = DownloadedMediaItem(
            id: DownloadedMediaItem.entryID(section: .movies, itemID: m1.id),
            section: .movies,
            item: m1,
            parentSeries: nil,
            seasonNumber: nil,
            fileName: "Movies-m1.mp4",
            artworkFileName: nil,
            fileSizeBytes: 1_500_000_000,
            downloadedAt: Date()
        )
        precondition(dlItem.displayTitle == m1.name && !dlItem.formattedSize.isEmpty)
        precondition(!AppSettings.default.downloadOverCellular, "Downloads must default to Wi-Fi only")
        var cellSettings = AppSettings.default
        cellSettings.downloadOverCellular = true
        let decodedCell = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(cellSettings))
        precondition(decodedCell.downloadOverCellular)
        precondition(!legacySettings.downloadOverCellular)

        // Extended Features: M3U + XMLTV + Catch-Up + TV Guide + Custom Lists + Zapper + Profiles + Handoff + Diagnostics
        let sampleM3U = """
        #EXTM3U url-tvg="https://epg.example.com/guide.xml.gz"
        #EXTINF:-1 tvg-id="bein1.qa" tvg-logo="https://img.example.com/bein.png" group-title="Live Sports" catchup="default" catchup-days="5",beIN Sports 1 HD
        https://live.example.com/bein1.m3u8
        #EXTINF:-1 group-title="VOD Movies",Dune Part Two (2024)
        https://vod.example.com/movie/dune2.mp4
        #EXTINF:-1 group-title="Drama Series",Andor S01E01
        https://vod.example.com/series/andor_s01e01.mkv
        """
        let m3uRes = M3UParser.parse(sampleM3U)
        precondition(m3uRes.embeddedEPGURL?.absoluteString == "https://epg.example.com/guide.xml.gz")
        precondition(m3uRes.live.count == 1 && m3uRes.live[0].epgChannelID == "bein1.qa" && m3uRes.live[0].supportsCatchUp)
        precondition(m3uRes.movies.count == 1 && m3uRes.movies[0].name == "Dune Part Two (2024)")
        precondition(m3uRes.series.count == 1 && m3uRes.series[0].name == "Andor S01E01")
        let m3uCreds = ProviderCredentials(server: "https://example.com/list.m3u", username: "", password: "", sourceType: .m3u, xmltvURL: "https://epg.example.com/epg.xml")
        precondition(m3uCreds.isM3U && m3uCreds.isComplete)

        let xmltvSample = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="bein1.qa">
            <title>Champions League Live</title>
            <desc>Group stage matchday</desc>
          </programme>
        </tv>
        """
        let xmltvMap = XMLTVParser.parse(data: Data(xmltvSample.utf8), now: Date(timeIntervalSince1970: 1_796_392_800))
        precondition(xmltvMap["bein1.qa"]?.first?.title == "Champions League Live")

        let archiveItem: StreamItem = try decode(#"{"stream_id": 99, "name": "Sky Sports", "epg_channel_id": "sky.uk", "tv_archive": 1, "tv_archive_duration": 3}"#)
        precondition(archiveItem.supportsCatchUp && archiveItem.tvArchiveDurationDays == 3)
        let pastStart = Date(timeIntervalSince1970: 1_764_800_000)
        let pastProg = EPGProgram(id: "p1", title: "Match Replay", description: "", start: pastStart, end: pastStart.addingTimeInterval(5400))
        let xtCreds = ProviderCredentials(server: "https://tv.example.com", username: "alice", password: "secret")
        let catchUpURL = CatchUpURLBuilder.buildURL(for: archiveItem, program: pastProg, credentials: xtCreds)
        precondition(catchUpURL?.absoluteString.contains("/timeshift/alice/secret/90/") == true)
        precondition(catchUpURL?.absoluteString.hasSuffix("/99.ts") == true)

        let timeline = TVGuideTimeline(anchor: pastStart.addingTimeInterval(1800), hoursBack: 2, hoursAhead: 6, slotMinutes: 30)
        precondition(timeline.slotDates.count == 16)
        precondition(timeline.clampedFrame(for: pastProg, pointsPerMinute: 4.0) != nil)

        var customLists = [CustomChannelList(id: "l1", name: "Match Day", channelIDs: [])]
        customLists = CustomChannelListManager.adding(channelID: "c1", to: "l1", in: customLists)
        customLists = CustomChannelListManager.adding(channelID: "c2", to: "l1", in: customLists)
        customLists = CustomChannelListManager.movingChannel(in: "l1", from: 1, to: 0, in: customLists)
        precondition(customLists[0].channelIDs == ["c2", "c1"])
        var recall = LastChannelRecall()
        recall.recordTune(to: "c1")
        recall.recordTune(to: "c2")
        recall.recordTune(to: "c3")
        recall.recordTune(to: "c1")
        precondition(recall.previousChannelID == "c3" && recall.currentChannelID == "c1")
        precondition(recall.recentChannelIDs == ["c1", "c3", "c2"], "Maintain MRU deduplicated recent Live channels")
        let legacyRecallJSON = Data(#"{"currentChannelID":"c9","previousChannelID":"c8"}"#.utf8)
        let migratedRecall = try JSONDecoder().decode(LastChannelRecall.self, from: legacyRecallJSON)
        precondition(migratedRecall.recentChannelIDs == ["c9", "c8"], "Migrate legacy LastChannelRecall into recentChannelIDs")
        var trimmedRecall = migratedRecall
        trimmedRecall.removeRecent("c9")
        precondition(trimmedRecall.recentChannelIDs == ["c8"] && trimmedRecall.currentChannelID == "c8")

        precondition(UserProfile.mainDefault.storagePrefix == "")
        precondition(UserProfile.kidsTemplate.storagePrefix == "profile.kids." && UserProfile.kidsTemplate.isKids)

        let handoff = HandoffPlaybackPayload(
            item: m1,
            section: .movies,
            playbackURLString: "https://tv.example.com/movie/u/p/m1.mp4",
            positionSeconds: 420,
            senderName: "Sakr iPhone",
            seriesTitle: nil,
            seasonNumber: nil,
            episodeNumber: nil,
            sentAt: .now
        )
        let encodedHandoff = NearbySyncEnvelope.encode(.handoff(handoff))!
        if case let .handoff(decodedHandoff)? = NearbySyncEnvelope.decode(from: encodedHandoff) {
            precondition(decodedHandoff.item.id == m1.id && decodedHandoff.positionSeconds == 420)
        } else {
            preconditionFailure("Expected handoff message")
        }
        let legacyRawCredsData = try JSONEncoder().encode(xtCreds)
        if case let .credentials(decodedLegacy)? = NearbySyncEnvelope.decode(from: legacyRawCredsData) {
            precondition(decodedLegacy.username == "alice")
        } else {
            preconditionFailure("Expected backwards-compatible raw credentials decode")
        }

        let hevcFourCC: UInt32 = 0x63766568 // "hevc" little-endian
        let ac3FourCC: UInt32 = 0x20323561  // "a52 " little-endian (trailing space)
        let dtsFourCC: UInt32 = 0x20737464  // "dts " little-endian (trailing space)
        precondition(StreamDiagnosticsFormatter.fourCCName(hevcFourCC) == "HEVC (H.265)")
        precondition(StreamDiagnosticsFormatter.fourCCName(ac3FourCC) == "AC-3")
        precondition(StreamDiagnosticsFormatter.fourCCName(dtsFourCC) == "DTS")
        precondition(XMLTVParser.parseDate("20261204160000 +0200") == XMLTVParser.parseDate("20261204140000 +0000"))
        precondition(StreamDiagnosticsFormatter.formatChannels(6) == "5.1")
        precondition(StreamDiagnosticsFormatter.formatFPS(num: 60000, den: 1001) == "59.94 fps")
        precondition(TrackLanguageMatcher.inferLanguageCode(from: "Track 2 - Français [FR]") == "fr")

        let acctInfo = XtreamAccountInfo.decode(from: Data(#"{"user_info":{"status":"Active","max_connections":"2","active_cons":"1"}}"#.utf8))
        precondition(acctInfo?.reportedMaxConnections == 2 && acctInfo?.activeConnections == 1)
        let noReportedLimit = XtreamAccountInfo.decode(from: Data(#"{"user_info":{"status":"Active"}}"#.utf8))
        precondition(noReportedLimit != nil && noReportedLimit?.reportedMaxConnections == nil,
                     "Do not enforce a one-stream rule if the provider did not report a limit")

        var extSettings = AppSettings.default
        extSettings.subtitleColor = "yellow"
        extSettings.deinterlaceMode = "on"
        extSettings.audioBoostPercent = 150
        let decodedExt = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(extSettings))
        precondition(decodedExt.subtitleFreetypeColorRGB == 0xFFFF00 && decodedExt.deinterlaceMode == "on" && decodedExt.audioBoostPercent == 150)

        // Schemeless cover_big/movie_image in get_vod_info must NOT overwrite a valid fallback artwork URL
        let fallbackPoster = URL(string: "https://cdn.example.com/poster.jpg")!
        let badVODInfoJSON = Data(#"{"info":{"name":"Test Movie","cover_big":"/relative_path.jpg","movie_image":"N/A"}}"#.utf8)
        let parsedBadVOD = MediaInfoParser.decodeVODInfo(from: badVODInfoJSON, fallbackTitle: "Test Movie", fallbackArtwork: fallbackPoster)
        precondition(parsedBadVOD?.artwork == fallbackPoster, "Schemeless cover_big must fall back to valid movie artwork")

        // TopShelfEntry.applyMediaInfo must upgrade cleartext http:// provider artwork to HTTPS (required by tvOS HeadBoard ATS)
        var tsEntry = TopShelfEntry(
            id: "Movies-ts1",
            title: "Test",
            contextTitle: "TEST",
            summary: nil,
            artworkURL: URL(string: "http://provider.example.com:8080/poster.jpg"),
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://open")!,
            displayURL: nil,
            snapshotJPEG: nil
        )
        let httpsInfo = MediaInfoDetails(
            title: "Test",
            plot: "Plot",
            cast: nil,
            director: nil,
            genre: nil,
            releaseYear: "2025",
            rating: "8.0",
            duration: nil,
            artwork: URL(string: "https://m.media-amazon.com/images/poster.jpg"),
            backdropURL: URL(string: "https://image.tmdb.org/t/p/original/bg.jpg"),
            sources: ["IMDb"]
        )
        tsEntry.applyMediaInfo(httpsInfo)
        precondition(tsEntry.artworkURL?.scheme == "https", "Top Shelf must upgrade http:// provider poster to https:// when enriched")
        precondition(tsEntry.backdropURL?.scheme == "https")

        // CategorySortOrder & A–Z quick-jump index
        let sA = StreamItem(id: "s1", name: "2001 Space Odyssey", rating: 8.3, addedTimestamp: 100)
        let sB = StreamItem(id: "s2", name: "Arrival", rating: 7.9, addedTimestamp: 500)
        let sC = StreamItem(id: "s3", name: "Batman", rating: 9.0, addedTimestamp: 300)
        precondition(CategorySortOrder.recentlyAdded.sort([sA, sB, sC]).map(\.id) == ["s2", "s3", "s1"])
        precondition(CategorySortOrder.topRated.sort([sA, sB, sC]).map(\.id) == ["s3", "s1", "s2"])
        let alphaSorted = CategorySortOrder.alphabetical.sort([sC, sA, sB])
        precondition(alphaSorted.map(\.id) == ["s1", "s2", "s3"])
        let alphaIdx = CategorySortOrder.alphabetIndex(for: alphaSorted)
        precondition(alphaIdx.map(\.letter) == ["#", "A", "B"] && alphaIdx[1].firstItemID == "s2")

        // DownloadGroupHelper groups series episodes sorted by season/episode alongside standalone movies
        let parentShow = StreamItem(id: "show1", name: "Andor")
        let ep2 = DownloadedMediaItem(id: "Series-e2", section: .series, item: StreamItem(id: "e2", name: "Ep 2", episodeNumber: 2), parentSeries: parentShow, seasonNumber: "1", fileName: "e2.mp4", artworkFileName: nil, fileSizeBytes: 500_000_000, downloadedAt: .now)
        let ep1 = DownloadedMediaItem(id: "Series-e1", section: .series, item: StreamItem(id: "e1", name: "Ep 1", episodeNumber: 1), parentSeries: parentShow, seasonNumber: "1", fileName: "e1.mp4", artworkFileName: nil, fileSizeBytes: 400_000_000, downloadedAt: .now)
        let groupedDL = DownloadGroupHelper.group([dlItem, ep2, ep1])
        precondition(groupedDL.movies.count == 1 && groupedDL.seriesGroups.count == 1)
        precondition(groupedDL.seriesGroups[0].episodes.map(\.item.id) == ["e1", "e2"])
        precondition(groupedDL.seriesGroups[0].totalBytes == 900_000_000)

        // OzOTV 2.0: One Title, One Card deduplication & auto-failover
        let dup4K = StreamItem(id: "d4k", name: "EN | Dune Part Two 4K HDR", rating: 8.7)
        let dupFHD = StreamItem(id: "dfhd", name: "Dune Part Two FHD", artwork: URL(string: "https://cdn.example.com/dune.jpg"))
        let dupBK = StreamItem(id: "dbk", name: "Dune Part Two Backup")
        let dupOther = StreamItem(id: "dother", name: "Interstellar 4K")
        let stacked = TitleDeduplicator.deduplicate([dupBK, dupFHD, dup4K, dupOther])
        precondition(stacked.count == 2, "Duplicate quality variants must collapse into 1 card")
        precondition(stacked[0].primary.id == "d4k", "4K variant must win primary slot")
        precondition(stacked[0].primary.artwork?.absoluteString == "https://cdn.example.com/dune.jpg", "Primary must inherit artwork from sibling")
        precondition(stacked[0].variants.map(\.qualityLabel) == ["4K", "FHD", "Backup"])

        // Smart Visual Hubs
        let hubMatches = SmartHubCatalog.buildMatches(
            items: [.movies: [dup4K, dupOther], .live: [chSport]],
            categories: [.movies: [catEnSciFi], .live: [ProviderCategory(id: "c-sport", name: "Live Sports")]],
            hiddenCategoryKeys: [],
            kidsMode: false
        )
        precondition(hubMatches.contains(where: { $0.hub.id == "cinema-4k" && $0.count == 2 }))
        precondition(hubMatches.contains(where: { $0.hub.id == "live-sports" && $0.count >= 1 }))

        // Play Something taste-based random movie picker (must never pick from Favourites, Watch Later, or Continue Watching)
        let psCatSciFi = ProviderCategory(id: "ps-scifi", name: "EN - Sci-Fi Movies")
        let psCatHorror = ProviderCategory(id: "ps-horror", name: "FR - Horror Movies")
        let psFavMovie = StreamItem(id: "ps-fav", name: "Interstellar 4K", categoryID: "ps-scifi", rating: 9.0)
        let psFavDupSD = StreamItem(id: "ps-fav-sd", name: "Interstellar SD", categoryID: "ps-scifi", rating: 8.8)
        let psWLMovie = StreamItem(id: "ps-wl", name: "Arrival 4K", categoryID: "ps-scifi", rating: 8.6)
        let psCWMovie = StreamItem(id: "ps-cw", name: "Blade Runner 2049", categoryID: "ps-scifi", rating: 8.5)
        let psFreshSciFi = StreamItem(id: "ps-fresh", name: "Ex Machina 4K", categoryID: "ps-scifi", rating: 8.2)
        let psWrongLang = StreamItem(id: "ps-fr", name: "French Horror Film", categoryID: "ps-horror", rating: 9.5)
        var psTaste = TasteProfile()
        psTaste.contentLanguages = ["en"]
        psTaste.genres = ["scifi"]
        let playPick = PlaySomethingEngine.pick(
            items: [.movies: [psFavMovie, psFavDupSD, psWLMovie, psCWMovie, psFreshSciFi, psWrongLang]],
            categories: [.movies: [psCatSciFi, psCatHorror]],
            watchHistory: [
                WatchHistoryEntry(section: .movies, item: psCWMovie, episode: nil, seasonNumber: nil, positionSeconds: 600, durationSeconds: 5000, watchedAt: .now)
            ],
            favourites: [FavouriteEntry(section: .movies, item: psFavMovie, addedAt: .now)],
            watchLater: [WatchLaterEntry(section: .movies, item: psWLMovie, addedAt: .now)],
            hiddenCategoryKeys: [],
            tasteProfile: psTaste,
            kidsMode: false
        )
        precondition(
            playPick?.primary.id == "ps-fresh" && playPick?.queue.map { $0.id } == ["ps-fresh"],
            "Play Something must pick a taste-matched discovery movie outside Favourites, Watch Later, and Continue Watching"
        )

        // Option 4 Top Shelf: Quick Jump deep-link round-trip & adaptive group curation (continue + New Episodes + live + picked)
        let quickPSURL = TopShelfPlayPayload.makeQuickURL(action: .playSomething)!
        precondition(TopShelfPlayPayload.decode(from: quickPSURL)?.action == .playSomething)
        let quickHubURL = TopShelfPlayPayload.makeQuickURL(action: .openHub, hubID: "cinema-4k")!
        let decHub = TopShelfPlayPayload.decode(from: quickHubURL)
        precondition(decHub?.action == .openHub && decHub?.hubID == "cinema-4k")
        let tsCurated = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [
                WatchHistoryEntry(section: .movies, item: psCWMovie, episode: nil, seasonNumber: nil, positionSeconds: 600, durationSeconds: 5000, watchedAt: .now)
            ],
            favourites: [
                FavouriteEntry(section: .live, item: chSport, addedAt: .now)
            ],
            watchLater: [],
            libraryItems: [
                .movies: [psCWMovie, psFreshSciFi],
                .series: [StreamItem(id: "andor-1", name: "Andor", artwork: URL(string: "https://image.tmdb.org/t/p/w500/andor.jpg"))],
                .live: [chSport]
            ],
            categories: [.movies: [psCatSciFi], .live: [ProviderCategory(id: "c-sport", name: "Live Sports")]],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in URL(string: "https://stream.example.com/live.m3u8") },
            maxItems: 18,
            tasteProfile: psTaste,
            newEpisodeHints: [TopShelfNewEpisodeHint(seriesID: "andor-1", seriesName: "Andor", newCount: 2)]
        )
        precondition(tsCurated.entries.contains(where: { $0.id == "Series-andor-1" && $0.group == "continue" && $0.statusText == "+2 NEW" }))
        precondition(tsCurated.entries.contains(where: { $0.group == "live" && $0.isLive == true }))
        precondition(tsCurated.entries.contains(where: { $0.id == "Movies-ps-fresh" && $0.group == "picked" }))

        // MediaInfoParser.merge must prefer HTTPS IMDb artwork over cleartext http:// provider artwork so Top Shelf never falls back to placeholder
        let httpProviderInfo = MediaInfoDetails(title: "Dune", plot: nil, cast: nil, director: nil, genre: nil, releaseYear: "2021", rating: nil, imdbVotes: nil, rottenTomatoesScore: nil, duration: nil, artwork: URL(string: "http://iptv.local/dune.jpg"), backdropURL: nil, imdbID: nil, parentsGuide: nil, sources: ["Provider"])
        let httpsIMDbInfo = MediaInfoDetails(title: "Dune", plot: nil, cast: nil, director: nil, genre: nil, releaseYear: "2021", rating: nil, imdbVotes: nil, rottenTomatoesScore: nil, duration: nil, artwork: URL(string: "https://m.media-amazon.com/images/M/dune.jpg"), backdropURL: nil, imdbID: "tt1160419", parentsGuide: nil, sources: ["IMDb"])
        let mergedArt = MediaInfoParser.merge(primary: httpProviderInfo, fallback: httpsIMDbInfo)
        precondition(mergedArt.artwork?.scheme == "https", "Must prefer HTTPS IMDb artwork over cleartext HTTP provider artwork")

        // Per-Profile Taste Studio: hard-blocked genres, min IMDb rating floor, studio boost/mute, and Codable round-trip
        var studioTaste = TasteProfile()
        studioTaste.contentLanguages = ["en"]
        studioTaste.genres = ["scifi", "action"]
        studioTaste.excludedGenres = ["horror"]
        studioTaste.minRating = 7.0
        studioTaste.preferredEra = "recent"
        studioTaste.moods = ["smart"]
        studioTaste.boostedCategoryKeys = ["Movies-st-hbo"]
        studioTaste.excludedCategoryKeys = ["Movies-st-muted"]
        let encodedStudioTaste = try JSONEncoder().encode(studioTaste)
        let decodedStudioTaste = try JSONDecoder().decode(TasteProfile.self, from: encodedStudioTaste)
        precondition(decodedStudioTaste == studioTaste && decodedStudioTaste.minRating == 7.0 && decodedStudioTaste.excludedGenres == ["horror"])

        let stCatHBO = ProviderCategory(id: "st-hbo", name: "EN - HBO Max 4K")
        let stCatHorror = ProviderCategory(id: "st-horror", name: "EN - Horror Movies")
        let stCatMuted = ProviderCategory(id: "st-muted", name: "EN - Action Muted")
        let stGood = StreamItem(id: "st-good", name: "Tenet (2022) 4K", categoryID: "st-hbo", rating: 7.8)
        let stLowRated = StreamItem(id: "st-low", name: "B-Movie Filler (2023)", categoryID: "st-hbo", rating: 4.9)
        let stBlockedGenre = StreamItem(id: "st-hor", name: "Scary Night (2024)", categoryID: "st-horror", rating: 8.4)
        let stMutedCat = StreamItem(id: "st-mut", name: "Muted Action (2024)", categoryID: "st-muted", rating: 8.6)
        let stResult = RecommendationEngine.curate(
            profile: studioTaste,
            watchHistory: [],
            favourites: [],
            libraryItems: [.movies: [stGood, stLowRated, stBlockedGenre, stMutedCat]],
            categories: [.movies: [stCatHBO, stCatHorror, stCatMuted]],
            hiddenCategoryKeys: []
        )
        precondition(
            stResult.pickedForYou.map(\.item.id) == ["st-good"],
            "Taste Studio must enforce excludedGenres, excludedCategoryKeys, and minRating floor"
        )
        let discoveredStudios = RecommendationEngine.discoverProviderStudios(
            categories: [.movies: [stCatHBO, stCatHorror]],
            items: [.movies: [stGood, stLowRated, stBlockedGenre, StreamItem(id: "st-hbo-3", name: "Dune", categoryID: "st-hbo")]],
            hiddenCategoryKeys: [],
            preferredLanguages: ["en"],
            kidsMode: false
        )
        precondition(discoveredStudios.first?.key == "Movies-st-hbo", "Must discover flagship provider studio buckets")

        // Review fixes & enhancements verification:
        // 1. Profile-scoped NewEpisodeRadarStore isolation (Kids vs Main)
        let testDefaults = UserDefaults(suiteName: "com.sakromera.ozotv.tests.radar.\(UUID().uuidString)")!
        NewEpisodeRadarStore.saveKnownCounts(["adult-show": 10], profilePrefix: "", defaults: testDefaults)
        NewEpisodeRadarStore.saveKnownCounts(["kids-show": 4], profilePrefix: "kids.", defaults: testDefaults)
        precondition(NewEpisodeRadarStore.loadKnownCounts(profilePrefix: "", defaults: testDefaults)["kids-show"] == nil)
        precondition(NewEpisodeRadarStore.loadKnownCounts(profilePrefix: "kids.", defaults: testDefaults)["adult-show"] == nil)

        // 2. Taste-aware SmartHubCatalog excludes blocked genres & low ratings
        let hubTasteMatches = SmartHubCatalog.buildMatches(
            items: [.movies: [stGood, stLowRated, stBlockedGenre]],
            categories: [.movies: [stCatHBO, stCatHorror]],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: studioTaste
        )
        let cinema4kItems = hubTasteMatches.first(where: { $0.hub.id == "cinema-4k" })?.items.map(\.item.id) ?? []
        precondition(cinema4kItems == ["st-good"], "SmartHubCatalog must filter out blocked genres and below-minRating items")

        // 3. Cached IMDb likedDirectors/likedActors boost & reason
        var dirTaste = TasteProfile()
        dirTaste.likedDirectors = ["Christopher Nolan"]
        let nolanCache: [String: MediaInfoDetails] = [
            "Movies-st-good": MediaInfoDetails(title: "Tenet", plot: nil, cast: "John David Washington", director: "Christopher Nolan", genre: "Sci-Fi", releaseYear: "2020", rating: "7.8", imdbVotes: nil, rottenTomatoesScore: nil, duration: nil, artwork: nil, imdbID: nil, parentsGuide: nil, sources: ["IMDb"])
        ]
        let dirResult = RecommendationEngine.curate(
            profile: dirTaste,
            watchHistory: [],
            favourites: [],
            libraryItems: [.movies: [stGood]],
            categories: [.movies: [stCatHBO]],
            hiddenCategoryKeys: [],
            mediaInfoCache: nolanCache
        )
        precondition(dirResult.pickedForYou.first?.reason == "Directed by Christopher Nolan", "Must surface cached likedDirector reason")

        // 4. calibrationBatch preserves previously loved titles & relaxes strict rating floor
        var strictDraft = studioTaste
        strictDraft.lovedItemIDs = ["Movies-st-good"]
        strictDraft.minRating = 9.9
        let seedPicks = RecommendationEngine.calibrationBatch(
            for: strictDraft,
            roundIndex: 1,
            totalRounds: 1,
            libraryItems: [.movies: [stGood, stLowRated]],
            categories: [.movies: [stCatHBO]],
            hiddenCategoryKeys: [],
            limit: 12
        ).items
        precondition(seedPicks.contains(where: { $0.id == "Movies-st-good" }), "Must keep previously loved titles visible and relax strict rating floor")

        // 5. CompanionCommand.switchSource & AppSettings.showProfilePickerOnLaunch
        let switchCmd = CompanionCommand(action: .switchSource, seconds: nil, payload: nil, senderName: "Sakr iPhone")
        if case let .companionCommand(decSwitch)? = NearbySyncEnvelope.decode(from: NearbySyncEnvelope.encode(.companionCommand(switchCmd))!) {
            precondition(decSwitch.action == .switchSource)
        } else {
            preconditionFailure("Expected switchSource companion command round-trip")
        }
        precondition(AppSettings.default.showProfilePickerOnLaunch == true)

        // New Episode Radar
        var knownCounts: [String: Int] = ["show1": 10]
        var epAlerts: [NewEpisodeAlert] = []
        let detected = NewEpisodeRadarStore.evaluate(seriesID: "show1", seriesName: "Andor", fetchedEpisodeCount: 12, knownCounts: &knownCounts, alerts: &epAlerts)
        precondition(detected?.newCount == 2 && epAlerts.count == 1)

        // Second-Screen Companion wire envelope round-trip
        let cmd = CompanionCommand(action: .seekDelta, seconds: 15, payload: nil, senderName: "Sakr iPhone")
        let encCmd = NearbySyncEnvelope.encode(.companionCommand(cmd))!
        if case let .companionCommand(decCmd)? = NearbySyncEnvelope.decode(from: encCmd) {
            precondition(decCmd.action == .seekDelta && decCmd.seconds == 15)
        } else {
            preconditionFailure("Expected companionCommand decode")
        }
        let status = CompanionNowPlayingState(deviceName: "Office Roof", title: "Dune Part Two", subtitle: "Movies", section: .movies, isPlaying: true, isMuted: false, positionSeconds: 120, durationSeconds: 9000, artworkURLString: nil, updatedAt: .now)
        let encStatus = NearbySyncEnvelope.encode(.companionStatus(status))!
        if case let .companionStatus(decStatus)? = NearbySyncEnvelope.decode(from: encStatus) {
            precondition(decStatus.deviceName == "Office Roof" && decStatus.isPlaying)
        } else {
            preconditionFailure("Expected companionStatus decode")
        }

        // Arabic provider details must not overwrite English catalog titles or break IMDb/Parents Guide lookup
        let arabicVODJSON = Data(#"{"info":{"name":"كثيب: الجزء الثاني","o_name":"Dune: Part Two","imdb_id":"tt15239678","releasedate":"2024-03-01","rating":"8.5"}}"#.utf8)
        let decodedArabicVOD = MediaInfoParser.decodeVODInfo(from: arabicVODJSON, fallbackTitle: "EN - Dune: Part Two (2024) 4K", fallbackArtwork: nil)
        precondition(decodedArabicVOD?.title == "Dune: Part Two", "Must prefer English o_name over Arabic info.name")
        precondition(decodedArabicVOD?.imdbID == "tt15239678", "Must decode imdb_id from get_vod_info")

        let arabicOnlyVODJSON = Data(#"{"info":{"name":"كثيب: الجزء الثاني","releasedate":"2024-03-01"}}"#.utf8)
        let decodedNoOriginal = MediaInfoParser.decodeVODInfo(from: arabicOnlyVODJSON, fallbackTitle: "EN - Dune: Part Two (2024)", fallbackArtwork: nil)
        precondition(decodedNoOriginal?.title == "Dune: Part Two", "Must keep English catalog title when provider info.name is Arabic")

        let genuineArabicVOD = MediaInfoParser.decodeVODInfo(from: Data(#"{"info":{"name":"الفيل الأزرق"}}"#.utf8), fallbackTitle: "الفيل الأزرق (2014)", fallbackArtwork: nil)
        precondition(genuineArabicVOD?.title == "الفيل الأزرق", "Genuine Arabic titles must remain in Arabic")

        precondition(
            MediaInfoParser.cleanTitleForLookup("EN - Dune: Part Two - كثيب الجزء الثاني (2024) 4K") == "Dune: Part Two",
            "Bilingual IPTV titles must strip Arabic suffix for IMDb lookup"
        )
        let candidates = MediaInfoParser.lookupTitleCandidates(catalogTitle: "The Matrix (1999)", originalName: nil, providerName: "الماتريكس")
        precondition(candidates.first == "The Matrix", "Latin lookup candidate must be queried before Arabic")

        let imdbMultiJSON = Data(#"{"d":[{"id":"tt0087182","l":"Dune","y":1984},{"id":"tt1160419","l":"Dune","y":2021}]}"#.utf8)
        let yearPicked = MediaInfoParser.decodeIMDbSuggestion(from: imdbMultiJSON, fallbackTitle: "Dune", preferredYear: "2021")
        precondition(yearPicked?.imdbID == "tt1160419", "IMDb suggestion must prefer matching release year")

        // OzOTV 3.0 Full Rogue Engine Checks:
        // 1. Personal Match % & Ends-At Clock Engine
        precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: "2h 22m") == 142)
        precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: "118 min") == 118)
        precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: "02:05:00") == 125)
        precondition(OzMatchAndClockEngine.endsAtClockString(remainingSeconds: 3600, now: Date(timeIntervalSince1970: 1_700_000_000)) != nil)
        precondition(OzMatchAndClockEngine.remainingMinutesLabel(durationSeconds: 7200, progress: 0.5, runtimeMinutes: nil) == "60m left")

        var matchTaste = TasteProfile.default
        matchTaste.genres = ["scifi"]
        matchTaste.boostedCategoryKeys = ["Movies-c-scifi"]
        let matchMovie = StreamItem(id: "m-dune", name: "Dune: Part Two (2024) 4K", categoryID: "c-scifi", rating: 8.6)
        let matchPct = OzMatchAndClockEngine.matchPercentage(
            for: matchMovie,
            section: .movies,
            categoryName: "Sci-Fi 4K",
            mediaInfo: nil,
            tasteProfile: matchTaste
        )
        precondition((90...99).contains(matchPct), "Expected high personal match % for boosted sci-fi 8.6 title, got \(matchPct)")

        // 2. Top 10, Editorial Shelves & Storefront Filter Pills (always ending with All Folders)
        let sfCats = [
            ProviderCategory(id: "c-scifi", name: "Netflix Sci-Fi"),
            ProviderCategory(id: "c-com", name: "Comedy Hits")
        ]
        let sfMovies = [
            matchMovie,
            StreamItem(id: "m-1", name: "Blade Runner 2049 (2024) UHD", categoryID: "c-scifi", rating: 8.1),
            StreamItem(id: "m-2", name: "Arrival (2024) 4K", categoryID: "c-scifi", rating: 8.0),
            StreamItem(id: "m-3", name: "Interstellar (2024) HDR", categoryID: "c-scifi", rating: 8.7),
            StreamItem(id: "m-4", name: "Palm Springs (2024) 4K", categoryID: "c-com", rating: 7.9)
        ]
        let topTen = OzStorefrontEngine.buildTopTen(
            sections: [.movies],
            items: [.movies: sfMovies],
            categories: [.movies: sfCats],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: matchTaste
        )
        precondition(topTen.count == 5 && topTen.first?.rank == 1)
        let visibleCats = OzStorefrontEngine.visibleCategories(for: .movies, from: sfCats, hiddenCategoryKeys: [], kidsMode: false)
        precondition(visibleCats.count == sfCats.count, "Provider categories must be preserved directly")
        let edShelves = OzStorefrontEngine.buildEditorialShelves(
            sections: [.movies],
            items: [.movies: sfMovies],
            categories: [.movies: sfCats],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: matchTaste
        )
        precondition(!edShelves.isEmpty, "Expected editorial micro-collections for acclaimed/4K/2024 movies")

        // 3. Live Broadcast Desk Engine & Concierge Vibe Filter
        let liveCats = [ProviderCategory(id: "l-sp", name: "beIN Sports HD"), ProviderCategory(id: "l-nw", name: "World News")]
        let liveChs = [
            StreamItem(id: "ch-1", name: "beIN Sports 1 4K", streamID: "101", categoryID: "l-sp"),
            StreamItem(id: "ch-2", name: "BBC World News HD", streamID: "102", categoryID: "l-nw")
        ]
        let deskPills = LiveBroadcastDeskEngine.buildPills(allLive: liveChs, liveCategories: liveCats, favourites: [], customLists: [], recentChannelIDs: [], hiddenCategoryKeys: [], kidsMode: false)
        precondition(deskPills.map(\.kind) == [.categories, .allChannels], "Empty Recently Played & Favourites must stay hidden until populated")
        let deskPillsPopulated = LiveBroadcastDeskEngine.buildPills(
            allLive: liveChs,
            liveCategories: liveCats,
            favourites: [FavouriteEntry(section: .live, item: liveChs[0], addedAt: .now)],
            customLists: [],
            recentChannelIDs: ["ch-1"],
            hiddenCategoryKeys: [],
            kidsMode: false
        )
        precondition(deskPillsPopulated.map(\.kind) == [.categories, .favourites, .recentlyPlayed, .allChannels])
        let catChs = LiveBroadcastDeskEngine.channelsInCategory("l-sp", allLive: liveChs, liveCategories: liveCats, hiddenCategoryKeys: [], kidsMode: false)
        precondition(catChs.count == 1 && catChs.first?.id == "ch-1")

        let comedyPick = PlaySomethingEngine.pick(
            items: [.movies: sfMovies],
            categories: [.movies: sfCats],
            watchHistory: [],
            favourites: [],
            watchLater: [],
            hiddenCategoryKeys: [],
            tasteProfile: .default,
            kidsMode: false,
            vibe: .quickWatch
        )
        precondition(comedyPick?.primary.id == "m-4", "Concierge quickWatch vibe must pick comedy discovery")

        // 4. Apple TV+ InSight Cast/Director Extraction, Cross-Catalog Related Lookup & Companion Track Actions
        let duneInfo = MediaInfoDetails(
            title: "Dune: Part Two",
            plot: "Paul Atreides unites with Chani and the Fremen.",
            cast: "Timothée Chalamet, Zendaya, Rebecca Ferguson",
            director: "Denis Villeneuve",
            genre: "Sci-Fi",
            releaseYear: "2024",
            rating: "8.6",
            imdbVotes: nil,
            rottenTomatoesScore: nil,
            duration: "166 min",
            artwork: nil,
            imdbID: "tt15239678",
            parentsGuide: ParentsGuideInfo(ageRating: "PG-13", recommendedAge: "13+", safetyScore: 7, watchFor: "Violence", safetySummary: nil, themesSummary: nil),
            sources: ["IMDb"]
        )
        let people = InSightEngine.extractPeople(from: duneInfo)
        precondition(people.first?.role == InSightPerson.Role.director && people.first?.name == "Denis Villeneuve" && people.count == 4)
        let villeneuveCache: [String: MediaInfoDetails] = [
            "Movies-m-1": MediaInfoDetails(title: "Blade Runner 2049", plot: nil, cast: "Ryan Gosling", director: "Denis Villeneuve", genre: "Sci-Fi", releaseYear: "2017", rating: "8.0", imdbVotes: nil, rottenTomatoesScore: nil, duration: nil, artwork: nil, imdbID: nil, parentsGuide: nil, sources: ["IMDb"])
        ]
        let related = InSightEngine.relatedTitles(for: "Denis Villeneuve", excludingItemID: "m-dune", items: [.movies: sfMovies], mediaInfoCache: villeneuveCache, hiddenCategoryKeys: [])
        precondition(related.count == 1 && related.first?.item.id == "m-1")

        let audioCmd = CompanionCommand(action: .cycleAudioTrack, seconds: nil, payload: nil, senderName: "Sakr iPhone")
        if case let .companionCommand(decAudio)? = NearbySyncEnvelope.decode(from: NearbySyncEnvelope.encode(.companionCommand(audioCmd))!) {
            precondition(decAudio.action == .cycleAudioTrack)
        } else {
            preconditionFailure("Expected cycleAudioTrack round-trip")
        }
        let insightStatus = CompanionNowPlayingState(
            deviceName: "Living Room",
            title: "Dune: Part Two",
            subtitle: "Movies",
            section: .movies,
            isPlaying: false,
            isMuted: false,
            positionSeconds: 600,
            durationSeconds: 9960,
            artworkURLString: nil,
            updatedAt: .now,
            plot: duneInfo.plot,
            cast: ["Timothée Chalamet", "Zendaya"],
            director: "Denis Villeneuve",
            rating: "8.6",
            ageRating: "PG-13",
            endsAtText: "10:48 PM",
            sourceLabel: "4K"
        )
        if case let .companionStatus(decInsight)? = NearbySyncEnvelope.decode(from: NearbySyncEnvelope.encode(.companionStatus(insightStatus))!) {
            precondition(decInsight.director == "Denis Villeneuve" && decInsight.ageRating == "PG-13" && decInsight.cast?.count == 2)
        } else {
            preconditionFailure("Expected InSight companionStatus round-trip")
        }

        // Provider-Scoped Switch, Migration, Attachment, Reconciliation & Security Gates:
        let switchSuiteName = "ozotv.test.providerSwitch.\(UUID().uuidString)"
        let switchDefaults = UserDefaults(suiteName: switchSuiteName)!
        defer { switchDefaults.removePersistentDomain(forName: switchSuiteName) }

        // 1. Every data surface has an explicit policy rule
        precondition(ProviderSwitchPolicy.rules.count == ProviderDataSurface.allCases.count, "Every ProviderDataSurface must have an explicit policy")
        precondition(ProviderSwitchPolicy.rule(for: .preferencesAndProfiles).action == .keep)
        precondition(ProviderSwitchPolicy.rule(for: .tastePreferences).action == .keep)
        precondition(ProviderSwitchPolicy.rule(for: .completedDownloads).action == .keep)
        precondition(ProviderSwitchPolicy.rule(for: .favourites).action == .attachToProvider)
        precondition(ProviderSwitchPolicy.rule(for: .watchHistoryAndContinueWatching).action == .attachToProvider)
        precondition(ProviderSwitchPolicy.rule(for: .topShelfOffers).action == .recalculate)
        precondition(ProviderSwitchPolicy.rule(for: .recommendations).action == .recalculate)
        precondition(ProviderSwitchPolicy.rule(for: .programReminders).action == .clear)

        // 2. Scope keys normalize trailing slashes/case on scheme+host while preserving URL path/query case
        let credsA = ProviderCredentials(server: "https://Alpha.Example.com/", username: "Alice", password: "pw1")
        let credsASame = ProviderCredentials(server: "https://alpha.example.com", username: "Alice", password: "pw2")
        let credsB = ProviderCredentials(server: "https://beta.example.com", username: "Alice", password: "pw1")
        let scopeA = ProviderScopeKey.make(from: credsA)
        let scopeASame = ProviderScopeKey.make(from: credsASame)
        let scopeB = ProviderScopeKey.make(from: credsB)
        precondition(!scopeA.isEmpty && scopeA == scopeASame, "Password edits or trailing slashes must map to the same provider scope")
        precondition(scopeA != scopeB && scopeA != ProviderScopeKey.demo)
        precondition(ProviderScopeKey.make(from: .empty).isEmpty)
        let m3uUpper = ProviderCredentials(server: "https://cdn.example.com/Playlist.m3u", username: "", password: "", sourceType: .m3u)
        let m3uLower = ProviderCredentials(server: "https://cdn.example.com/playlist.m3u", username: "", password: "", sourceType: .m3u)
        precondition(ProviderScopeKey.make(from: m3uUpper) != ProviderScopeKey.make(from: m3uLower), "Case-sensitive M3U paths must stay distinct")

        // Signed-out upgrade keeps migration pending rather than dropping legacy data
        let signedOutSuite = "ozotv.test.signedOut.\(UUID().uuidString)"
        let signedOutDefaults = UserDefaults(suiteName: signedOutSuite)!
        defer { signedOutDefaults.removePersistentDomain(forName: signedOutSuite) }
        signedOutDefaults.set(try JSONEncoder().encode([FavouriteEntry(section: .movies, item: StreamItem(id: "77", name: "Legacy", streamID: "77"), addedAt: .now)]), forKey: "ozotv.favourites.v1")
        precondition(!ProviderScopeStorage.migrateLegacyDataIfNeeded(activeScopeKey: "", profilePrefixes: [""], defaults: signedOutDefaults), "Signed-out launch must leave migration pending")
        precondition(ProviderScopeStorage.migrateLegacyDataIfNeeded(activeScopeKey: scopeA, profilePrefixes: [""], defaults: signedOutDefaults), "Connecting after signed-out launch must run pending migration")
        precondition(ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scopeA, defaults: signedOutDefaults).entries.count == 1)

        // 3. One-time migration attaches legacy unscoped favourites (+ watchLater) & history to active provider without wiping settings
        var savedSettings = AppSettings.default
        savedSettings.accentTheme = "crimson"
        savedSettings.appLanguage = "ar"
        AppSettingsStore.save(savedSettings, defaults: switchDefaults)
        let legacyMovie = StreamItem(id: "101", name: "Old Movie", streamID: "101", directSource: URL(string: "https://alpha.example.com/old.mp4"))
        let legacyWLMovie = StreamItem(id: "102", name: "Queued Movie", streamID: "102")
        let legacyFavData = try JSONEncoder().encode([FavouriteEntry(section: .movies, item: legacyMovie, addedAt: .now)])
        let legacyWLData = try JSONEncoder().encode([WatchLaterEntry(section: .movies, item: legacyWLMovie, addedAt: .now)])
        let legacyHistData = try JSONEncoder().encode([WatchHistoryEntry(section: .movies, item: legacyMovie, episode: nil, seasonNumber: nil, positionSeconds: 600, durationSeconds: 3600, watchedAt: .now)])
        switchDefaults.set(legacyFavData, forKey: "ozotv.favourites.v1")
        switchDefaults.set(legacyWLData, forKey: "ozotv.watchLater.v1")
        switchDefaults.set(legacyHistData, forKey: "ozotv.watchHistory.v1")

        let didMigrate = ProviderScopeStorage.migrateLegacyDataIfNeeded(activeScopeKey: scopeA, profilePrefixes: ["", "profile.kids."], defaults: switchDefaults)
        precondition(didMigrate, "First migration must run once")
        precondition(!ProviderScopeStorage.migrateLegacyDataIfNeeded(activeScopeKey: scopeA, profilePrefixes: [""], defaults: switchDefaults), "Migration must be idempotent")
        let migratedFavs = ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scopeA, defaults: switchDefaults)
        let migratedHist = ProviderScopeStorage.loadHistory(profilePrefix: "", scopeKey: scopeA, defaults: switchDefaults)
        precondition(migratedFavs.entries.count == 2, "Migration must preserve favourites and merge legacy watchLater")
        precondition(migratedHist.entries.count == 1 && migratedHist.entries.first?.positionSeconds == 600)
        precondition(AppSettingsStore.load(defaults: switchDefaults).accentTheme == "crimson" && AppSettingsStore.load(defaults: switchDefaults).appLanguage == "ar", "Migration must never wipe user preferences")

        // 4. Provider B is isolated from Provider A; switching back restores A; deleting A permanently purges A's data & cache
        precondition(ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scopeB, defaults: switchDefaults).entries.isEmpty)
        precondition(ProviderScopeStorage.loadHistory(profilePrefix: "", scopeKey: scopeB, defaults: switchDefaults).entries.isEmpty)
        let multiCacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("ozotv-multicache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: multiCacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: multiCacheDir) }
        let cacheKeyA = ProviderScopeKey.cacheAccountKey(from: credsA)
        let cacheKeyB = ProviderScopeKey.cacheAccountKey(from: credsB)
        LibraryCacheStore.save(CachedLibrarySnapshot(accountKey: cacheKeyA, savedAt: .now, live: [], movies: [legacyMovie], series: [], liveCategories: [], movieCategories: [], seriesCategories: []), directory: multiCacheDir)
        LibraryCacheStore.save(CachedLibrarySnapshot(accountKey: cacheKeyB, savedAt: .now, live: [], movies: [StreamItem(id: "201", name: "Beta Film", streamID: "201")], series: [], liveCategories: [], movieCategories: [], seriesCategories: []), directory: multiCacheDir)
        precondition(LibraryCacheStore.load(forAccountKey: cacheKeyA, directory: multiCacheDir) != nil)
        precondition(LibraryCacheStore.load(forAccountKey: cacheKeyB, directory: multiCacheDir) != nil)

        ProviderScopeStorage.purgeProviderData(scopeKey: scopeA, profilePrefixes: ["", "profile.kids."], cacheAccountKey: cacheKeyA, cacheDirectory: multiCacheDir, defaults: switchDefaults, cloud: nil)
        precondition(ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scopeA, defaults: switchDefaults).entries.isEmpty, "Deleting provider A must purge its attached favourites")
        precondition(ProviderScopeStorage.loadHistory(profilePrefix: "", scopeKey: scopeA, defaults: switchDefaults).entries.isEmpty, "Deleting provider A must purge its attached watch history")
        precondition(LibraryCacheStore.load(forAccountKey: cacheKeyA, directory: multiCacheDir) == nil, "Deleting provider A must remove its catalog cache")
        precondition(LibraryCacheStore.load(forAccountKey: cacheKeyB, directory: multiCacheDir) != nil, "Deleting provider A must leave provider B cache intact")

        // 5. A partial response must not erase saved entries, and a returning title should refresh in place.
        let liveOnly = ProviderCatalogReconciler.buildLookup(from: [.live: [StreamItem(id: "101", name: "Live channel with the same ID")]])
        let partialFavs = ProviderCatalogReconciler.reconcileFavourites(migratedFavs.entries, using: liveOnly)
        let partialHist = ProviderCatalogReconciler.reconcileWatchHistory(migratedHist.entries, using: liveOnly)
        precondition(partialFavs.entries == migratedFavs.entries && partialFavs.unavailableCount == 2,
                     "A live-only refresh must retain movie favourites in their saved order")
        precondition(partialHist.entries == migratedHist.entries && partialHist.unavailableCount == 1,
                     "A live-only refresh must retain the movie's progress instead of matching a Live TV ID")
        let refreshProfile = "profile.refresh."
        ProviderScopeStorage.saveFavourites(partialFavs.entries, updatedAt: migratedFavs.updatedAt, profilePrefix: refreshProfile, scopeKey: scopeA, defaults: switchDefaults)
        ProviderScopeStorage.saveHistory(partialHist.entries, clearedAt: migratedHist.clearedAt, deletedIDs: migratedHist.deletedIDs, profilePrefix: refreshProfile, scopeKey: scopeA, defaults: switchDefaults)
        let savedFavs = ProviderScopeStorage.loadFavourites(profilePrefix: refreshProfile, scopeKey: scopeA, defaults: switchDefaults)
        let savedHist = ProviderScopeStorage.loadHistory(profilePrefix: refreshProfile, scopeKey: scopeA, defaults: switchDefaults)
        let fresh101 = StreamItem(id: "101", name: "Old Movie (Updated)", streamID: "101", directSource: URL(string: "https://alpha.example.com/fresh.mp4"))
        let restoredMovies = ProviderCatalogReconciler.buildLookup(from: [.movies: [fresh101]])
        let recFavs = ProviderCatalogReconciler.reconcileFavourites(savedFavs.entries, using: restoredMovies)
        precondition(recFavs.entries.map(\.id) == migratedFavs.entries.map(\.id)
                     && recFavs.unavailableCount == 1 && recFavs.entries.first { $0.item.id == fresh101.id }?.item == fresh101)
        let recHist = ProviderCatalogReconciler.reconcileWatchHistory(savedHist.entries, using: restoredMovies)
        precondition(recHist.entries.first?.item == fresh101 && recHist.entries.first?.positionSeconds == 600 && recHist.unavailableCount == 0)
        let m3uOldRow = StreamItem(id: "m3u-2-abc", name: "Channel X", streamID: "m3u-2-abc", directSource: URL(string: "https://m3u.example.com/live/chx.m3u8"))
        let m3uMovedRow = StreamItem(id: "m3u-9-abc", name: "Channel X", streamID: "m3u-9-abc", directSource: URL(string: "https://m3u.example.com/live/chx.m3u8"))
        let movedPlaylist = ProviderCatalogReconciler.buildLookup(from: [.live: [m3uMovedRow]])
        let m3uRec = ProviderCatalogReconciler.reconcileFavourites([FavouriteEntry(section: .live, item: m3uOldRow, addedAt: .now)], using: movedPlaylist)
        precondition(m3uRec.entries.first?.item == m3uMovedRow && m3uRec.unavailableCount == 0, "M3U row reorder must match exact directSource URL")
        let earlier = Date(timeIntervalSince1970: 100)
        let later = earlier.addingTimeInterval(60)
        let staleRow = WatchHistoryEntry(section: .movies, item: m3uOldRow, episode: nil, seasonNumber: nil, positionSeconds: 30, durationSeconds: 7200, watchedAt: earlier)
        let currentRow = WatchHistoryEntry(section: .movies, item: m3uMovedRow, episode: nil, seasonNumber: nil, positionSeconds: 90, durationSeconds: 7200, watchedAt: later)
        let movedMovie = ProviderCatalogReconciler.buildLookup(from: [.movies: [m3uMovedRow]])
        let staleCloud = SyncedHistoryPayload(updatedAt: earlier, clearedAt: nil, entries: [staleRow])
        let cloudMerge = UserLibrarySyncMerger.mergeHistory(local: [currentRow], localClearedAt: nil, remote: staleCloud, limit: 2)
        let mergedRows = ProviderCatalogReconciler.reconcileWatchHistory(cloudMerge.entries, using: movedMovie, deletedIDs: cloudMerge.deletedEntryDates)
        precondition(mergedRows.entries == [currentRow], "After sync, old and new playlist rows must keep only the latest watch position")
        let deletedRow = ProviderCatalogReconciler.reconcileWatchHistory([staleRow], using: movedMovie, deletedIDs: [currentRow.id: later])
        precondition(deletedRow.entries.isEmpty, "A stale playlist row must not resurrect history explicitly deleted under its current ID")

        let savedEpisode = StreamItem(id: "ep-1", name: "One", directSource: URL(string: "https://old.example.org/one.mp4"))
        let currentEpisode = StreamItem(id: "ep-1", name: "One", directSource: URL(string: "https://cdn.example.org/one.mp4"))
        let parent = StreamItem(id: "series", name: "Series")
        let seriesProgress = WatchHistoryEntry(section: .series, item: parent, episode: savedEpisode, seasonNumber: "1", positionSeconds: 480, durationSeconds: 1800, watchedAt: earlier)
        let seriesCatalog = ProviderCatalogReconciler.buildLookup(from: [.series: [parent]])
        precondition(ProviderCatalogReconciler.reconcileWatchHistory([seriesProgress], using: seriesCatalog).entries == [seriesProgress],
                     "A parent record is not a reason to clear the saved episode or position")
        precondition(SeriesDetails(info: nil, episodes: ["1": [currentEpisode]]).episode(matching: savedEpisode) == currentEpisode
                     && SeriesDetails(info: nil, episodes: [:]).episode(matching: savedEpisode) == nil,
                     "A saved episode resolves only from current details, even if its URL changed")

        // 6. TasteProfile strips all provider-scoped IDs while preserving all user preferences
        var richTaste = TasteProfile.default
        richTaste.hasCompletedOnboarding = true
        richTaste.contentLanguages = ["en", "ar"]
        richTaste.genres = ["scifi", "drama"]
        richTaste.moods = ["smart"]
        richTaste.minRating = 7.5
        richTaste.likedDirectors = ["Denis Villeneuve"]
        richTaste.seedCategoryKeys = ["Movies-12"]
        richTaste.lovedItemIDs = ["Movies-101"]
        richTaste.dismissedItemIDs = ["Movies-999"]
        richTaste.watchedItemIDs = ["Movies-555"]
        richTaste.watchedCategoryKeys = ["Movies-12": 4]
        let cleanedTaste = richTaste.clearingProviderScopedSignals()
        precondition(cleanedTaste.hasCompletedOnboarding && cleanedTaste.contentLanguages == ["en", "ar"] && cleanedTaste.genres == ["scifi", "drama"] && cleanedTaste.likedDirectors == ["Denis Villeneuve"] && cleanedTaste.minRating == 7.5)
        precondition(cleanedTaste.seedCategoryKeys.isEmpty && cleanedTaste.lovedItemIDs.isEmpty && cleanedTaste.dismissedItemIDs.isEmpty && cleanedTaste.watchedItemIDs.isEmpty && cleanedTaste.watchedCategoryKeys.isEmpty)

        // 7. Completed offline download strips provider links while keeping local file & title
        let switchDLItem = DownloadedMediaItem(
            id: "Movies-101",
            section: .movies,
            item: legacyMovie,
            parentSeries: nil,
            seasonNumber: nil,
            fileName: "Movies-101.mp4",
            artworkFileName: "art-Movies-101.img",
            fileSizeBytes: 1_048_576,
            downloadedAt: .now
        )
        let strippedDL = switchDLItem.strippingProviderLinks()
        precondition(strippedDL.id == "offline-Movies-101" && strippedDL.fileName == "Movies-101.mp4" && strippedDL.artworkFileName == "art-Movies-101.img" && strippedDL.displayTitle == "Old Movie")
        precondition(strippedDL.isDetachedOffline && strippedDL.providerScopeKey == nil)
        precondition(strippedDL.item.directSource == nil && strippedDL.item.streamID == nil && strippedDL.item.artwork == nil)
        let roundTrippedDL = try JSONDecoder().decode(DownloadedMediaItem.self, from: JSONEncoder().encode(strippedDL))
        precondition(roundTrippedDL.id == "offline-Movies-101" && roundTrippedDL.isDetachedOffline && roundTrippedDL.item.id.hasPrefix("offline-") && roundTrippedDL.item.directSource == nil, "JSON round-trip must never resurrect old provider panel IDs")

        // 8. Top Shelf deep-link & artwork carry-forward reject mismatched providers
        let scopedPayload = TopShelfPlayPayload(action: .play, section: .movies, item: legacyMovie, providerScopeKey: scopeA)
        let encodedPayloadURL = scopedPayload.makeURL()!
        let decodedScopedPayload = TopShelfPlayPayload.decode(from: encodedPayloadURL)!
        precondition(decodedScopedPayload.isValidForProvider(scopeKey: scopeA))
        precondition(!decodedScopedPayload.isValidForProvider(scopeKey: scopeB), "Old provider Top Shelf deep link must be rejected after switch")
        precondition(!decodedScopedPayload.isValidForProvider(scopeKey: ""), "Item deep link must be rejected when signed out")
        let quickPayload = TopShelfPlayPayload.decode(from: TopShelfPlayPayload.makeQuickURL(action: .openSearch)!)!
        precondition(quickPayload.isValidForProvider(scopeKey: scopeB), "Quick navigation links remain valid across providers")

        let prevArtEntry = TopShelfEntry(id: "Movies-101", title: "Old", contextTitle: "MOVIE", artworkURL: URL(string: "https://image.tmdb.org/t/p/w500/old.jpg"), playURL: encodedPayloadURL)
        let newNoArtEntry = TopShelfEntry(id: "Movies-101", title: "New", contextTitle: "MOVIE", artworkURL: nil, playURL: encodedPayloadURL)
        let carriedAcrossProviders = SharedTopShelfStore.carryForwardVerifiedArtwork(
            into: [newNoArtEntry],
            from: TopShelfSnapshot(items: [prevArtEntry], updatedAt: .now, providerScopeKey: scopeA),
            expectedProviderScopeKey: scopeB
        )
        precondition(carriedAcrossProviders[0].artworkURL == nil, "Must never carry artwork from Provider A onto Provider B colliding item ID")

        // 9. Direct streamID EPG overrides are stripped while grp: channel-name matches survive
        ManualEPGOverrideStore.save(["101": "bbc1.uk", "grp:bbc|1|||": "bbc1.uk"], defaults: switchDefaults, cloud: nil)
        let removedDirectEPG = ManualEPGOverrideStore.stripProviderDirectKeys(defaults: switchDefaults, cloud: nil)
        precondition(removedDirectEPG == 1)
        let remainingOverrides = ManualEPGOverrideStore.load(defaults: switchDefaults, cloud: nil)
        precondition(remainingOverrides["101"] == nil && remainingOverrides["grp:bbc|1|||"] == "bbc1.uk")

        // 10. Plain-language switch summary reflects explicit rules
        let summary = ProviderSwitchSummary(
            targetProviderName: "Beta TV",
            targetScopeKey: scopeB,
            profileID: UserProfile.defaultID,
            restoredFavouritesCount: 3,
            restoredHistoryCount: 2,
            unavailableSavedItemCount: 1,
            clearedHiddenCategoriesCount: 2,
            cancelledRemindersCount: 1,
            keptLocalDownloadsCount: 2
        )
        precondition(summary.headline == "Switched to Beta TV")
        precondition(summary.applies(to: scopeB, profileID: UserProfile.defaultID))
        precondition(!summary.applies(to: scopeA, profileID: UserProfile.defaultID) && !summary.applies(to: scopeB, profileID: "kids"),
                     "A switch result must only appear for the provider and profile it was generated for.")
        precondition(summary.unavailableSavedItemCount == 1)
        precondition(summary.details.contains(where: { $0.contains("Kept: your settings") }))
        precondition(summary.details.contains(where: { $0.contains("3 favourites and 2 watch history items") }))
        precondition(summary.details.contains(where: { $0.contains("Kept 1 saved item not currently available") }))
        precondition(summary.details.contains(where: { $0.contains("2 completed offline downloads") }))

        // 11. Individual & bulk episode Watched/Unwatched + firstUnwatchedSeason (Option A)
        let optSeries = StreamItem(id: "ser-opt-a", name: "The 100")
        let s1e1 = StreamItem(id: "s1e1", name: "Pilot", episodeNumber: 1)
        let s1e2 = StreamItem(id: "s1e2", name: "Earth Skills", episodeNumber: 2)
        let s1e3 = StreamItem(id: "s1e3", name: "Earth Kills", episodeNumber: 3)
        let s2e1 = StreamItem(id: "s2e1", name: "The 48", episodeNumber: 1)
        let s2e2 = StreamItem(id: "s2e2", name: "Inclement Weather", episodeNumber: 2)
        let optDetails = SeriesDetails(
            info: nil,
            episodes: ["1": [s1e1, s1e2, s1e3], "2": [s2e1, s2e2]]
        )
        let allOptEps = optDetails.allEpisodes
        precondition(optDetails.firstUnwatchedSeason(for: nil) == "1")

        // Marking E1 & E2 watched (catch-up) queues E3 as Up Next and keeps Season 1 active
        var optHistory: [WatchHistoryEntry] = []
        optHistory = WatchHistory.settingEpisodesWatched(
            in: optHistory,
            series: optSeries,
            episodes: [s1e1, s1e2],
            seasonNumber: "1",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(optHistory.count == 1)
        precondition(optHistory[0].isEpisodeWatched("s1e1") && optHistory[0].isEpisodeWatched("s1e2") && !optHistory[0].isEpisodeWatched("s1e3"))
        precondition(optHistory[0].episode?.id == "s1e3" && optHistory[0].isQueuedNextEpisode == true, "Must advance Up Next to first unwatched episode after target")
        precondition(optDetails.firstUnwatchedSeason(for: optHistory[0]) == "1")

        // Marking entire Season 1 watched advances to Season 2 E1 and auto-selects Season 2
        optHistory = WatchHistory.settingEpisodesWatched(
            in: optHistory,
            series: optSeries,
            episodes: [s1e1, s1e2, s1e3],
            seasonNumber: "1",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(optHistory[0].isEpisodeWatched("s1e3") && optHistory[0].episode?.id == "s2e1" && optHistory[0].seasonNumber == "2")
        precondition(optDetails.firstUnwatchedSeason(for: optHistory[0]) == "2")

        // Marking an earlier episode watched while mid-way through a later episode preserves active mid-episode progress
        optHistory = WatchHistory.recordingStart(
            in: optHistory,
            section: .series,
            item: optSeries,
            episode: s2e2,
            seasonNumber: "2"
        )
        optHistory = WatchHistory.updatingProgress(
            in: optHistory,
            section: .series,
            itemID: optSeries.id,
            episodeID: s2e2.id,
            positionSeconds: 900,
            durationSeconds: 2600
        )
        optHistory = WatchHistory.settingEpisodeWatched(
            in: optHistory,
            series: optSeries,
            episode: s2e1,
            seasonNumber: "2",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(optHistory[0].episode?.id == "s2e2" && optHistory[0].positionSeconds == 900, "Marking another episode watched must preserve active mid-episode progress")
        precondition(optHistory[0].isEpisodeWatched("s2e1") && !optHistory[0].isEpisodeWatched("s2e2"))

        // Unmarking a single episode on a manually-marked-watched series keeps all other episodes watched
        optHistory = WatchHistory.settingEpisodesWatched(
            in: optHistory,
            series: optSeries,
            episodes: [s2e1, s2e2],
            seasonNumber: "2",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(optHistory[0].isCompleted && optDetails.firstUnwatchedSeason(for: optHistory[0]) == "2")
        optHistory = WatchHistory.settingEpisodeWatched(
            in: optHistory,
            series: optSeries,
            episode: s1e2,
            seasonNumber: "1",
            watched: false,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(!optHistory[0].isEpisodeWatched("s1e2") && optHistory[0].isEpisodeWatched("s1e1") && optHistory[0].isEpisodeWatched("s2e2"))
        precondition(optHistory[0].episode?.id == "s1e2" && optHistory[0].isQueuedNextEpisode == true)
        precondition(optDetails.firstUnwatchedSeason(for: optHistory[0]) == "1")

        // Marking only the finale watched falls back to earliest earlier unwatched episode (stays in Up Next)
        let finaleOnly = WatchHistory.settingEpisodeWatched(
            in: [],
            series: optSeries,
            episode: s2e2,
            seasonNumber: "2",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )
        precondition(finaleOnly[0].isEpisodeWatched("s2e2") && !finaleOnly[0].isCompleted)
        precondition(finaleOnly[0].episode?.id == "s1e1" && finaleOnly[0].isQueuedNextEpisode == true, "Marking only finale watched must keep earlier unwatched episodes in Up Next")

        // nextUnwatchedEpisode skips episodes explicitly marked watched AND falls back to earlier unwatched before nil
        precondition(WatchHistory.nextUnwatchedEpisode(after: "s1e1", in: allOptEps, entry: optHistory[0])?.id == "s1e2")
        let skipE2Entry = WatchHistory.settingEpisodeWatched(
            in: [],
            series: optSeries,
            episode: s1e2,
            seasonNumber: "1",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )[0]
        precondition(WatchHistory.nextUnwatchedEpisode(after: "s1e1", in: allOptEps, entry: skipE2Entry)?.id == "s1e3", "Auto-advance must skip already-watched E2 and pick E3")
        let wrapFallbackEntry = WatchHistory.settingEpisodesWatched(
            in: [],
            series: optSeries,
            episodes: [s1e1, s1e3, s2e2],
            seasonNumber: "1",
            watched: true,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }
        )[0]
        precondition(WatchHistory.nextUnwatchedEpisode(after: "s2e1", in: allOptEps, entry: wrapFallbackEntry)?.id == "s1e2", "Must fall back to earlier unwatched E2 when all episodes after S2E1 are already watched")

        // Cross-device sync merge:
        // (a) preserves explicit per-episode unmark tombstone even when active episode is different
        // (b) preserves explicit unmark even if another device was active on a different episode later (LWW per-episode dates)
        // (c) never drops Watched status when rewatching an already-watched episode
        let syncT0 = Date(timeIntervalSince1970: 1_770_000_000)
        let syncT1 = syncT0.addingTimeInterval(60)
        let syncT2 = syncT0.addingTimeInterval(180)
        let olderDevice = [
            WatchHistoryEntry(
                section: .series,
                item: optSeries,
                episode: s1e3,
                seasonNumber: "1",
                positionSeconds: 400,
                durationSeconds: 2600,
                watchedAt: syncT0,
                episodePositions: ["s1e1": 1200],
                completedEpisodeIDs: ["s1e1", "s1e2"],
                episodeWatchedDates: ["s1e1": syncT0, "s1e2": syncT0]
            )
        ]
        let newerUnmarked = WatchHistory.settingEpisodeWatched(
            in: olderDevice,
            series: optSeries,
            episode: s1e1,
            seasonNumber: "1",
            watched: false,
            allEpisodes: allOptEps,
            seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) },
            now: syncT1
        )
        let (mergedAfterUnmark, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: newerUnmarked,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT0, clearedAt: nil, entries: olderDevice, deletedEntryDates: [:])
        )
        precondition(!mergedAfterUnmark[0].isEpisodeWatched("s1e1"), "Sync merge must not resurrect an explicitly unmarked episode from an older device")
        precondition(mergedAfterUnmark[0].isEpisodeWatched("s1e2"), "Unrelated watched episodes must survive sync merge")
        precondition(mergedAfterUnmark[0].episodePositions["s1e1"] == nil, "Tombstone must suppress stale resume position from older device")

        // (b) Device B starts E3 at T+180 (watchedAt > T+60) while carrying E1 completed at T+0 -> E1 must STAY unmarked
        let deviceBLaterActivity = WatchHistory.recordingStart(
            in: olderDevice,
            section: .series,
            item: optSeries,
            episode: s2e1,
            seasonNumber: "2",
            now: syncT2
        )
        let (mergedLaterOtherEp, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: newerUnmarked,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT2, clearedAt: nil, entries: deviceBLaterActivity, deletedEntryDates: [:])
        )
        precondition(!mergedLaterOtherEp[0].isEpisodeWatched("s1e1"), "Activity on a different episode must not resurrect an episode explicitly unmarked later than its completion date")
        precondition(mergedLaterOtherEp[0].isEpisodeWatched("s1e2"))

        // (c) Rewatching an already-watched episode for 30s and syncing preserves its Watched status
        var rewatchEntries = WatchHistory.recordingStart(in: olderDevice, section: .series, item: optSeries, episode: s1e1, seasonNumber: "1", now: syncT1)
        rewatchEntries = WatchHistory.updatingProgress(in: rewatchEntries, section: .series, itemID: optSeries.id, episodeID: s1e1.id, positionSeconds: 30, durationSeconds: 2600, now: syncT1)
        let (mergedRewatch, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: rewatchEntries,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT1, clearedAt: nil, entries: rewatchEntries, deletedEntryDates: [:])
        )
        precondition(mergedRewatch[0].isEpisodeWatched("s1e1"), "Rewatching a watched episode and syncing must preserve its Watched badge")

        // (d) Legacy pre-upgrade entry (empty episodeWatchedDates) backfills its original watchedAt before bumping watchedAt
        let legacyPreUpgrade = [
            WatchHistoryEntry(
                section: .series,
                item: optSeries,
                episode: s1e2,
                seasonNumber: "1",
                positionSeconds: 100,
                durationSeconds: 2600,
                watchedAt: syncT0,
                completedEpisodeIDs: ["s1e1"]
            )
        ]
        let legacyDeviceB = WatchHistory.recordingStart(in: legacyPreUpgrade, section: .series, item: optSeries, episode: s1e3, seasonNumber: "1", now: syncT2)
        let legacyUnmarkA = WatchHistory.settingEpisodeWatched(in: legacyPreUpgrade, series: optSeries, episode: s1e1, seasonNumber: "1", watched: false, allEpisodes: allOptEps, seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }, now: syncT1)
        let (mergedLegacy, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: legacyUnmarkA,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT2, clearedAt: nil, entries: legacyDeviceB, deletedEntryDates: [:])
        )
        precondition(!mergedLegacy[0].isEpisodeWatched("s1e1"), "Legacy pre-upgrade completion must backfill original watchedAt so a newer unmark wins")

        // (e) Merging two devices that independently finished the two remaining episodes clears stale isQueuedNextEpisode
        let twoEps = [s2e1, s2e2]
        let devAMarkedE1 = WatchHistory.settingEpisodeWatched(in: [], series: optSeries, episode: s2e1, seasonNumber: "2", watched: true, allEpisodes: twoEps, seasonForEpisode: { _ in "2" }, now: syncT0)
        let devBMarkedE2 = WatchHistory.settingEpisodeWatched(in: [], series: optSeries, episode: s2e2, seasonNumber: "2", watched: true, allEpisodes: twoEps, seasonForEpisode: { _ in "2" }, now: syncT1)
        let (mergedBothDone, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: devBMarkedE2,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT0, clearedAt: nil, entries: devAMarkedE1, deletedEntryDates: [:])
        )
        precondition(mergedBothDone[0].isEpisodeWatched("s2e1") && mergedBothDone[0].isEpisodeWatched("s2e2"))
        precondition(!mergedBothDone[0].isQueuedNextEpisode && mergedBothDone[0].isCompleted, "Fully watched series after merge must clear stale isQueuedNextEpisode")

        // (f) Merging an older mid-episode checkpoint with a newer Watched mark does not resurrect cleared resume position
        let olderCheckpoint = [
            WatchHistoryEntry(
                section: .series,
                item: optSeries,
                episode: s1e2,
                seasonNumber: "1",
                positionSeconds: 500,
                durationSeconds: 2600,
                watchedAt: syncT0,
                episodePositions: ["s1e1": 600]
            )
        ]
        let newerMarkedE1 = WatchHistory.settingEpisodeWatched(in: olderCheckpoint, series: optSeries, episode: s1e1, seasonNumber: "1", watched: true, allEpisodes: allOptEps, seasonForEpisode: { optDetails.seasonNumber(containing: $0.id) }, now: syncT1)
        let (mergedClearedPos, _, _) = UserLibrarySyncMerger.mergeHistory(
            local: newerMarkedE1,
            localClearedAt: nil,
            localDeletedAt: [:],
            remote: SyncedHistoryPayload(updatedAt: syncT0, clearedAt: nil, entries: olderCheckpoint, deletedEntryDates: [:])
        )
        precondition(mergedClearedPos[0].episodePositions["s1e1"] == nil, "Newer Watched mark must suppress older saved resume checkpoint during sync")

        // Top Shelf surfaces unfinished Continue Watching entries even if stale watchedItemIDs contains the series ID
        var staleWatchedTaste = TasteProfile.default
        staleWatchedTaste.watchedItemIDs = ["\(LibrarySection.series.id)-\(optSeries.id)"]
        let tsStaleWatched = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [finaleOnly[0]],
            favourites: [],
            watchLater: [],
            libraryItems: [.series: [optSeries]],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in URL(string: "https://tv.example.com/series/ep.mp4") },
            tasteProfile: staleWatchedTaste
        )
        precondition(tsStaleWatched.entries.contains(where: { $0.id == "\(LibrarySection.series.id)-\(optSeries.id)" && $0.group == "continue" }), "Top Shelf Continue Watching must match Home and ignore stale watchedItemIDs")

        print("Library search, history, continue watching, favourites, live edge, provider sync, EPG, up next, hidden categories, media info, parents guide, phone QR setup, settings, 6-language L10n, Top Shelf, library cache, chapters, scrubber, iCloud sync, reconnect, multi-provider, demo catalog, low data mode, recommendations, watch later, downloads, M3U/XMLTV, catch-up, TV guide, custom lists, profiles, handoff, diagnostics & OzOTV 3.0 Full Rogue: all checks passed.")
    }

    private static func testDefaultProviderPortMigration() throws {
        let provider = ProviderCredentials(server: "https://tv.example.com", username: "fixture", password: "example")
        let explicit = ProviderCredentials(server: "https://tv.example.com:443/", username: provider.username, password: provider.password)
        let otherPort = ProviderCredentials(server: "https://tv.example.com:8443/", username: provider.username, password: provider.password)
        let scope = ProviderScopeKey.make(from: provider)
        let otherScope = ProviderScopeKey.make(from: otherPort)
        let alias = ProviderScopeKey.defaultPortAlias(from: provider)!
        precondition(scope == ProviderScopeKey.make(from: explicit) && scope != otherScope && scope != alias.scopeKey)
        precondition(ProviderScopeKey.cacheAccountKey(from: explicit) == ProviderScopeKey.cacheAccountKey(from: provider))
        precondition(ProviderScopeKey.defaultPortAlias(from: otherPort) == nil)

        let suite = "ozotv-default-port-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = StreamItem(id: "one", name: "One", streamID: "one")
        let second = StreamItem(id: "two", name: "Two", streamID: "two")
        let earlier = Date(timeIntervalSince1970: 1_798_000_000)
        let newer = earlier.addingTimeInterval(60)
        let saved = FavouriteEntry(section: .movies, item: first, addedAt: earlier)
        let current = FavouriteEntry(section: .movies, item: second, addedAt: newer)
        ProviderScopeStorage.saveFavourites([saved], updatedAt: earlier, profilePrefix: "", scopeKey: alias.scopeKey, defaults: defaults)
        ProviderScopeStorage.saveFavourites([current], updatedAt: newer, profilePrefix: "", scopeKey: scope, defaults: defaults)
        ProviderScopeStorage.saveFavourites([saved], updatedAt: earlier, profilePrefix: "", scopeKey: otherScope, defaults: defaults)
        let oldOne = WatchHistoryEntry(section: .movies, item: first, episode: nil, seasonNumber: nil, positionSeconds: 30, durationSeconds: 3600, watchedAt: earlier)
        let oldTwo = WatchHistoryEntry(section: .movies, item: second, episode: nil, seasonNumber: nil, positionSeconds: 90, durationSeconds: 3600, watchedAt: earlier)
        ProviderScopeStorage.saveHistory([oldOne, oldTwo], clearedAt: nil, deletedIDs: [:], profilePrefix: "", scopeKey: alias.scopeKey, defaults: defaults)
        ProviderScopeStorage.saveHistory([], clearedAt: nil, deletedIDs: [oldOne.id: newer], profilePrefix: "", scopeKey: scope, defaults: defaults)

        ProviderScopeStorage.migrateDefaultPortAlias(credentials: explicit, profilePrefixes: [""], defaults: defaults)
        let merged = ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scope, defaults: defaults)
        precondition(merged.entries.map(\.id) == [current.id, saved.id], "Combine bookmarks without splitting the same account")
        precondition(ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: otherScope, defaults: defaults).entries == [saved])
        precondition(ProviderScopeStorage.loadHistory(profilePrefix: "", scopeKey: scope, defaults: defaults).entries == [oldTwo],
                     "A deleted history entry must not reappear from a legacy endpoint spelling")
        ProviderScopeStorage.saveFavourites([], updatedAt: newer, profilePrefix: "", scopeKey: scope, defaults: defaults)
        ProviderScopeStorage.migrateDefaultPortAlias(credentials: provider, profilePrefixes: [""], defaults: defaults)
        precondition(ProviderScopeStorage.loadFavourites(profilePrefix: "", scopeKey: scope, defaults: defaults).entries.isEmpty,
                     "Reopening an equivalent address must not rerun an already applied migration")

        let old = CachedLibrarySnapshot(accountKey: alias.cacheKey, savedAt: earlier, live: [], movies: [first], series: [],
                                        liveCategories: [], movieCategories: [], seriesCategories: [])
        LibraryCacheStore.save(old, directory: directory)
        precondition(LibraryCacheStore.load(for: provider, directory: directory)?.movies == [first]
                     && LibraryCacheStore.load(forAccountKey: ProviderScopeKey.cacheAccountKey(from: explicit), directory: directory)?.movies == [first]
                     && LibraryCacheStore.load(for: otherPort, directory: directory) == nil,
                     "Recover the old offline catalog only for the equivalent provider")
        var ambiguous = old
        ambiguous.accountKey = LibraryCacheStore.accountKey(server: otherPort.server, username: otherPort.username)
        let legacyFile = LibraryCacheStore.cacheFileURL(in: directory)!
        try JSONEncoder().encode(ambiguous).write(to: legacyFile)
        precondition(LibraryCacheStore.load(for: otherPort, directory: directory) == nil
                     && FileManager.default.fileExists(atPath: legacyFile.path),
                     "An old case-folded v1 snapshot does not establish exact account ownership and must not be deleted")
    }

    private static func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}
