import Foundation
#if canImport(OzOTVCore)
@testable import OzOTVCore
#endif

enum DiscoveryCoverageTests {
    static func run() {
        testHiddenCategoriesAcrossDiscovery()
        testStorefronts()
        testConcierge()
        testLiveDesk()
        testInSightAndSearch()
        testPlaybackEstimates()
        testHomeFreshReleases()
        testOzRecV2EraAndLanguageBalance()
        testMultiDeviceSyncArchitecture()
    }

    private static func testHiddenCategoriesAcrossDiscovery() {
        let hiddenMovie = StreamItem(id: "film", name: "Mountain Cinema 4K", categoryID: "private", rating: 9.5)
        let visibleMovie = StreamItem(id: "public", name: "Ocean Cinema 4K", categoryID: "public", rating: 8.5)
        let categories: [LibrarySection: [ProviderCategory]] = [
            .movies: [.init(id: "private", name: "Netflix 4K"), .init(id: "public", name: "4K Cinema")]
        ]
        let items: [LibrarySection: [StreamItem]] = [.movies: [hiddenMovie, visibleMovie]]
        let hidden = HiddenCategories.toggling(in: [], section: .movies, categoryID: "private")
        let hubs = SmartHubCatalog.buildMatches(items: items, categories: categories, hiddenCategoryKeys: hidden, kidsMode: false)
        precondition(hubs.first(where: { $0.hub.id == "cinema-4k" })?.items.map(\.item.id) == ["public"],
                     "A folder hidden in the library must also be hidden in Smart Hubs")

        let top = OzStorefrontEngine.buildTopTen(
            sections: [.movies], items: items, categories: categories, hiddenCategoryKeys: hidden,
            kidsMode: false, tasteProfile: .default
        )
        precondition(top.map(\.item.id) == ["public"], "Top 10 must respect the same hidden folders as the library")
        let visibleFolders = OzStorefrontEngine.visibleCategories(
            for: .movies, from: categories[.movies] ?? [], hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(!visibleFolders.contains(where: { $0.id == "private" }),
                     "Hidden provider folder must not appear in visible categories")
        let arabicFamily = StreamItem(id: "family", name: "Arabic Family Road Trip")
        let arabicDrama = StreamItem(id: "drama", name: "Arabic Night Shift")
        let kidsHubs = SmartHubCatalog.buildMatches(
            items: [.movies: [arabicDrama, arabicFamily]], categories: [:], hiddenCategoryKeys: [], kidsMode: true
        )
        precondition(kidsHubs.first(where: { $0.hub.id == "arabic" })?.items.map(\.item.id) == ["family"],
                     "A family-friendly hub label does not make every title in the hub suitable for a Kids profile")
    }

    private static func testStorefronts() {
        let categories = [
            ProviderCategory(id: "family", name: "Netflix Family"),
            ProviderCategory(id: "drama", name: "HBO Drama")
        ]
        let hd = StreamItem(id: "hd", name: "Harbor Lights 1080p", categoryID: "family", rating: 9.8)
        let dolby = StreamItem(id: "dv", name: "Rainfall Dolby Vision", categoryID: "family", rating: 8.8)
        let drama = StreamItem(id: "drama", name: "Night Office 4K", categoryID: "drama", rating: 9.8)
        let belowFloor = StreamItem(id: "below", name: "Desert Road 4K", categoryID: "family", rating: 7.9)
        let ultra = (1...12).map {
            StreamItem(id: "movie-\($0)", name: "From the Valley \($0) (2025) 4K",
                       categoryID: "family", rating: 8.0 + Double($0) / 20, addedTimestamp: $0)
        }
        let films = ultra + [hd, dolby, drama, belowFloor]

        let shelves = OzStorefrontEngine.buildEditorialShelves(
            sections: [.movies], items: [.movies: films], categories: [.movies: categories],
            hiddenCategoryKeys: [], kidsMode: false, tasteProfile: .default
        )
        let ultraHD = shelves.first { $0.id == "ultra-hd" }?.items.map(\.item.id)
        let acclaimed = shelves.first { $0.id == "acclaimed" }?.items.map(\.item.id)
        precondition(ultraHD?.contains(hd.id) == false && ultraHD?.contains(dolby.id) == true,
                     "Ordinary HD does not belong in the 4K & Dolby collection")
        precondition(acclaimed?.contains(belowFloor.id) == false,
                     "The 8.0+ shelf must meet its advertised minimum rating")
        precondition(shelves.first(where: { $0.id == "fresh-releases" })?.items.first?.item.id == "movie-12",
                     "New releases must be ordered by when they arrived")

        let top = OzStorefrontEngine.buildTopTen(
            sections: [.movies], items: [.movies: films], categories: [.movies: categories],
            hiddenCategoryKeys: [], kidsMode: true, tasteProfile: .default
        )
        precondition(top.map(\.rank) == Array(1...10) && !top.contains(where: { $0.item.id == drama.id }),
                     "The chart must cap at ten eligible titles and rank them without gaps")
        let sameNameSeries = StreamItem(id: "series", name: "Harbor Lights", rating: 8)
        let sameMovieSource = StreamItem(id: "movie-alternate", name: "Harbor Lights 4K", rating: 8)
        let mixed = OzStorefrontEngine.buildTopTen(
            sections: [.movies, .series], items: [.movies: [hd, sameMovieSource], .series: [sameNameSeries]],
            categories: [:], hiddenCategoryKeys: [], kidsMode: false, tasteProfile: .default
        )
        precondition(mixed.map(\.item.id) == ["hd", "series"],
                     "Collapse duplicate streams, but keep a movie and a series with the same title")

        // Provider Categories pinning/hiding/kids filter + More Like This ranking
        let pinnedDrama = Set([HiddenCategories.key(section: .movies, categoryID: "drama")])
        let visCats = OzStorefrontEngine.visibleCategories(
            for: .movies, from: categories + [ProviderCategory(id: "xxx", name: "18+ Adult")],
            pinnedCategoryKeys: pinnedDrama, hiddenCategoryKeys: [], kidsMode: false
        )
        precondition(visCats.first?.id == "drama" && !visCats.contains(where: { $0.id == "xxx" }),
                     "Inline Storefront Categories must pin starred folders first and exclude adult categories")

        let anchor = StreamItem(id: "anchor", name: "Dune Part Two (2024) 4K", categoryID: "scifi", rating: 8.8)
        let dupAnchor = StreamItem(id: "anchor-hd", name: "Dune Part Two (2024) HD", categoryID: "scifi", rating: 8.5)
        let sameDir = StreamItem(id: "arrival", name: "Arrival (2016)", categoryID: "scifi", rating: 8.1)
        let sameCat = StreamItem(id: "blade", name: "Blade Runner 2049 (2017)", categoryID: "scifi", rating: 8.0)
        let unrelated = StreamItem(id: "baking", name: "Holiday Baking Show", categoryID: "other", rating: 7.0)
        let sciFiCats = [ProviderCategory(id: "scifi", name: "Sci-Fi"), ProviderCategory(id: "other", name: "Food")]
        let anchorInfo = MediaInfoDetails(title: "Dune: Part Two", director: "Denis Villeneuve", genre: "Sci-Fi, Adventure", releaseYear: "2024", sources: ["Fixture"])
        let moreLike = OzStorefrontEngine.moreLikeThis(
            for: anchor,
            section: .movies,
            anchorInfo: anchorInfo,
            items: [anchor, dupAnchor, sameDir, sameCat, unrelated],
            categories: sciFiCats,
            mediaInfoCache: ["Movies-arrival": MediaInfoDetails(title: "Arrival", director: "Denis Villeneuve", genre: "Sci-Fi", sources: ["Fixture"])],
            hiddenCategoryKeys: [],
            kidsMode: false
        )
        precondition(moreLike.map(\.id) == ["arrival", "blade"],
                     "More Like This must rank shared-director/genre/category matches first, exclude self/duplicates, and drop unrelated titles: got \(moreLike.map(\.id))")
    }

    private static func testConcierge() {
        let categories: [LibrarySection: [ProviderCategory]] = [
            .movies: [.init(id: "comedy", name: "Comedy"), .init(id: "family", name: "Family Animation"),
                      .init(id: "hidden", name: "Comedy Classics"), .init(id: "foreign", name: "Arabic Drama")]
        ]
        let family = StreamItem(id: "family", name: "Flying Pencils", categoryID: "family", rating: 8.1)
        let comedy = StreamItem(id: "comedy", name: "Lost Shoes 4K", categoryID: "comedy", rating: 9.8)
        let otherSource = StreamItem(id: "alternate", name: "Lost Shoes HD", categoryID: "comedy", rating: 9.7)
        let hidden = StreamItem(id: "hidden", name: "Side Street", categoryID: "hidden", rating: 9.6)
        let arabic = StreamItem(id: "arabic", name: "The Far Shore", categoryID: "foreign", rating: 6.0)
        let hiddenKeys = Set([HiddenCategories.key(section: .movies, categoryID: "hidden")])

        func pick(_ items: [StreamItem], vibe: ConciergeVibe, taste: TasteProfile = .default,
                  kids: Bool = false, excluding: Set<String> = []) -> PlaySomethingResult? {
            PlaySomethingEngine.pick(
                items: [.movies: items], categories: categories, watchHistory: [], favourites: [], watchLater: [],
                hiddenCategoryKeys: hiddenKeys, tasteProfile: taste, kidsMode: kids, vibe: vibe, excludingIDs: excluding
            )
        }

        precondition(pick([comedy], vibe: .quickWatch, kids: true) == nil,
                     "A Kids profile with no qualifying title must never fall back to an unrestricted movie")
        precondition(pick([arabic], vibe: .acclaimed) == nil,
                     "When a vibe has no matches, do not autoplay a title that contradicts the selected vibe")
        precondition(pick([hidden, comedy], vibe: .quickWatch, excluding: [otherSource.id])?.primary.id == comedy.id,
                     "A hidden folder must not leak into a vibe pick")
        precondition(pick([comedy, otherSource, family], vibe: .quickWatch, excluding: [otherSource.id])?.queue.map(\.id) == [family.id],
                     "Another Pick must exclude previously shown titles, not just an individual stream ID")
        precondition(pick([family, comedy, arabic], vibe: .arabic)?.queue.map(\.id) == [arabic.id],
                     "An explicitly selected language vibe must match the catalog language")
        var taste = TasteProfile.default
        taste.excludedGenres = ["comedy"]
        taste.excludedCategoryKeys = ["Movies-family"]
        taste.minRating = 7
        precondition(pick([comedy, family, hidden, arabic], vibe: .surprise, taste: taste) == nil,
                     "Surprise Me must not disregard hard-no genres, muted folders or the minimum rating")

        var crewTaste = TasteProfile.default
        crewTaste.genres = ["scifi"]
        crewTaste.likedDirectors = ["Maya Chen"]
        let crewPick = PlaySomethingEngine.pick(
            items: [.movies: [comedy, arabic]], categories: categories, watchHistory: [], favourites: [], watchLater: [],
            hiddenCategoryKeys: [], tasteProfile: crewTaste, kidsMode: false,
            mediaInfoCache: ["Movies-arabic": .init(title: arabic.name, director: "Maya Chen", sources: ["Fixture"])]
        )
        precondition(crewPick?.queue.map(\.id) == [arabic.id], "Use cached liked directors when choosing discovery movies")
    }

    private static func testLiveDesk() {
        let categories = [
            ProviderCategory(id: "sports", name: "Sports"),
            .init(id: "local", name: "Local"),
            .init(id: "kids", name: "Kids"),
            .init(id: "hidden", name: "World News"),
            .init(id: "adult", name: "XXX Adult")
        ]
        let last = StreamItem(id: "stadium", name: "Stadium Live", streamID: "42", categoryID: "sports")
        let favourite = StreamItem(id: "local", name: "City Live", categoryID: "local")
        let kids = StreamItem(id: "kids", name: "Cartoon World", categoryID: "kids")
        let hiddenChannel = StreamItem(id: "hidden", name: "City News", categoryID: "hidden")
        let channels = [hiddenChannel, kids, favourite, last]
        let saved = [favourite, last, hiddenChannel].map { FavouriteEntry(section: .live, item: $0, addedAt: .distantPast) }
        let list = CustomChannelList(id: "weekend", name: "Weekend", channelIDs: ["missing", "kids", "hidden", "local", "stadium"])
        let hidden = Set([HiddenCategories.key(section: .live, categoryID: "hidden")])
        let pinned = Set([HiddenCategories.key(section: .live, categoryID: "kids")])
        let pills = LiveBroadcastDeskEngine.buildPills(
            allLive: channels, liveCategories: categories, favourites: saved, customLists: [list],
            recentChannelIDs: ["42", "hidden", "kids"], hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(pills.map(\.kind) == [.categories, .favourites, .recentlyPlayed, .allChannels, .customList(id: list.id)],
                     "Open Live on Categories while keeping Favourites, Recently Played, All Channels, and custom lists accessible")

        let dayOnePills = LiveBroadcastDeskEngine.buildPills(
            allLive: channels, liveCategories: categories, favourites: [], customLists: [],
            recentChannelIDs: [], hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(dayOnePills.map(\.kind) == [.categories, .allChannels],
                     "Keep Categories and All Channels available on day one")

        let hiddenOnlyPills = LiveBroadcastDeskEngine.buildPills(
            allLive: channels, liveCategories: categories,
            favourites: [FavouriteEntry(section: .live, item: hiddenChannel, addedAt: .distantPast)],
            customLists: [], recentChannelIDs: ["hidden"], hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(hiddenOnlyPills.map(\.kind) == [.categories, .allChannels],
                     "Hide Recently Played and Favourites when their only channels belong to hidden categories")

        func resolve(_ kind: LiveDeskPill.Kind, recent: [String] = ["42", "hidden", "kids"], favs: [FavouriteEntry] = saved, kidsOnly: Bool = false) -> [String] {
            LiveBroadcastDeskEngine.channels(
                for: pills.first { $0.kind == kind }!, allLive: channels, liveCategories: categories,
                favourites: favs, customLists: [list], recentChannelIDs: recent, lastChannelID: recent.first,
                hiddenCategoryKeys: hidden, kidsMode: kidsOnly, tasteProfile: .default
            ).map(\.id)
        }

        precondition(resolve(.recentlyPlayed) == ["stadium", "kids"],
                     "Recently Played must preserve MRU order by id/streamID while excluding hidden channels")
        precondition(resolve(.recentlyPlayed, recent: []).isEmpty,
                     "Empty Recently Played must stay empty when no channels have been watched yet")
        precondition(resolve(.favourites) == ["local", "stadium"],
                     "Favourites tab must show only non-hidden favourited Live channels")
        precondition(resolve(.favourites, favs: []).isEmpty,
                     "Empty Favourites tab must stay empty rather than stuffing irrelevant channels")
        precondition(resolve(.customList(id: list.id)) == ["kids", "local", "stadium"],
                     "Custom lists must preserve their order, skipping missing and hidden channels")
        precondition(resolve(.categories).isEmpty,
                     "Multi-folder catalogs render the inline folder grid on Categories until a folder is picked")
        precondition(resolve(.categories, kidsOnly: true) == ["kids"],
                     "When Kids mode or a flat playlist leaves <= 1 visible category, Categories shows its allowed channels directly")

        let visCats = LiveBroadcastDeskEngine.visibleCategories(
            from: categories, allLive: channels, pinnedCategoryKeys: pinned, hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(visCats.map(\.id) == ["kids", "sports", "local"],
                     "Inline Categories must pin favourited folders first and exclude hidden/adult folders")
        let kidsCats = LiveBroadcastDeskEngine.visibleCategories(
            from: categories, allLive: channels, pinnedCategoryKeys: [], hiddenCategoryKeys: hidden, kidsMode: true
        )
        precondition(kidsCats.map(\.id) == ["kids"], "Inline Categories must restrict to Kids folders in Kids mode")
        precondition(LiveBroadcastDeskEngine.channelsInCategory(
            "sports", allLive: channels, liveCategories: categories, hiddenCategoryKeys: hidden, kidsMode: false
        ).map(\.id) == ["stadium"])

        let uncategorized = (1...260).map { StreamItem(id: "ch-\($0)", name: "Channel \($0)") }
        let adult = StreamItem(id: "adult", name: "Adult Network", categoryID: "adult")
        let separator = StreamItem(id: "separator", name: "### News ###")
        let allChannels = LiveBroadcastDeskEngine.channels(
            for: pills.first { $0.kind == .allChannels }!, allLive: channels + uncategorized + [last, adult, separator],
            liveCategories: categories + [categories[0]], favourites: [], customLists: [],
            lastChannelID: nil, hiddenCategoryKeys: hidden, kidsMode: false, tasteProfile: .default
        )
        precondition(allChannels.map(\.id) == [kids.id, favourite.id, last.id] + uncategorized.map(\.id),
                     "All Channels includes every allowed row, even without category or EPG metadata, without duplicate focus IDs")
        precondition(resolve(.allChannels, kidsOnly: true) == [kids.id],
                     "All Channels must not bypass Kids or hidden-category restrictions")
    }

    private static func testInSightAndSearch() {
        let current = StreamItem(id: "current", name: "Beneath the Bridge")
        let series = StreamItem(id: "show", name: "Western Wind")
        let uncredited = StreamItem(id: "lookalike", name: "The Maya Chen Story")
        let hidden = StreamItem(id: "secret", name: "Across the Water", categoryID: "hidden")
        let items: [LibrarySection: [StreamItem]] = [.movies: [current, hidden, uncredited], .series: [series]]
        let cache: [String: MediaInfoDetails] = [
            "Movies-current": .init(title: current.name, director: "Maya Chen", sources: ["Fixture"]),
            "Movies-secret": .init(title: hidden.name, cast: "Maya Chen", sources: ["Fixture"]),
            "Series-show": .init(title: series.name, cast: "Ana Díaz, Maya Chen ", sources: ["Fixture"])
        ]
        let hiddenKeys = Set([HiddenCategories.key(section: .movies, categoryID: "hidden")])
        let related = InSightEngine.relatedTitles(
            for: "  maya chen ", excludingItemID: current.id, items: items, mediaInfoCache: cache, hiddenCategoryKeys: hiddenKeys
        )
        precondition(related.map(\.item.id) == [series.id],
                     "Cast discovery must use actual credits, including series, not unrelated title text or hidden items")

        // Live Filmography intersection: matches un-cached Movies & Series across the full catalog and excludes self + quality duplicates
        precondition(PersonFilmographyResolver.cleanWikipediaLinkTitle("Dune (2021 film)", personName: "Denis Villeneuve") == "Dune")
        precondition(PersonFilmographyResolver.cleanWikipediaLinkTitle("الفيل الأزرق (فيلم)", personName: "كريم عبد العزيز") == "الفيل الأزرق")
        precondition(PersonFilmographyResolver.cleanWikipediaLinkTitle("Academy Award for Best Actor", personName: "Russell Crowe") == nil)
        precondition(PersonFilmographyResolver.cleanWikipediaLinkTitle("2024", personName: "Russell Crowe") == nil)

        let glad4K = StreamItem(id: "g4k", name: "EN | Gladiator (2000) [4K]")
        let gladHD = StreamItem(id: "ghd", name: "Gladiator (2000) HD")
        let mindMovie = StreamItem(id: "mind", name: "A Beautiful Mind (2001) FHD")
        let arkSeries = StreamItem(id: "ark", name: "Ark: The Animated Series")
        let fullCatalog: [LibrarySection: [StreamItem]] = [
            .movies: [glad4K, gladHD, mindMovie, hidden],
            .series: [arkSeries]
        ]
        let filmographyHits = InSightEngine.relatedTitles(
            for: "Russell Crowe",
            excludingItemID: glad4K.id,
            items: fullCatalog,
            mediaInfoCache: [:],
            filmographyTitles: ["Gladiator", "A Beautiful Mind", "Ark: The Animated Series", "United States"],
            hiddenCategoryKeys: hiddenKeys
        )
        precondition(Set(filmographyHits.map(\.item.id)) == ["mind", "ark"],
                     "Filmography intersection must surface un-cached movies & series while excluding open movie and its HD sibling: got \(filmographyHits.map(\.item.id))")
        let global = LibrarySearchScope.library.results(matching: "  ana diaz ", items: items, mediaInfoCache: cache)
        let movieOnly = LibrarySearchScope.section(.movies).results(
            matching: "Maya Chen", items: items, hiddenCategoryKeys: hiddenKeys, mediaInfoCache: cache
        )
        precondition(global.map(\.id) == ["Series-show"], "Actor prompts must find cached names even when not in the title")
        precondition(movieOnly.map(\.item.id) == [current.id, uncredited.id],
                     "Scoped search should combine title and credit results without including hidden items or other sections")

        var taste = TasteProfile.default
        taste.likedDirectors = [" Maya Chen ", " "]
        taste.likedActors = ["maya chen", "Ana Díaz"]
        let prompts = ZeroQueryDiscoveryEngine.quickPromptTiles(tasteProfile: taste, kidsMode: false)
        let people = prompts.filter { $0.id.hasPrefix("person-") }
        precondition(people.map(\.query) == ["Maya Chen", "Ana Díaz"],
                     "A liked actor who also directs should produce a single discovery tile")
        precondition(!ZeroQueryDiscoveryEngine.quickPromptTiles(tasteProfile: .default, kidsMode: true)
            .contains(where: { $0.id == "thriller" }), "Kids search should not suggest an adult-profile browse theme")
        let expectedYear = String(Calendar.current.component(.year, from: .now))
        precondition(prompts.contains(where: { $0.label == "\(expectedYear) Releases" && $0.query == expectedYear }),
                     "Release-year discovery tile should track the current calendar year")
    }

    private static func testHomeFreshReleases() {
        let art = URL(string: "https://example.com/poster.jpg")!
        let cats = [
            ProviderCategory(id: "en", name: "English Movies"),
            ProviderCategory(id: "hidden", name: "Hidden Vault"),
            ProviderCategory(id: "kids", name: "Kids & Family"),
            ProviderCategory(id: "adult", name: "Adult 18+")
        ]
        let hidden = Set([HiddenCategories.key(section: .movies, categoryID: "hidden")])

        // 1. Undated / M3U feeds must hide the shelf
        let undated = (1...10).map { StreamItem(id: "u-\($0)", name: "Undated \($0)", categoryID: "en", artwork: art) }
        precondition(HomeFreshReleases.items(in: .movies, from: undated, categories: cats, hiddenCategoryKeys: hidden, kidsMode: false).isEmpty,
                     "Undated catalogs must not show New Movies")

        // 2. Genuine dated items + duplicate 4K/FHD variants + hidden/adult/no-artwork + >500-item bulk re-upload day
        let dayFresh = 1_750_000_000
        let dayBulk = 1_760_000_000
        var catalog: [StreamItem] = (1...6).map { i in
            StreamItem(id: "m-\(i)", name: "EN | Feature \(i) 4K (2026)", categoryID: "en", artwork: art, addedTimestamp: dayFresh + i * 60)
        }
        // Duplicate FHD variant of Feature 6 (older timestamp -> must be deduplicated)
        catalog.append(StreamItem(id: "m-6-dup", name: "EN | Feature 6 FHD (2026)", categoryID: "en", artwork: art, addedTimestamp: dayFresh + 10))
        // Hidden, adult, and artwork-less items with newer timestamps (must be excluded)
        catalog.append(StreamItem(id: "m-hid", name: "Secret Film", categoryID: "hidden", artwork: art, addedTimestamp: dayFresh + 999))
        catalog.append(StreamItem(id: "m-adult", name: "Late Night", categoryID: "adult", artwork: art, addedTimestamp: dayFresh + 999))
        catalog.append(StreamItem(id: "m-noart", name: "Blank Poster", categoryID: "en", artwork: nil, addedTimestamp: dayFresh + 999))
        // Bulk re-upload spike: 505 items sharing the same newer day (must be skipped!)
        catalog.append(contentsOf: (1...505).map { i in
            StreamItem(id: "bulk-\(i)", name: "Bulk Sync \(i)", categoryID: "en", artwork: art, addedTimestamp: dayBulk + (i % 3600))
        })

        let fresh = HomeFreshReleases.items(in: .movies, from: catalog, categories: cats, hiddenCategoryKeys: hidden, kidsMode: false, limit: 16)
        precondition(fresh.map(\.id) == ["m-6", "m-5", "m-4", "m-3", "m-2", "m-1"],
                     "New Movies must exclude bulk re-upload days, hidden/adult/no-art items, and deduplicate 4K/FHD variants")

        // 3. Kids mode requires >= 6 kids-safe items (otherwise hides the shelf)
        precondition(HomeFreshReleases.items(in: .movies, from: catalog, categories: cats, hiddenCategoryKeys: hidden, kidsMode: true).isEmpty,
                     "Kids mode must hide New Movies when fewer than 6 kids-safe dated titles exist")

        let kidsCatalog = (1...6).map { i in
            StreamItem(id: "k-\(i)", name: "Cartoon Adventure \(i)", categoryID: "kids", artwork: art, addedTimestamp: dayFresh + i * 60)
        }
        precondition(HomeFreshReleases.items(in: .movies, from: catalog + kidsCatalog, categories: cats, hiddenCategoryKeys: hidden, kidsMode: true).count == 6,
                     "Kids mode should surface genuine kids-safe dated titles once at least 6 exist")
    }

    private static func testPlaybackEstimates() {
        for invalid in ["00:99:00", "00:45:xx", "Season 1 Episode 20", "\(Int.max)h", "-30 min"] {
            precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: invalid) == nil,
                         "Reject malformed or out-of-range runtime: \(invalid)")
        }
        precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: " 2 hrs 5 mins ") == 125)
        precondition(OzMatchAndClockEngine.parseRuntimeMinutes(from: "00:22:30") == 22)
        precondition(OzMatchAndClockEngine.remainingMinutesLabel(durationSeconds: nil, progress: 0.75, runtimeMinutes: 90) == "23m left",
                     "Use the cached runtime to estimate a watch-history entry's remaining minutes when needed")
        precondition(OzMatchAndClockEngine.remainingMinutesLabel(durationSeconds: .infinity, progress: 0.5, runtimeMinutes: nil) == nil)
        let now = Date(timeIntervalSince1970: 81_000)
        let locale = Locale(identifier: "en_GB")
        let utc = TimeZone(secondsFromGMT: 0)!
        let finish = OzMatchAndClockEngine.endsAtClockString(
            remainingSeconds: 6_300, runtimeMinutes: 90, now: now, locale: locale, timeZone: utc
        )
        let resumedFinish = OzMatchAndClockEngine.endsAtClockString(
            runtimeMinutes: 120, progressFraction: 0.25, now: now, locale: locale, timeZone: utc
        )
        precondition(finish == "00:15" && resumedFinish == "00:00",
                     "Use the player time when known and account for saved progress when estimating across midnight")

        let item = StreamItem(id: "credits", name: "The Orchard")
        let info = MediaInfoDetails(title: item.name, cast: "Maya Chen", director: "Kai Lee", sources: ["Fixture"])
        var taste = TasteProfile.default
        taste.likedDirectors = ["Kai Lee"]
        taste.likedActors = ["Maya Chen"]
        let matched = OzMatchAndClockEngine.matchPercentage(for: item, section: .movies, mediaInfo: info, tasteProfile: taste)
        let neutral = OzMatchAndClockEngine.matchPercentage(for: item, section: .movies, mediaInfo: info, tasteProfile: .default)
        precondition(matched > neutral, "The personal match score should reflect actual liked cast and directors")
    }

    private static func testOzRecV2EraAndLanguageBalance() {
        // 1. Real-world IPTV language classifier (Arabic vs Arabic-labeled foreign/subtitled vs studios)
        precondition(RecommendationEngine.detectLanguage(title: "Dune: Part Two (2024)", categoryName: "افلام اجنبي 2024") == "en",
                     "Arabic-labeled foreign category with Latin title must classify as English")
        precondition(RecommendationEngine.detectLanguage(title: "ولاد رزق 3 (2024)", categoryName: "افلام عربي 2024") == "ar",
                     "Arabic movie in Arabic category must classify as Arabic")
        precondition(RecommendationEngine.detectLanguage(title: "The Exchange (2023)", categoryName: "Netflix Arabic") == "ar",
                     "Netflix Arabic must classify as Arabic, not English")
        precondition(RecommendationEngine.detectLanguage(title: "بيت الروبي (2023)", categoryName: "TOP MOVIES 2024") == "ar",
                     "Arabic script title in generic category must classify as Arabic")
        precondition(RecommendationEngine.detectLanguage(title: "Jawan (2023)", categoryName: "افلام هندي مترجمة") == "hi",
                     "Hindi category labeled in Arabic must classify as Hindi")
        precondition(RecommendationEngine.detectLanguage(title: "Yali Capkini (2023)", categoryName: "مسلسلات تركية") == "tr",
                     "Turkish series labeled in Arabic must classify as Turkish")
        precondition(RecommendationEngine.detectLanguage(title: "Rebel Ridge (2024)", categoryName: "Netflix Movies 4K") == "en",
                     "Netflix Movies with Latin title must classify as English")

        // 2. Xtream JSON decoding for year / releaseDate / genre
        let xtreamJSON = """
        {"stream_id": 701, "name": "Desert Storm", "category_id": "c1", "release_date": "2024-05-10", "genre": "Action, Thriller", "rating": "8.1"}
        """.data(using: .utf8)!
        let decoded = try! JSONDecoder().decode(StreamItem.self, from: xtreamJSON)
        precondition(decoded.releaseYear == 2024 && decoded.genreText == "Action, Thriller",
                     "StreamItem must decode Xtream release_date/year and genre fields")

        // 3. Strict Era 2021+ & strict equal English/Arabic split across Movies, Series, Top 10 & Editorial Shelves
        let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
        let recentAdded = Int(now.timeIntervalSince1970) - 3600

        let catEnNetflix = ProviderCategory(id: "en-nf", name: "EN - Netflix 4K")
        let catEnHBO = ProviderCategory(id: "en-hbo", name: "EN - HBO Action")
        let catEnDrama = ProviderCategory(id: "en-dr", name: "EN - Drama")
        let catArMovies = ProviderCategory(id: "ar-mov", name: "افلام عربي") // single Arabic folder with no year in folder name
        let catEnSeries = ProviderCategory(id: "en-ser", name: "EN - Netflix Series")
        let catArSeries = ProviderCategory(id: "ar-ser", name: "مسلسلات شاهد عربي")

        let enOldClassic = StreamItem(id: "en-old-1994", name: "Shawshank Classic (1994) 4K", categoryID: "en-nf", artwork: URL(string: "https://ex.com/a.jpg"), rating: 9.5, addedTimestamp: recentAdded)
        let enOld2019 = StreamItem(id: "en-old-2019", name: "Almost Recent (2019) 4K", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/b.jpg"), rating: 9.1, addedTimestamp: recentAdded)
        let enNoYear = StreamItem(id: "en-noyear", name: "Mystery Reupload 4K", categoryID: "en-nf", artwork: URL(string: "https://ex.com/c.jpg"), rating: 9.4, addedTimestamp: recentAdded)
        let arNoYear = StreamItem(id: "ar-noyear", name: "فيلم قديم بدون سنة", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/d.jpg"), rating: 9.0, addedTimestamp: recentAdded)
        let enWatched4K = StreamItem(id: "en-dune-4k", name: "Dune Part Two (2024) 4K", categoryID: "en-nf", artwork: URL(string: "https://ex.com/e.jpg"), rating: 8.9)
        let enWatchedDupFHD = StreamItem(id: "en-dune-fhd", name: "Dune Part Two (2024) FHD", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/e2.jpg"), rating: 8.9)

        let enMovies2024: [StreamItem] = [
            StreamItem(id: "en-m1", name: "Alpha Horizon (2024) 4K", categoryID: "en-nf", artwork: URL(string: "https://ex.com/m1.jpg"), rating: 8.8, addedTimestamp: recentAdded - 10),
            StreamItem(id: "en-m2", name: "Beta Storm (2025) 4K", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/m2.jpg"), rating: 8.6, addedTimestamp: recentAdded - 20),
            StreamItem(id: "en-m3", name: "Gamma Pulse (2023) 4K", categoryID: "en-dr", artwork: URL(string: "https://ex.com/m3.jpg"), rating: 8.5, addedTimestamp: recentAdded - 30),
            StreamItem(id: "en-m4", name: "Delta Echo (2024) 4K", categoryID: "en-nf", artwork: URL(string: "https://ex.com/m4.jpg"), rating: 8.4, addedTimestamp: recentAdded - 40),
            StreamItem(id: "en-m5", name: "Epsilon Ridge (2022) 4K", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/m5.jpg"), rating: 8.3, addedTimestamp: recentAdded - 50),
            StreamItem(id: "en-m6", name: "Zeta Dawn (2025) 4K", categoryID: "en-dr", artwork: URL(string: "https://ex.com/m6.jpg"), rating: 8.2, addedTimestamp: recentAdded - 60)
        ]
        // Arabic movies intentionally unrated (like real IPTV catalogs) & all inside one category
        let arMovies2024: [StreamItem] = [
            StreamItem(id: "ar-m1", name: "ولاد رزق 3 (2024) 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am1.jpg"), rating: nil, addedTimestamp: recentAdded - 15),
            StreamItem(id: "ar-m2", name: "بيت الروبي (2023) 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am2.jpg"), rating: nil, addedTimestamp: recentAdded - 25),
            StreamItem(id: "ar-m3", name: "وش في وش (2023) 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am3.jpg"), rating: nil, addedTimestamp: recentAdded - 35),
            StreamItem(id: "ar-m4", name: "شقو (2024) 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am4.jpg"), rating: nil, addedTimestamp: recentAdded - 45),
            StreamItem(id: "ar-m5", name: "رحلة 404 (2024) 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am5.jpg"), rating: nil, addedTimestamp: recentAdded - 55),
            StreamItem(id: "ar-m6", name: "الحريفة 4K", categoryID: "ar-mov", artwork: URL(string: "https://ex.com/am6.jpg"), rating: nil, addedTimestamp: recentAdded - 65, releaseYear: 2024)
        ]
        let enSeries2024: [StreamItem] = [
            StreamItem(id: "en-s1", name: "Severance Return (2025)", categoryID: "en-ser", artwork: URL(string: "https://ex.com/s1.jpg"), rating: 8.9),
            StreamItem(id: "en-s2", name: "Silo Depths (2024)", categoryID: "en-ser", artwork: URL(string: "https://ex.com/s2.jpg"), rating: 8.5),
            StreamItem(id: "en-s3", name: "Fallout Vault (2024)", categoryID: "en-ser", artwork: URL(string: "https://ex.com/s3.jpg"), rating: 8.6),
            StreamItem(id: "en-s4", name: "Shogun Era (2024)", categoryID: "en-ser", artwork: URL(string: "https://ex.com/s4.jpg"), rating: 8.8)
        ]
        let arSeries2024: [StreamItem] = [
            StreamItem(id: "ar-s1", name: "الحشاشين (2024)", categoryID: "ar-ser", artwork: URL(string: "https://ex.com/as1.jpg"), rating: nil),
            StreamItem(id: "ar-s2", name: "جعفر العمدة (2023)", categoryID: "ar-ser", artwork: URL(string: "https://ex.com/as2.jpg"), rating: nil),
            StreamItem(id: "ar-s3", name: "أشغال شقة (2024)", categoryID: "ar-ser", artwork: URL(string: "https://ex.com/as3.jpg"), rating: nil),
            StreamItem(id: "ar-s4", name: "لام شمسية (2025)", categoryID: "ar-ser", artwork: URL(string: "https://ex.com/as4.jpg"), rating: nil)
        ]

        var taste = TasteProfile.default
        taste.contentLanguages = ["en", "ar"]
        taste.preferredEra = "recent" // 2021+
        taste.boostedCategoryKeys = ["Movies-en-nf"]

        let allMovies = [enOldClassic, enOld2019, enNoYear, arNoYear, enWatched4K, enWatchedDupFHD] + enMovies2024 + arMovies2024
        let allSeries = enSeries2024 + arSeries2024
        let cats: [LibrarySection: [ProviderCategory]] = [
            .movies: [catEnNetflix, catEnHBO, catEnDrama, catArMovies],
            .series: [catEnSeries, catArSeries]
        ]
        let history = [WatchHistoryEntry(section: .movies, item: enWatched4K, episode: nil, seasonNumber: nil, positionSeconds: 6000, durationSeconds: 6200, watchedAt: now)]

        let curated = RecommendationEngine.curate(
            profile: taste,
            watchHistory: history,
            favourites: [],
            libraryItems: [.movies: allMovies, .series: allSeries],
            categories: cats,
            hiddenCategoryKeys: [],
            pickedLimit: 12,
            now: now
        )
        let pickedIDs = Set(curated.pickedForYou.map(\.item.id))
        precondition(!pickedIDs.contains("en-old-1994") && !pickedIDs.contains("en-old-2019"),
                     "Era 2021+ must strictly exclude pre-2021 movies")
        precondition(!pickedIDs.contains("en-noyear") && !pickedIDs.contains("ar-noyear"),
                     "Era 2021+ must strictly exclude unknown-year movies even when recently added")
        precondition(!pickedIDs.contains("en-dune-4k") && !pickedIDs.contains("en-dune-fhd"),
                     "Canonical-title exclusion must drop duplicate FHD copy of already-watched 4K movie")

        let pickedMovies = curated.pickedForYou.filter { $0.section == .movies }
        let pickedSeries = curated.pickedForYou.filter { $0.section == .series }
        let enMovieCount = pickedMovies.filter { $0.item.id.hasPrefix("en-") }.count
        let arMovieCount = pickedMovies.filter { $0.item.id.hasPrefix("ar-") }.count
        let enSeriesCount = pickedSeries.filter { $0.item.id.hasPrefix("en-") }.count
        let arSeriesCount = pickedSeries.filter { $0.item.id.hasPrefix("ar-") }.count
        precondition(enMovieCount == 3 && arMovieCount == 3,
                     "Picked Movies must strictly split 50/50 EN/AR (got \(enMovieCount) EN / \(arMovieCount) AR)")
        precondition(enSeriesCount == 3 && arSeriesCount == 3,
                     "Picked Series must strictly split 50/50 EN/AR (got \(enSeriesCount) EN / \(arSeriesCount) AR)")

        // Top 10 & Editorial Shelves must also strictly enforce Era 2021+ and equal EN/AR split
        let topTen = OzStorefrontEngine.buildTopTen(
            sections: [.movies],
            items: [.movies: allMovies],
            categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: taste
        )
        let topIDs = Set(topTen.map(\.item.id))
        precondition(!topIDs.contains("en-old-1994") && !topIDs.contains("en-old-2019") && !topIDs.contains("en-noyear") && !topIDs.contains("ar-noyear"),
                     "Top 10 must strictly exclude pre-2021 and unknown-year titles under Era 2021+")
        let topEN = topTen.filter { $0.item.id.hasPrefix("en-") }.count
        let topAR = topTen.filter { $0.item.id.hasPrefix("ar-") }.count
        precondition(topEN == 5 && topAR == 5,
                     "Top 10 must strictly balance 5 EN / 5 AR (got \(topEN) EN / \(topAR) AR)")

        let shelves = OzStorefrontEngine.buildEditorialShelves(
            sections: [.movies],
            items: [.movies: allMovies],
            categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: taste,
            maxPerShelf: 8
        )
        let uhdShelf = shelves.first(where: { $0.id == "ultra-hd" })?.items ?? []
        precondition(!uhdShelf.contains(where: { $0.item.id == "en-old-1994" || $0.item.id == "en-noyear" }),
                     "4K Editorial Shelf must strictly exclude pre-2021 and unknown-year titles")
        let uhdEN = uhdShelf.filter { $0.item.id.hasPrefix("en-") }.count
        let uhdAR = uhdShelf.filter { $0.item.id.hasPrefix("ar-") }.count
        precondition(uhdEN == 4 && uhdAR == 4,
                     "4K Editorial Shelf must strictly balance 4 EN / 4 AR (got \(uhdEN) EN / \(uhdAR) AR)")

        // Match % must penalize out-of-era titles under 2021+
        let pct2024 = OzMatchAndClockEngine.matchPercentage(for: enMovies2024[0], section: .movies, categoryName: catEnNetflix.name, tasteProfile: taste)
        let pct1994 = OzMatchAndClockEngine.matchPercentage(for: enOldClassic, section: .movies, categoryName: catEnNetflix.name, tasteProfile: taste)
        precondition(pct2024 - pct1994 >= 12, "Match % must strongly favor 2024 over 1994 when Era is 2021+ (got \(pct2024)% vs \(pct1994)%)")

        // 4. Country decoding (Xtream StreamItem, VOD info, Series metadata, Wikipedia) & recommendation ingestion
        let countryItemJSON = """
        {"stream_id": 801, "name": "Cairo Express (2024)", "category_id": "c1", "country": "Egypt"}
        """.data(using: .utf8)!
        let decodedCountryItem = try! JSONDecoder().decode(StreamItem.self, from: countryItemJSON)
        precondition(decodedCountryItem.country == "Egypt", "StreamItem must decode country field")

        let vodInfoJSON = """
        {"info": {"name": "Welad Rizk 3", "country": "Egypt", "releasedate": "2024-06-12", "plot": "Action sequel"}}
        """.data(using: .utf8)!
        let decodedVOD = MediaInfoParser.decodeVODInfo(from: vodInfoJSON, fallbackTitle: "Welad Rizk 3", fallbackArtwork: nil)
        precondition(decodedVOD?.country == "Egypt", "VODInfo must decode country field")

        let wikiJSON = """
        {"title": "Beit El Ruby", "description": "2023 Egyptian comedy film", "extract": "Beit El Ruby is a 2023 Egyptian comedy film directed by Peter Mimi."}
        """.data(using: .utf8)!
        let decodedWiki = MediaInfoParser.decodeWikipediaSummary(from: wikiJSON, fallbackTitle: "Beit El Ruby")
        precondition(decodedWiki?.country == "Egypt", "Wikipedia summary must infer country from demonym")

        precondition(RecommendationEngine.detectCountry(title: "ولاد رزق 3 (2024)", categoryName: "افلام مصري 2024") == "eg")
        precondition(RecommendationEngine.detectCountry(title: "شباب البومب (2024)", categoryName: "مسلسلات خليجي 2024") == "gulf")
        precondition(RecommendationEngine.detectCountry(title: "الهيبة (2024)", categoryName: "مسلسلات سوري لبناني") == "levant")
        precondition(RecommendationEngine.detectCountry(title: "Generic Movie (2024)", categoryName: "افلام عربي 2024") == nil)

        var countryTaste = TasteProfile.default
        countryTaste.contentLanguages = ["en", "ar"]
        countryTaste.preferredCountries = ["eg", "us"]
        countryTaste.preferredEra = "recent"
        let encodedCountryTaste = try! JSONEncoder().encode(countryTaste)
        let decodedCountryTaste = try! JSONDecoder().decode(TasteProfile.self, from: encodedCountryTaste)
        precondition(decodedCountryTaste.preferredCountries == ["eg", "us"])

        let catEg = ProviderCategory(id: "c-eg", name: "افلام مصري 2024")
        let catGulf = ProviderCategory(id: "c-gulf", name: "افلام خليجي 2024")
        let catUS = ProviderCategory(id: "c-us", name: "US Hollywood 2024")
        let catUK = ProviderCategory(id: "c-uk", name: "UK British Cinema")
        let mEg = StreamItem(id: "eg-1", name: "ولاد رزق 3 (2024)", categoryID: "c-eg", artwork: URL(string: "https://ex.com/eg.jpg"), rating: 7.5, country: "Egypt")
        let mGulf = StreamItem(id: "gulf-1", name: "شباب البومب (2024)", categoryID: "c-gulf", artwork: URL(string: "https://ex.com/g.jpg"), rating: 8.8, country: "Saudi Arabia")
        let mUS = StreamItem(id: "us-1", name: "Dune Two (2024)", categoryID: "c-us", artwork: URL(string: "https://ex.com/us.jpg"), rating: 8.4, country: "United States")
        let mUK = StreamItem(id: "uk-1", name: "London Heist (2024)", categoryID: "c-uk", artwork: URL(string: "https://ex.com/uk.jpg"), rating: 9.0, country: "United Kingdom")
        let countryRecs = RecommendationEngine.curate(
            profile: countryTaste,
            watchHistory: [],
            favourites: [],
            libraryItems: [.movies: [mEg, mGulf, mUS, mUK]],
            categories: [.movies: [catEg, catGulf, catUS, catUK]],
            hiddenCategoryKeys: [],
            pickedLimit: 6,
            now: now
        )
        let countryPickedIDs = Set(countryRecs.pickedForYou.map(\.item.id))
        precondition(countryPickedIDs == ["eg-1", "us-1"],
                     "Country preference [eg, us] must keep Egypt & US and exclude Gulf & UK (got \(countryPickedIDs))")

        let countryTopTen = OzStorefrontEngine.buildTopTen(
            sections: [.movies],
            items: [.movies: [mEg, mGulf, mUS, mUK]],
            categories: [.movies: [catEg, catGulf, catUS, catUK]],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: countryTaste
        )
        precondition(Set(countryTopTen.map(\.item.id)) == ["eg-1", "us-1"],
                     "Top 10 must also filter out mismatched countries when preferredCountries is set")

        let pctEg = OzMatchAndClockEngine.matchPercentage(for: mEg, section: .movies, categoryName: catEg.name, tasteProfile: countryTaste)
        let pctGulf = OzMatchAndClockEngine.matchPercentage(for: mGulf, section: .movies, categoryName: catGulf.name, tasteProfile: countryTaste)
        precondition(pctEg > pctGulf, "Match % must favor preferred country (got Egypt \(pctEg)% vs Gulf \(pctGulf)%)")

        // 5. Multi-round adaptive taste calibration: distinct rounds, skip=approval, and ❤️/👎 touchups
        var calTaste = TasteProfile.default
        calTaste.contentLanguages = ["en", "ar"]
        calTaste.preferredEra = "recent"
        let r1 = RecommendationEngine.calibrationBatch(
            for: calTaste,
            roundIndex: 1,
            totalRounds: 3,
            excludingIDs: [],
            libraryItems: [.movies: allMovies, .series: allSeries],
            categories: cats,
            hiddenCategoryKeys: [],
            limit: 6,
            now: now
        )
        precondition(r1.items.count == 6 && r1.index == 1 && r1.total == 3, "Round 1 must produce 6 balanced calibration picks")

        // Skipping Round 1 with zero dislikes approves the mix and softly seeds categories without marking unseen titles loved
        var skipTaste = calTaste
        let skipNote = RecommendationEngine.applyCalibrationRoundFeedback(to: &skipTaste, roundItems: r1.items, categories: cats)
        precondition(skipNote == "Approved mix" && !skipTaste.seedCategoryKeys.isEmpty && skipTaste.lovedItemIDs.isEmpty,
                     "Skipping a round must approve & seed categories without excluding unseen titles as loved")

        // Loving 2 items in a category boosts it; disliking 2 items in another category mutes it for Round 2
        var tunedTaste = calTaste
        let loveTargets = enMovies2024.filter { $0.categoryID == "en-nf" }.prefix(2)
        let dislikeTargets = enMovies2024.filter { $0.categoryID == "en-dr" }.prefix(2)
        for item in loveTargets { tunedTaste.lovedItemIDs.append("Movies-\(item.id)") }
        for item in dislikeTargets {
            tunedTaste.dislikedItemIDs.append("Movies-\(item.id)")
            tunedTaste.dismissedItemIDs.append("Movies-\(item.id)")
        }
        let feedbackItems = (Array(loveTargets) + Array(dislikeTargets)).map {
            RecommendationItem(section: .movies, item: $0, reason: "", score: 50)
        }
        let tuneNote = RecommendationEngine.applyCalibrationRoundFeedback(to: &tunedTaste, roundItems: feedbackItems, categories: cats)
        precondition(tunedTaste.boostedCategoryKeys.contains("Movies-en-nf"), "2 loved items in a category must boost that category")
        precondition(tunedTaste.excludedCategoryKeys.contains("Movies-en-dr"), "2 disliked items in a category must mute that category")
        precondition(tuneNote.contains("Engine tuned"), "Expected engine-tuned confirmation note, got \(tuneNote)")

        let r2 = RecommendationEngine.calibrationBatch(
            for: tunedTaste,
            roundIndex: 2,
            totalRounds: 3,
            excludingIDs: Set(r1.items.map(\.id)),
            libraryItems: [.movies: allMovies, .series: allSeries],
            categories: cats,
            hiddenCategoryKeys: [],
            limit: 6,
            now: now
        )
        let r1IDs = Set(r1.items.map(\.id))
        let r2IDs = Set(r2.items.map(\.id))
        precondition(r1IDs.isDisjoint(with: r2IDs), "Round 2 must present fresh titles that did not appear in Round 1")
        precondition(!r2.items.contains(where: { $0.item.categoryID == "en-dr" }), "Round 2 must honor category muted by Round 1 dislikes")

        // 6. MediaInfoDiskCache persistence (country, director, cast, genre, year)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ozotv-mi-test-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let sampleMI = MediaInfoDetails(
            title: "Welad Rizk 3",
            plot: "Action sequel",
            cast: "Ahmed Ezz, Amr Youssef",
            director: "Tarek Alarian",
            genre: "Action",
            country: "Egypt",
            releaseYear: "2024",
            rating: "7.8",
            imdbVotes: 12000,
            rottenTomatoesScore: nil,
            duration: "120 min",
            artwork: nil,
            imdbID: "tt30000001",
            parentsGuide: nil,
            sources: ["Provider", "Wikipedia"]
        )
        MediaInfoDiskCache.save(["Movies-eg-1": sampleMI], directory: tmpDir)
        let reloadedMI = MediaInfoDiskCache.load(directory: tmpDir)
        precondition(reloadedMI["Movies-eg-1"] == sampleMI && reloadedMI["Movies-eg-1"]?.country == "Egypt",
                     "MediaInfoDiskCache must persist and reload full metadata including country")

        // 7. Recency decay + completion vs abandonment signals
        precondition(RecommendationEngine.recencyMultiplier(ageSeconds: 2 * 86_400) == 1.0)
        precondition(RecommendationEngine.recencyMultiplier(ageSeconds: 30 * 86_400) == 0.60)
        precondition(RecommendationEngine.recencyMultiplier(ageSeconds: 120 * 86_400) == 0.25)

        let abandonedCat = ProviderCategory(id: "cat-ab", name: "EN - Abandoned Folder")
        let freshCat = ProviderCategory(id: "cat-fr", name: "EN - Fresh Folder")
        let abandonedWatched = StreamItem(id: "ab-0", name: "Quit Early (2024)", categoryID: "cat-ab", rating: 7.5)
        let abandonedSib = StreamItem(id: "ab-1", name: "Sibling Abandoned (2024)", categoryID: "cat-ab", artwork: URL(string: "https://ex.com/ab.jpg"), rating: 7.5)
        let freshWatched = StreamItem(id: "fr-0", name: "Finished Tonight (2024)", categoryID: "cat-fr", rating: 7.5)
        let freshSib = StreamItem(id: "fr-1", name: "Sibling Fresh (2024)", categoryID: "cat-fr", artwork: URL(string: "https://ex.com/fr.jpg"), rating: 7.5)
        let decayHistory = [
            WatchHistoryEntry(section: .movies, item: freshWatched, episode: nil, seasonNumber: nil, positionSeconds: 5800, durationSeconds: 6000, watchedAt: now.addingTimeInterval(-3600)),
            WatchHistoryEntry(section: .movies, item: abandonedWatched, episode: nil, seasonNumber: nil, positionSeconds: 900, durationSeconds: 6000, watchedAt: now.addingTimeInterval(-2 * 86_400))
        ]
        var decayTaste = TasteProfile.default
        decayTaste.contentLanguages = ["en"]
        decayTaste.preferredEra = "recent"
        let decayCurated = RecommendationEngine.curate(
            profile: decayTaste,
            watchHistory: decayHistory,
            favourites: [],
            libraryItems: [.movies: [abandonedWatched, abandonedSib, freshWatched, freshSib]],
            categories: [.movies: [abandonedCat, freshCat]],
            hiddenCategoryKeys: [],
            pickedLimit: 4,
            now: now
        )
        precondition(decayCurated.pickedForYou.first?.item.id == "fr-1",
                     "Recently completed category must outrank recently abandoned (15%) category")

        // 8. Upgraded "Because You Watched" franchise/sequel & shared-director matching
        precondition(RecommendationEngine.franchiseBaseKey(for: "Dune: Part Two (2024)") == "dune")
        precondition(RecommendationEngine.franchiseBaseKey(for: "ولاد رزق 3 (2024)") == "ولاد رزق")
        let dune1 = StreamItem(id: "dune-1", name: "Dune (2021)", categoryID: "en-nf", rating: 8.1)
        let dune2 = StreamItem(id: "dune-2", name: "Dune: Part Two (2024)", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/d2.jpg"), rating: 8.6)
        let otherSameCat = StreamItem(id: "other-nf", name: "Unrelated Comedy (2024)", categoryID: "en-nf", artwork: URL(string: "https://ex.com/oc.jpg"), rating: 8.0)
        let bywRes = RecommendationEngine.curate(
            profile: decayTaste,
            watchHistory: [WatchHistoryEntry(section: .movies, item: dune1, episode: nil, seasonNumber: nil, positionSeconds: 8000, durationSeconds: 8200, watchedAt: now)],
            favourites: [],
            libraryItems: [.movies: [dune1, dune2, otherSameCat]],
            categories: [.movies: [catEnNetflix, catEnHBO]],
            hiddenCategoryKeys: [],
            pickedLimit: 1,
            becauseLimit: 4,
            now: now
        )
        precondition(bywRes.becauseYouWatched.first?.item.id == "dune-2" || bywRes.pickedForYou.first?.item.id == "dune-2",
                     "Franchise sequel Dune: Part Two must be linked to Dune (2021)")

        // 9. SmartHubCatalog unified with OzRec v2 (Era 2021+ + country + equal EN/AR balance)
        let hubMatches = SmartHubCatalog.buildMatches(
            items: [.movies: allMovies],
            categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [],
            kidsMode: false,
            tasteProfile: taste,
            maxPerHub: 8
        )
        let hub4K = hubMatches.first(where: { $0.hub.id == "cinema-4k" })?.items ?? []
        precondition(!hub4K.contains(where: { $0.item.id == "en-old-1994" || $0.item.id == "en-noyear" }),
                     "SmartHubCatalog must enforce Era 2021+ and exclude old/unknown-year items")
        let hub4KEN = hub4K.filter { $0.item.id.hasPrefix("en-") }.count
        let hub4KAR = hub4K.filter { $0.item.id.hasPrefix("ar-") }.count
        precondition(hub4KEN == 4 && hub4KAR == 4,
                     "SmartHubCatalog 4K hub must strictly balance 4 EN / 4 AR (got \(hub4KEN) EN / \(hub4KAR) AR)")

        // 10. RecommendationFatigueStore & unclicked impression rotation
        let fatigueDefaults = UserDefaults(suiteName: "com.sakromera.ozotv.tests.fatigue.\(UUID().uuidString)")!
        _ = RecommendationFatigueStore.recordShown(ids: ["Movies-en-m1"], defaults: fatigueDefaults, now: now)
        _ = RecommendationFatigueStore.recordShown(ids: ["Movies-en-m1"], defaults: fatigueDefaults, now: now.addingTimeInterval(86_400))
        let countsAfter2Days = RecommendationFatigueStore.recordShown(ids: ["Movies-en-m1"], defaults: fatigueDefaults, now: now.addingTimeInterval(2 * 86_400))
        precondition(countsAfter2Days["Movies-en-m1"] == 3, "Fatigue store must count distinct days shown")
        let freshScoreRec = RecommendationEngine.curate(
            profile: decayTaste, watchHistory: [], favourites: [],
            libraryItems: [.movies: [enMovies2024[0]]], categories: [.movies: [catEnNetflix]],
            hiddenCategoryKeys: [], impressionCounts: [:], now: now
        ).pickedForYou.first?.score ?? 0
        let fatiguedScoreRec = RecommendationEngine.curate(
            profile: decayTaste, watchHistory: [], favourites: [],
            libraryItems: [.movies: [enMovies2024[0]]], categories: [.movies: [catEnNetflix]],
            hiddenCategoryKeys: [], impressionCounts: ["Movies-en-m1": 4], now: now
        ).pickedForYou.first?.score ?? 0
        precondition(fatiguedScoreRec <= freshScoreRec - 20,
                     "Repeatedly unclicked picks must incur fatigue penalty (\(fatiguedScoreRec) vs \(freshScoreRec))")
        RecommendationFatigueStore.clear(entryID: "Movies-en-m1", defaults: fatigueDefaults)
        precondition(RecommendationFatigueStore.loadCounts(defaults: fatigueDefaults, now: now)["Movies-en-m1"] == nil)

        // 11. Watched titles (and their 4K/FHD duplicate streams) must be hidden across Top 10, Editorial Shelves,
        // Smart Hubs, Storefront Filter Pills, and More Like This
        let watchedOriginal = enMovies2024[0] // Alpha Horizon (2024) 4K, id: en-m1
        let watchedDuplicateFHD = StreamItem(id: "en-m1-fhd", name: "Alpha Horizon (2024) FHD", categoryID: "en-hbo", artwork: URL(string: "https://ex.com/m1fhd.jpg"), rating: 8.8, addedTimestamp: recentAdded)
        var watchedTaste = taste
        watchedTaste.watchedItemIDs = ["Movies-\(watchedOriginal.id)"]
        let moviesWithDup = allMovies + [watchedDuplicateFHD]

        let topAfterWatch = OzStorefrontEngine.buildTopTen(
            sections: [.movies], items: [.movies: moviesWithDup], categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [], kidsMode: false, tasteProfile: watchedTaste
        )
        precondition(!topAfterWatch.contains(where: { $0.item.id == "en-m1" || $0.item.id == "en-m1-fhd" }),
                     "Top 10 must hide watched title and its duplicate stream")

        let shelvesAfterWatch = OzStorefrontEngine.buildEditorialShelves(
            sections: [.movies], items: [.movies: moviesWithDup], categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [], kidsMode: false, tasteProfile: watchedTaste, maxPerShelf: 16
        )
        precondition(!shelvesAfterWatch.flatMap(\.items).contains(where: { $0.item.id == "en-m1" || $0.item.id == "en-m1-fhd" }),
                     "Editorial shelves must hide watched title and its duplicate stream")

        let hubsAfterWatch = SmartHubCatalog.buildMatches(
            items: [.movies: moviesWithDup], categories: [.movies: cats[.movies]!],
            hiddenCategoryKeys: [], kidsMode: false, tasteProfile: watchedTaste
        )
        precondition(!hubsAfterWatch.flatMap(\.items).contains(where: { $0.item.id == "en-m1" || $0.item.id == "en-m1-fhd" }),
                     "Smart Hubs must hide watched title and its duplicate stream")

        let moreAfterWatch = OzStorefrontEngine.moreLikeThis(
            for: enMovies2024[1], section: .movies, items: moviesWithDup, categories: cats[.movies]!,
            hiddenCategoryKeys: [], kidsMode: false, tasteProfile: watchedTaste
        )
        precondition(!moreAfterWatch.contains(where: { $0.id == "en-m1" || $0.id == "en-m1-fhd" }),
                     "More Like This must hide watched title and its duplicate stream")
    }

    private static func testMultiDeviceSyncArchitecture() {
        let t0 = Date(timeIntervalSince1970: 1_767_225_600)
        let t1 = t0.addingTimeInterval(120)
        let t2 = t0.addingTimeInterval(300)

        let credsA = ProviderCredentials(server: "https://iptv.example.com:8080", username: "sakr", password: "secret")
        let credsB = ProviderCredentials(server: "https://other.example.com", username: "other", password: "pw")
        let keyA = OzSyncAccountKey.make(from: credsA)
        let keyB = OzSyncAccountKey.make(from: credsB)
        precondition(!keyA.isEmpty && keyA != keyB, "Account keys must be deterministic and distinct per provider account")

        // 1. Field-level TasteProfile merge: iPhone marks watched while Apple TV edits explicit genres/countries -> BOTH survive!
        var tvTaste = TasteProfile.default
        tvTaste.contentLanguages = ["en", "ar"]
        tvTaste.preferredCountries = ["eg", "us"]
        tvTaste.preferredEra = "recent"
        tvTaste.lovedItemIDs = ["Movies-m1"]
        tvTaste.watchedItemIDs = ["Movies-tv-watched"]
        tvTaste.updatedAt = t1
        tvTaste.preferencesUpdatedAt = t2 // newer explicit preferences on TV

        var phoneTaste = TasteProfile.default
        phoneTaste.contentLanguages = ["en"]
        phoneTaste.preferredEra = "all"
        phoneTaste.watchedItemIDs = ["Movies-phone-watched"]
        phoneTaste.lovedItemIDs = ["Movies-m2"]
        phoneTaste.likedDirectors = ["Denis Villeneuve"]
        phoneTaste.updatedAt = t2 // newer behavioral signal on iPhone
        phoneTaste.preferencesUpdatedAt = t0 // older explicit preferences on iPhone

        let mergedTaste = OzSyncMerger.mergeTasteProfile(local: tvTaste, remote: phoneTaste)
        precondition(mergedTaste.contentLanguages == ["en", "ar"] && mergedTaste.preferredCountries == ["eg", "us"] && mergedTaste.preferredEra == "recent",
                     "Newer explicit preferences (TV) must survive even when another device has newer watch/love activity")
        precondition(Set(mergedTaste.watchedItemIDs) == ["Movies-tv-watched", "Movies-phone-watched"],
                     "Watched IDs from both devices must union without loss")
        precondition(Set(mergedTaste.lovedItemIDs) == ["Movies-m1", "Movies-m2"] && mergedTaste.likedDirectors == ["Denis Villeneuve"],
                     "Loved items and liked directors must union across devices")

        // 2. Full bundle merge: multi-profile sync + deletion tombstone + per-collection independence + device-local settings preservation
        let kidsProfile = UserProfile.kidsTemplate
        let guestProfile = UserProfile(id: "guest", name: "Guest", avatarSymbol: "person.fill", accentTheme: "purple", isKids: false, maxRating: "all")

        let favItem = StreamItem(id: "fav-1", name: "Dune (2024)", streamID: "fav-1")
        let listA = CustomChannelList(id: "l-match", name: "Match Day", channelIDs: ["ch-1"])

        var localSettings = AppSettings.default
        localSettings.accentTheme = "cyan"
        localSettings.lowDataMode = "on"          // device-local!
        localSettings.hardwareDecoding = false    // device-local!
        localSettings.audioBoostPercent = 150     // device-local!

        var remoteSettings = AppSettings.default
        remoteSettings.accentTheme = "amber"      // shared!
        remoteSettings.parentalPIN = "4321"       // shared!
        remoteSettings.lowDataMode = "off"        // should NOT overwrite local
        remoteSettings.hardwareDecoding = true    // should NOT overwrite local
        remoteSettings.audioBoostPercent = 100    // should NOT overwrite local

        let localBundle = OzSyncBundle(
            accountKey: keyA,
            deviceID: "dev-tv",
            deviceName: "Living Room",
            generatedAt: t1,
            profiles: [.mainDefault, kidsProfile, guestProfile],
            profilesUpdatedAt: t1,
            deletedProfileIDs: [:],
            profileData: [
                UserProfile.defaultID: ProfileSyncSnapshot(
                    taste: tvTaste,
                    watchHistory: [WatchHistoryEntry(section: .movies, item: favItem, episode: nil, seasonNumber: nil, positionSeconds: 1200, durationSeconds: 6000, watchedAt: t1)],
                    favourites: SyncedCollectionEnvelope(updatedAt: t0, value: []),
                    customChannelLists: SyncedCollectionEnvelope(updatedAt: t2, value: [listA])
                ),
                kidsProfile.id: ProfileSyncSnapshot()
            ],
            sharedSettings: SyncedSharedSettings.from(localSettings, updatedAt: t0),
            epgConfig: SyncedEPGConfig(updatedAt: t0, manualOverrides: ["10": "old.epg"], channelOffsets: [:], selectedPackIDs: [])
        )

        let remoteBundle = OzSyncBundle(
            accountKey: keyA,
            deviceID: "dev-iphone",
            deviceName: "Sakr iPhone",
            generatedAt: t2,
            profiles: [.mainDefault, kidsProfile],
            profilesUpdatedAt: t2,
            deletedProfileIDs: ["guest": t2],
            profileData: [
                UserProfile.defaultID: ProfileSyncSnapshot(
                    taste: phoneTaste,
                    watchHistory: [WatchHistoryEntry(section: .movies, item: favItem, episode: nil, seasonNumber: nil, positionSeconds: 3000, durationSeconds: 6000, watchedAt: t2)],
                    favourites: SyncedCollectionEnvelope(updatedAt: t2, value: [FavouriteEntry(section: .movies, item: favItem, addedAt: t2)]),
                    customChannelLists: SyncedCollectionEnvelope(updatedAt: t0, value: [])
                ),
                kidsProfile.id: ProfileSyncSnapshot()
            ],
            sharedSettings: SyncedSharedSettings.from(remoteSettings, updatedAt: t2),
            epgConfig: SyncedEPGConfig(updatedAt: t2, manualOverrides: ["10": "bein1.qa"], channelOffsets: ["10": 60], selectedPackIDs: ["mena"])
        )

        let outcome = OzSyncMerger.merge(local: localBundle, remote: remoteBundle)
        precondition(outcome.didChangeLocal, "Expected merge to report local changes")
        precondition(outcome.merged.profiles.map(\.id) == [UserProfile.defaultID, kidsProfile.id],
                     "Deleted Guest profile tombstone must remove Guest and never resurrect it")
        let mainSnap = outcome.merged.profileData[UserProfile.defaultID]!
        precondition(mainSnap.watchHistory.first?.positionSeconds == 3000, "Newer playback position must win")
        precondition(mainSnap.favourites.value.count == 1 && mainSnap.customChannelLists.value.map(\.id) == ["l-match"],
                     "Favourites from iPhone and Custom Lists from TV must both survive independently")
        precondition(outcome.merged.epgConfig.manualOverrides["10"] == "bein1.qa" && outcome.merged.epgConfig.channelOffsets["10"] == 60,
                     "Newer EPG overrides and offsets must merge cleanly")

        let appliedSettings = outcome.merged.sharedSettings.applying(to: localSettings)
        precondition(appliedSettings.accentTheme == "amber" && appliedSettings.parentalPIN == "4321",
                     "Newer shared settings must apply")
        precondition(appliedSettings.lowDataMode == "on" && appliedSettings.hardwareDecoding == false && appliedSettings.audioBoostPercent == 150,
                     "Device-local playback/hardware settings must never be overwritten by another device")

        // 3. Cross-account safety guard
        var foreignBundle = remoteBundle
        foreignBundle.accountKey = keyB
        let rejected = OzSyncMerger.merge(local: localBundle, remote: foreignBundle)
        precondition(!rejected.didChangeLocal && rejected.merged == localBundle,
                     "Must reject sync merge across different provider accounts")

        // 4. Framed zlib wire codec + NearbySyncEnvelope round-trip for syncExchange & deviceSetup
        let sealed = OzSyncSeal.seal(outcome.merged, for: credsA)!
        let rawSync = NearbySyncEnvelope.encode(.syncExchange(sealed))!
        let framedSync = OzSyncFrameCodec.encode(rawSync)!
        precondition(OzSyncFrameCodec.hasMagicHeader(framedSync) && OzSyncFrameCodec.expectedTotalLength(fromHeader: framedSync) == framedSync.count)
        if case let .syncExchange(received)? = NearbySyncEnvelope.decode(from: framedSync) {
            precondition(OzSyncSeal.open(received, for: credsA) == outcome.merged, "Framed zlib syncExchange must round-trip identically")
        } else {
            preconditionFailure("Failed to decode framed .syncExchange envelope")
        }

        // Only the same provider sign-in opens it, and nothing readable is left in the message
        var wrongPassword = credsA
        wrongPassword.password += "x"
        precondition(OzSyncSeal.open(sealed, for: wrongPassword) == nil && OzSyncSeal.open(sealed, for: credsB) == nil
                     && OzSyncSeal.open(sealed, for: .empty) == nil && OzSyncSeal.seal(outcome.merged, for: .empty) == nil)
        var tampered = sealed
        tampered[tampered.count / 2] ^= 1
        precondition(OzSyncSeal.open(tampered, for: credsA) == nil, "A changed message must be refused")
        precondition(!String(decoding: rawSync, as: UTF8.self).contains(keyA) && !String(decoding: rawSync, as: UTF8.self).contains("4321"))
        let unsealed = try! JSONSerialization.data(withJSONObject: [
            "kind": "syncExchange", "syncBundle": try! JSONSerialization.jsonObject(with: JSONEncoder().encode(outcome.merged))
        ])
        precondition(NearbySyncEnvelope.decode(from: unsealed) == nil, "Unencrypted requests must no longer be answered")

        let setupPayload = OzDeviceSetupPayload(pairingCode: "4829", credentials: credsA, bundle: outcome.merged)
        let framedSetup = OzSyncFrameCodec.encode(NearbySyncEnvelope.encode(.deviceSetup(setupPayload))!)!
        if case let .deviceSetup(decodedSetup)? = NearbySyncEnvelope.decode(from: framedSetup) {
            precondition(decodedSetup.pairingCode == "4829" && decodedSetup.credentials == credsA.normalized && decodedSetup.bundle == outcome.merged)
        } else {
            preconditionFailure("Failed to decode framed .deviceSetup envelope")
        }

        // 5. showSmartRecommendations defaults off, syncs via SyncedSharedSettings, and decodes backwards-compatibly
        precondition(AppSettings.default.showSmartRecommendations == false,
                     "Smart Recommendations must default to Off for fast activity-only Home")
        var recsOnSettings = AppSettings.default
        recsOnSettings.showSmartRecommendations = true
        let syncedRecsOn = SyncedSharedSettings.from(recsOnSettings, updatedAt: t2)
        precondition(syncedRecsOn.applying(to: AppSettings.default).showSmartRecommendations == true,
                     "showSmartRecommendations must propagate across synced devices")
        let legacyJSON = #"{"updatedAt":0,"appLanguage":"system","accentTheme":"cyan","topShelfStyle":"carousel","topShelfContent":"auto","showContinueWatchingOnHome":true,"showMovieDetailsScreen":true,"defaultSortAlphabetically":false,"preferredAudioLanguage":"system","preferredSubtitleLanguage":"off","rememberTrackLanguages":true,"subtitleSize":"medium","subtitleColor":"white","subtitleBackgroundOpacity":128,"defaultPlaybackSpeed":1.0,"autoPlayNextEpisode":true,"skipStepSeconds":15,"parentalPIN":"","maxMovieRating":"all"}"#
        let decodedLegacy = try! JSONDecoder().decode(SyncedSharedSettings.self, from: Data(legacyJSON.utf8))
        precondition(decodedLegacy.showSmartRecommendations == false,
                     "Legacy SyncedSharedSettings JSON missing showSmartRecommendations must decode cleanly as false")

        // 6. Pre-compiled TitleDeduplicator bracket/pipe canonical key check
        precondition(TitleDeduplicator.canonicalKey(for: "EN | Dune (2021) [4K] (HDR)") == TitleDeduplicator.canonicalKey(for: "Dune (2021) FHD"),
                     "Pre-compiled bracketPipeRegex must normalize quality/language tags identically")

        // 7. Per-episode resume memory, single-item history removal, and cross-device episodePositions merge
        let show = StreamItem(id: "ser-100", name: "Andor", streamID: "ser-100")
        let ep1 = StreamItem(id: "ep-1", name: "Episode 1", streamID: "ep-1", episodeNumber: 1)
        let ep2 = StreamItem(id: "ep-2", name: "Episode 2", streamID: "ep-2", episodeNumber: 2)
        var hist = WatchHistory.recordingStart(in: [], section: .series, item: show, episode: ep1, seasonNumber: "1", now: t0)
        hist = WatchHistory.updatingProgress(in: hist, section: .series, itemID: show.id, episodeID: ep1.id, positionSeconds: 1440, durationSeconds: 3000, now: t1)
        // Jump to Next Episode (Ep 2) — Ep 2 starts at 0, while Ep 1's 1440s is preserved
        hist = WatchHistory.recordingStart(in: hist, section: .series, item: show, episode: ep2, seasonNumber: "1", now: t1.addingTimeInterval(5))
        precondition(hist.first?.positionSeconds == 0 && hist.first?.resumeSeconds(forEpisodeID: ep1.id) == 1440,
                     "Switching to Ep 2 must start Ep 2 at 0 while remembering Ep 1 at 1440s")
        // Jump back to Previous Episode (Ep 1) — restores 1440s!
        hist = WatchHistory.recordingStart(in: hist, section: .series, item: show, episode: ep1, seasonNumber: "1", now: t2)
        precondition(hist.first?.positionSeconds == 1440 && hist.first?.resumeSeconds == 1440,
                     "Switching back to Ep 1 must resume at 1440s")
        // Completing Ep 1 clears its saved resume position so rewatching starts at 0
        hist = WatchHistory.updatingProgress(in: hist, section: .series, itemID: show.id, episodeID: ep1.id, positionSeconds: 2900, durationSeconds: 3000, nextEpisode: ep2, nextSeasonNumber: "1", now: t2.addingTimeInterval(10))
        precondition(hist.first?.resumeSeconds(forEpisodeID: ep1.id) == 0,
                     "Completed episode must clear its saved resume timestamp")
        // Single-item WatchHistory removal leaves other entries intact
        let movieEntry = WatchHistory.recordingStart(in: hist, section: .movies, item: favItem, now: t2.addingTimeInterval(20))
        let afterSingleDelete = WatchHistory.removing(in: movieEntry, id: "Series-ser-100")
        precondition(afterSingleDelete.count == 1 && afterSingleDelete.first?.item.id == favItem.id,
                     "Removing one Watch History entry must preserve remaining entries")
        // Cross-device merge unions episodePositions across devices
        var tvEpHist = WatchHistory.recordingStart(in: [], section: .series, item: show, episode: ep1, seasonNumber: "1", now: t1)
        tvEpHist = WatchHistory.updatingProgress(in: tvEpHist, section: .series, itemID: show.id, episodeID: ep1.id, positionSeconds: 900, durationSeconds: 3000, now: t1)
        var phoneEpHist = WatchHistory.recordingStart(in: [], section: .series, item: show, episode: ep2, seasonNumber: "1", now: t2)
        phoneEpHist = WatchHistory.updatingProgress(in: phoneEpHist, section: .series, itemID: show.id, episodeID: ep2.id, positionSeconds: 600, durationSeconds: 3000, now: t2)
        let mergedEp = UserLibrarySyncMerger.mergeHistory(
            local: tvEpHist,
            localClearedAt: nil,
            remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: nil, entries: phoneEpHist)
        )
        precondition(mergedEp.entries.first?.resumeSeconds(forEpisodeID: ep1.id) == 900
                     && mergedEp.entries.first?.resumeSeconds(forEpisodeID: ep2.id) == 600,
                     "Merged watch history must retain per-episode positions from both devices")

        // 8. Manually marked "Already Watched" appends to the END of watch history AND beats stale unfinished sync entries
        let manualMovie = StreamItem(id: "manual-1", name: "Heart of the Beast", streamID: "manual-1")
        let staleUnfinished = WatchHistoryEntry(section: .movies, item: manualMovie, episode: nil, seasonNumber: nil, positionSeconds: 600, durationSeconds: 6000, watchedAt: t2)
        let afterManual = WatchHistory.appendingAlreadyWatched(in: [staleUnfinished] + movieEntry, section: .movies, item: manualMovie, clearedAt: t0, now: t2.addingTimeInterval(60))
        precondition(afterManual.first?.item.id == favItem.id && afterManual.last?.item.id == manualMovie.id,
                     "Already Watched item must be appended at the end, keeping real watch history on top")
        let syncedAfterManual = UserLibrarySyncMerger.mergeHistory(
            local: afterManual,
            localClearedAt: t0,
            remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: t0, entries: [staleUnfinished])
        )
        precondition(syncedAfterManual.entries.first?.item.id == favItem.id && syncedAfterManual.entries.last?.item.id == manualMovie.id,
                     "Already Watched item must stay at the end after cross-device history sync merge")
        precondition(!WatchHistory.continueWatching(from: syncedAfterManual.entries).contains(where: { $0.item.id == manualMovie.id }),
                     "Stale remote Continue Watching entry must NOT resurrect an Already Watched title into Up Next")

