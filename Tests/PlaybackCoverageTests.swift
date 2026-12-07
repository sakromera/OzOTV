import Foundation

enum PlaybackCoverageTests {
    static func run() async throws {
        testCompressedGuide()
        testCatchUpAndTimeline()
        testChannelAndTrackNavigation()
        testProfileAndReminderPersistence()
        testTopShelfLinksAndArtwork()
        testCompanionCompatibility()
        try testScrobbleRequests()
        try await testExternalSubtitles()
        try testSmartEPGAutoLinker()
        try await testTopShelfArtworkResolver()
        try await testPersonFilmographyResolver()
    }

    private static func testCompressedGuide() {
        // gzip of a single NEWS.US listing on Dec 4, 2026, 14:00-16:00 UTC.
        let archive = Data(base64Encoded: """
        H4sIAAAAAAAAA7MpKbOzKSjKTy9KzM1NVSguSSwqsVUyMjAyMzQyMDE0MQACBW0QqQSUzC9AkjNDlkvOSMzLS82xVfJzDQ/WCw1WsrMpySzJSbXzySxLVUgqzclJLcnMs9GHCNqkpBYn2/nkJyfmKKgl5hZYK5TnF+Wk2OiDxW304Q4CsoEOBAD16vbRpQAAAA==
        """)!
        let start = Date(timeIntervalSince1970: 1_796_392_800)
        let now = start.addingTimeInterval(1_800)
        let guide = XMLTVParser.parse(data: archive, now: now)
        let listing = guide["news.us"]?.first
        precondition(listing?.title == "Live bulletin" && listing?.description == "Local & world",
                     "Decode gzipped XMLTV, normalize channel IDs, and preserve escaped program text")
        precondition(listing?.start == start && listing?.progress(at: now) == 0.25)
        precondition(XMLTVParser.parse(data: archive, now: now.addingTimeInterval(8 * 86_400)).isEmpty,
                     "Drop stale guide entries")
        precondition(XMLTVParser.parse(data: archive, now: now.addingTimeInterval(-4 * 86_400)).isEmpty,
                     "Drop far-future guide entries")
        precondition(XMLTVParser.parse(data: Data([0x1F, 0x8B, 0xFF]), now: now).isEmpty,
                     "A broken gzip feed must not produce guide entries")

        // XMLTV <channel><display-name> alias indexing + Xtream xmltv.php URL + fuzzy stream matching + separator cleanup
        let aliasXML = """
        <tv>
          <channel id="I1042.zap2it.com"><display-name>Sky Sports Main Event</display-name></channel>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="I1042.zap2it.com">
            <title>Premier League Live</title>
          </programme>
        </tv>
        """
        let aliasMap = XMLTVParser.parse(data: Data(aliasXML.utf8), now: now)
        let skyStream = StreamItem(id: "s-sky", name: "UK | Sky Sports Main Event FHD", streamID: "901")
        let matchedAlias = EPGChannelMatcher.matchPrograms(for: skyStream, in: aliasMap)
        precondition(matchedAlias?.first?.title == "Premier League Live",
                     "Streams without epg_channel_id must match XMLTV <display-name> aliases after stripping IPTV tags")

        let xtCreds = ProviderCredentials(server: "https://iptv.example.com", username: "sakr", password: "pw")
        let m3uCreds = ProviderCredentials(server: "https://iptv.example.com/list.m3u", username: "", password: "", sourceType: .m3u)
        precondition(EPGChannelMatcher.xtreamXMLTVURL(for: xtCreds)?.absoluteString == "https://iptv.example.com/xmltv.php?username=sakr&password=pw")
        precondition(EPGChannelMatcher.xtreamXMLTVURL(for: m3uCreds) == nil)
        precondition(LiveChannelCleaner.isSeparatorOrPlaceholder("##### UK VIP SPORTS #####"))
        precondition(LiveChannelCleaner.isSeparatorOrPlaceholder("--- ARABIC ---"))
        precondition(!LiveChannelCleaner.isSeparatorOrPlaceholder("beIN Sports 1 4K"))

        let msEPGJSON = Data(#"{"epg_listings":[{"id":"1","title":"Tom &amp; Jerry&#039;s Show","description":"Classic &quot;fun&quot;","start_timestamp":1700000000000,"stop_timestamp":1700003600000}]}"#.utf8)
        let decodedMS = EPGParser.decodeShortEPG(from: msEPGJSON)
        precondition(decodedMS.first?.title == "Tom & Jerry's Show" && decodedMS.first?.description == "Classic \"fun\"",
                     "EPGParser must normalize millisecond timestamps and unescape HTML entities")
    }

    private static func testCatchUpAndTimeline() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let channel = StreamItem(
            id: "news", name: "City News", directSource: URL(string: "https://live.example/news?format=hls"),
            tvArchive: true, tvArchiveDurationDays: 1,
            catchupSourceTemplate: "?start={utc}&end={utcend}&seconds=${duration}"
        )
        let past = EPGProgram(
            id: "previous", title: "Previous", description: "",
            start: now.addingTimeInterval(-7_200), end: now.addingTimeInterval(-3_600)
        )
        let current = EPGProgram(id: "current", title: "Current", description: "", start: past.end, end: now)
        let next = EPGProgram(id: "next", title: "Next", description: "", start: now, end: now.addingTimeInterval(3_600))
        precondition(CatchUpURLBuilder.isEligible(past, for: channel, now: now))
        precondition(!CatchUpURLBuilder.isEligible(next, for: channel, now: now))
        precondition(!CatchUpURLBuilder.isEligible(past, for: channel, now: now.addingTimeInterval(86_400)),
                     "Catch-Up must not offer an expired recording")
        let credentials = ProviderCredentials(server: "https://live.example/list.m3u", username: "", password: "", sourceType: .m3u)
        let replay = CatchUpURLBuilder.buildURL(for: channel, program: past, credentials: credentials)
        let query = replay.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        precondition(query == [
            URLQueryItem(name: "format", value: "hls"), .init(name: "start", value: "1699992800"),
            .init(name: "end", value: "1699996400"), .init(name: "seconds", value: "3600")
        ], "M3U Catch-Up must expand UTC placeholders without discarding the stream's existing query")

        let timeline = TVGuideTimeline(anchor: now, hoursBack: 1, hoursAhead: 1)
        let partial = EPGProgram(
            id: "partial", title: "Partial", description: "",
            start: timeline.windowStart.addingTimeInterval(-1_800),
            end: timeline.windowStart.addingTimeInterval(900)
        )
        let outside = EPGProgram(
            id: "outside", title: "Outside", description: "",
            start: partial.start, end: timeline.windowStart
        )
        let frame = timeline.clampedFrame(for: partial, pointsPerMinute: 3)
        precondition(frame?.x == 0 && frame?.width == 45,
                     "A clipped guide block should fill only the portion inside the guide window")
        precondition(timeline.visiblePrograms(from: [outside, partial]).map(\.id) == ["partial"])
        let beforeChange = EPGNowNext.resolve(from: [past, current, next], at: now.addingTimeInterval(-1))
        let afterChange = EPGNowNext.resolve(from: [past, current, next], at: now)
        precondition(beforeChange.current?.id == "current" && beforeChange.next?.id == "next")
        precondition(afterChange.current?.id == "next" && current.progress(at: now) == nil,
                     "At the end boundary, On Now must advance without extending the old program's progress")
    }

