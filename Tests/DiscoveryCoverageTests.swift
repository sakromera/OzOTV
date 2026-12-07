import Foundation

enum DiscoveryCoverageTests {
    static func run() {
        testHiddenCategoriesAcrossDiscovery()
        testStorefronts()
        testConcierge()
        testLiveDesk()
        testInSightAndSearch()
        testPlaybackEstimates()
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
        let pills = OzStorefrontEngine.filterPills(
            for: .movies, categories: categories[.movies] ?? [], items: items[.movies] ?? [],
            hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(!pills.contains(where: { $0.kind == .studioCategory(categoryID: "private") }),
                     "Do not advertise a hidden provider folder as a studio")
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
        let pills = OzStorefrontEngine.filterPills(
            for: .movies, categories: categories, items: films, hiddenCategoryKeys: [], kidsMode: false
        )
        let quality = pills.first { $0.kind == .quality4K }!
        let qualityItems = OzStorefrontEngine.itemsMatchingPill(
            quality, section: .movies, items: films, categories: categories, hiddenCategoryKeys: [],
            kidsMode: false, tasteProfile: .default
        )
        precondition(qualityItems.contains(belowFloor) && !qualityItems.contains(hd) && !qualityItems.contains(dolby),
                     "The 4K filter must not treat HD or Dolby Vision alone as evidence of resolution")

        var taste = TasteProfile.default
        taste.excludedCategoryKeys = ["Movies-family"]
        let studio = pills.first { $0.kind == .studioCategory(categoryID: "family") }!
        precondition(OzStorefrontEngine.itemsMatchingPill(
            studio, section: .movies, items: films, categories: categories, hiddenCategoryKeys: [],
            kidsMode: false, tasteProfile: taste
        ).isEmpty, "A studio shortcut must not bypass the profile's muted categories")
        let dramaStudio = pills.first { $0.kind == .studioCategory(categoryID: "drama") }!
        precondition(OzStorefrontEngine.itemsMatchingPill(
            dramaStudio, section: .movies, items: films, categories: categories, hiddenCategoryKeys: [],
            kidsMode: true, tasteProfile: .default
        ).isEmpty, "A studio shortcut must not bypass the Kids profile's filter")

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
            liveCategories: categories, favourites: saved, customLists: [list], hiddenCategoryKeys: hidden, kidsMode: false
        )
        precondition(pills.map(\.kind) == [.recentlyPlayed, .favourites, .categories, .customList(id: list.id)],
                     "Keep only Recently Played, Favourites, Categories, and user Custom Lists — no duplicate All Channels tab")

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

        // Top autoplay stageChannel must stay pinned across Categories / empty Favourites without playing hidden channels
        precondition(LiveBroadcastDeskEngine.stageChannel(
            preferredID: favourite.id, allLive: channels, liveCategories: categories,
            favourites: [], lastChannelID: "42", hiddenCategoryKeys: hidden, kidsMode: false
        ) == favourite, "Keep currently selected channel playing when switching to Categories or empty Favourites")
        precondition(LiveBroadcastDeskEngine.stageChannel(
            preferredID: hiddenChannel.id, allLive: channels, liveCategories: categories,
            favourites: saved, lastChannelID: "42", hiddenCategoryKeys: hidden, kidsMode: false
        ) == last, "Fall back to lastChannelID when preferred channel is hidden")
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
}