        // Active unfinished series episode in merged history must heal a stale remote `watchedItemIDs` entry during sync
        let activeSeriesEp = StreamItem(id: "ep-10", name: "Episode 10", streamID: "ep-10")
        let unfinishedSeries = WatchHistoryEntry(
            section: .series,
            item: show,
            episode: activeSeriesEp,
            seasonNumber: "1",
            positionSeconds: 900,
            durationSeconds: 2700,
            watchedAt: t2
        )
        var staleWatchedTaste = TasteProfile.default
        staleWatchedTaste.watchedItemIDs = [unfinishedSeries.id]
        staleWatchedTaste.updatedAt = t1
        let localSnap = ProfileSyncSnapshot(taste: .default, watchHistory: [unfinishedSeries])
        let remoteSnap = ProfileSyncSnapshot(taste: staleWatchedTaste, watchHistory: [])
        let healedMerge = OzSyncMerger.merge(
            local: OzSyncBundle(accountKey: "acc", deviceID: "iphone-1", deviceName: "iPhone", generatedAt: t2, profiles: [.mainDefault], profilesUpdatedAt: t2, deletedProfileIDs: [:], profileData: [UserProfile.defaultID: localSnap], sharedSettings: SyncedSharedSettings.from(.default, updatedAt: t0), epgConfig: SyncedEPGConfig(updatedAt: t0)),
            remote: OzSyncBundle(accountKey: "acc", deviceID: "atv-1", deviceName: "Apple TV", generatedAt: t1, profiles: [.mainDefault], profilesUpdatedAt: t1, deletedProfileIDs: [:], profileData: [UserProfile.defaultID: remoteSnap], sharedSettings: SyncedSharedSettings.from(.default, updatedAt: t0), epgConfig: SyncedEPGConfig(updatedAt: t0))
        )
        let healedTaste = healedMerge.merged.profileData[UserProfile.defaultID]?.taste
        precondition(healedTaste?.watchedItemIDs.contains(unfinishedSeries.id) == false,
                     "Sync merge must heal stale watchedItemIDs for a series with an active unfinished episode")