    private static func testChannelAndTrackNavigation() {
        precondition(MultiViewLayout.forChannelCount(1).slotCount == 2 && MultiViewLayout.forChannelCount(3).slotCount == 3)
        precondition(MultiViewLayout.forChannelCount(5).slotCount == 4, "A seeded Multi-View launch must stay within four decoders")

        let audioChoices = [nil, 0, 1].map { TrackLanguageMatcher.nextTrackIndex(after: $0, count: 2, includesOff: false) }
        let subtitleChoices = [nil, 0, 1].map { TrackLanguageMatcher.nextTrackIndex(after: $0, count: 2, includesOff: true) }
        precondition(audioChoices == [0, 1, 0], "Audio cycling should select the first track when unset and wrap at the end")
        precondition(subtitleChoices == [0, 1, nil], "Subtitle cycling includes Off after the last track")
        precondition(TrackLanguageMatcher.nextTrackIndex(after: nil, count: 0, includesOff: true) == nil)
    }

    private static func testProfileAndReminderPersistence() {
        let suite = "OzOTV.FeatureTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(UserProfileStore.loadProfiles(defaults: defaults) == [.mainDefault])
        let profiles: [UserProfile] = [.mainDefault, .kidsTemplate]
        UserProfileStore.saveProfiles(profiles, defaults: defaults)
        UserProfileStore.setActiveProfileID(UserProfile.kidsTemplate.id, defaults: defaults)
        let restored = UserProfileStore.loadProfiles(defaults: defaults)
        precondition(restored == profiles && UserProfileStore.activeProfileID(defaults: defaults) == restored.last?.id,
                     "Restore the selected profile and its age limit from an isolated preferences store")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func reminder(_ id: String, offset: Double) -> ProgramReminder {
            ProgramReminder(
                id: id, channelID: "news", channelName: "City News", programTitle: id,
                startDate: now.addingTimeInterval(offset), streamURLString: nil
            )
        }
        let soon = reminder("Soon", offset: 600)
        let later = reminder("Later", offset: 3_600)
        ProgramReminderStore.save([later, reminder("Expired", offset: -300), soon], defaults: defaults)
        precondition(ProgramReminderStore.load(defaults: defaults, now: now) == [soon, later],
                     "Restore actionable reminders in schedule order and discard expired ones")
        let config = TraktConfig(enabled: true, clientID: "fixture-id", accessToken: "fixture-token")
        TraktConfigStore.save(config, defaults: defaults)
        precondition(TraktConfigStore.load(defaults: defaults) == config)
    }

    private static func testTopShelfLinksAndArtwork() {
        let guide = TopShelfPlayPayload.makeQuickURL(action: .openTVGuide)!
        let search = TopShelfPlayPayload.makeQuickURL(action: .openSearch)!
        precondition(TopShelfPlayPayload.decode(from: guide)?.action == .openTVGuide
                     && TopShelfPlayPayload.decode(from: search)?.action == .openSearch,
                     "TV Guide and Search shortcuts must open their screen without a playback payload")
        precondition(TopShelfPlayPayload.decode(from: URL(string: "ozotv://open?payload=not-valid-json")!) == nil)
        let cdnImage = URL(string: "http://image.tmdb.org/t/p/w500/title.jpg")!
        precondition(TopShelfEntry.headBoardSafeImageURL(cdnImage)?.absoluteString == "https://image.tmdb.org/t/p/w500/title.jpg")
        precondition(TopShelfEntry.headBoardSafeImageURL(URL(string: "http://provider.example/title.jpg")) == nil,
                     "Do not give HeadBoard cleartext artwork from an unknown provider host")

        // StreamItem.parseArtworkURL: bare TMDB hashes, raw spaces, http->https CDN upgrade, and placeholder rejection
        precondition(
            StreamItem.parseArtworkURL("/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg", isBackdrop: true)?.absoluteString
                == "https://image.tmdb.org/t/p/w780/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg"
        )
        precondition(
            StreamItem.parseArtworkURL("/pB8BM7pdSp6B6Ih7QZ4DrQ3PmJK.jpg", isBackdrop: false)?.absoluteString
                == "https://image.tmdb.org/t/p/w500/pB8BM7pdSp6B6Ih7QZ4DrQ3PmJK.jpg"
        )
        precondition(StreamItem.parseArtworkURL("http://iptv.example.com:8080/posters/Dune Part Two.jpg") != nil,
                     "Artwork URLs containing spaces must still decode cleanly")
        precondition(StreamItem.parseArtworkURL("N/A") == nil && StreamItem.parseArtworkURL("null") == nil && StreamItem.parseArtworkURL("0") == nil)
    }