        let alert = NewEpisodeAlert(seriesID: show.id, seriesName: show.name, knownEpisodeCount: 1, latestEpisodeCount: 2, detectedAt: t2)
        let movieWithSameID = WatchHistoryEntry(section: .movies, item: show, episode: nil, seasonNumber: nil, positionSeconds: 200, durationSeconds: 3000, watchedAt: t2)
        let staleUpNext = HomeUpNext(alerts: [alert], continueEntries: [], watchHistory: [movieWithSameID], findSeries: { _ in nil })
        precondition(staleUpNext.isEmpty, "An alert without a series must not render an empty Up Next shelf or use a movie's matching ID.")
        let resumeShow = WatchHistoryEntry(section: .series, item: show, episode: ep1, seasonNumber: "1", positionSeconds: 600, durationSeconds: 3000, watchedAt: t2)
        let catalogUpNext = HomeUpNext(
            alerts: [alert],
            continueEntries: [resumeShow, movieWithSameID],
            watchHistory: [],
            findSeries: { $0 == show.id ? show : nil }
        )
        precondition(catalogUpNext.current == resumeShow && catalogUpNext.newEpisodes.isEmpty && catalogUpNext.continueEntries == [movieWithSameID],
                     "The series being watched keeps its first spot and resume card when it gains an episode.")
        let olderShowUpNext = HomeUpNext(
            alerts: [alert],
            continueEntries: [movieWithSameID, resumeShow],
            watchHistory: [],
            findSeries: { $0 == show.id ? show : nil }
        )
        precondition(olderShowUpNext.current == movieWithSameID && olderShowUpNext.newEpisodes.first?.series == show && olderShowUpNext.continueEntries.isEmpty,
                     "A renderable series alert replaces only that series' resume card.")
        var queuedShow = resumeShow
        queuedShow.positionSeconds = 0
        queuedShow.isQueuedNextEpisode = true
        var queuedAlert = alert
        queuedAlert.episodeID = ep1.id
        let queuedUpNext = HomeUpNext(alerts: [queuedAlert], continueEntries: [queuedShow, movieWithSameID], watchHistory: [], findSeries: { _ in show })
        precondition(queuedUpNext.current == movieWithSameID && queuedUpNext.newEpisodes.count == 1 && queuedUpNext.continueEntries.isEmpty,
                     "A new episode of a finished series never takes the current title's spot.")
        let cachedUpNext = HomeUpNext(
            alerts: [alert], continueEntries: [], watchHistory: [movieWithSameID, resumeShow], findSeries: { _ in nil }
        )
        precondition(cachedUpNext.newEpisodes.first?.series == show && cachedUpNext.continueEntries.isEmpty,
                     "Series history can still render a valid alert while the catalog is loading.")

        testNewEpisodesOfFinishedSeries()

        // 9. HandoffPlaybackPayload preserves optional parent seriesItem and decodes legacy payloads cleanly
        let handoffWithSeries = HandoffPlaybackPayload(
            item: ep1,
            section: .series,
            playbackURLString: "https://iptv.example.com/series/ep1.mp4",
            positionSeconds: 720,
            senderName: "Sakr iPhone",
            seriesTitle: show.name,
            seasonNumber: 1,
            episodeNumber: 1,
            sentAt: t2,
            seriesItem: show
        )
        let encodedHandoff = try! JSONEncoder().encode(handoffWithSeries)
        let decodedHandoff = try! JSONDecoder().decode(HandoffPlaybackPayload.self, from: encodedHandoff)
        precondition(decodedHandoff.seriesItem?.id == show.id && decodedHandoff.positionSeconds == 720,
                     "HandoffPlaybackPayload must round-trip parent seriesItem and timestamp")

        // 10. Top Shelf openSection quick deep-link & recentLiveChannels curation in Activity-Only mode
        let quickLiveURL = TopShelfPlayPayload.makeQuickURL(action: .openSection, section: .live)!
        let decodedQuickLive = TopShelfPlayPayload.decode(from: quickLiveURL)
        precondition(decodedQuickLive?.action == .openSection && decodedQuickLive?.section == .live,
                     "Quick Jump openSection URL must round-trip target LibrarySection")
        let recentCh = StreamItem(id: "live-recent-1", name: "beIN Sports 1 HD", streamID: "live-recent-1")
        let liveCurated = TopShelfCurator.curate(
            lastPlayed: nil,
            continueWatching: [],
            favourites: [],
            watchLater: [],
            recentLiveChannels: [recentCh],
            libraryItems: [:],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in nil },
            topShelfContent: "personal"
        )
        precondition(liveCurated.entries.count == 1
                     && liveCurated.entries[0].group == "live"
                     && liveCurated.entries[0].isLive == true
                     && liveCurated.entries[0].id == "Live-live-recent-1",
                     "Activity-only Top Shelf must surface Recently Played Live channels in the Live Now group")

        // 11. 1-second accidental movie opens stay out of Up Next; completed VOD lastPlayed stays out of Top Shelf Up Next
        let ghostMovie = StreamItem(id: "ghost-1", name: "Accidental Tap (2025)", streamID: "ghost-1")
        var ghostHist = WatchHistory.recordingStart(in: [], section: .movies, item: ghostMovie, now: t2)
        ghostHist = WatchHistory.updatingProgress(in: ghostHist, section: .movies, itemID: ghostMovie.id, positionSeconds: 4, durationSeconds: 5400, now: t2.addingTimeInterval(4))
        precondition(WatchHistory.continueWatching(from: ghostHist).isEmpty,
                     "Movie watched for < 10 seconds must not pollute Up Next")
        let ghostLast = TopShelfEntry(
            id: "Movies-ghost-1",
            title: "Accidental Tap",
            contextTitle: "CONTINUE WATCHING · WATCHED",
            summary: nil,
            artworkURL: nil,
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://open")!,
            displayURL: nil,
            isLive: false
        )
        let topShelfNoGhost = TopShelfCurator.curate(
            lastPlayed: ghostLast,
            continueWatching: [],
            favourites: [],
            watchLater: [],
            libraryItems: [:],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in nil },
            topShelfContent: "personal"
        )
        precondition(topShelfNoGhost.entries.isEmpty,
                     "Completed or non-active VOD lastPlayed must never sneak into Top Shelf Up Next")

        // 12. Live TV channel brand icon matcher for Top Shelf Live Now cards
        let beinMatch = TopShelfArtworkResolver.matchChannelBrandQuery(for: "AR | beIN SPORTS 1 HD")
        precondition(beinMatch?.term == "beIN SPORTS" && beinMatch?.cacheKey == "bein-sports",
                     "beIN channel variants must resolve to official beIN SPORTS brand query")
        let mbcMatch = TopShelfArtworkResolver.matchChannelBrandQuery(for: "AR: MBC 2 FHD")
        precondition(mbcMatch?.term == "MBC Shahid",
                     "MBC channel variants must resolve to MBC Shahid brand query")
        let skyMatch = TopShelfArtworkResolver.matchChannelBrandQuery(for: "UK | Sky Sports Main Event 4K")
        precondition(skyMatch?.term == "Sky Sports" && skyMatch?.country == "gb",
                     "Sky Sports must query the UK store for official Sky Sports icon")

        // 13. Top Shelf My List stays complete even when a title is also in Up Next, and stale VOD lastPlayed never hijacks Up Next slot #1
        let activeMovie = StreamItem(id: "m-active", name: "Dune Part Two", streamID: "m-active")
        let savedMovie = StreamItem(id: "m-saved", name: "Arrival", streamID: "m-saved")
        let olderMovie = StreamItem(id: "m-older", name: "Interstellar", streamID: "m-older")
        let staleVODLast = TopShelfEntry(
            id: "\(LibrarySection.movies.id)-m-older",
            title: "Interstellar",
            contextTitle: "CONTINUE WATCHING",
            summary: nil,
            artworkURL: nil,
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://open")!,
            displayURL: nil,
            isLive: false
        )
        let cwRecentFirst = [
            WatchHistoryEntry(section: .movies, item: activeMovie, episode: nil, seasonNumber: nil, positionSeconds: 600, durationSeconds: 3600, watchedAt: Date()),
            WatchHistoryEntry(section: .movies, item: olderMovie, episode: nil, seasonNumber: nil, positionSeconds: 300, durationSeconds: 3600, watchedAt: Date().addingTimeInterval(-3600))
        ]
        let favList = [
            FavouriteEntry(section: .movies, item: activeMovie, addedAt: Date()),
            FavouriteEntry(section: .movies, item: savedMovie, addedAt: Date().addingTimeInterval(-60))
        ]
        let consistentTopShelf = TopShelfCurator.curate(
            lastPlayed: staleVODLast,
            continueWatching: cwRecentFirst,
            favourites: favList,
            watchLater: [],
            libraryItems: [:],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in nil },
            topShelfContent: "personal"
        )
        let upNextEntries = consistentTopShelf.entries.filter { $0.group == "continue" }
        let myListEntries = consistentTopShelf.entries.filter { $0.group == "favourites" }
        precondition(upNextEntries.first?.id == "\(LibrarySection.movies.id)-m-active",
                     "Synced continueWatching[0] must stay slot #1 in Top Shelf Up Next (never hijacked by stale local VOD lastPlayed)")
        precondition(myListEntries.map(\.id) == ["\(LibrarySection.movies.id)-m-active", "\(LibrarySection.movies.id)-m-saved"],
                     "Top Shelf My List must keep all saved VOD titles even when one is also in Up Next")
        let carried = SharedTopShelfStore.carryForwardVerifiedArtwork(
            into: consistentTopShelf.entries,
            from: TopShelfSnapshot(items: consistentTopShelf.entries, updatedAt: Date())
        )
        precondition(carried.count == consistentTopShelf.entries.count,
                     "carryForwardVerifiedArtwork must safely handle items appearing in both Up Next and My List")

        // 14. Cross-device sync of recent Live TV channels, single-item Watch History tombstones, New Episode alerts & Top Shelf settings
        let syncBase = Date(timeIntervalSince1970: 1_730_000_000)
        var tvARecall = LastChannelRecall()
        tvARecall.recordTune(to: "ch-bein", at: syncBase)
        tvARecall.recordTune(to: "ch-mbc", at: syncBase.addingTimeInterval(60))
        var tvBRecall = LastChannelRecall()
        tvBRecall.recordTune(to: "ch-espn", at: syncBase.addingTimeInterval(120))
        tvBRecall.removeRecent("ch-bein", at: syncBase.addingTimeInterval(180))
        let mergedLive = LastChannelRecall.merge(
            local: tvARecall,
            localUpdatedAt: syncBase.addingTimeInterval(60),
            remote: tvBRecall,
            remoteUpdatedAt: syncBase.addingTimeInterval(180),
            clearedAt: nil
        )
        precondition(mergedLive.value.recentChannelIDs == ["ch-espn", "ch-mbc"],
                     "Merged Live Now must order by recency across devices and honor per-channel removals")

        let clearedLive = LastChannelRecall.merge(
            local: mergedLive.value,
            localUpdatedAt: syncBase.addingTimeInterval(180),
            remote: LastChannelRecall(),
            remoteUpdatedAt: syncBase.addingTimeInterval(240),
            clearedAt: syncBase.addingTimeInterval(240)
        )
        precondition(clearedLive.value.recentChannelIDs.isEmpty,
                     "Clear History must also clear older recent Live TV channels across devices")

        // Single-item Watch History deletion tombstone blocks stale remote entry, while newer rewatch restores it
        let histItemA = WatchHistoryEntry(section: .movies, item: activeMovie, episode: nil, seasonNumber: nil, positionSeconds: 400, durationSeconds: 3600, watchedAt: syncBase)
        let histItemB = WatchHistoryEntry(section: .movies, item: savedMovie, episode: nil, seasonNumber: nil, positionSeconds: 500, durationSeconds: 3600, watchedAt: syncBase)
        let syncedAfterTombstone = UserLibrarySyncMerger.mergeHistory(
            local: [histItemB],
            localClearedAt: nil,
            localDeletedAt: [histItemA.id: syncBase.addingTimeInterval(90)],
            remote: SyncedHistoryPayload(updatedAt: syncBase, clearedAt: nil, entries: [histItemA, histItemB])
        )
        precondition(syncedAfterTombstone.entries.map(\.id) == [histItemB.id],
                     "Single-item Watch History removal tombstone must stop stale peer entries from resurrecting")
        let rewatchedA = WatchHistoryEntry(section: .movies, item: activeMovie, episode: nil, seasonNumber: nil, positionSeconds: 120, durationSeconds: 3600, watchedAt: syncBase.addingTimeInterval(300))
        let afterRewatch = UserLibrarySyncMerger.mergeHistory(
            local: [histItemB],
            localClearedAt: nil,
            localDeletedAt: syncedAfterTombstone.deletedEntryDates,
            remote: SyncedHistoryPayload(updatedAt: syncBase.addingTimeInterval(300), clearedAt: nil, entries: [rewatchedA])
        )
        precondition(afterRewatch.entries.contains(where: { $0.id == histItemA.id }),
                     "Intentional rewatch newer than deletion tombstone must restore title to Watch History")

        // Synced recentLiveChannels takes priority over stale device-local Live lastPlayed in Top Shelf
        let staleLiveLast = TopShelfEntry(
            id: "\(LibrarySection.live.id)-ch-old",
            title: "Old Channel",
            contextTitle: "LIVE NOW",
            summary: nil,
            artworkURL: nil,
            backdropURL: nil,
            previewVideoURL: nil,
            playURL: URL(string: "ozotv://open")!,
            displayURL: nil,
            isLive: true
        )
        let syncedLiveTopShelf = TopShelfCurator.curate(
            lastPlayed: staleLiveLast,
            continueWatching: [],
            favourites: [],
            watchLater: [],
            recentLiveChannels: [StreamItem(id: "ch-new", name: "beIN Sports 1", streamID: "ch-new")],
            libraryItems: [:],
            categories: [:],
            hiddenCategoryKeys: [],
            playbackURLProvider: { _, _ in nil },
            topShelfContent: "personal"
        )
        let topShelfLiveIDs = syncedLiveTopShelf.entries.filter { $0.group == "live" }.map(\.id)
        precondition(topShelfLiveIDs == ["\(LibrarySection.live.id)-ch-new"],
                     "Synced recentLiveChannels must drive Top Shelf Live Now instead of stale device-local lastPlayed")

        // Backwards-compatible decoding of legacy ProfileSyncSnapshot & SyncedSharedSettings missing new sync fields
        let legacySnapshotJSON = #"{"watchHistory":[]}"#
        let decodedLegacySnap = try! JSONDecoder().decode(ProfileSyncSnapshot.self, from: Data(legacySnapshotJSON.utf8))
        precondition(decodedLegacySnap.deletedHistoryIDs.isEmpty
                     && decodedLegacySnap.recentLive.value.recentChannelIDs.isEmpty
                     && decodedLegacySnap.newEpisodeAlerts.value.isEmpty,
                     "Legacy ProfileSyncSnapshot JSON must decode cleanly with empty defaults for new sync fields")
    }

    private static func testNewEpisodesOfFinishedSeries() {
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        let t1 = t0.addingTimeInterval(3_600)
        let t2 = t0.addingTimeInterval(7_200)
        let show = StreamItem(id: "fin", name: "Finished Show", streamID: "fin")
        let showID = "\(LibrarySection.series.id)-fin"
        let e1 = StreamItem(id: "f-e1", name: "E1", episodeNumber: 1)
        let e2 = StreamItem(id: "f-e2", name: "E2", episodeNumber: 2)
        let e3 = StreamItem(id: "f-e3", name: "E3", episodeNumber: 3)
        let s2e1 = StreamItem(id: "f-s2e1", name: "S2E1", episodeNumber: 1)
        let grown = SeriesDetails(info: nil, episodes: ["1": [e1, e2, e3], "2": [s2e1]])
        let all = grown.allEpisodes
        let watching = WatchHistoryEntry(section: .movies, item: StreamItem(id: "mov", name: "Movie"), episode: nil, seasonNumber: nil, positionSeconds: 900, durationSeconds: 6_000, watchedAt: t2)

        // Older app versions recorded only some episodes, so the new one must be found after the last one watched, not at E1.
        let finished = WatchHistoryEntry(section: .series, item: show, episode: e3, seasonNumber: "1", positionSeconds: 2_600, durationSeconds: 2_700, watchedAt: t0, completedEpisodeIDs: ["f-e3"])
        precondition(NewEpisodeRadarStore.review(entry: finished, isMarkedWatched: true, allEpisodes: all, knownCount: nil) == .finishedSeriesHasNew([s2e1]))
        precondition(NewEpisodeRadarStore.review(entry: finished, isMarkedWatched: true, allEpisodes: [e1, e2, e3], knownCount: 3) == .upToDate)

        let queued = WatchHistory.queueingNewEpisodes(in: [watching, finished], series: show, newEpisodes: [s2e1], allEpisodes: all, seasonForEpisode: { grown.seasonNumber(containing: $0.id) }, now: t2.addingTimeInterval(60))
        let upNext = WatchHistory.continueWatching(from: queued)
        precondition(upNext.map(\.id) == [watching.id, showID], "A new episode returns to Up Next behind the title being watched")
        precondition(upNext[1].episode?.id == "f-s2e1" && upNext[1].seasonNumber == "2" && !upNext[1].isEpisodeWatched("f-s2e1"))
        precondition(["f-e1", "f-e2", "f-e3"].allSatisfy(upNext[1].isEpisodeWatched), "Older episodes stay watched even if history never recorded them")

        // A device still holding the finished copy, and its watched flag, must not undo it.
        var staleTaste = TasteProfile.default
        staleTaste.watchedItemIDs = [showID]
        let merged = OzSyncMerger.mergeProfileSnapshot(
            local: ProfileSyncSnapshot(taste: .default, watchHistory: queued),
            remote: ProfileSyncSnapshot(taste: staleTaste, watchHistory: [finished])
        )
        precondition(WatchHistory.continueWatching(from: merged.watchHistory).map(\.id) == [watching.id, showID])
        precondition(!merged.taste.watchedItemIDs.contains(showID))

        // "Already Watched" covers exactly the episodes that existed then, wherever a later one is added.
        var marked = WatchHistory.appendingAlreadyWatched(in: [], section: .series, item: show, now: t1)
        precondition(NewEpisodeRadarStore.review(entry: marked[0], isMarkedWatched: true, allEpisodes: all, knownCount: 1) == .needsWatchedSnapshot)
        let unrecorded = marked
        marked[0].markedWatchedEpisodeIDs = ["f-e1", "f-e3", "f-s2e1"]
        precondition(NewEpisodeRadarStore.review(entry: marked[0], isMarkedWatched: true, allEpisodes: all, knownCount: nil) == .finishedSeriesHasNew([e2]))
        let syncedMark = UserLibrarySyncMerger.mergeHistory(local: unrecorded, localClearedAt: nil, remote: SyncedHistoryPayload(updatedAt: t1, clearedAt: nil, entries: marked))
        precondition(syncedMark.entries[0].markedWatchedEpisodeIDs == marked[0].markedWatchedEpisodeIDs)
        let requeuedMark = WatchHistory.queueingNewEpisodes(in: marked, series: show, newEpisodes: [e2], allEpisodes: all, now: t2)[0]
        precondition(["f-e1", "f-e3", "f-s2e1"].allSatisfy(requeuedMark.isEpisodeWatched) && !requeuedMark.isEpisodeWatched("f-e2"))
        precondition(requeuedMark.isContinueWatchingCandidate && requeuedMark.watchedAt > marked[0].watchedAt)

        // Finished series that aged out of history have only a count, which must date from after they were marked watched.
        let markedCheck = SeriesEpisodeCheck(attemptedAt: t2, wasMarkedWatched: true)
        let earlierCheck = SeriesEpisodeCheck(attemptedAt: t0, wasMarkedWatched: false)
        precondition(NewEpisodeRadarStore.review(entry: nil, isMarkedWatched: true, allEpisodes: all, knownCount: 3, check: markedCheck) == .finishedSeriesHasNew([s2e1]))
        precondition(NewEpisodeRadarStore.review(entry: nil, isMarkedWatched: true, allEpisodes: all, knownCount: 3, check: earlierCheck) == .upToDate)

        // The announcement follows the queued episode, including one added mid-list, and stops once it is started or removed.
        func alert(_ episodeID: String?) -> NewEpisodeAlert {
            NewEpisodeAlert(seriesID: "fin", seriesName: "F", knownEpisodeCount: 3, latestEpisodeCount: 4, detectedAt: t2, episodeID: episodeID)
        }
        precondition(NewEpisodeRadarStore.review(entry: requeuedMark, isMarkedWatched: false, allEpisodes: all, knownCount: 3, alert: alert("f-e2")) == .grew(count: 1, queuedEpisodeID: "f-e2"))
        let queuedEntry = upNext[1]
        var removed = queuedEntry
        removed.hiddenFromContinueWatching = true
        var started = queuedEntry
        started.positionSeconds = 600
        started.durationSeconds = 2_700
        started.isQueuedNextEpisode = false
        for entry in [removed, started] {
            precondition(NewEpisodeRadarStore.review(entry: entry, isMarkedWatched: false, allEpisodes: all, knownCount: 3, alert: alert("f-s2e1")) == .upToDate)
            precondition(alert("f-s2e1").isResolved(by: entry))
        }

        // A device that hasn't counted the episodes yet must not announce ones removed elsewhere, only later additions.
        let removedElsewhere = WatchHistory.hidingFromContinueWatching(in: [queuedEntry], id: showID, episodeCount: 5)[0]
        let s2e2 = StreamItem(id: "f-s2e2", name: "S2E2", episodeNumber: 2)
        let s2e3 = StreamItem(id: "f-s2e3", name: "S2E3", episodeNumber: 3)
        precondition(NewEpisodeRadarStore.review(entry: mergedEntry(queuedEntry, removedElsewhere), isMarkedWatched: false, allEpisodes: all + [s2e2], knownCount: 3) == .upToDate)
        precondition(NewEpisodeRadarStore.review(entry: removedElsewhere, isMarkedWatched: false, allEpisodes: all + [s2e2, s2e3], knownCount: 3) == .grew(count: 1, queuedEpisodeID: nil))

        // Partway through an older episode its resume card shows instead; an abandoned start leaves the announcement up.
        var olderEpisode = queuedEntry
        olderEpisode.episode = e1
        olderEpisode.isQueuedNextEpisode = false
        olderEpisode.positionSeconds = 4
        precondition(alert("f-s2e1").isVisible(with: olderEpisode))
        olderEpisode.positionSeconds = 600
        precondition(!alert("f-s2e1").isVisible(with: olderEpisode) && !alert("f-s2e1").isResolved(by: olderEpisode))

        func mergedEntry(_ local: WatchHistoryEntry, _ remote: WatchHistoryEntry) -> WatchHistoryEntry {
            UserLibrarySyncMerger.mergeHistory(local: [local], localClearedAt: nil, remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: nil, entries: [remote])).entries[0]
        }

        // Two devices finding different series keep both; one already played is not brought back by the other's newer list.
        let other = NewEpisodeAlert(seriesID: "other", seriesName: "O", knownEpisodeCount: 1, latestEpisodeCount: 2, detectedAt: t2)
        func mergedAlerts(_ history: [WatchHistoryEntry]) -> [String] {
            NewEpisodeRadarStore.mergeAlerts(local: [alert("f-s2e1")], localUpdatedAt: t1, remote: SyncedCollectionEnvelope(updatedAt: t2, value: [other]), history: history).value.map(\.seriesID)
        }
        precondition(mergedAlerts([queuedEntry]) == ["other", "fin"] && mergedAlerts([started]) == ["other"])
        let keptPending = NewEpisodeRadarStore.mergeAlerts(local: [alert("f-s2e1")], localUpdatedAt: t1, remote: SyncedCollectionEnvelope(updatedAt: t2, value: [alert(nil)]), history: [queuedEntry])
        precondition(keptPending.value.map(\.episodeID) == ["f-s2e1"], "A general alert must not replace an episode that is still pending")

        // Whatever the user does after finishing beats another device's scan, even one that runs later, in any sync order.
        let scannedLater = WatchHistory.queueingNewEpisodes(in: [watching, finished], series: show, newEpisodes: [s2e1], allEpisodes: all, now: t2.addingTimeInterval(86_400)).first { $0.id == showID }!
        let start = WatchHistory.recordingStart(in: [queuedEntry], section: .series, item: show, episode: s2e1, seasonNumber: "2", now: t1)
        let watched10 = WatchHistory.updatingProgress(in: start, section: .series, itemID: show.id, episodeID: "f-s2e1", positionSeconds: 600, durationSeconds: 2_700, now: t1.addingTimeInterval(600))[0]
        let skippedAhead = WatchHistory.recordingStart(in: [watched10], section: .series, item: show, episode: s2e2, seasonNumber: "2", now: t1.addingTimeInterval(700))[0]
        let finishedNew = WatchHistory.updatingProgress(in: start, section: .series, itemID: show.id, episodeID: "f-s2e1", positionSeconds: 2_600, durationSeconds: 2_700, nextEpisode: s2e2, nextSeasonNumber: "2", now: t1.addingTimeInterval(2_600))
        let removedNext = WatchHistory.hidingFromContinueWatching(in: finishedNew, id: showID)[0]
        let removedPartway = WatchHistory.hidingFromContinueWatching(in: [watched10], id: showID)[0]
        let playedAfterRemoval = WatchHistory.recordingStart(in: [removedElsewhere], section: .series, item: show, episode: s2e1, seasonNumber: "2", now: t1)[0]
        let unmarked = WatchHistory.settingEpisodeWatched(in: [queuedEntry], series: show, episode: s2e1, seasonNumber: "2", watched: false, allEpisodes: all, now: t1)[0]
        func settled(_ copies: [WatchHistoryEntry], _ check: (WatchHistoryEntry) -> Bool) -> Bool {
            let orders = copies.count == 2
                ? [[0, 1], [1, 0]]
                : [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
            return orders.allSatisfy { order in
                let result = order.dropFirst().reduce(copies[order[0]]) { mergedEntry($0, copies[$1]) }
                return check(result) && mergedEntry(result, result) == result
            }
        }
        precondition(settled([scannedLater, removedElsewhere]) { $0.hiddenFromContinueWatching && $0.removedAtEpisodeCount == 5 })
        precondition(settled([scannedLater, watched10, removedPartway]) { $0.hiddenFromContinueWatching && $0.positionSeconds == 600 })
        precondition(settled([scannedLater, removedNext]) { $0.hiddenFromContinueWatching && $0.episode?.id == "f-s2e2" })
        precondition(settled([scannedLater, watched10]) { $0.positionSeconds == 600 && $0.isContinueWatchingCandidate })
        precondition(settled([scannedLater, skippedAhead]) { $0.resumeSeconds(forEpisodeID: "f-s2e1") == 600 })
        precondition(settled([scannedLater, removedElsewhere, playedAfterRemoval]) { !$0.hiddenFromContinueWatching })
        precondition(settled([scannedLater, removedElsewhere, unmarked]) { !$0.hiddenFromContinueWatching })

        // Two series queued by one scan keep one order, locally and after syncing.
        let secondShow = StreamItem(id: "aaa", name: "Second Show")
        let twoQueued = WatchHistory.queueingNewEpisodes(in: queued, series: secondShow, newEpisodes: [s2e1], allEpisodes: all, now: t2.addingTimeInterval(60))
        let twoSynced = UserLibrarySyncMerger.mergeHistory(local: twoQueued, localClearedAt: nil, remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: nil, entries: twoQueued.reversed()))
        precondition(twoQueued.count == 3 && twoSynced.entries == twoQueued)

        // After Clear History there is no entry left, but a late scan still must not outrank what the user did since.
        func scanAfterClear(at date: Date) -> WatchHistoryEntry {
            WatchHistory.queueingNewEpisodes(in: [], series: show, newEpisodes: [s2e1], allEpisodes: all, notBefore: t0, now: date)[0]
        }
        let playedSinceClear = WatchHistory.updatingProgress(
            in: WatchHistory.recordingStart(in: [scanAfterClear(at: t1)], section: .series, item: show, episode: s2e1, seasonNumber: "2", now: t1),
            section: .series, itemID: show.id, episodeID: "f-s2e1", positionSeconds: 600, durationSeconds: 2_700, now: t1.addingTimeInterval(600)
        )[0]
        precondition(scanAfterClear(at: t2).watchedAt > t0 && settled([scanAfterClear(at: t2), playedSinceClear]) { $0.positionSeconds == 600 })

        // A series that aged out of history is queued near the front, so it isn't trimmed again before the user sees it.
        let full = (0..<40).map { WatchHistoryEntry(section: .movies, item: StreamItem(id: "m\($0)", name: "M\($0)"), episode: nil, seasonNumber: nil, positionSeconds: 900, durationSeconds: 6_000, watchedAt: t2.addingTimeInterval(-60 * Double($0))) }
        let refilled = WatchHistory.queueingNewEpisodes(in: full, series: show, newEpisodes: [s2e1], allEpisodes: all, now: t2.addingTimeInterval(60))
        precondition(refilled[1].id == showID && refilled[1].watchedAt < full[39].watchedAt)
        let refilledSync = UserLibrarySyncMerger.mergeHistory(local: refilled, localClearedAt: nil, remote: SyncedHistoryPayload(updatedAt: t2, clearedAt: nil, entries: full))
        precondition(refilledSync.entries[1].id == showID)

        // Replaying an old episode while a later one is queued: an early sync must not switch episodes and lose the position.
        let replay = WatchHistory.recordingStart(in: [queuedEntry], section: .series, item: show, episode: e2, seasonNumber: "1", now: t2.addingTimeInterval(300))
        let syncedReplay = mergedEntry(replay[0], queuedEntry)
        precondition(syncedReplay.episode?.id == "f-e2" && !syncedReplay.isCompleted && mergedEntry(syncedReplay, syncedReplay) == syncedReplay)
        let progressed = WatchHistory.updatingProgress(in: [syncedReplay], section: .series, itemID: show.id, episodeID: "f-e2", positionSeconds: 700, durationSeconds: 2_700, now: t2.addingTimeInterval(1_000))
        precondition(WatchHistory.continueWatching(from: progressed).first?.positionSeconds == 700)

        var counts = ["fin": 3]
        var alerts: [NewEpisodeAlert] = []
        precondition(NewEpisodeRadarStore.evaluate(seriesID: "fin", seriesName: "F", fetchedEpisodeCount: 4, queuedEpisodeID: "f-s2e1", knownCounts: &counts, alerts: &alerts) != nil)
        precondition(NewEpisodeRadarStore.evaluate(seriesID: "fin", seriesName: "F", fetchedEpisodeCount: 4, queuedEpisodeID: "f-s2e1", knownCounts: &counts, alerts: &alerts) == nil && alerts.count == 1,
                     "Rescanning must not re-announce, and re-sync, the same episodes")

        // Repeated scans must reach every series, not just the most recent ones.
        let ids = (1...20).map { "s\($0)" }
        var checks: [String: SeriesEpisodeCheck] = [:]
        for round in 0..<5 {
            let batch = NewEpisodeRadarStore.scanBatch(candidateIDs: ids, checks: checks)
            precondition(batch.count == 6 && batch.contains("s1") && batch.contains("s2"))
            for id in batch { checks[id] = SeriesEpisodeCheck(attemptedAt: t0.addingTimeInterval(Double(round))) }
        }
        precondition(Set(checks.keys) == Set(ids))
        // Even if the provider allows only one request per scan, every series is eventually reached.
        var limited: [String: SeriesEpisodeCheck] = [:]
        for round in 0..<60 {
            let next = NewEpisodeRadarStore.scanBatch(candidateIDs: ids, checks: limited)[0]
            limited[next] = SeriesEpisodeCheck(attemptedAt: t0.addingTimeInterval(Double(round)))
        }
        precondition(Set(limited.keys) == Set(ids))
    }
}