    private static func testCompanionCompatibility() {
        let legacyStatus = Data(#"""
        {"kind":"companionStatus","companionStatus":{"deviceName":"Test TV","title":"City News","subtitle":"Live","section":"Live","isPlaying":true,"isMuted":false,"positionSeconds":0,"durationSeconds":0,"updatedAt":0}}
        """#.utf8)
        guard case .companionStatus(let decoded)? = NearbySyncEnvelope.decode(from: legacyStatus) else {
            preconditionFailure("The new phone remote must still read playback status from an older TV")
        }
        precondition(decoded.isPlaying && decoded.section == .live && decoded.plot == nil && decoded.cast == nil)
        precondition(NearbySyncEnvelope.decode(from: Data(#"{"kind":"companionCommand"}"#.utf8)) == nil,
                     "An incomplete envelope must not trigger a companion action")

        let subtitles = CompanionCommand(action: .cycleSubtitles, seconds: nil, payload: nil, senderName: "Test Phone")
        let wire = NearbySyncEnvelope.encode(.companionCommand(subtitles))!
        precondition(NearbySyncEnvelope.decode(from: wire) == .companionCommand(subtitles))
    }

    private static func testScrobbleRequests() throws {
        let enabled = TraktConfig(enabled: true, clientID: " fixture-id ", accessToken: " fixture-token ")
        let movie = TraktScrobbler.request(
            action: .stop, title: "EN - River Road (2025)", imdbID: "tt1234567", isEpisode: false,
            season: nil, episode: nil, progressPercent: 120, config: enabled
        )!
        let movieBody = try JSONSerialization.jsonObject(with: movie.httpBody!) as? [String: Any]
        let movieInfo = movieBody?["movie"] as? [String: Any]
        precondition(movie.httpMethod == "POST" && movie.url?.path == "/scrobble/stop")
        precondition(movie.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
        precondition(movieInfo?["title"] as? String == "River Road" && movieBody?["progress"] as? Double == 100)
        precondition((movieInfo?["ids"] as? [String: String])?["imdb"] == "tt1234567" && movieBody?["episode"] == nil)

        let episode = TraktScrobbler.request(
            action: .pause, title: "Northbound", imdbID: nil, isEpisode: true,
            season: 2, episode: 5, progressPercent: -10, config: enabled
        )!
        let episodeBody = try JSONSerialization.jsonObject(with: episode.httpBody!) as? [String: Any]
        precondition(episode.url?.path == "/scrobble/pause" && episodeBody?["progress"] as? Double == 0)
        precondition(episodeBody?["episode"] as? [String: Int] == ["season": 2, "number": 5]
                     && episodeBody?["show"] != nil && episodeBody?["movie"] == nil,
                     "Use Trakt's show/episode payload rather than scrobbling playback as a movie")
        precondition(TraktScrobbler.request(
            action: .start, title: "Northbound", imdbID: nil, isEpisode: true, season: 2, episode: 5,
            progressPercent: 20, config: TraktConfig()
        ) == nil, "Never send a scrobble when Trakt is disabled")
    }

    private static func testExternalSubtitles() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubtitleFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let results = await SubtitleSearchService.search(
            query: "Northbound", imdbID: "tt1234567", languageCode: "ar", session: session
        )
        precondition(results.count == 1 && results.first?.title == "Northbound.vtt" && results.first?.language == "Arabic",
                     "Prefer an IMDb/language lookup and ignore results without a download URL")
        guard let result = results.first else { preconditionFailure("Expected a playable subtitle fixture") }
        let file = try await SubtitleSearchService.downloadToTempFile(
            from: result.downloadURL, preferredExtension: result.format, session: session
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let text = try String(contentsOf: file, encoding: .utf8)
        precondition(file.pathExtension == "vtt" && text == "WEBVTT\n\n00:00.000 --> 00:01.000\nCaption\n",
                     "Write a VTT that libVLC can read without a leading BOM")

        let unavailable = await SubtitleSearchService.search(query: "Unavailable", session: session)
        precondition(unavailable.isEmpty, "Do not display fabricated matches on a service error")
        do {
            let file = try await SubtitleSearchService.downloadToTempFile(
                from: URL(string: "https://subtitles.example/missing")!, session: session
            )
            try? FileManager.default.removeItem(at: file)
            preconditionFailure("A non-success response must not create a subtitle file")
        } catch let error as URLError {
            precondition(error.code == .badServerResponse)
        }
    }

    private static func testSmartEPGAutoLinker() throws {
        // 1. ChannelFingerprint normalization across messy IPTV & public XMLTV formats
        let ukSky = ChannelFingerprint.build(rawName: "VIP ✦ UK: Sky Sports Main Event UHD 50FPS [HEVC]", categoryName: "UK | Sports")
        precondition(ukSky.region == "uk", "Extract UK region from prefix/category: got \(String(describing: ukSky.region))")
        precondition(ukSky.coreKey == "sky sports main event", "Strip VIP, quality, FPS, and codec noise: got \(ukSky.coreKey)")
        precondition(ukSky.numbers.isEmpty, "50FPS and H265 must not pollute channel numbers: got \(ukSky.numbers)")

        let beinScraper = ChannelFingerprint.build(rawName: "beIN_SPORTS1_ENGLISH_Digital_Mono_EN.bein")
        precondition(beinScraper.coreKey == "bein sports 1", "Normalize epgshare01 beIN scraper ID: got \(beinScraper.coreKey)")
        precondition(beinScraper.audioLang == "en", "Extract English audio tag from scraper ID: got \(String(describing: beinScraper.audioLang))")
        precondition(beinScraper.numbers == ["1"], "Split SPORTS1 into number 1")

        let bein4K = ChannelFingerprint.build(rawName: "4K-HDR-200x200-1_AR.bein", categoryName: "beIN Sports")
        precondition(bein4K.tokens.contains("4k") || bein4K.numbers.contains("4k"), "Preserve 4K as channel identifier when no other name tokens remain: got \(bein4K)")

        let camelEgypt = ChannelFingerprint.build(rawName: "AlKaheraWalNasTV2.eg")
        let spacedEgypt = ChannelFingerprint.build(rawName: "EG | Al Kahera Wal Nas 2 HD")
        precondition(camelEgypt.region == "eg", "Extract .eg domain suffix as EG region")
        precondition(camelEgypt.coreKey == "alkahera wal nas 2" && spacedEgypt.coreKey == camelEgypt.coreKey,
                     "Split CamelCase + unify AlKahera / Al Kahera + strip TV suffix: got \(camelEgypt.coreKey)")

        let discoveryPlus1 = ChannelFingerprint.build(rawName: "Discovery+1.uk")
        precondition(discoveryPlus1.region == "uk" && discoveryPlus1.timeshift == "+1", "Preserve +1 timeshift before stripping punctuation")
        precondition(discoveryPlus1.coreKey == "discovery", "Strip +1 from core name once captured in timeshift: got \(discoveryPlus1.coreKey)")

        let arabicMBC = ChannelFingerprint.build(rawName: "إم بي سي 3.eg")
        precondition(arabicMBC.region == "eg" && arabicMBC.coreKey == "mbc 3", "Transliterate Arabic MBC 3 to canonical Latin coreKey: got \(arabicMBC.coreKey)")

        // 2. iptv-org alias map builder
        let channelsFixture = Data(#"""
        [
          {"id":"OSNMoviesFirst.ae","name":"OSN Movies First","alt_names":["OSN Ya Hala Cinema","OSN First"],"country":"AE"},
          {"id":"ComedyCentral.uk","name":"Comedy Central","alt_names":[],"country":"GB"}
        ]
        """#.utf8)
        let aliasMap = ChannelLogoCatalog.buildAliasMap(channelsData: channelsFixture)
        precondition(aliasMap["osnyahalacinema"] == "osnmoviesfirst.ae", "Map alt_names to canonical XMLTV channel ID: got \(String(describing: aliasMap["osnyahalacinema"]))")

        // 3. End-to-end XMLTV feed parsing + SmartEPGLinker
        let now = Date(timeIntervalSince1970: 1_796_394_600)
        let xml = Data(#"""
        <tv>
          <channel id="beIN_SPORTS1_DIGITAL_Mono_AR.bein">
            <display-name>beIN_SPORTS1_DIGITAL_Mono_AR.bein</display-name>
            <icon src="https://logos.example/bein1.png"/>
          </channel>
          <channel id="beIN_SPORTS1_ENGLISH_Digital_Mono_EN.bein">
            <display-name>beIN_SPORTS1_ENGLISH_Digital_Mono_EN.bein</display-name>
          </channel>
          <channel id="beIN_SPORTS2_DIGITAL_Mono_AR.bein">
            <display-name>beIN_SPORTS2_DIGITAL_Mono_AR.bein</display-name>
          </channel>
          <channel id="MBC3.eg">
            <display-name>إم بي سي 3.eg</display-name>
          </channel>
          <channel id="Discovery.uk">
            <display-name>Discovery.uk</display-name>
          </channel>
          <channel id="Discovery+1.uk">
            <display-name>Discovery+1.uk</display-name>
          </channel>
          <channel id="ComedyCentral.us">
            <display-name>Comedy Central.us</display-name>
          </channel>
          <channel id="ComedyCentral.uk">
            <display-name>Comedy Central.uk</display-name>
          </channel>
          <channel id="OSNMoviesFirst.ae">
            <display-name>OSN Movies First</display-name>
          </channel>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="beIN_SPORTS1_DIGITAL_Mono_AR.bein"><title>Champions League AR</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="beIN_SPORTS1_ENGLISH_Digital_Mono_EN.bein"><title>Champions League EN</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="beIN_SPORTS2_DIGITAL_Mono_AR.bein"><title>LaLiga AR</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="MBC3.eg"><title>Kids Cartoon Hour</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="Discovery.uk"><title>Gold Rush Live</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="Discovery+1.uk"><title>Gold Rush +1</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="ComedyCentral.us"><title>Daily Show US</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="ComedyCentral.uk"><title>8 Out of 10 Cats UK</title></programme>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="OSNMoviesFirst.ae"><title>Premiere Night</title></programme>
        </tv>
        """#.utf8)
        let feed = XMLTVParser.parseFeed(data: xml, now: now)
        precondition(feed.channels.count == 9, "Parse all 9 XMLTV channel descriptors")

        let cats: [ProviderCategory] = [
            ProviderCategory(id: "c-ar", name: "AR | Sports"),
            ProviderCategory(id: "c-uk", name: "UK Entertainment"),
            ProviderCategory(id: "c-eg", name: "Arabic Kids")
        ]
        let liveItems: [StreamItem] = [
            StreamItem(id: "s1", name: "AR: beIN Sports 01 FHD [HEVC]", streamID: "101", categoryID: "c-ar"),
            StreamItem(id: "s2", name: "EN | beIN Sports 1 RAW 50FPS", streamID: "102", categoryID: "c-ar"),
            StreamItem(id: "s3", name: "AR: beIN Sports 3 HD", streamID: "103", categoryID: "c-ar"),
            StreamItem(id: "s4", name: "EG | MBC 3 HD", streamID: "104", categoryID: "c-eg"),
            StreamItem(id: "s5", name: "UK | Discovery HD", streamID: "105", categoryID: "c-uk"),
            StreamItem(id: "s6", name: "UK | Discovery +1 FHD", streamID: "106", categoryID: "c-uk"),
            StreamItem(id: "s7", name: "UK: Comedy Central UHD", streamID: "107", categoryID: "c-uk"),
            StreamItem(id: "s8", name: "VIP | OSN Ya Hala Cinema HD", streamID: "108", categoryID: "c-ar"),
            StreamItem(id: "s9", name: "Mystery Custom Stream", streamID: "109", categoryID: "c-uk")
        ]

        let linked = SmartEPGLinker.linkCatalog(
            streams: liveItems,
            categories: cats,
            feed: feed,
            iptvOrgAliases: aliasMap,
            manualOverrides: ["s9": "comedycentral.us"]
        )
        precondition(linked["s1"] == "bein_sports1_digital_mono_ar.bein", "Match Arabic beIN Sports 01 -> AR feed: got \(String(describing: linked["s1"]))")
        precondition(linked["s2"] == "bein_sports1_english_digital_mono_en.bein", "Match English beIN Sports 1 -> EN feed: got \(String(describing: linked["s2"]))")
        precondition(linked["s3"] == nil, "Hard number lock: beIN Sports 3 must NEVER match beIN Sports 1 or 2")
        precondition(linked["s4"] == "mbc3.eg", "Bridge Latin 'MBC 3' to Arabic XMLTV '<display-name>إم بي سي 3.eg</display-name>'")
        precondition(linked["s5"] == "discovery.uk", "Match live Discovery without colliding with +1")
        precondition(linked["s6"] == "discovery+1.uk", "Match Discovery +1 strictly to +1 timeshift schedule")
        precondition(linked["s7"] == "comedycentral.uk", "Disambiguate UK Comedy Central over US feed")
        precondition(linked["s8"] == "osnmoviesfirst.ae", "Resolve OSN Ya Hala Cinema via iptv-org alt_names bridge")
        precondition(linked["s9"] == "comedycentral.us", "Honor explicit manual EPG override")

        // 4. Regional pack auto-detection & custom comma-separated URLs
        let packs = PublicEPGPackCatalog.recommendedPacks(
            liveCategories: cats,
            sampleLiveItems: liveItems,
            preferredLanguages: ["ar", "en"]
        )
        precondition(packs.contains(where: { $0.id == "bein-sports" }) && packs.contains(where: { $0.id == "uk" }),
                     "Recommend beIN and UK packs from catalog fingerprint")
        let customURLs = PublicEPGPackCatalog.parseCustomURLs(from: "https://a.example/epg.xml.gz, https://b.example/guide.xml")
        precondition(customURLs.count == 2, "Support comma-separated custom XMLTV URLs")

        // 5. SmartEPGDiskCache pruning & persistence
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("epg-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let sig = "unit-test-sig"
        SmartEPGDiskCache.save(feed: feed, signature: sig, directory: tempDir, now: now)
        let reloaded = SmartEPGDiskCache.load(expectedSignature: sig, directory: tempDir, now: now)
        precondition(reloaded?.channels.count == 9 && reloaded?.programsByChannelID["mbc3.eg"]?.first?.title == "Kids Cartoon Hour",
                     "Round-trip SmartEPGDiskCache within 12h TTL")
        let expired = SmartEPGDiskCache.load(expectedSignature: sig, directory: tempDir, now: now.addingTimeInterval(13 * 3600))
        precondition(expired == nil, "Expire SmartEPGDiskCache past TTL")

        // 6. All 6 EPG Upgrades: Rich tags, Streaming gunzip, Sibling overrides & offsets, Live EPG Search + VOD Cross-Link, On-Now Shelves, Start Over
        let archive = Data(base64Encoded: """
        H4sIAAAAAAAAA7MpKbOzKSjKTy9KzM1NVSguSSwqsVUyMjAyMzQyMDE0MQACBW0QqQSUzC9AkjNDlkvOSMzLS82xVfJzDQ/WCw1WsrMpySzJSbXzySxLVUgqzclJLcnMs9GHCNqkpBYn2/nkJyfmKKgl5hZYK5TnF+Wk2OiDxW304Q4CsoEOBAD16vbRpQAAAA==
        """)!
        let gzFile = tempDir.appendingPathComponent("streamed.xml.gz")
        try archive.write(to: gzFile)
        let streamedFeed = XMLTVParser.parseFeed(fromFile: gzFile, now: Date(timeIntervalSince1970: 1_796_394_600))
        precondition(streamedFeed.programsByChannelID["news.us"]?.first?.title == "Live bulletin",
                     "Stream-inflate .xml.gz directly from disk via gunzipFile + XMLParser(contentsOf:)")

        let richXML = Data(#"""
        <tv>
          <channel id="skysportsmain.uk"><display-name>Sky Sports Main Event</display-name></channel>
          <channel id="hbocinema.us"><display-name>HBO</display-name></channel>
          <programme start="20261204140000 +0000" stop="20261204160000 +0000" channel="skysportsmain.uk">
            <title>UEFA Champions League</title>
            <sub-title>Arsenal vs Real Madrid</sub-title>
            <category>Football</category>
            <icon src="https://img.example/ucl.jpg"/>
            <live/>
          </programme>
          <programme start="20261204133000 +0000" stop="20261204160000 +0000" channel="hbocinema.us">
            <title>Gladiator</title>
            <category>Movie</category>
          </programme>
          <programme start="20261204180000 +0000" stop="20261204200000 +0000" channel="skysportsmain.uk">
            <title>Formula 1 Qualifying</title>
            <category>Motorsport</category>
          </programme>
        </tv>
        """#.utf8)
        let richFeed = XMLTVParser.parseFeed(data: richXML, now: now)
        let ucl = richFeed.programsByChannelID["skysportsmain.uk"]?.first
        precondition(ucl?.subtitle == "Arsenal vs Real Madrid"
                     && ucl?.category == "Football"
                     && ucl?.iconURLString == "https://img.example/ucl.jpg"
                     && ucl?.isLiveBroadcast == true
                     && ucl?.isSportsProgram == true,
                     "Parse rich XMLTV <sub-title>, <category>, <icon>, and <live/> tags")

        // Time-shift offset + formatting + sibling propagation
        precondition(EPGOffsetFormatter.label(forMinutes: -90) == "-1h 30m" && EPGOffsetFormatter.label(forMinutes: 60) == "+1h")
        let shiftedUCL = ucl!.shifted(byMinutes: 60)
        precondition(shiftedUCL.start.timeIntervalSince(ucl!.start) == 3600, "Shift EPGProgram timestamps cleanly")

        let suite = UserDefaults(suiteName: "ozotv-epg6-tests-\(UUID().uuidString)")!
        let fhdChan = StreamItem(id: "sky-fhd", name: "UK | Sky Sports Main Event FHD", streamID: "901", categoryID: "c-uk", tvArchive: true, tvArchiveDurationDays: 3)
        let uhdChan = StreamItem(id: "sky-4k", name: "UK | Sky Sports Main Event 4K UHD", streamID: "902", categoryID: "c-uk", tvArchive: true, tvArchiveDurationDays: 3)
        let otherChan = StreamItem(id: "sky-2", name: "UK | Sky Sports 2 HD", streamID: "903", categoryID: "c-uk")
        let hboChan = StreamItem(id: "hbo-hd", name: "US | HBO HD", streamID: "904")

        let sibKey = ManualEPGOverrideStore.siblingGroupKey(for: fhdChan, categoryName: "UK Entertainment")
        let savedOverrides = ManualEPGOverrideStore.setOverride(
            streamID: fhdChan.id,
            siblingKey: sibKey,
            epgChannelID: "skysportsmain.uk",
            defaults: suite,
            cloud: nil
        )
        precondition(ManualEPGOverrideStore.resolveOverride(for: uhdChan, categoryName: "UK Entertainment", in: savedOverrides) == "skysportsmain.uk",
                     "Propagate manual override from FHD stream to 4K UHD sibling")
        precondition(ManualEPGOverrideStore.resolveOverride(for: otherChan, categoryName: "UK Entertainment", in: savedOverrides) == nil,
                     "Never leak sibling override to a numbered sister channel")

        let savedOffsets = ManualEPGOverrideStore.setChannelOffset(
            streamID: fhdChan.id,
            siblingKey: sibKey,
            minutes: -30,
            defaults: suite,
            cloud: nil
        )
        precondition(ManualEPGOverrideStore.resolveOffset(for: uhdChan, categoryName: "UK Entertainment", in: savedOffsets) == -30,
                     "Propagate per-channel EPG offset across quality siblings")

        // Live & Upcoming Program Search + VOD Cross-Link + On-Now Shelves
        let vodGladiator = StreamItem(id: "vod-glad", name: "Gladiator (2000) [4K]", streamID: "5001", categoryID: "m-act")
        let linkedMap = SmartEPGLinker.linkCatalog(
            streams: [fhdChan, uhdChan, hboChan],
            categories: cats,
            feed: richFeed,
            manualOverrides: savedOverrides
        )
        let arsenalHits = LiveEPGDiscoveryEngine.searchPrograms(
            query: "Arsenal",
            liveItems: [fhdChan, uhdChan, hboChan],
            liveCategories: cats,
            movies: [vodGladiator],
            movieCategories: [ProviderCategory(id: "m-act", name: "Action Movies")],
            xmltvPrograms: richFeed.programsByChannelID,
            linkedByStreamID: linkedMap,
            manualOverrides: savedOverrides,
            hiddenCategoryKeys: [],
            kidsMode: false,
            now: now
        )
        precondition(arsenalHits.count == 1 && arsenalHits.first?.channel.id == "sky-4k" && arsenalHits.first?.isAiringNow == true,
                     "Match <sub-title> 'Arsenal' and deduplicate FHD/4K siblings to the 4K stream: got \(arsenalHits.map(\.channel.id))")

        let gladiatorHits = LiveEPGDiscoveryEngine.searchPrograms(
            query: "Gladiator",
            liveItems: [fhdChan, uhdChan, hboChan],
            liveCategories: cats,
            movies: [vodGladiator],
            movieCategories: [ProviderCategory(id: "m-act", name: "Action Movies")],
            xmltvPrograms: richFeed.programsByChannelID,
            linkedByStreamID: linkedMap,
            manualOverrides: savedOverrides,
            hiddenCategoryKeys: [],
            kidsMode: false,
            now: now
        )
        precondition(gladiatorHits.first?.matchedVODMovie?.id == "vod-glad",
                     "Cross-link live TV movie broadcast to matching VOD movie for 'Play On-Demand'")

        let shelves = LiveEPGDiscoveryEngine.liveOnNowShelves(
            liveItems: [fhdChan, uhdChan, hboChan],
            liveCategories: cats,
            movies: [vodGladiator],
            movieCategories: [ProviderCategory(id: "m-act", name: "Action Movies")],
            xmltvPrograms: richFeed.programsByChannelID,
            linkedByStreamID: linkedMap,
            manualOverrides: savedOverrides,
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: TasteProfile(),
            now: now
        )
        precondition(shelves.sportsNow.count == 1 && shelves.moviesNow.count == 1 && shelves.moviesNow.first?.matchedVODMovie?.id == "vod-glad",
                     "Populate both 'Live Sports Right Now' and 'Movies On TV Right Now' shelves")

        // In-Player Catch-Up Start Over on mid-broadcast live program
        let creds = ProviderCredentials(server: "http://tv.example:8080", username: "u", password: "p")
        precondition(CatchUpURLBuilder.isEligible(ucl!, for: uhdChan, now: now)
                     && CatchUpURLBuilder.buildURL(for: uhdChan, program: ucl!, credentials: creds) != nil,
                     "Allow in-player Catch-Up Start Over for an in-progress live broadcast")

        // Explicit Regional Pack Selection override
        let explicitPacks = PublicEPGPackCatalog.effectivePacks(
            liveCategories: cats,
            sampleLiveItems: liveItems,
            preferredLanguages: ["en"],
            selectedPackIDs: ["france", "turkey"]
        )
        precondition(Set(explicitPacks.map(\.id)) == ["france", "turkey"], "Honor explicit Regional EPG Pack selection")

        // 7. Large-catalog responsiveness guard (prevent main-thread 40k-stream regex regressions)
        let syntheticLive = (0..<10_000).map { i in
            StreamItem(id: "bulk-\(i)", name: "VIP | UK: Sky Sports \(i % 9) UHD 50FPS [HEVC]", streamID: "\(i)", categoryID: "c-uk")
        }
        let t0 = ContinuousClock.now
        var resolvedCount = 0
        for item in syntheticLive {
            if ManualEPGOverrideStore.resolveOverride(for: item, categoryName: "UK", in: [:]) != nil {
                resolvedCount += 1
            }
        }
        let emptyOverrideElapsed = t0.duration(to: .now)
        precondition(resolvedCount == 0 && emptyOverrideElapsed < .milliseconds(50),
                     "Empty override lookup across 10k channels must be O(1) (<50ms), took \(emptyOverrideElapsed)")

        let t1 = ContinuousClock.now
        let bulkLinked = SmartEPGLinker.linkCatalog(
            streams: Array(syntheticLive.prefix(2500)),
            categories: cats,
            feed: feed
        )
        let linkElapsed = t1.duration(to: .now)
        precondition(bulkLinked.isEmpty || !bulkLinked.isEmpty)
        precondition(linkElapsed < .seconds(2),
                     "Pre-compiled ChannelFingerprint must link 2,500 messy channels in <2s, took \(linkElapsed)")
    }

    private static func testTopShelfArtworkResolver() async throws {
        // 1. URL sanitization, IMDb 780px resize, custom-port rejection & Wikimedia query stripping
        let rawIMDb = URL(string: "https://m.media-amazon.com/images/M/MV5BNTc0YmQxMjEtODI5MC00NjFiXkEyXkFqcGc@._V1_.jpg")!
        precondition(TopShelfEntry.headBoardSafeImageURL(rawIMDb)?.absoluteString.hasSuffix("@._V1_UX780_.jpg") == true,
                     "Resize multi-MB IMDb raw poster to crisp UX780 for HeadBoard")
        precondition(TopShelfEntry.headBoardSafeImageURL(URL(string: "https://panel.iptv-host.xyz:8443/images/p.jpg")) == nil,
                     "Reject custom-port IPTV URLs with untrusted SSL certs")
        let wikiTracked = URL(string: "https://upload.wikimedia.org/wikipedia/ar/5/5d/poster.jpg?utm_source=ar.wikipedia.org&utm_campaign=api")!
        precondition(TopShelfEntry.headBoardSafeImageURL(wikiTracked)?.query == nil,
                     "Strip tracking query string from Wikimedia poster URLs")

        // 2. Live lastPlayed must route to 'live' group (not 'continue') and carry-forward must preserve verified HTTPS art
        let liveLast = TopShelfEntry(
            id: "live-777",
            title: "beIN Sports 1",
            contextTitle: "LIVE NOW",
            summary: nil,
            artworkURL: URL(string: "http://provider.example:8080/logo.png"),
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://play?id=777")!,
            displayURL: nil,
            isLive: true
        )
        let curated = TopShelfCurator.curate(
            lastPlayed: liveLast,
            continueWatching: [],
            favourites: [],
            libraryItems: [:],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in nil }
        )
        precondition(curated.entries.first?.group == "live" && curated.targets.count == 1,
                     "Route Live TV lastPlayed to 'live' group and enqueue cold-start target for enrichment")

        let prevEntry = TopShelfEntry(
            id: "movies-42",
            title: "Gladiator",
            contextTitle: "CONTINUE WATCHING",
            summary: nil,
            artworkURL: URL(string: "https://m.media-amazon.com/images/M/good@._V1_UX780_.jpg"),
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://play?id=42")!,
            displayURL: nil,
            group: "continue"
        )
        let rawRefreshEntry = TopShelfEntry(
            id: "movies-42",
            title: "Gladiator",
            contextTitle: "CONTINUE WATCHING · 45M LEFT",
            summary: nil,
            artworkURL: URL(string: "http://provider.example:8080/gladiator.jpg"),
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://play?id=42")!,
            displayURL: nil,
            group: "continue"
        )
        let carried = SharedTopShelfStore.carryForwardVerifiedArtwork(
            into: [rawRefreshEntry],
            from: TopShelfSnapshot(items: [prevEntry], updatedAt: .now)
        )
        precondition(carried.first?.artworkURL?.scheme == "https",
                     "Carry forward verified HTTPS poster across playback progress updates")

        // 3. Dead 404 HTTPS URL rejection + IMDb & Arabic Wikipedia `pilicense=any` rescue
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TopShelfArtworkFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let brokenMovie = TopShelfEntry(
            id: "movies-101",
            title: "Gladiator (2000) [4K]",
            contextTitle: "CONTINUE WATCHING",
            summary: nil,
            artworkURL: URL(string: "https://image.tmdb.org/t/p/w500/deleted404posterhash12345.jpg"),
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://play?id=101")!,
            displayURL: nil,
            releaseYear: 2000,
            group: "continue"
        )
        let arabicSeries = TopShelfEntry(
            id: "series-202",
            title: "مسلسل الحشاشين",
            contextTitle: "CONTINUE WATCHING",
            summary: nil,
            artworkURL: URL(string: "http://provider.example:8080/hashashin.jpg"),
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://play?id=202")!,
            displayURL: nil,
            group: "continue"
        )
        let resolver = TopShelfArtworkResolver()
        let enriched = await resolver.enrichEntries([brokenMovie, arabicSeries], session: session)
        precondition(enriched.didChange, "Resolver must replace broken 404 and cleartext http:// URLs")
        precondition(enriched.entries[0].artworkURL?.absoluteString == "https://m.media-amazon.com/images/M/gladiator@._V1_UX780_.jpg",
                     "Replace 404 TMDB poster with verified resized IMDb HTTPS poster: got \(String(describing: enriched.entries[0].artworkURL))")
        precondition(enriched.entries[1].artworkURL?.absoluteString == "https://upload.wikimedia.org/wikipedia/ar/5/5d/hashashin.jpg",
                     "Rescue Arabic series poster via ar.wikipedia.org pageimages (pilicense=any) sorted by search rank: got \(String(describing: enriched.entries[1].artworkURL))")
    }

    private static func testPersonFilmographyResolver() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FilmographyFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let resolver = PersonFilmographyResolver()
        let titles = await resolver.fetchFilmographyTitles(for: "Pedro Pascal", session: session)
        precondition(titles.contains("Gladiator II") && titles.contains("The Last of Us") && !titles.contains("Academy Award for Best Actor"),
                     "Combine Wikipedia filmography links and TVMaze cast credits while filtering award noise: got \(titles)")
    }
}

private final class FilmographyFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let q = url.query ?? ""
        var status = 200
        var body = Data("{}".utf8)
        switch (url.host ?? "", url.path) {
        case ("en.wikipedia.org", "/w/api.php") where q.contains("list=search"):
            body = Data(#"{"query":{"search":[{"title":"Pedro Pascal filmography"}]}}"#.utf8)
        case ("en.wikipedia.org", "/w/api.php") where q.contains("prop=links"):
            body = Data(#"{"parse":{"links":[{"ns":0,"*":"Gladiator II (film)"},{"ns":0,"*":"Academy Award for Best Actor"}]}}"#.utf8)
        case ("api.tvmaze.com", "/search/people"):
            body = Data(#"[{"person":{"id":77,"name":"Pedro Pascal"}}]"#.utf8)
        case ("api.tvmaze.com", "/people/77/castcredits"):
            body = Data(#"[{"_embedded":{"show":{"name":"The Last of Us"}}}]"#.utf8)
        case ("api.tvmaze.com", "/people/77/crewcredits"):
            body = Data("[]".utf8)
        default:
            status = 404
        }
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class TopShelfArtworkFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        var status = 404
        var contentType = "application/json"
        var body = Data()

        switch (url.host ?? "", url.path) {
        case ("image.tmdb.org", "/t/p/w500/deleted404posterhash12345.jpg"):
            status = 404
        case ("v3.sg.media-imdb.com", let p) where p.contains("Gladiator"):
            status = 200
            body = Data(#"{"d":[{"id":"tt0172495","l":"Gladiator","y":2000,"i":{"imageUrl":"https://m.media-amazon.com/images/M/gladiator@._V1_.jpg"}}]}"#.utf8)
        case ("v3.sg.media-imdb.com", _):
            status = 200
            body = Data(#"{"d":[]}"#.utf8)
        case ("m.media-amazon.com", "/images/M/gladiator@._V1_UX780_.jpg"):
            status = 206
            contentType = "image/jpeg"
            body = Data([0xFF, 0xD8, 0xFF, 0xE0])
        case ("ar.wikipedia.org", "/w/api.php"):
            status = 200
            body = Data(#"""
            {"query":{"pages":{
              "999":{"pageid":999,"index":2,"title":"Actor Page","thumbnail":{"source":"https://upload.wikimedia.org/wikipedia/commons/actor.jpg"}},
              "111":{"pageid":111,"index":1,"title":"الحشاشين (مسلسل)","thumbnail":{"source":"https://upload.wikimedia.org/wikipedia/ar/5/5d/hashashin.jpg?utm_source=ar.wikipedia.org"}}
            }}}
            """#.utf8)
        case ("upload.wikimedia.org", "/wikipedia/ar/5/5d/hashashin.jpg"):
            status = 206
            contentType = "image/jpeg"
            body = Data([0xFF, 0xD8, 0xFF, 0xE0])
        default:
            status = 404
        }

        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": contentType])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class SubtitleFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status: Int
        let body: Data
        switch (url.host, url.path) {
        case ("rest.opensubtitles.org", "/search/imdbid-1234567/sublanguageid-ara"):
            status = 200
            body = Data(#"""
            [{"IDSubtitleFile":"one","SubFileName":" Northbound.vtt ","LanguageName":"Arabic","SubFormat":"VTT","SubDownloadLink":"https://subtitles.example/one"},{"SubFileName":"No link"}]
            """#.utf8)
        case ("subtitles.example", "/one"):
            status = 200
            body = Data([0xEF, 0xBB, 0xBF]) + Data("WEBVTT\n\n00:00.000 --> 00:01.000\nCaption\n".utf8)
        default:
            status = 503
            body = Data("Unavailable".utf8)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
