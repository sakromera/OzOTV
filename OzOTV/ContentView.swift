import SwiftUI
import VLCKit
import UIKit
import Observation
import Network
import CoreImage.CIFilterBuiltins
import Darwin
#if os(tvOS)
import TVServices
#endif

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pendingDeepLink: TopShelfPlayPayload?
    @State private var credentials = ProviderCredentialsStore.load()
    @State private var syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
    @State private var appSettings = AppSettingsStore.load()
    @State private var networkMonitor = NetworkConstrainedMonitor()
    @State private var lanSync = NearbyProviderSync()
    @State private var store = IPTVStore()
    @State private var userStore = UserLibraryStore()
    @State private var downloadManager = DownloadManager()
    @State private var selectedSection: LibrarySection?
    @State private var selectedCategoryID: String?
    @State private var browseRawFoldersInSection = false
    @State private var multiViewSeedChannels: [StreamItem] = []
    @State private var isConciergePlayback = false
    @State private var activeConciergeVibe: ConciergeVibe = .surprise
    @State private var conciergeReason = ""
    @State private var showingNoConciergeMatch = false
    @State private var selectedInSightPerson: InSightPerson?
    @State private var showingFavourites = false
    @State private var showingDownloads = false
    @State private var showingMyStuff = false
    @State private var selectedSmartHub: SmartHubMatch?
    @State private var deferredCatalogDeepLink: TopShelfPlayPayload?
    @State private var focusedStageItem: FocusedStageItem?
    @State private var stageFocusDebounceTask: Task<Void, Never>?
    @State private var ambientStageColor = Color(red: 0.06, green: 0.14, blue: 0.24)
    @State private var showingAppSettings = false
    @State private var showingSettings = false
    @State private var showingTasteOnboarding = false
    @State private var showingSearchOverlay = false
    @State private var showingTVGuide = false
    @State private var showingMultiView = false
    @State private var showingCustomLists = false
    @State private var showingProfiles = false
    @State private var didShowProfilePickerOnLaunch = false
    @State private var postWatchPrompt: (section: LibrarySection, item: StreamItem)?
    @State private var postWatchDismissTask: Task<Void, Never>?
    @State private var companionQueueNotice: String?
    @State private var companionQueueNoticeTask: Task<Void, Never>?
    @State private var pinPromptMode: PINPromptMode?
    @State private var didApplyStartupScreen = false
    @State private var selectedItem: StreamItem?
    @State private var selectedPlaybackSection: LibrarySection = .live
    @State private var activePlaybackSeries: StreamItem?
    @State private var activeSeriesDetails: SeriesDetails?
    @State private var activeSeasonNumber: String?
    @State private var playbackStartOverrideSeconds: Double?
    @State private var playerControlsVisible = true
    @State private var playerChannelDrawerVisible = false
    @State private var playerInfoVisible = false
    @State private var playerSkipCardVisible = false
    @State private var playerSkipCardDismissToken = 0
    @State private var playbackQueue: [StreamItem] = []
    @State private var selectedSeries: StreamItem?
    @State private var selectedMovie: StreamItem?
    @State private var selectedMovieQueue: [StreamItem] = []
    private enum HomeFocusTarget: Hashable {
        case continueWatching(String)
        case watchLater(String)
        case downloadItem(String)
        case recommendation(String)
    }

    @State private var searchText = ""
    @State private var searchSectionFilter: LibrarySection? = nil
    @State private var activeKickoffReminder: ProgramReminder?
    @State private var alertedReminderIDs: Set<String> = []
    @State private var favouritesSectionFilter: LibrarySection? = nil
    @State private var categorySortOrder: CategorySortOrder = .provider
    @State private var showHiddenCategories = false
    @State private var lastFocusedHomeTarget: HomeFocusTarget?
    @State private var lastFocusedCategoryBySection: [LibrarySection: String] = [:]
    @State private var lastFocusedItemByCategory: [String: String] = [:]
    @State private var lastFocusedFavouriteID: String?
    @State private var lastFocusedEpisodeBySeries: [String: String] = [:]
    @FocusState private var focusedSearchResultID: String?
    @FocusState private var focusedSearchField: Bool
    @FocusState private var focusedHomeTarget: HomeFocusTarget?
    @FocusState private var focusedCategoryID: String?
    @FocusState private var focusedTitleItemID: String?
    @FocusState private var focusedFavouriteID: String?

    init(pendingDeepLink: Binding<TopShelfPlayPayload?> = .constant(nil)) {
        _pendingDeepLink = pendingDeepLink
    }

    private let background = Color(red: 0.035, green: 0.045, blue: 0.075)

    private enum PINPromptMode: Identifiable {
        case configure
        case unlockHiddenCategories
        case unlockMovie(StreamItem, Bool)
        case unlockSeriesEpisode(StreamItem, String?, [StreamItem], StreamItem, Bool)

        var id: String {
            switch self {
            case .configure: return "configure"
            case .unlockHiddenCategories: return "unlockHiddenCategories"
            case .unlockMovie(let movie, let restart): return "unlockMovie-\(movie.id)-\(restart)"
            case .unlockSeriesEpisode(let ep, _, _, _, let restart): return "unlockEpisode-\(ep.id)-\(restart)"
            }
        }
    }

    private var activeTheme: OzAccentTheme {
        if userStore.activeProfile.isKids {
            return .amber
        }
        return OzAccentTheme(rawValue: appSettings.accentTheme) ?? .cyan
    }

    private var isLowDataActive: Bool {
        networkMonitor.isLowDataActive(setting: appSettings.lowDataMode)
    }

    private var activeLanguage: AppLanguage {
        (AppLanguage(rawValue: appSettings.appLanguage) ?? .system).resolved()
    }

    private func t(_ key: String) -> String {
        L10n.t(key, language: activeLanguage)
    }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private var activeSection: LibrarySection {
        selectedSection ?? .live
    }

    private var isOnHome: Bool {
        credentials.isComplete
            && !showingSettings
            && !showingAppSettings
            && selectedItem == nil
            && selectedSeries == nil
            && selectedMovie == nil
            && selectedSection == nil
            && !showingFavourites
    }

    private var showsSearch: Bool {
        (credentials.isComplete || store.isDemoMode)
            && !showingSettings
            && !showingAppSettings
            && selectedItem == nil
            && selectedSeries == nil
            && selectedMovie == nil
            && selectedCategoryID == nil
            && !showingFavourites
            && !showingDownloads
    }

    private var isOnSectionCategories: Bool {
        showsSearch && selectedSection != nil && selectedCategoryID == nil
    }

    private var isSearching: Bool {
        showsSearch && showingSearchOverlay
    }

    private var searchScope: LibrarySearchScope {
        selectedSection.map(LibrarySearchScope.section) ?? .library
    }

    private var searchPrompt: String {
        selectedSection.map { tf("Search {1}", $0.localizedName(in: activeLanguage)) } ?? t("Search all titles")
    }

    private var matchingTitles: [LibrarySearchResult] {
        searchScope.results(
            matching: searchText,
            items: store.items,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            mediaInfoCache: store.mediaInfoCache
        )
    }

    private var pageIdentity: String {
        if !credentials.isComplete && !store.isDemoMode {
            return "provider-setup"
        }
        if selectedItem != nil {
            return "player"
        }
        if let series = selectedSeries {
            return "series-\(series.id)"
        }
        if let movie = selectedMovie {
            return "movie-\(movie.id)"
        }
        if let hub = selectedSmartHub {
            return "hub-\(hub.id)"
        }
        if showingMyStuff {
            return "my-stuff"
        }
        if showingFavourites {
            return "favourites"
        }
        if showingDownloads {
            return "downloads"
        }
        if showingAppSettings {
            return "settings"
        }
        if isSearching {
            return "search-\(selectedSection?.id ?? "all")"
        }
        if let section = selectedSection {
            if let selectedCategoryID {
                return "category-\(section.id)-\(selectedCategoryID)"
            }
            return browseRawFoldersInSection ? "section-folders-\(section.id)" : "section-storefront-\(section.id)"
        }
        return "home"
    }

    private var pageTransition: AnyTransition {
        .opacity.combined(with: .scale(scale: 0.985))
    }

    private func remotePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        store.playbackURL(for: item, section: section, server: credentials.server, username: credentials.username, password: credentials.password)
    }

    private func resolvePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        if let local = downloadManager.localMediaURL(section: section, itemID: item.id) {
            return local
        }
        return remotePlaybackURL(for: item, section: section)
    }

    private func saveProviderCredentials(_ updated: ProviderCredentials, syncWithICloud shouldSync: Bool) {
        credentials = updated.normalized
        syncWithICloud = shouldSync
        ProviderCredentialsStore.save(credentials, syncWithICloud: shouldSync)
        SavedProvidersStore.upsert(credentials: credentials, syncToICloud: shouldSync)
        refreshLANShareState()
        Task {
            await store.connect(
                credentials: credentials,
                forceRefresh: true,
                refreshIntervalHours: appSettings.libraryRefreshHours
            )
            userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
        }
    }

    private func activateDemoMode() {
        selectedItem = nil
        selectedSection = nil
        selectedCategoryID = nil
        selectedSeries = nil
        selectedMovie = nil
        store.loadDemoCatalog()
    }

    private func refreshLANShareState() {
        // Advertise on the home Wi-Fi for credential sync, Handoff, and Second-Screen Companion remote control
        lanSync.startCompanionHost()
        if syncWithICloud && credentials.isComplete {
            lanSync.stopHandoffReceiver()
            lanSync.startSharing(credentials: credentials)
        } else {
            lanSync.stopSharing()
            lanSync.startHandoffReceiver()
        }
    }

    private func triggerPlaySomething(vibe: ConciergeVibe = .surprise) {
        let excludeSet: Set<String> = selectedItem.map { [$0.id] } ?? []
        guard let pick = PlaySomethingEngine.pick(
            items: store.items,
            categories: store.categories,
            watchHistory: userStore.watchHistory,
            favourites: userStore.favourites,
            watchLater: userStore.watchLater,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            tasteProfile: userStore.tasteProfile,
            kidsMode: userStore.activeProfile.isKids,
            vibe: vibe,
            excludingIDs: excludeSet,
            mediaInfoCache: store.mediaInfoCache
        ) else {
            showingNoConciergeMatch = true
            return
        }
        activeConciergeVibe = vibe
        conciergeReason = pick.reason
        isConciergePlayback = true
        selectedPlaybackSection = pick.section
        activePlaybackSeries = nil
        activeSeriesDetails = nil
        activeSeasonNumber = nil
        playbackStartOverrideSeconds = nil
        playbackQueue = pick.queue
        selectedItem = pick.primary
    }

    private var activeSidebarDestination: TVSidebarDestination {
        if showingSearchOverlay { return .search }
        if selectedSection == .live { return .liveTV }
        if selectedSection == .movies { return .movies }
        if selectedSection == .series { return .series }
        if showingMyStuff || showingFavourites || showingDownloads { return .myStuff }
        if showingAppSettings { return .settings }
        return .home
    }

    private var showsCollapsibleSidebar: Bool {
        (credentials.isComplete || store.isDemoMode)
            && selectedItem == nil
            && selectedSeries == nil
            && selectedMovie == nil
            && selectedSmartHub == nil
            && !showingAppSettings
            && !isSearching
            && selectedCategoryID == nil
    }

    private func handleSidebarSelection(_ dest: TVSidebarDestination) {
        switch dest {
        case .search:
            showingSearchOverlay = true
        case .home:
            selectedSection = nil
            selectedCategoryID = nil
            browseRawFoldersInSection = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingSearchOverlay = false
            searchText = ""
        case .liveTV:
            showingSearchOverlay = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            browseRawFoldersInSection = false
            selectedSection = .live
            selectedCategoryID = nil
        case .movies:
            showingSearchOverlay = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            browseRawFoldersInSection = false
            selectedSection = .movies
            selectedCategoryID = nil
        case .series:
            showingSearchOverlay = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            browseRawFoldersInSection = false
            selectedSection = .series
            selectedCategoryID = nil
        case .myStuff:
            showingSearchOverlay = false
            selectedSection = nil
            selectedCategoryID = nil
            browseRawFoldersInSection = false
            showingFavourites = false
            showingDownloads = false
            showingMyStuff = true
        case .playSomething:
            triggerPlaySomething(vibe: .surprise)
        case .profiles:
            showingProfiles = true
        case .settings:
            showingSearchOverlay = false
            showingAppSettings = true
        }
    }

    private func handleIncomingHandoff(_ payload: HandoffPlaybackPayload) {
        var playable = payload.item
        if playable.directSource == nil, let url = payload.playbackURL {
            playable.directSource = url
        }
        selectedPlaybackSection = payload.section
        activePlaybackSeries = nil
        activeSeriesDetails = nil
        activeSeasonNumber = payload.seasonNumber.map(String.init)
        playbackStartOverrideSeconds = payload.positionSeconds > 3 ? payload.positionSeconds : nil
        playbackQueue = payload.section == .live ? (store.items[.live] ?? [playable]) : [playable]
        selectedItem = playable
    }

    private func toggleFavourite(_ item: StreamItem, in section: LibrarySection) {
        userStore.toggleFavourite(item, in: section, playbackURLProvider: resolvePlaybackURL)
    }

    private func toggleWatchLater(_ item: StreamItem, in section: LibrarySection) {
        userStore.toggleWatchLater(item, in: section, playbackURLProvider: resolvePlaybackURL)
        userStore.refreshRecommendations(store: store, settings: appSettings)
    }

    private func startDownload(
        _ item: StreamItem,
        in section: LibrarySection,
        parentSeries: StreamItem? = nil,
        seasonNumber: String? = nil
    ) {
        let remoteURL = remotePlaybackURL(for: item, section: section)
        downloadManager.enqueueDownload(
            section: section,
            item: item,
            parentSeries: parentSeries,
            seasonNumber: seasonNumber,
            url: remoteURL
        )
    }

    private func playDownloadedItem(_ entry: DownloadedMediaItem) {
        selectedPlaybackSection = entry.section
        if entry.section == .series {
            activePlaybackSeries = entry.parentSeries ?? entry.item
            activeSeasonNumber = entry.seasonNumber
            let siblings = downloadManager.downloads
                .filter { $0.section == .series && $0.parentSeries?.id == entry.parentSeries?.id }
                .map(\.item)
            playbackQueue = siblings.isEmpty ? [entry.item] : siblings
        } else {
            activePlaybackSeries = nil
            activeSeasonNumber = nil
            playbackQueue = [entry.item]
        }
        playbackStartOverrideSeconds = nil
        selectedItem = entry.item
    }

    private func markAlreadyWatched(_ item: StreamItem, in section: LibrarySection) {
        userStore.markAlreadyWatched(item, in: section, playbackURLProvider: resolvePlaybackURL)
        userStore.refreshRecommendations(store: store, settings: appSettings)
        userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
    }

    private func dismissRecommendation(_ item: StreamItem, in section: LibrarySection) {
        userStore.dismissRecommendation(item, in: section)
        userStore.refreshRecommendations(store: store, settings: appSettings)
        userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
    }

    private func handleDeepLink(_ payload: TopShelfPlayPayload) {
        showingSearchOverlay = false
        searchText = ""
        showingSettings = false
        showingFavourites = false
        showingDownloads = false
        switch payload.action {
        case .playSomething:
            selectedSmartHub = nil
            selectedSeries = nil
            selectedMovie = nil
            if store.items.values.allSatisfy(\.isEmpty) {
                deferredCatalogDeepLink = payload
            } else {
                triggerPlaySomething()
            }
        case .openTVGuide:
            selectedItem = nil
            selectedSmartHub = nil
            selectedSeries = nil
            selectedMovie = nil
            showingTVGuide = true
        case .openSearch:
            selectedItem = nil
            selectedSmartHub = nil
            selectedSeries = nil
            selectedMovie = nil
            showingSearchOverlay = true
        case .openHub:
            selectedItem = nil
            selectedSeries = nil
            selectedMovie = nil
            if store.items.values.allSatisfy(\.isEmpty) {
                deferredCatalogDeepLink = payload
                return
            }
            let hubs = store.smartHubs(
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                kidsMode: userStore.activeProfile.isKids,
                tasteProfile: userStore.tasteProfile
            )
            if let requestedID = payload.hubID, let found = hubs.first(where: { $0.hub.id == requestedID }) {
                selectedSmartHub = found
            } else if let firstHub = hubs.first {
                selectedSmartHub = firstHub
            } else {
                selectedSection = .movies
                selectedCategoryID = nil
            }
        case .openSeries:
            selectedItem = nil
            selectedMovie = nil
            activePlaybackSeries = payload.item
            selectedSeries = payload.item
        case .openMovie:
            selectedItem = nil
            selectedSeries = nil
            selectedMovie = payload.item
            selectedMovieQueue = [payload.item]
        case .play:
            selectedPlaybackSection = payload.section
            if payload.section == .series {
                activePlaybackSeries = payload.item
                activeSeasonNumber = payload.seasonNumber
                playbackStartOverrideSeconds = payload.resumeSeconds
                playbackQueue = []
                selectedItem = payload.episode ?? payload.item
                loadSeriesQueueInBackground(for: payload.item)
            } else {
                activePlaybackSeries = nil
                activeSeriesDetails = nil
                activeSeasonNumber = nil
                playbackStartOverrideSeconds = payload.resumeSeconds
                playbackQueue = [payload.item]
                selectedItem = payload.item
            }
        }
    }

    private func submitPostWatchReaction(_ reaction: UserLibraryStore.TasteReaction, for prompt: (section: LibrarySection, item: StreamItem)) {
        postWatchDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            postWatchPrompt = nil
        }
        let cacheKey = "\(prompt.section.id)-\(prompt.item.id)"
        let cachedInfo = store.mediaInfoCache[cacheKey]
        userStore.recordTasteReaction(item: prompt.item, section: prompt.section, reaction: reaction, mediaInfo: cachedInfo)
        if reaction == .loved && cachedInfo == nil {
            userStore.enrichLovedTitlesInBackground(items: [(prompt.section, prompt.item)], store: store, credentials: credentials)
        }
        let effective = userStore.effectiveSettingsForProfile(appSettings)
        userStore.refreshRecommendations(store: store, settings: effective)
        userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
    }

    private func loadSeriesQueueInBackground(for seriesItem: StreamItem) {
        Task {
            guard let details = try? await store.fetchSeriesDetails(
                seriesID: seriesItem.streamID ?? seriesItem.id,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            ) else { return }
            activeSeriesDetails = details
            if playbackQueue.isEmpty {
                playbackQueue = details.allEpisodes
            }
            if activeSeasonNumber == nil, let currentID = selectedItem?.id {
                activeSeasonNumber = details.seasonNumber(containing: currentID)
            }
        }
    }

    private var canHandleExitCommand: Bool {
        selectedItem != nil
            || selectedSeries != nil
            || selectedMovie != nil
            || selectedSmartHub != nil
            || selectedCategoryID != nil
            || showingMyStuff
            || showingFavourites
            || showingDownloads
            || showingAppSettings
            || showingSearchOverlay
            || selectedSection != nil
    }

    private func handleExitCommand() {
        if selectedItem != nil {
            if playerInfoVisible {
                playerInfoVisible = false
            } else if playerChannelDrawerVisible {
                playerChannelDrawerVisible = false
            } else if playerSkipCardVisible {
                playerSkipCardDismissToken &+= 1
                playerControlsVisible = true
            } else if playerControlsVisible {
                playerControlsVisible = false
            } else {
                selectedItem = nil
            }
        } else if selectedSeries != nil {
            selectedSeries = nil
            activePlaybackSeries = nil
            activeSeriesDetails = nil
        } else if selectedMovie != nil {
            selectedMovie = nil
            selectedMovieQueue = []
        } else if selectedSmartHub != nil {
            selectedSmartHub = nil
        } else if selectedCategoryID != nil {
            selectedCategoryID = nil
            categorySortOrder = .provider
        } else if browseRawFoldersInSection {
            browseRawFoldersInSection = false
        } else if showingMyStuff {
            showingMyStuff = false
        } else if showingFavourites {
            showingFavourites = false
        } else if showingDownloads {
            showingDownloads = false
        } else if showingAppSettings {
            showingAppSettings = false
        } else if showingSearchOverlay {
            showingSearchOverlay = false
            searchText = ""
        } else if selectedSection != nil {
            selectedSection = nil
            browseRawFoldersInSection = false
        }
    }

    private var exitCommandAction: (() -> Void)? {
        guard canHandleExitCommand else { return nil }
        return { handleExitCommand() }
    }

    var body: some View {
        ZStack {
            // Subtle ambient dominant-color bleed (Apple TV+ / Apple Music craft)
            LinearGradient(
                colors: [ambientStageColor.opacity(0.45), background, background],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.5), value: ambientStageColor)

            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if !isSearching, isOnSectionCategories, browseRawFoldersInSection, let section = selectedSection {
                        sectionCategoriesTopBar(section, showBackButton: false)
                    }

                    ZStack {
                        currentPage
                            .opacity(isSearching ? 0 : 1)
                            .disabled(isSearching)
                            .accessibilityHidden(isSearching)

                        if isSearching {
                            searchResults
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .focusSection()

                if showsCollapsibleSidebar {
                    TVFloatingGlassNavBar(
                        activeDestination: activeSidebarDestination,
                        activeProfileName: userStore.activeProfile.name,
                        isKidsProfile: userStore.activeProfile.isKids,
                        badgeCountMyStuff: userStore.favourites.count + userStore.watchLater.count + downloadManager.downloads.count,
                        onSelect: handleSidebarSelection,
                        onMoveDown: {
                            if let sec = selectedSection, selectedCategoryID == nil, browseRawFoldersInSection {
                                let target = lastFocusedCategoryBySection[sec] ?? store.categories[sec]?.first?.id
                                if let target {
                                    focusedCategoryID = target
                                }
                            } else if selectedSection == nil && !showingMyStuff && !showingFavourites && !showingDownloads {
                                let fallback: HomeFocusTarget? = {
                                    if let alert = userStore.newEpisodeAlerts.first { return .recommendation("newep-\(alert.seriesID)") }
                                    if let cw = userStore.continueWatching.first { return .continueWatching(cw.id) }
                                    let top10 = store.topTen(hiddenCategoryKeys: userStore.hiddenCategoryKeys, kidsMode: userStore.activeProfile.isKids, tasteProfile: userStore.tasteProfile)
                                    if let t1 = top10.first { return .recommendation("top10-\(t1.section.id)-\(t1.item.id)") }
                                    if let picked = userStore.recommendations.pickedForYou.first { return .recommendation("picked-\(picked.id)") }
                                    if let hub = store.smartHubs(hiddenCategoryKeys: userStore.hiddenCategoryKeys, kidsMode: userStore.activeProfile.isKids, tasteProfile: userStore.tasteProfile).first {
                                        return .recommendation("hub-\(hub.hub.id)")
                                    }
                                    if let movie = store.homeRecentMovies(limit: 14).first {
                                        return .recommendation("movie-\(movie.primary.id)")
                                    }
                                    return nil
                                }()
                                if let target = lastFocusedHomeTarget ?? fallback {
                                    focusedHomeTarget = target
                                }
                            }
                        }
                    )
                }
            }

            if selectedItem == nil && !showingDownloads {
                floatingDownloadPopup
            }

            if let queueNotice = companionQueueNotice {
                VStack {
                    HStack(spacing: 12) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(activeTheme.accent)
                        Text(queueNotice)
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.95), in: Capsule())
                    .overlay(Capsule().stroke(activeTheme.accent.opacity(0.45), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.55), radius: 16, y: 6)
                    .padding(.top, 30)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(35)
            }

            if let kickoff = activeKickoffReminder {
                VStack {
                    HStack(spacing: 18) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.yellow)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("STARTING NOW · \(kickoff.channelName)")
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(activeTheme.accent)
                                .lineLimit(1)
                            Text(kickoff.programTitle)
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 14)
                        Button {
                            let targetID = kickoff.channelID
                            withAnimation(.easeOut(duration: 0.2)) { activeKickoffReminder = nil }
                            userStore.cancelReminder(id: kickoff.id)
                            if let ch = (store.items[.live] ?? []).first(where: { $0.id == targetID || $0.streamID == targetID }) {
                                select(ch, in: .live, queue: store.items[.live] ?? [ch])
                            }
                        } label: {
                            Label("Tune Now", systemImage: "play.fill")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 10)
                                .background(activeTheme.accent, in: Capsule())
                        }
                        .buttonStyle(OzPillButtonStyle())

                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { activeKickoffReminder = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(OzPillButtonStyle())
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 920)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.97))
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(activeTheme.accent.opacity(0.55), lineWidth: 1.5)
                            )
                    )
                    .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
                    .padding(.top, 28)
                    Spacer()
                }
                .focusSection()
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(38)
            }

            if selectedItem == nil, let prompt = postWatchPrompt {
                VStack {
                    Spacer()
                    HStack(spacing: 18) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(activeTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("How was it?"))
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                            Text(TopShelfEntry.cleanDisplayTitle(prompt.item.name))
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 16)
                        Button {
                            submitPostWatchReaction(.loved, for: prompt)
                        } label: {
                            Label(t("Loved it"), systemImage: "heart.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.pink)
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 11))

                        Button {
                            submitPostWatchReaction(.liked, for: prompt)
                        } label: {
                            Label(t("Liked it"), systemImage: "hand.thumbsup.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(activeTheme.accent)
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 11))

                        Button {
                            submitPostWatchReaction(.notForMe, for: prompt)
                        } label: {
                            Label(t("Not for me"), systemImage: "hand.thumbsdown.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 11))

                        Button {
                            postWatchDismissTask?.cancel()
                            withAnimation(.easeOut(duration: 0.2)) { postWatchPrompt = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 20, weight: .bold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 14, verticalPadding: 11))
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.96))
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .stroke(activeTheme.accent.opacity(0.42), lineWidth: 1.5)
                            )
                    )
                    .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
                    .padding(.horizontal, 64)
                    .padding(.bottom, 34)
                    .focusSection()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(30)
            }
        }
        .animation(.easeInOut(duration: 0.24), value: pageIdentity)
        .preferredColorScheme(.dark)
        .environment(\.appLanguage, activeLanguage)
        .environment(\.ozTheme, activeTheme)
        .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
        .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        .onExitCommand(perform: exitCommandAction)
        .alert(t("No matching titles"), isPresented: $showingNoConciergeMatch) {
            Button(t("Close"), role: .cancel) {}
        } message: {
            Text(t("Try a different pick."))
        }
        .onChange(of: appSettings) { previous, updated in
            AppSettingsStore.save(updated)
            if previous.topShelfStyle != updated.topShelfStyle
                || previous.topShelfContent != updated.topShelfContent
                || previous.appLanguage != updated.appLanguage
                || previous.parentalPIN != updated.parentalPIN
                || previous.maxMovieRating != updated.maxMovieRating {
                userStore.syncTopShelf(
                    store: store,
                    credentials: credentials,
                    settings: updated,
                    playbackURLProvider: resolvePlaybackURL
                )
            }
        }
        .onChange(of: pendingDeepLink) { _, payload in
            guard let payload else { return }
            handleDeepLink(payload)
            pendingDeepLink = nil
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { break }
                guard !userStore.programReminders.isEmpty else { continue }
                let now = Date()
                if let due = userStore.programReminders.first(where: {
                    !alertedReminderIDs.contains($0.id)
                    && $0.startDate <= now.addingTimeInterval(60)
                    && $0.startDate >= now.addingTimeInterval(-120)
                    && selectedItem?.id != $0.channelID
                }) {
                    alertedReminderIDs.insert(due.id)
                    withAnimation(.spring(duration: 0.3)) {
                        activeKickoffReminder = due
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(18))
                        if activeKickoffReminder?.id == due.id {
                            withAnimation(.easeOut(duration: 0.25)) {
                                activeKickoffReminder = nil
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            ProviderSettingsView(
                initialCredentials: credentials,
                initialSyncWithICloud: syncWithICloud,
                isDemoMode: store.isDemoMode,
                onTryDemo: {
                    if store.isDemoMode {
                        store.clearLibrary()
                    } else {
                        activateDemoMode()
                    }
                }
            ) { updated, shouldSync in
                saveProviderCredentials(updated, syncWithICloud: shouldSync)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
            .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
            .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        }
        .sheet(item: $pinPromptMode) { mode in
            PINPromptSheet(
                existingPIN: appSettings.parentalPIN,
                isConfiguring: {
                    if case .configure = mode { return true }
                    return false
                }(),
                onSuccess: { enteredPIN in
                    switch mode {
                    case .configure:
                        appSettings.parentalPIN = enteredPIN
                    case .unlockHiddenCategories:
                        showHiddenCategories = true
                    case .unlockMovie(let movie, let startFromBeginning):
                        selectedPlaybackSection = .movies
                        activePlaybackSeries = nil
                        activeSeriesDetails = nil
                        activeSeasonNumber = nil
                        playbackStartOverrideSeconds = startFromBeginning ? 0 : nil
                        playbackQueue = selectedMovieQueue.isEmpty ? [movie] : selectedMovieQueue
                        selectedItem = movie
                    case .unlockSeriesEpisode(let episode, let season, let episodes, let resolvedSeries, let startFromBeginning):
                        selectedPlaybackSection = .series
                        activePlaybackSeries = resolvedSeries
                        activeSeasonNumber = season
                        playbackStartOverrideSeconds = startFromBeginning ? 0 : nil
                        playbackQueue = episodes
                        selectedItem = episode
                    }
                },
                onRemovePIN: {
                    appSettings.parentalPIN = ""
                    appSettings.maxMovieRating = "all"
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
            .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
            .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        }
        .fullScreenCover(isPresented: $showingTVGuide) {
            TVGuideView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    selectedPlaybackSection = .live
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                    activeSeasonNumber = nil
                    playbackStartOverrideSeconds = nil
                    playbackQueue = store.items[.live] ?? [channel]
                    selectedItem = channel
                },
                onPlayCatchUp: { channel, program, catchUpURL in
                    let titled = StreamItem(
                        id: "catchup-\(channel.id)-\(Int(program.start.timeIntervalSince1970))",
                        name: "\(channel.name) · \(program.title)",
                        streamID: channel.streamID,
                        categoryID: channel.categoryID,
                        directSource: catchUpURL,
                        artwork: channel.artwork
                    )
                    selectedPlaybackSection = .movies
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                    activeSeasonNumber = nil
                    playbackStartOverrideSeconds = 0
                    playbackQueue = [titled]
                    selectedItem = titled
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .fullScreenCover(isPresented: $showingMultiView) {
            MultiViewScreen(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                initialChannels: multiViewSeedChannels,
                onExpandChannel: { channel, _ in
                    selectedPlaybackSection = .live
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                    activeSeasonNumber = nil
                    playbackStartOverrideSeconds = nil
                    playbackQueue = store.items[.live] ?? [channel]
                    selectedItem = channel
                }
            )
            .onDisappear {
                multiViewSeedChannels = []
            }
        }
        .sheet(item: $selectedInSightPerson) { person in
            let matches = InSightEngine.relatedTitles(
                for: person.name,
                excludingItemID: selectedItem?.id,
                items: store.items,
                mediaInfoCache: store.mediaInfoCache,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys
            )
            InSightPersonCatalogSheet(person: person, matches: matches) { sec, chosen in
                selectedItem = nil
                select(chosen, in: sec, queue: [chosen])
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingCustomLists) {
            CustomChannelListsView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    selectedPlaybackSection = .live
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                    activeSeasonNumber = nil
                    playbackStartOverrideSeconds = nil
                    playbackQueue = store.items[.live] ?? [channel]
                    selectedItem = channel
                }
            )
        }
        .fullScreenCover(isPresented: $showingProfiles) {
            UserProfilesSheet(
                userLibrary: userStore,
                parentalPIN: appSettings.parentalPIN,
                onPersonalizeProfile: {
                    showingTasteOnboarding = true
                }
            ) { _ in
                let effective = userStore.effectiveSettingsForProfile(appSettings)
                userStore.refreshRecommendations(store: store, settings: effective)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .onChange(of: selectedItem == nil) { _, isClosed in
            if isClosed {
                isConciergePlayback = false
            }
            if isClosed && postWatchPrompt != nil {
                postWatchDismissTask?.cancel()
                postWatchDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(9))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        postWatchPrompt = nil
                    }
                }
            }
        }
        .onChange(of: lanSync.incomingHandoff) { _, payload in
            guard let payload else { return }
            lanSync.incomingHandoff = nil
            handleIncomingHandoff(payload)
        }
        .onChange(of: lanSync.remoteCompanionQueue.count) { oldCount, newCount in
            guard newCount > oldCount, let lastQueued = lanSync.remoteCompanionQueue.last else { return }
            companionQueueNoticeTask?.cancel()
            withAnimation(.easeOut(duration: 0.2)) {
                companionQueueNotice = "\(t("Queued Next")): \(TopShelfEntry.cleanDisplayTitle(lastQueued.item.name))"
            }
            companionQueueNoticeTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    companionQueueNotice = nil
                }
            }
        }
        .fullScreenCover(isPresented: $showingTasteOnboarding) {
            TasteOnboardingView(
                profileName: userStore.activeProfile.name,
                isKidsProfile: userStore.activeProfile.isKids,
                initialProfile: userStore.tasteProfile,
                defaultLanguageCode: activeLanguage.rawValue,
                libraryItems: store.items,
                categories: store.categories,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys
            ) { updatedProfile, lovedItems in
                let effective = userStore.effectiveSettingsForProfile(appSettings)
                userStore.updateTasteProfile(updatedProfile)
                userStore.enrichLovedTitlesInBackground(items: lovedItems, store: store, credentials: credentials)
                userStore.refreshRecommendations(store: store, settings: effective)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
            .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
            .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        }
        .task(id: "\(store.lastLibrarySyncDate?.timeIntervalSince1970 ?? 0)-\(userStore.activeProfile.id)-\(userStore.tasteProfile.updatedAt.timeIntervalSince1970)-\(userStore.watchHistory.count)-\(userStore.favourites.count)-\(userStore.watchLater.count)-\(userStore.hiddenCategoryKeys.count)-\(appSettings.maxMovieRating)-\(appSettings.hasParentalPIN)") {
            userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in
            guard syncWithICloud else { return }
            userStore.syncFromICloud()
            let synced = ProviderCredentialsStore.load()
            if synced != credentials, synced.isComplete {
                credentials = synced
                SavedProvidersStore.upsert(credentials: synced, syncToICloud: false)
                Task {
                    await store.connect(
                        credentials: synced,
                        refreshIntervalHours: appSettings.libraryRefreshHours
                    )
                    userStore.syncTopShelf(store: store, credentials: synced, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else {
                lanSync.stopSharing()
                lanSync.stopHandoffReceiver()
                lanSync.stopCompanionHost()
                return
            }
            downloadManager.refreshManifest()
            var triggeredConnect = false
            if syncWithICloud {
                userStore.syncFromICloud()
                let synced = ProviderCredentialsStore.load()
                if synced != credentials {
                    credentials = synced
                    if synced.isComplete {
                        triggeredConnect = true
                        Task {
                            await store.connect(
                                credentials: synced,
                                refreshIntervalHours: appSettings.libraryRefreshHours
                            )
                            userStore.syncTopShelf(store: store, credentials: synced, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                        }
                    }
                }
            }
            if !triggeredConnect,
               !isLowDataActive,
               credentials.isComplete,
               !store.isLoading,
               appSettings.libraryRefreshHours > 0,
               let lastSync = store.lastLibrarySyncDate,
               !LibraryCacheStore.isFresh(savedAt: lastSync, refreshIntervalHours: appSettings.libraryRefreshHours) {
                Task {
                    await store.connect(
                        credentials: credentials,
                        refreshIntervalHours: appSettings.libraryRefreshHours,
                        lowDataActive: isLowDataActive
                    )
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                }
            }
            refreshLANShareState()
        }
        .task {
            syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
            credentials = ProviderCredentialsStore.load()
            if credentials.isComplete {
                SavedProvidersStore.upsert(credentials: credentials, syncToICloud: syncWithICloud)
            }
            userStore.syncFromICloud()
            refreshLANShareState()

            if let payload = pendingDeepLink {
                handleDeepLink(payload)
                pendingDeepLink = nil
            }

            userStore.syncTopShelf(settings: appSettings, playbackURLProvider: resolvePlaybackURL)
            if credentials.isComplete {
                await store.connect(
                    credentials: credentials,
                    refreshIntervalHours: appSettings.libraryRefreshHours,
                    lowDataActive: isLowDataActive
                )
                userStore.syncTopShelf(store: store, credentials: credentials, settings: userStore.effectiveSettingsForProfile(appSettings), playbackURLProvider: resolvePlaybackURL)
                userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials)

                if let deferred = deferredCatalogDeepLink {
                    deferredCatalogDeepLink = nil
                    handleDeepLink(deferred)
                } else if !didShowProfilePickerOnLaunch
                            && appSettings.showProfilePickerOnLaunch
                            && userStore.profiles.count > 1
                            && selectedItem == nil
                            && selectedSeries == nil
                            && selectedMovie == nil
                            && selectedSmartHub == nil {
                    didShowProfilePickerOnLaunch = true
                    showingProfiles = true
                }

                if !didApplyStartupScreen && selectedItem == nil && selectedSeries == nil && selectedMovie == nil && selectedSmartHub == nil {
                    didApplyStartupScreen = true
                    switch appSettings.startScreen {
                    case "live":
                        selectedSection = .live
                    case "favourites":
                        showingFavourites = true
                    case "lastChannel":
                        if let lastLive = userStore.watchHistory.first(where: { $0.section == .live }) {
                            let allLive = store.items[.live] ?? [lastLive.item]
                            select(lastLive.item, in: .live, queue: allLive)
                        } else {
                            selectedSection = .live
                        }
                    default:
                        break
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var floatingDownloadPopup: some View {
        let activeJob = downloadManager.primaryActiveJob
        let completedTitle = downloadManager.lastCompletedTitle
        if activeJob != nil || completedTitle != nil {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    if let job = activeJob {
                        HStack(spacing: 16) {
                            Image(systemName: job.state == .paused ? "pause.circle.fill" : "arrow.down.circle.fill")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    Text(job.displayTitle)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(job.state == .paused ? t("Paused") : "\(Int(job.progress * 100))%")
                                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                                }
                                ProgressView(value: job.progress)
                                    .tint(job.state == .paused ? .orange : activeTheme.accent)
                                if !job.formattedTransferStats.isEmpty {
                                    Text(job.formattedTransferStats)
                                        .font(.system(size: 16, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 340)
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(Color(red: 0.07, green: 0.10, blue: 0.16).opacity(0.95))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .stroke(activeTheme.accent.opacity(0.45), lineWidth: 1.5)
                                )
                        )
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                    } else if let completedTitle {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.green)
                            Text("\(t("Downloaded")) · \(completedTitle)")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.07, green: 0.11, blue: 0.15).opacity(0.95))
                                .overlay(Capsule().stroke(Color.green.opacity(0.55), lineWidth: 1.5))
                        )
                        .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
                    }
                }
                .padding(.trailing, 54)
                .padding(.bottom, 38)
            }
            .allowsHitTesting(false)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.easeOut(duration: 0.22), value: activeJob?.id ?? completedTitle ?? "")
        }
    }

    @ViewBuilder
    private var currentPage: some View {
        if !credentials.isComplete && !store.isDemoMode {
            VStack {
                Spacer()
                ProviderSettingsView(
                    initialCredentials: credentials,
                    initialSyncWithICloud: syncWithICloud,
                    allowsCancel: false,
                    isDemoMode: store.isDemoMode,
                    onTryDemo: { activateDemoMode() }
                ) { updated, shouldSync in
                    saveProviderCredentials(updated, syncWithICloud: shouldSync)
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 28))
                .overlay(
                    RoundedRectangle(cornerRadius: 28)
                        .stroke(.white.opacity(0.12), lineWidth: 1.5)
                )
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let item = selectedItem {
            let neighbors = PlaybackQueue.neighbors(of: item, in: playbackQueue)
            let primaryItem = selectedPlaybackSection == .series ? (activePlaybackSeries ?? item) : item
            let savedHistory = userStore.historyEntry(for: primaryItem.id, in: selectedPlaybackSection)
            let resumeSeconds: Double = {
                if let override = playbackStartOverrideSeconds {
                    return override
                }
                guard let savedHistory, savedHistory.playableItem.id == item.id else { return 0 }
                return savedHistory.resumeSeconds
            }()
            if let url = resolvePlaybackURL(for: item, section: selectedPlaybackSection) {
                let isLocalDownload = url.isFileURL
                let lowDataMatch = (!isLocalDownload && isLowDataActive) ? store.lowDataVariant(for: item, in: selectedPlaybackSection) : nil
                let lowDataURL = lowDataMatch.flatMap { resolvePlaybackURL(for: $0.item, section: selectedPlaybackSection) }
                let playerTitle: String = {
                    if selectedPlaybackSection == .series, let series = activePlaybackSeries {
                        let epLabel = item.episodeTitle()
                        return epLabel.localizedStandardContains(series.name) ? epLabel : "\(series.name) · \(epLabel)"
                    }
                    return item.episodeTitle()
                }()
                let drawerItems: [StreamItem] = {
                    if selectedPlaybackSection == .live {
                        return playbackQueue.count > 1 ? playbackQueue : (store.items[.live] ?? [])
                    }
                    if selectedPlaybackSection == .series {
                        return playbackQueue
                    }
                    return []
                }()
                let drawerTitle = selectedPlaybackSection == .series ? t("Episodes") : t("Channels")
                let drawerIcon = selectedPlaybackSection == .series
                    ? "list.bullet.rectangle.portrait"
                    : "dot.radiowaves.left.and.right"
                PlayerView(
                    url: url,
                    lowDataActive: isLowDataActive,
                    lowDataFallbackURL: lowDataURL,
                    lowDataQualityLabel: lowDataURL != nil ? lowDataMatch?.qualityLabel : nil,
                    isHighBandwidthSource: LowDataVariantMatcher.isHighBandwidth(title: item.name),
                    streamIdentity: "\(selectedPlaybackSection.id)-\(item.id)",
                    playbackSection: selectedPlaybackSection,
                    playableItemID: item.id,
                    downloadManager: downloadManager,
                    onToggleDownload: selectedPlaybackSection == .live ? nil : {
                        let job = downloadManager.activeJob(section: selectedPlaybackSection, itemID: item.id)
                        if let job {
                            switch job.state {
                            case .downloading, .queued:
                                downloadManager.pauseDownload(id: job.id)
                            case .paused:
                                downloadManager.resumeDownload(id: job.id)
                            case .failed:
                                downloadManager.retryDownload(id: job.id)
                            }
                        } else if !downloadManager.isDownloaded(section: selectedPlaybackSection, itemID: item.id) {
                            let season = activeSeasonNumber ?? activeSeriesDetails?.seasonNumber(containing: item.id)
                            startDownload(
                                item,
                                in: selectedPlaybackSection,
                                parentSeries: selectedPlaybackSection == .series ? primaryItem : nil,
                                seasonNumber: season
                            )
                        }
                    },
                    title: playerTitle,
                    allowsSeeking: selectedPlaybackSection != .live,
                    isSeriesPlayback: selectedPlaybackSection == .series,
                    initialPositionSeconds: resumeSeconds,
                    isFavourite: userStore.isFavourite(primaryItem, in: selectedPlaybackSection),
                    controlsVisible: $playerControlsVisible,
                    channelDrawerVisible: $playerChannelDrawerVisible,
                    infoOverlayVisible: $playerInfoVisible,
                    skipCardVisible: $playerSkipCardVisible,
                    skipCardDismissToken: playerSkipCardDismissToken,
                    appSettings: appSettings,
                    drawerTitle: drawerTitle,
                    drawerIcon: drawerIcon,
                    drawerItems: drawerItems,
                    currentDrawerItemID: drawerItems.isEmpty ? nil : item.id,
                    onSelectDrawerItem: drawerItems.isEmpty ? nil : { chosen in
                        playbackStartOverrideSeconds = nil
                        if selectedPlaybackSection == .series {
                            activeSeasonNumber = activeSeriesDetails?.seasonNumber(containing: chosen.id)
                        }
                        selectedItem = chosen
                    },
                    loadMediaInfo: selectedPlaybackSection != .live ? {
                        await store.fetchMediaInfo(
                            item: primaryItem,
                            section: selectedPlaybackSection,
                            seriesDetails: activeSeriesDetails,
                            server: credentials.server,
                            username: credentials.username,
                            password: credentials.password
                        )
                    } : nil,
                    nextEpisodeTitle: selectedPlaybackSection == .series ? neighbors.next?.episodeTitle() : nil,
                    seriesSkipProfile: selectedPlaybackSection == .series ? userStore.skipProfile(forSeriesID: primaryItem.id) : nil,
                    onLearnIntroEnd: selectedPlaybackSection == .series ? { introEnd in
                        userStore.recordIntroEnd(introEnd, forSeriesID: primaryItem.id)
                    } : nil,
                    onLearnCreditsDuration: selectedPlaybackSection == .series ? { creditsDuration in
                        userStore.recordCreditsDuration(creditsDuration, forSeriesID: primaryItem.id)
                    } : nil,
                    loadEPG: selectedPlaybackSection == .live ? {
                        await store.fetchFullEPG(for: item, credentials: credentials)
                    } : nil,
                    buildCatchUpStartOverURL: (selectedPlaybackSection == .live && item.supportsCatchUp) ? { prog in
                        CatchUpURLBuilder.buildURL(for: item, program: prog, credentials: credentials)
                    } : nil,
                    onToggleFavourite: {
                        toggleFavourite(primaryItem, in: selectedPlaybackSection)
                    },
                    onPlaybackStarted: {
                        playbackStartOverrideSeconds = nil
                        if selectedPlaybackSection == .live {
                            userStore.recordLiveChannelTune(item.id)
                        }
                        let season = activeSeasonNumber ?? activeSeriesDetails?.seasonNumber(containing: item.id)
                        userStore.recordPlaybackStart(
                            section: selectedPlaybackSection,
                            item: primaryItem,
                            episode: selectedPlaybackSection == .series ? item : nil,
                            seasonNumber: season,
                            playbackURL: url,
                            playbackURLProvider: resolvePlaybackURL
                        )
                    },
                    onRecallLastChannel: selectedPlaybackSection == .live
                        ? userStore.previousLiveChannel(in: store.items[.live] ?? []).flatMap { prev in
                            prev.id == item.id ? nil : {
                                playbackStartOverrideSeconds = nil
                                selectedItem = prev
                            }
                        }
                        : nil,
                    onProgressUpdate: { position, duration, syncTopShelf in
                        let nextSeason = neighbors.next.flatMap { activeSeriesDetails?.seasonNumber(containing: $0.id) }
                        userStore.updatePlaybackProgress(
                            section: selectedPlaybackSection,
                            item: primaryItem,
                            episode: selectedPlaybackSection == .series ? item : nil,
                            positionSeconds: position,
                            durationSeconds: duration,
                            nextEpisode: neighbors.next,
                            nextSeasonNumber: nextSeason,
                            playbackURL: url,
                            shouldSyncTopShelf: syncTopShelf,
                            playbackURLProvider: resolvePlaybackURL
                        )
                        if selectedPlaybackSection != .live, duration > 300, (position / duration) >= 0.80 {
                            let entryID = "\(selectedPlaybackSection.id)-\(primaryItem.id)"
                            let alreadyRated = userStore.tasteProfile.lovedItemIDs.contains(entryID)
                                || userStore.tasteProfile.dislikedItemIDs.contains(entryID)
                            if !alreadyRated {
                                postWatchPrompt = (selectedPlaybackSection, primaryItem)
                            }
                        }
                    },
                    onSnapshot: { jpegData in
                        userStore.updateLastPlayedSnapshot(jpegData, playbackURLProvider: resolvePlaybackURL)
                    },
                    onBack: { selectedItem = nil },
                    siblingVariants: store.stackedVariants(for: item, in: selectedPlaybackSection),
                    resolveVariantURL: { variantItem in
                        resolvePlaybackURL(for: variantItem, section: selectedPlaybackSection)
                    },
                    lanSync: lanSync,
                    onRemoteQueueNext: {
                        guard !lanSync.remoteCompanionQueue.isEmpty else { return false }
                        let nextPayload = lanSync.remoteCompanionQueue.removeFirst()
                        handleIncomingHandoff(nextPayload)
                        return true
                    },
                    isConciergePlayback: isConciergePlayback,
                    activeConciergeVibe: activeConciergeVibe,
                    conciergeReason: conciergeReason,
                    onPickConciergeVibe: { vibe in
                        triggerPlaySomething(vibe: vibe)
                    },
                    onOpenSplitScreen: selectedPlaybackSection == .live ? {
                        let currentChannel = item
                        selectedItem = nil
                        multiViewSeedChannels = [currentChannel]
                        showingMultiView = true
                    } : nil,
                    onSelectInSightPerson: { person in
                        selectedInSightPerson = person
                    },
                    onPrevious: neighbors.previous.map { previous in
                        {
                            playbackStartOverrideSeconds = nil
                            activeSeasonNumber = activeSeriesDetails?.seasonNumber(containing: previous.id)
                            selectedItem = previous
                        }
                    },
                    onNext: neighbors.next.map { next in
                        {
                            playbackStartOverrideSeconds = nil
                            activeSeasonNumber = activeSeriesDetails?.seasonNumber(containing: next.id)
                            selectedItem = next
                        }
                    }
                )
                .id(pageIdentity)
                .transition(.opacity)
            } else {
                Color.black.overlay {
                    VStack(spacing: 24) {
                        Text(t("This stream does not have a playable URL."))
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                        Button(t("Back")) { selectedItem = nil }
                            .font(.system(size: 22, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: .secondary))
                    }
                }
                .onAppear { playerControlsVisible = false }
                .id(pageIdentity)
                .transition(pageTransition)
            }
        } else if let series = selectedSeries {
            SeriesDetailsView(
                series: series,
                historyEntry: userStore.historyEntry(for: series.id, in: .series),
                isFavourite: userStore.isFavourite(series, in: .series),
                isWatchLater: userStore.isWatchLater(series, in: .series),
                downloadManager: downloadManager,
                maxMovieRating: userStore.effectiveMaxMovieRating(settings: appSettings),
                initialFocusedEpisodeID: lastFocusedEpisodeBySeries[series.id],
                onEpisodeFocusChange: { episodeID in
                    lastFocusedEpisodeBySeries[series.id] = episodeID
                },
                onToggleFavourite: { resolvedSeries in
                    toggleFavourite(resolvedSeries, in: .series)
                },
                onToggleWatchLater: { resolvedSeries in
                    toggleWatchLater(resolvedSeries, in: .series)
                },
                onDownloadEpisode: { episode, season, resolvedSeries in
                    startDownload(episode, in: .series, parentSeries: resolvedSeries, seasonNumber: season)
                },
                loadDetails: {
                    let details = try await store.fetchSeriesDetails(
                        seriesID: series.streamID ?? series.id,
                        server: credentials.server,
                        username: credentials.username,
                        password: credentials.password
                    )
                    activeSeriesDetails = details
                    userStore.acknowledgeSeriesEpisodes(seriesID: series.id, latestCount: details.allEpisodes.count)
                    return details
                },
                loadMediaInfo: { loadedDetails in
                    await store.fetchMediaInfo(
                        item: series,
                        section: .series,
                        seriesDetails: loadedDetails,
                        server: credentials.server,
                        username: credentials.username,
                        password: credentials.password
                    )
                },
                onBack: {
                    selectedSeries = nil
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                },
                onPlayEpisode: { episode, season, episodes, resolvedSeries, startFromBeginning, isRestricted in
                    if isRestricted {
                        if appSettings.hasParentalPIN {
                            pinPromptMode = .unlockSeriesEpisode(episode, season, episodes, resolvedSeries, startFromBeginning)
                        } else if userStore.activeProfile.isKids {
                            showingProfiles = true
                        }
                        if appSettings.hasParentalPIN || userStore.activeProfile.isKids {
                            return
                        }
                    }
                    selectedPlaybackSection = .series
                    activePlaybackSeries = resolvedSeries
                    activeSeasonNumber = season
                    playbackStartOverrideSeconds = startFromBeginning ? 0 : nil
                    playbackQueue = episodes
                    selectedItem = episode
                }
            )
            .id(pageIdentity)
            .transition(pageTransition)
        } else if let movie = selectedMovie {
            MovieDetailsView(
                movie: movie,
                historyEntry: userStore.historyEntry(for: movie.id, in: .movies),
                isFavourite: userStore.isFavourite(movie, in: .movies),
                isWatchLater: userStore.isWatchLater(movie, in: .movies),
                downloadManager: downloadManager,
                maxMovieRating: userStore.effectiveMaxMovieRating(settings: appSettings),
                onToggleFavourite: {
                    toggleFavourite(movie, in: .movies)
                },
                onToggleWatchLater: {
                    toggleWatchLater(movie, in: .movies)
                },
                onStartDownload: {
                    startDownload(movie, in: .movies)
                },
                loadDetails: {
                    await store.fetchMediaInfo(
                        item: movie,
                        section: .movies,
                        seriesDetails: nil,
                        server: credentials.server,
                        username: credentials.username,
                        password: credentials.password
                    )
                },
                onBack: {
                    selectedMovie = nil
                    selectedMovieQueue = []
                },
                onPlay: { startFromBeginning, isRestricted in
                    if isRestricted {
                        if appSettings.hasParentalPIN {
                            pinPromptMode = .unlockMovie(movie, startFromBeginning)
                        } else if userStore.activeProfile.isKids {
                            showingProfiles = true
                        }
                        if appSettings.hasParentalPIN || userStore.activeProfile.isKids {
                            return
                        }
                    }
                    selectedPlaybackSection = .movies
                    activePlaybackSeries = nil
                    activeSeriesDetails = nil
                    activeSeasonNumber = nil
                    playbackStartOverrideSeconds = startFromBeginning ? 0 : nil
                    playbackQueue = selectedMovieQueue.isEmpty ? [movie] : selectedMovieQueue
                    selectedItem = movie
                }
            )
            .id(pageIdentity)
            .transition(pageTransition)
        } else if let hubMatch = selectedSmartHub {
            SmartHubBrowserSheet(
                match: hubMatch,
                onClose: { selectedSmartHub = nil }
            ) { sec, item, queue in
                select(item, in: sec, queue: queue)
            }
            .id(pageIdentity)
            .transition(pageTransition)
        } else if showingMyStuff {
            myStuffScreen
                .id(pageIdentity)
                .transition(pageTransition)
        } else if showingFavourites {
            favouritesScreen
                .id(pageIdentity)
                .transition(pageTransition)
        } else if showingDownloads {
            downloadsScreen
                .id(pageIdentity)
                .transition(pageTransition)
        } else if showingAppSettings {
            SettingsView(
                settings: $appSettings,
                store: store,
                credentials: credentials,
                preferredLanguages: userStore.tasteProfile.contentLanguages,
                syncWithICloud: syncWithICloud,
                isRefreshingLibrary: store.isLoading,
                lastLibrarySyncDate: store.lastLibrarySyncDate,
                hiddenCategoriesCount: userStore.hiddenCategoryKeys.count,
                watchHistoryCount: userStore.watchHistory.count,
                learnedSeriesCount: userStore.seriesSkipProfiles.count,
                hasTasteProfile: userStore.tasteProfile.hasCompletedOnboarding || userStore.tasteProfile.hasAnyPreferences,
                tasteSummary: userStore.tasteProfile.summaryText(language: activeLanguage),
                dismissedRecsCount: userStore.tasteProfile.dismissedItemIDs.count,
                onBack: { showingAppSettings = false },
                onEditProvider: { showingSettings = true },
                onCycleGlobalEPGOffset: { nextOffset in
                    var updated = credentials
                    updated.epgOffsetMinutes = nextOffset
                    credentials = updated
                    store.providerEPGOffsetMinutes = nextOffset
                    ProviderCredentialsStore.save(updated, syncWithICloud: syncWithICloud)
                    SavedProvidersStore.upsert(credentials: updated, syncToICloud: syncWithICloud)
                },
                onManageProfiles: { showingProfiles = true },
                onConfigureTaste: { showingTasteOnboarding = true },
                onResetDismissedRecs: {
                    userStore.resetDismissedRecommendations()
                    userStore.refreshRecommendations(store: store, settings: appSettings)
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                },
                onConfigurePIN: { pinPromptMode = .configure },
                onSignOutProvider: {
                    ProviderCredentialsStore.clear()
                    store.clearLibrary()
                    credentials = .empty
                    showingAppSettings = false
                    refreshLANShareState()
                },
                onRefreshLibrary: {
                    guard credentials.isComplete else { return }
                    await store.connect(
                        credentials: credentials,
                        forceRefresh: true,
                        refreshIntervalHours: appSettings.libraryRefreshHours
                    )
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                },
                onUnhideAllCategories: {
                    userStore.unhideAllCategories()
                    showHiddenCategories = false
                },
                onClearWatchHistory: {
                    userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
                },
                onResetLearnedTimings: {
                    userStore.clearSeriesSkipProfiles()
                },
                activeProfileName: userStore.activeProfile.name,
                profiles: userStore.profiles,
                activeProfileID: userStore.activeProfile.id,
                onSwitchProfile: { target in
                    if userStore.activeProfile.isKids && !target.isKids && appSettings.hasParentalPIN {
                        showingProfiles = true
                    } else {
                        userStore.switchProfile(to: target)
                        let effective = userStore.effectiveSettingsForProfile(appSettings)
                        userStore.refreshRecommendations(store: store, settings: effective)
                        userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
                    }
                }
            )
            .id(pageIdentity)
            .transition(pageTransition)
        } else if let section = selectedSection {
            if selectedCategoryID == nil && !browseRawFoldersInSection {
                if section == .live {
                    TVLiveBroadcastDeskView(
                        store: store,
                        userStore: userStore,
                        credentials: credentials,
                        appSettings: appSettings,
                        isLowDataActive: isLowDataActive,
                        resolvePlaybackURL: { ch in resolvePlaybackURL(for: ch, section: .live) },
                        onPlayFullscreen: { ch, queue in select(ch, in: .live, queue: queue) },
                        onOpenMultiView: { seeds in
                            multiViewSeedChannels = seeds
                            showingMultiView = true
                        },
                        onOpenTVGuide: { showingTVGuide = true },
                        onOpenCustomLists: { showingCustomLists = true },
                        onOpenFolders: { browseRawFoldersInSection = true },
                        onOpenSearch: { showingSearchOverlay = true },
                        onToggleFavourite: { ch in toggleFavourite(ch, in: .live) },
                        onSelectVODMovie: { vodMovie in
                            select(vodMovie, in: .movies, queue: [vodMovie])
                        }
                    )
                    .id(pageIdentity)
                    .transition(pageTransition)
                } else {
                    TVMediaStorefrontView(
                        section: section,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        ambientColor: $ambientStageColor,
                        onOpenFolders: { browseRawFoldersInSection = true },
                        onOpenSearch: { showingSearchOverlay = true },
                        onSelectItem: { sec, item, queue in select(item, in: sec, queue: queue) },
                        onToggleFavourite: { item, sec in toggleFavourite(item, in: sec) },
                        onToggleWatchLater: { item, sec in toggleWatchLater(item, in: sec) }
                    )
                    .id(pageIdentity)
                    .transition(pageTransition)
                }
            } else {
                sectionScreen(section)
                    .id(pageIdentity)
                    .transition(pageTransition)
            }
        } else {
            homeScreen
                .id(pageIdentity)
                .transition(pageTransition)
        }
    }

    private func select(_ item: StreamItem, in section: LibrarySection, queue: [StreamItem], startFromBeginning: Bool = false) {
        selectedPlaybackSection = section
        playbackStartOverrideSeconds = startFromBeginning ? 0 : nil
        if section == .series {
            activePlaybackSeries = item
            playbackQueue = []
            selectedItem = nil
            selectedMovie = nil
            selectedMovieQueue = []
            selectedSeries = item
        } else if section == .movies {
            activePlaybackSeries = nil
            activeSeriesDetails = nil
            activeSeasonNumber = nil
            selectedSeries = nil
            if appSettings.showMovieDetailsScreen {
                selectedItem = nil
                selectedMovieQueue = queue.isEmpty ? [item] : queue
                selectedMovie = item
            } else {
                selectedMovie = nil
                selectedMovieQueue = []
                playbackQueue = queue.isEmpty ? [item] : queue
                selectedItem = item
            }
        } else {
            activePlaybackSeries = nil
            activeSeriesDetails = nil
            activeSeasonNumber = nil
            playbackQueue = queue
            selectedSeries = nil
            selectedMovie = nil
            selectedMovieQueue = []
            selectedItem = item
        }
    }

    private func resumeHistoryEntry(_ entry: WatchHistoryEntry, startFromBeginning: Bool = false) {
        selectedPlaybackSection = entry.section
        playbackStartOverrideSeconds = startFromBeginning ? 0 : entry.resumeSeconds
        if entry.section == .series {
            activePlaybackSeries = entry.item
            activeSeasonNumber = entry.seasonNumber
            playbackQueue = []
            selectedItem = entry.playableItem
            loadSeriesQueueInBackground(for: entry.item)
        } else {
            activePlaybackSeries = nil
            activeSeriesDetails = nil
            activeSeasonNumber = nil
            playbackQueue = [entry.item]
            selectedItem = entry.item
        }
    }

    private func columns(for section: LibrarySection) -> [GridItem] {
        section == .live
            ? Array(repeating: GridItem(.flexible(), spacing: 20), count: 4)
            : [GridItem(.adaptive(minimum: 225, maximum: 275), spacing: 22)]
    }

    private var searchResults: some View {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let titles = trimmedQuery.isEmpty ? [] : matchingTitles
        let scopeBadge = selectedSection?.localizedName(in: activeLanguage) ?? t("All Titles")

        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 20) {
                Button {
                    showingSearchOverlay = false
                    searchText = ""
                } label: {
                    Label(t("Back"), systemImage: "chevron.left")
                        .font(.system(size: 25, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                LibrarySearchField(text: $searchText, prompt: searchPrompt, isFocused: $focusedSearchField) {
                    focusedSearchResultID = matchingTitles.first?.id
                }
                .frame(maxWidth: 780)

                Spacer(minLength: 12)

                HStack(spacing: 12) {
                    Text(scopeBadge)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(activeTheme.accent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(activeTheme.accent.opacity(0.16), in: Capsule())

                    if !trimmedQuery.isEmpty {
                        Text(tf("{1} titles", titles.count.formatted()))
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .focusSection()

            if trimmedQuery.isEmpty {
                let promptTiles = ZeroQueryDiscoveryEngine.quickPromptTiles(
                    tasteProfile: userStore.tasteProfile,
                    kidsMode: userStore.activeProfile.isKids
                )
                let discoveryTop = store.topTen(
                    sections: selectedSection.map { [$0] } ?? [.movies, .series],
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids,
                    tasteProfile: userStore.tasteProfile
                )
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(t("Instant Vibes & Studios"))
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.88))

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(promptTiles) { tile in
                                        let accent = Color(hex: tile.accentHex)
                                        Button {
                                            searchText = tile.query
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: tile.icon)
                                                    .font(.system(size: 20, weight: .bold))
                                                    .foregroundStyle(accent)
                                                Text(t(tile.label))
                                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white)
                                            }
                                            .padding(.horizontal, 22)
                                            .padding(.vertical, 14)
                                            .background(accent.opacity(0.16), in: Capsule())
                                            .overlay(Capsule().strokeBorder(accent.opacity(0.45), lineWidth: 1.2))
                                        }
                                        .buttonStyle(OzPillButtonStyle())
                                    }
                                }
                                .padding(.vertical, 10)
                                .padding(.horizontal, 6)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()

                        if !discoveryTop.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(t("Trending Across Your Library"))
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 255), spacing: 24)], spacing: 26) {
                                    ForEach(discoveryTop) { entry in
                                        Button {
                                            select(entry.item, in: entry.section, queue: discoveryTop.filter { $0.section == entry.section }.map(\.item))
                                        } label: {
                                            StreamCard(
                                                item: entry.item,
                                                section: entry.section,
                                                isFavourite: userStore.isFavourite(entry.item, in: entry.section),
                                                progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress,
                                                posterHeight: 280
                                            )
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                            }
                            .focusSection()
                        }
                    }
                    .padding(.vertical, 12)
                }
            } else {
                let liveProgramHits: [LiveBroadcastMatch] = (!trimmedQuery.isEmpty && (selectedSection == nil || selectedSection == .live))
                    ? store.searchLivePrograms(
                        query: trimmedQuery,
                        hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                        kidsMode: userStore.activeProfile.isKids,
                        limit: 18
                    )
                    : []
                if titles.isEmpty && liveProgramHits.isEmpty && store.isLoading {
                    ProgressView(t("Loading titles…"))
                        .font(.system(size: 25, weight: .medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.items.values.allSatisfy(\.isEmpty) {
                    ContentUnavailableView(
                        t("No categories available"),
                        systemImage: "magnifyingglass",
                        description: Text(store.message ?? t("Refresh your provider to reload its library."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if titles.isEmpty && liveProgramHits.isEmpty {
                    ContentUnavailableView(
                        t("No matching titles"),
                        systemImage: "magnifyingglass",
                        description: Text(t("Try a different search."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let effectiveSearchFilter: LibrarySection? = {
                        guard selectedSection == nil,
                              let filter = searchSectionFilter,
                              titles.contains(where: { $0.section == filter }) else { return nil }
                        return filter
                    }()
                    let activeSections: [LibrarySection] = effectiveSearchFilter.map { [$0] } ?? LibrarySection.allCases
                    VStack(alignment: .leading, spacing: 18) {
                        if selectedSection == nil && Set(titles.map(\.section)).count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    Button {
                                        searchSectionFilter = nil
                                    } label: {
                                        Text("\(t("All")) (\(titles.count))")
                                            .font(.system(size: 21, weight: .bold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: effectiveSearchFilter == nil ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))

                                    ForEach(LibrarySection.allCases) { sec in
                                        let count = titles.filter { $0.section == sec }.count
                                        if count > 0 {
                                            Button {
                                                searchSectionFilter = sec
                                            } label: {
                                                Text("\(sec.localizedName(in: activeLanguage)) (\(count))")
                                                    .font(.system(size: 21, weight: .semibold))
                                            }
                                            .buttonStyle(OzButtonStyle(variant: effectiveSearchFilter == sec ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                                        }
                                    }
                                }
                                .padding(.horizontal, 6)
                            }
                            .focusSection()
                        }

                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 28) {
                                if !liveProgramHits.isEmpty && (effectiveSearchFilter == nil || effectiveSearchFilter == .live) {
                                    VStack(alignment: .leading, spacing: 14) {
                                        HStack(spacing: 10) {
                                            Image(systemName: "dot.radiowaves.left.and.right")
                                                .foregroundStyle(.green)
                                            Text("Airing Live & Upcoming (\(liveProgramHits.count))")
                                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                        }
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            LazyHStack(spacing: 22) {
                                                ForEach(liveProgramHits) { match in
                                                    let hasAlert = userStore.hasReminder(for: match.program.id)
                                                    Button {
                                                        if match.isAiringNow {
                                                            showingSearchOverlay = false
                                                            select(match.channel, in: .live, queue: liveProgramHits.map(\.channel))
                                                        } else {
                                                            let url = resolvePlaybackURL(for: match.channel, section: .live)
                                                            userStore.toggleReminder(for: match.program, channel: match.channel, streamURL: url)
                                                        }
                                                    } label: {
                                                        TVLiveBroadcastMatchCard(match: match, hasAlert: hasAlert)
                                                    }
                                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.04, fillOnFocus: true))
                                                    .contextMenu {
                                                        Button {
                                                            showingSearchOverlay = false
                                                            select(match.channel, in: .live, queue: liveProgramHits.map(\.channel))
                                                        } label: {
                                                            Label("Watch Channel Live", systemImage: "play.fill")
                                                        }
                                                        if let vod = match.matchedVODMovie {
                                                            Button {
                                                                showingSearchOverlay = false
                                                                select(vod, in: .movies, queue: [vod])
                                                            } label: {
                                                                Label("Play On-Demand From Start", systemImage: "film.fill")
                                                            }
                                                        }
                                                        if !match.isAiringNow {
                                                            Button {
                                                                let url = resolvePlaybackURL(for: match.channel, section: .live)
                                                                userStore.toggleReminder(for: match.program, channel: match.channel, streamURL: url)
                                                            } label: {
                                                                Label(hasAlert ? "Cancel Alert" : "Alert When Starting", systemImage: hasAlert ? "bell.slash" : "bell.fill")
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            .padding(.vertical, 16)
                                            .padding(.horizontal, 10)
                                        }
                                        .scrollClipDisabled()
                                    }
                                    .focusSection()
                                }

                                ForEach(activeSections) { section in
                                let sectionResults = titles.filter { $0.section == section }
                            if !sectionResults.isEmpty {
                                VStack(alignment: .leading, spacing: 18) {
                                    Text(section.localizedName(in: activeLanguage))
                                        .font(.system(size: 32, weight: .bold, design: .rounded))
                                    LazyVGrid(columns: columns(for: section), spacing: 22) {
                                        ForEach(sectionResults) { result in
                                            let sectionQueue = sectionResults.map(\.item)
                                            let favourited = userStore.isFavourite(result.item, in: result.section)
                                            Button {
                                                select(result.item, in: result.section, queue: sectionQueue)
                                            } label: {
                                                VStack(spacing: 10) {
                                                    StreamCard(
                                                        item: result.item,
                                                        section: result.section,
                                                        isFavourite: favourited,
                                                        progress: userStore.historyEntry(for: result.item.id, in: result.section)?.progress,
                                                        downloadProgress: downloadManager.activeJob(section: result.section, itemID: result.item.id)?.progress,
                                                        isDownloaded: downloadManager.isDownloaded(section: result.section, itemID: result.item.id)
                                                    )
                                                    if let category = store.categories[section]?.first(where: { $0.id == result.item.categoryID }) {
                                                        Text(category.name)
                                                            .font(.system(size: 22, weight: .medium))
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(1)
                                                            .frame(maxWidth: .infinity)
                                                    }
                                                }
                                                .accessibilityElement(children: .combine)
                                            }
                                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                            .contextMenu {
                                                Button {
                                                    toggleFavourite(result.item, in: result.section)
                                                } label: {
                                                    Label(
                                                        favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                                                        systemImage: favourited ? "heart.slash" : "heart"
                                                    )
                                                }
                                                if result.section == .movies || result.section == .series {
                                                    let savedLater = userStore.isWatchLater(result.item, in: result.section)
                                                    Button {
                                                        toggleWatchLater(result.item, in: result.section)
                                                    } label: {
                                                        Label(
                                                            savedLater ? t("Remove from Watch Later") : t("Watch Later"),
                                                            systemImage: savedLater ? "bookmark.slash" : "bookmark"
                                                        )
                                                    }
                                                }
                                                if result.section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: result.item.id) {
                                                    Button {
                                                        startDownload(result.item, in: .movies)
                                                    } label: {
                                                        Label(t("Download"), systemImage: "arrow.down.circle")
                                                    }
                                                }
                                                Button {
                                                    markAlreadyWatched(result.item, in: result.section)
                                                } label: {
                                                    Label(t("Already Watched"), systemImage: "checkmark.circle")
                                                }
                                                Button(role: .destructive) {
                                                    dismissRecommendation(result.item, in: result.section)
                                                } label: {
                                                    Label(t("Not Interested"), systemImage: "hand.thumbsdown")
                                                }
                                            }
                                            .focused($focusedSearchResultID, equals: result.id)
                                        }
                                    }
                                }
                                .focusSection()
                            }
                        }
                    }
                    .padding(14)
                }
                }
                }
            }
        }
        .padding(.horizontal, 54)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background)
        .onAppear {
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DispatchQueue.main.async {
                    focusedSearchField = true
                }
            }
        }
    }

    private var homeScreen: some View {
        let continueEntries = appSettings.showContinueWatchingOnHome ? userStore.continueWatching : []
        let hasContinueWatching = !continueEntries.isEmpty
        let watchLaterEntries = userStore.watchLater
        let hubs = store.smartHubs(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let newAlerts = userStore.newEpisodeAlerts
        let pickedRecs = userStore.recommendations.pickedForYou
        let becauseRecs = userStore.recommendations.becauseYouWatched
        let homeTopTen = store.topTen(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let editorialShelves = store.editorialShelves(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let showPersonalizeBanner = !userStore.tasteProfile.hasCompletedOnboarding
            && !userStore.tasteProfile.dismissedOnboardingBanner
            && !userStore.tasteProfile.hasAnyPreferences
            && !store.items.values.allSatisfy(\.isEmpty)
        let recentMovies = pickedRecs.isEmpty ? store.homeRecentMovies(limit: 14) : []

        return VStack(spacing: 0) {
            // Dynamic Living Focus Stage (Netflix / Apple TV+ / Max): morphs to whichever card is focused below
            TVLivingFocusStage(
                focused: focusedStageItem ?? defaultStageItem(continueEntries: continueEntries, pickedRecs: pickedRecs, recentMovies: recentMovies),
                store: store,
                credentials: credentials,
                tasteProfile: userStore.tasteProfile,
                ambientColor: $ambientStageColor
            )

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    if !newAlerts.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Image(systemName: "sparkles.tv.fill").foregroundStyle(.green)
                                Text(t("New Episodes"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(newAlerts) { alert in
                                        if let seriesItem = (store.items[.series] ?? []).first(where: { $0.id == alert.seriesID })
                                            ?? userStore.watchHistory.first(where: { $0.item.id == alert.seriesID })?.item {
                                            Button {
                                                selectedSeries = seriesItem
                                            } label: {
                                                HStack(spacing: 16) {
                                                    OzResilientImage(urls: [seriesItem.artwork, seriesItem.backdrop], contentMode: .fill) {
                                                        Color.white.opacity(0.08)
                                                    }
                                                    .frame(width: 78, height: 112)
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        Text("+\(alert.newCount) \(t("NEW"))")
                                                            .font(.system(size: 14, weight: .heavy))
                                                            .foregroundStyle(.black)
                                                            .padding(.horizontal, 10)
                                                            .padding(.vertical, 4)
                                                            .background(Color.green, in: Capsule())
                                                        Text(alert.seriesName)
                                                            .font(.system(size: 22, weight: .bold, design: .rounded))
                                                            .foregroundStyle(.white)
                                                            .lineLimit(2)
                                                        Text("\(alert.latestEpisodeCount) \(t("Episodes"))")
                                                            .font(.system(size: 17, weight: .medium))
                                                            .foregroundStyle(.white.opacity(0.68))
                                                    }
                                                }
                                                .padding(14)
                                                .frame(width: 360, alignment: .leading)
                                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                            }
                                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05))
                                            .focused($focusedHomeTarget, equals: .recommendation("newep-\(alert.seriesID)"))
                                        }
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if hasContinueWatching {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t("Up Next"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                                Text(tf(continueEntries.count == 1 ? "{1} title" : "{1} titles", continueEntries.count.formatted()))
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                            }

                            ScrollViewReader { proxy in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 24) {
                                        ForEach(continueEntries.prefix(12)) { entry in
                                            wideUpNextButton(entry)
                                                .focused($focusedHomeTarget, equals: .continueWatching(entry.id))
                                                .id(entry.id)
                                        }
                                    }
                                    .padding(.vertical, 22)
                                    .padding(.horizontal, 18)
                                }
                                .scrollClipDisabled()
                                .onAppear {
                                    if case let .continueWatching(entryID) = lastFocusedHomeTarget {
                                        proxy.scrollTo(entryID, anchor: .center)
                                    }
                                }
                            }
                        }
                        .focusSection()
                    }

                    let homeLiveNow = store.liveOnNowShelves(
                        hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                        kidsMode: userStore.activeProfile.isKids,
                        tasteProfile: userStore.tasteProfile,
                        limit: 14
                    )
                    if !homeLiveNow.sportsNow.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Image(systemName: "sportscourt.fill").foregroundStyle(.green)
                                Text("Live Sports Right Now")
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(homeLiveNow.sportsNow) { match in
                                        Button {
                                            select(match.channel, in: .live, queue: homeLiveNow.sportsNow.map(\.channel))
                                        } label: {
                                            TVLiveBroadcastMatchCard(match: match, hasAlert: false)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.04, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 18)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !homeLiveNow.moviesNow.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Image(systemName: "film.stack.fill").foregroundStyle(activeTheme.accent)
                                Text("Movies On TV Right Now")
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(homeLiveNow.moviesNow) { match in
                                        Button {
                                            select(match.channel, in: .live, queue: homeLiveNow.moviesNow.map(\.channel))
                                        } label: {
                                            TVLiveBroadcastMatchCard(match: match, hasAlert: false)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.04, fillOnFocus: true))
                                        .contextMenu {
                                            Button {
                                                select(match.channel, in: .live, queue: homeLiveNow.moviesNow.map(\.channel))
                                            } label: {
                                                Label("Watch Live Channel", systemImage: "play.fill")
                                            }
                                            if let vod = match.matchedVODMovie {
                                                Button {
                                                    select(vod, in: .movies, queue: [vod])
                                                } label: {
                                                    Label("Play On-Demand From Start", systemImage: "film.fill")
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 18)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    // OzOTV 3.0: Netflix / Max Sculpted "Top 10 in Your Library"
                    if !homeTopTen.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t("Top 10 in Your Library"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 26) {
                                    ForEach(homeTopTen) { entry in
                                        let focusKey = "top10-\(entry.section.id)-\(entry.item.id)"
                                        let sameSecQueue = homeTopTen.filter { $0.section == entry.section }.map(\.item)
                                        Button {
                                            lastFocusedHomeTarget = .recommendation(focusKey)
                                            select(entry.item, in: entry.section, queue: sameSecQueue)
                                        } label: {
                                            TVTopTenCard(
                                                entry: entry,
                                                isFavourite: userStore.isFavourite(entry.item, in: entry.section)
                                            )
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05))
                                        .focused($focusedHomeTarget, equals: .recommendation(focusKey))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    // Phase B: Disney+-Style Smart Visual Hubs
                    if !hubs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t("Browse by Hub"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(hubs) { match in
                                        Button {
                                            selectedSmartHub = match
                                        } label: {
                                            SmartHubTile(hub: match.hub, count: match.count)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.05))
                                        .focused($focusedHomeTarget, equals: .recommendation("hub-\(match.hub.id)"))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !pickedRecs.isEmpty {
                        let pickedTitle = userStore.activeProfile.id == UserProfile.defaultID
                            ? t("Picked for You")
                            : tf("Picked for {1}", userStore.activeProfile.name)
                        recommendationShelf(title: pickedTitle, items: pickedRecs, keyPrefix: "picked")
                    }

                    if !becauseRecs.isEmpty, let anchorTitle = userStore.recommendations.becauseYouWatchedTitle {
                        let shelfTitle = userStore.recommendations.becauseIsFavourite
                            ? tf("Because You Liked {1}", anchorTitle)
                            : tf("Because You Watched {1}", anchorTitle)
                        recommendationShelf(title: shelfTitle, items: becauseRecs, keyPrefix: "because")
                    }

                    // OzOTV 3.0: Editorial Micro-Collections (Critically Acclaimed, 4K Cinema, Fresh Releases)
                    ForEach(editorialShelves.prefix(3)) { shelf in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Label(t(shelf.title), systemImage: shelf.icon)
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                if let sub = shelf.subtitle {
                                    Text(t(sub))
                                        .font(.system(size: 19, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.58))
                                }
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 24) {
                                    ForEach(Array(shelf.items.enumerated()), id: \.offset) { _, pair in
                                        let focusKey = "ed-\(shelf.id)-\(pair.section.id)-\(pair.item.id)"
                                        let queue = shelf.items.filter { $0.section == pair.section }.map(\.item)
                                        let fav = userStore.isFavourite(pair.item, in: pair.section)
                                        Button {
                                            lastFocusedHomeTarget = .recommendation(focusKey)
                                            select(pair.item, in: pair.section, queue: queue)
                                        } label: {
                                            StreamCard(
                                                item: pair.item,
                                                section: pair.section,
                                                isFavourite: fav,
                                                progress: userStore.historyEntry(for: pair.item.id, in: pair.section)?.progress,
                                                downloadProgress: downloadManager.activeJob(section: pair.section, itemID: pair.item.id)?.progress,
                                                isDownloaded: downloadManager.isDownloaded(section: pair.section, itemID: pair.item.id),
                                                posterHeight: 265
                                            )
                                            .frame(width: 200)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                        .focused($focusedHomeTarget, equals: .recommendation(focusKey))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !recentMovies.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t("Movies"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                                Button(t("See All")) {
                                    selectedSection = .movies
                                    selectedCategoryID = nil
                                }
                                .font(.system(size: 20, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 12, horizontalPadding: 16, verticalPadding: 8))
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 24) {
                                    ForEach(recentMovies) { group in
                                        let favourited = userStore.isFavourite(group.primary, in: .movies)
                                        Button {
                                            select(group.primary, in: .movies, queue: recentMovies.map(\.primary))
                                        } label: {
                                            StreamCard(
                                                item: group.primary,
                                                section: .movies,
                                                isFavourite: favourited,
                                                progress: userStore.historyEntry(for: group.primary.id, in: .movies)?.progress,
                                                downloadProgress: downloadManager.activeJob(section: .movies, itemID: group.primary.id)?.progress,
                                                isDownloaded: downloadManager.isDownloaded(section: .movies, itemID: group.primary.id),
                                                posterHeight: 265
                                            )
                                            .frame(width: 200)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                        .focused($focusedHomeTarget, equals: .recommendation("movie-\(group.primary.id)"))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if showPersonalizeBanner {
                        HStack(spacing: 24) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(activeTheme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(userStore.activeProfile.id == UserProfile.defaultID ? t("Personalize Your Feed") : tf("Personalize {1}'s Feed", userStore.activeProfile.name))
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Text(t("Set up languages, genres, moods, quality bar & studio picks for this profile"))
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 16)
                            Button {
                                showingTasteOnboarding = true
                            } label: {
                                Label(t("Personalize"), systemImage: "sparkles")
                                    .font(.system(size: 22, weight: .bold))
                            }
                            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))

                            Button(t("Maybe Later")) {
                                userStore.dismissOnboardingBanner()
                            }
                            .font(.system(size: 21, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color(red: 0.08, green: 0.12, blue: 0.20).opacity(0.92))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .stroke(activeTheme.accent.opacity(0.35), lineWidth: 1.4)
                                )
                        )
                        .focusSection()
                    }

                if !watchLaterEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Label(t("Watch Later"), systemImage: "bookmark.fill")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                            Spacer()
                            Text(tf(watchLaterEntries.count == 1 ? "{1} title" : "{1} titles", watchLaterEntries.count.formatted()))
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 24) {
                                ForEach(watchLaterEntries) { entry in
                                    let favourited = userStore.isFavourite(entry.item, in: entry.section)
                                    let sectionQueue = watchLaterEntries.filter { $0.section == entry.section }.map(\.item)
                                    Button {
                                        lastFocusedHomeTarget = .watchLater(entry.id)
                                        select(entry.item, in: entry.section, queue: sectionQueue)
                                    } label: {
                                        StreamCard(
                                            item: entry.item,
                                            section: entry.section,
                                            isFavourite: favourited,
                                            progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress,
                                            downloadProgress: downloadManager.activeJob(section: entry.section, itemID: entry.item.id)?.progress,
                                            isDownloaded: downloadManager.isDownloaded(section: entry.section, itemID: entry.item.id),
                                            posterHeight: 285
                                        )
                                        .frame(width: 215)
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    .focused($focusedHomeTarget, equals: .watchLater(entry.id))
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            toggleWatchLater(entry.item, in: entry.section)
                                        } label: {
                                            Label(t("Remove from Watch Later"), systemImage: "bookmark.slash")
                                        }
                                        Button {
                                            toggleFavourite(entry.item, in: entry.section)
                                        } label: {
                                            Label(
                                                favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                                                systemImage: favourited ? "heart.slash" : "heart"
                                            )
                                        }
                                        if entry.section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: entry.item.id) {
                                            Button {
                                                startDownload(entry.item, in: .movies)
                                            } label: {
                                                Label(t("Download"), systemImage: "arrow.down.circle")
                                            }
                                        }
                                        Button {
                                            markAlreadyWatched(entry.item, in: entry.section)
                                        } label: {
                                            Label(t("Already Watched"), systemImage: "checkmark.circle")
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 22)
                            .padding(.horizontal, 18)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()
                }

                if downloadManager.hasAnyItems {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center) {
                            Label(t("Downloads"), systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                            if downloadManager.totalStorageBytes > 0 {
                                Text(downloadManager.formattedTotalStorage)
                                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                                    .foregroundStyle(activeTheme.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(activeTheme.accent.opacity(0.16), in: Capsule())
                            }
                            Spacer()
                            Button(t("Downloads")) {
                                showingDownloads = true
                            }
                            .font(.system(size: 20, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 12, horizontalPadding: 18, verticalPadding: 8))
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 24) {
                                ForEach(downloadManager.activeJobs) { job in
                                    Button {
                                        showingDownloads = true
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            StreamCard(
                                                item: job.parentSeries ?? job.item,
                                                section: job.section,
                                                isFavourite: false,
                                                progress: nil,
                                                downloadProgress: job.progress,
                                                posterHeight: 285
                                            )
                                            let statusLabel: String = switch job.state {
                                            case .queued: t("Queued")
                                            case .downloading: "\(t("Downloading")) \(Int(job.progress * 100))%"
                                            case .paused: "\(t("Paused")) · \(Int(job.progress * 100))%"
                                            case .failed: t("Download Failed")
                                            }
                                            Text(statusLabel)
                                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                                .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                                                .lineLimit(1)
                                                .padding(.horizontal, 8)
                                                .padding(.bottom, 6)
                                        }
                                        .frame(width: 215)
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    .focused($focusedHomeTarget, equals: .downloadItem("job-\(job.id)"))
                                    .contextMenu {
                                        if job.state == .paused {
                                            Button {
                                                downloadManager.resumeDownload(id: job.id)
                                            } label: {
                                                Label(t("Resume"), systemImage: "play.circle")
                                            }
                                        } else if job.state == .downloading || job.state == .queued {
                                            Button {
                                                downloadManager.pauseDownload(id: job.id)
                                            } label: {
                                                Label(t("Pause"), systemImage: "pause.circle")
                                            }
                                        }
                                        Button(role: .destructive) {
                                            downloadManager.cancelDownload(id: job.id)
                                        } label: {
                                            Label(t("Cancel Download"), systemImage: "xmark.circle")
                                        }
                                    }
                                }

                                ForEach(downloadManager.downloads) { entry in
                                    Button {
                                        lastFocusedHomeTarget = .downloadItem(entry.id)
                                        playDownloadedItem(entry)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            StreamCard(
                                                item: entry.section == .series ? StreamItem(
                                                    id: entry.item.id,
                                                    name: entry.displayTitle,
                                                    artwork: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork ?? entry.parentSeries?.artwork
                                                ) : StreamItem(
                                                    id: entry.item.id,
                                                    name: entry.item.name,
                                                    artwork: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork
                                                ),
                                                section: entry.section,
                                                isFavourite: false,
                                                progress: userStore.historyEntry(for: (entry.parentSeries ?? entry.item).id, in: entry.section)?.progress,
                                                posterHeight: 285
                                            )
                                            Text("\(t("Offline")) · \(entry.formattedSize)")
                                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                                .foregroundStyle(.green)
                                                .lineLimit(1)
                                                .padding(.horizontal, 8)
                                                .padding(.bottom, 6)
                                        }
                                        .frame(width: 215)
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    .focused($focusedHomeTarget, equals: .downloadItem(entry.id))
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            downloadManager.deleteDownload(id: entry.id)
                                        } label: {
                                            Label(t("Delete Download"), systemImage: "trash")
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 22)
                            .padding(.horizontal, 18)
                        }
                        .scrollClipDisabled()
                    }
                    .focusSection()
                }
            }
            .padding(.horizontal, 44)
            .padding(.top, 10)
            .padding(.bottom, 48)
        }
        .focusSection()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .focusSection()
        .onChange(of: focusedHomeTarget) { _, newValue in
            guard let newValue else { return }
            lastFocusedHomeTarget = newValue
            // Debounce stage updates during fast remote scrolling so focus transitions stay instant (60fps)
            stageFocusDebounceTask?.cancel()
            stageFocusDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
                updateFocusedStage(for: newValue)
            }
        }
        .onAppear {
            let fallbackTarget: HomeFocusTarget? = {
                if let firstCW = continueEntries.first { return .continueWatching(firstCW.id) }
                if let firstPicked = pickedRecs.first { return .recommendation("picked-\(firstPicked.id)") }
                if let firstHub = hubs.first { return .recommendation("hub-\(firstHub.hub.id)") }
                if let firstMovie = recentMovies.first { return .recommendation("movie-\(firstMovie.primary.id)") }
                return nil
            }()
            let target = lastFocusedHomeTarget ?? fallbackTarget
            if let target {
                updateFocusedStage(for: target)
                DispatchQueue.main.async {
                    focusedHomeTarget = target
                }
            }
        }
    }

    private func defaultStageItem(
        continueEntries: [WatchHistoryEntry],
        pickedRecs: [RecommendationItem],
        recentMovies: [StackedStreamGroup]
    ) -> FocusedStageItem? {
        if let first = continueEntries.first {
            return FocusedStageItem(
                section: first.section,
                item: first.item,
                subtitle: first.subtitle,
                sourceCount: store.cachedVariantCount(for: first.item, in: first.section),
                hasNewEpisode: userStore.newEpisodeAlert(for: first.item.id) != nil,
                progress: first.progress
            )
        }
        if let rec = pickedRecs.first {
            return FocusedStageItem(
                section: rec.section,
                item: rec.item,
                subtitle: t(rec.reason),
                sourceCount: store.cachedVariantCount(for: rec.item, in: rec.section),
                hasNewEpisode: userStore.newEpisodeAlert(for: rec.item.id) != nil,
                progress: userStore.historyEntry(for: rec.item.id, in: rec.section)?.progress
            )
        }
        if let group = recentMovies.first {
            return FocusedStageItem(
                section: .movies,
                item: group.primary,
                subtitle: nil,
                sourceCount: group.variants.count,
                hasNewEpisode: false,
                progress: nil
            )
        }
        return nil
    }

    private func updateFocusedStage(for target: HomeFocusTarget) {
        switch target {
        case .continueWatching(let entryID):
            if let entry = userStore.continueWatching.first(where: { $0.id == entryID }) {
                focusedStageItem = FocusedStageItem(
                    section: entry.section,
                    item: entry.item,
                    subtitle: entry.subtitle,
                    sourceCount: store.cachedVariantCount(for: entry.item, in: entry.section),
                    hasNewEpisode: userStore.newEpisodeAlert(for: entry.item.id) != nil,
                    progress: entry.progress
                )
            }
        case .watchLater(let entryID):
            if let entry = userStore.watchLater.first(where: { $0.id == entryID }) {
                focusedStageItem = FocusedStageItem(
                    section: entry.section,
                    item: entry.item,
                    subtitle: t("Watch Later"),
                    sourceCount: store.cachedVariantCount(for: entry.item, in: entry.section),
                    hasNewEpisode: userStore.newEpisodeAlert(for: entry.item.id) != nil,
                    progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress
                )
            }
        case .downloadItem(let dlID):
            if let entry = downloadManager.downloads.first(where: { $0.id == dlID }) {
                let targetItem = entry.parentSeries ?? entry.item
                focusedStageItem = FocusedStageItem(
                    section: entry.section,
                    item: targetItem,
                    subtitle: "\(t("Offline")) · \(entry.formattedSize)",
                    sourceCount: 1,
                    hasNewEpisode: false,
                    progress: userStore.historyEntry(for: targetItem.id, in: entry.section)?.progress
                )
            }
        case .recommendation(let key):
            if key.hasPrefix("picked-") {
                let id = String(key.dropFirst("picked-".count))
                if let rec = userStore.recommendations.pickedForYou.first(where: { $0.id == id }) {
                    focusedStageItem = FocusedStageItem(
                        section: rec.section,
                        item: rec.item,
                        subtitle: t(rec.reason),
                        sourceCount: store.cachedVariantCount(for: rec.item, in: rec.section),
                        hasNewEpisode: userStore.newEpisodeAlert(for: rec.item.id) != nil,
                        progress: userStore.historyEntry(for: rec.item.id, in: rec.section)?.progress
                    )
                }
            } else if key.hasPrefix("because-") {
                let id = String(key.dropFirst("because-".count))
                if let rec = userStore.recommendations.becauseYouWatched.first(where: { $0.id == id }) {
                    focusedStageItem = FocusedStageItem(
                        section: rec.section,
                        item: rec.item,
                        subtitle: t(rec.reason),
                        sourceCount: store.cachedVariantCount(for: rec.item, in: rec.section),
                        hasNewEpisode: userStore.newEpisodeAlert(for: rec.item.id) != nil,
                        progress: userStore.historyEntry(for: rec.item.id, in: rec.section)?.progress
                    )
                }
            } else if key.hasPrefix("hub-") {
                let hubID = String(key.dropFirst("hub-".count))
                let hubs = store.smartHubs(hiddenCategoryKeys: userStore.hiddenCategoryKeys, kidsMode: userStore.activeProfile.isKids, tasteProfile: userStore.tasteProfile)
                if let hub = hubs.first(where: { $0.hub.id == hubID }), let lead = hub.items.first {
                    focusedStageItem = FocusedStageItem(
                        section: lead.section,
                        item: lead.item,
                        subtitle: "\(hub.hub.title) · \(tf("{1} titles", hub.count.formatted()))",
                        sourceCount: 1,
                        hasNewEpisode: false,
                        progress: nil
                    )
                }
            } else if key.hasPrefix("movie-") {
                let id = String(key.dropFirst("movie-".count))
                if let group = store.homeRecentMovies(limit: 14).first(where: { $0.primary.id == id }) {
                    focusedStageItem = FocusedStageItem(
                        section: .movies,
                        item: group.primary,
                        subtitle: nil,
                        sourceCount: group.variants.count,
                        hasNewEpisode: false,
                        progress: userStore.historyEntry(for: group.primary.id, in: .movies)?.progress
                    )
                }
            } else if key.hasPrefix("newep-") {
                let id = String(key.dropFirst("newep-".count))
                if let item = (store.items[.series] ?? []).first(where: { $0.id == id }) {
                    let alert = userStore.newEpisodeAlert(for: id)
                    focusedStageItem = FocusedStageItem(
                        section: .series,
                        item: item,
                        subtitle: alert.map { "+\($0.newCount) \(t("New Episodes"))" },
                        sourceCount: 1,
                        hasNewEpisode: true,
                        progress: nil
                    )
                }
            } else if key.hasPrefix("top10-") {
                let rest = String(key.dropFirst("top10-".count))
                let parts = rest.split(separator: "-", maxSplits: 1).map(String.init)
                if parts.count == 2, let sec = LibrarySection.allCases.first(where: { $0.id == parts[0] }),
                   let item = (store.items[sec] ?? []).first(where: { $0.id == parts[1] }) {
                    focusedStageItem = FocusedStageItem(
                        section: sec,
                        item: item,
                        subtitle: t("Top 10 in Your Library"),
                        sourceCount: store.cachedVariantCount(for: item, in: sec),
                        hasNewEpisode: userStore.newEpisodeAlert(for: item.id) != nil,
                        progress: userStore.historyEntry(for: item.id, in: sec)?.progress
                    )
                }
            } else if key.hasPrefix("ed-") {
                let parts = key.split(separator: "-").map(String.init)
                if let secIdx = parts.lastIndex(where: { s in LibrarySection.allCases.contains(where: { $0.id == s }) }),
                   secIdx + 1 < parts.count,
                   let sec = LibrarySection.allCases.first(where: { $0.id == parts[secIdx] }) {
                    let itemID = parts[(secIdx + 1)...].joined(separator: "-")
                    if let item = (store.items[sec] ?? []).first(where: { $0.id == itemID }) {
                        focusedStageItem = FocusedStageItem(
                            section: sec,
                            item: item,
                            subtitle: store.categoryName(for: item, in: sec),
                            sourceCount: store.cachedVariantCount(for: item, in: sec),
                            hasNewEpisode: userStore.newEpisodeAlert(for: item.id) != nil,
                            progress: userStore.historyEntry(for: item.id, in: sec)?.progress
                        )
                    }
                }
            }
        }
    }

    private var myStuffScreen: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 32) {
                HStack(spacing: 18) {
                    Text(t("My Stuff"))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                    Spacer()
                    Button {
                        showingMyStuff = false
                        showingFavourites = true
                    } label: {
                        Label("\(t("Favourites")) (\(userStore.favourites.count))", systemImage: "heart.fill")
                            .font(.system(size: 21, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 11))

                    Button {
                        showingMyStuff = false
                        showingDownloads = true
                    } label: {
                        Label("\(t("Downloads")) (\(downloadManager.downloads.count))", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 21, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 11))
                }
                .focusSection()

                if userStore.favourites.isEmpty && userStore.watchLater.isEmpty && downloadManager.downloads.isEmpty {
                    ContentUnavailableView(
                        t("Your library is empty"),
                        systemImage: "bookmark.fill",
                        description: Text(t("Add Favourites, Watch Later titles, or Offline Downloads to see them all here."))
                    )
                    .frame(maxWidth: .infinity, minHeight: 420)
                } else {
                    if !userStore.watchLater.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Watch Later")).font(.system(size: 30, weight: .bold, design: .rounded))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 24) {
                                    ForEach(userStore.watchLater) { entry in
                                        let queue = userStore.watchLater.filter { $0.section == entry.section }.map(\.item)
                                        Button {
                                            select(entry.item, in: entry.section, queue: queue)
                                        } label: {
                                            StreamCard(
                                                item: entry.item,
                                                section: entry.section,
                                                isFavourite: userStore.isFavourite(entry.item, in: entry.section),
                                                progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress,
                                                posterHeight: 270
                                            )
                                            .frame(width: 205)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !userStore.favourites.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Favourites")).font(.system(size: 30, weight: .bold, design: .rounded))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 24) {
                                    ForEach(userStore.favourites.prefix(20)) { fav in
                                        let queue = userStore.favourites.filter { $0.section == fav.section }.map(\.item)
                                        Button {
                                            select(fav.item, in: fav.section, queue: queue)
                                        } label: {
                                            StreamCard(
                                                item: fav.item,
                                                section: fav.section,
                                                isFavourite: true,
                                                progress: userStore.historyEntry(for: fav.item.id, in: fav.section)?.progress,
                                                posterHeight: fav.section == .live ? 165 : 270
                                            )
                                            .frame(width: fav.section == .live ? 260 : 205)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !downloadManager.downloads.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(t("Downloads")).font(.system(size: 30, weight: .bold, design: .rounded))
                                Spacer()
                                Text(downloadManager.formattedTotalStorage)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(activeTheme.accent)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 24) {
                                    ForEach(downloadManager.downloads.prefix(16)) { entry in
                                        Button {
                                            playDownloadedItem(entry)
                                        } label: {
                                            StreamCard(
                                                item: StreamItem(
                                                    id: entry.item.id,
                                                    name: entry.displayTitle,
                                                    artwork: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork ?? entry.parentSeries?.artwork
                                                ),
                                                section: entry.section,
                                                isFavourite: false,
                                                isDownloaded: true,
                                                posterHeight: 270
                                            )
                                            .frame(width: 205)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 22)
                                .padding(.horizontal, 18)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }
                }
            }
            .padding(.horizontal, 44)
            .padding(.top, showsCollapsibleSidebar ? 94 : 32)
            .padding(.bottom, 32)
        }
    }

    @ViewBuilder
    private func recommendationShelf(
        title: String,
        items: [RecommendationItem],
        keyPrefix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer()
                Text(tf(items.count == 1 ? "{1} title" : "{1} titles", items.count.formatted()))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(items) { rec in
                        let focusKey = "\(keyPrefix)-\(rec.id)"
                        let favourited = userStore.isFavourite(rec.item, in: rec.section)
                        let sectionQueue = items.filter { $0.section == rec.section }.map(\.item)
                        Button {
                            lastFocusedHomeTarget = .recommendation(focusKey)
                            select(rec.item, in: rec.section, queue: sectionQueue)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                StreamCard(
                                    item: rec.item,
                                    section: rec.section,
                                    isFavourite: favourited,
                                    progress: nil,
                                    downloadProgress: downloadManager.activeJob(section: rec.section, itemID: rec.item.id)?.progress,
                                    isDownloaded: downloadManager.isDownloaded(section: rec.section, itemID: rec.item.id),
                                    posterHeight: 265
                                )
                                HStack(spacing: 6) {
                                    Text(t(rec.reason))
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .foregroundStyle(activeTheme.accent)
                                        .lineLimit(1)
                                    if let rating = TopShelfEntry.formatRating(rec.item.rating) {
                                        Text("· ★ \(rating)")
                                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.yellow.opacity(0.9))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(width: 200)
                        }
                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                        .focused($focusedHomeTarget, equals: .recommendation(focusKey))
                        .contextMenu {
                            let savedLater = userStore.isWatchLater(rec.item, in: rec.section)
                            Button {
                                userStore.recordTasteReaction(item: rec.item, section: rec.section, reaction: .loved, mediaInfo: store.mediaInfoCache[rec.id])
                                userStore.enrichLovedTitlesInBackground(items: [(rec.section, rec.item)], store: store, credentials: credentials)
                                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
                            } label: {
                                Label(t("Loved it"), systemImage: "sparkles")
                            }
                            Button {
                                toggleFavourite(rec.item, in: rec.section)
                            } label: {
                                Label(
                                    favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                                    systemImage: favourited ? "heart.slash" : "heart"
                                )
                            }
                            Button {
                                toggleWatchLater(rec.item, in: rec.section)
                            } label: {
                                Label(
                                    savedLater ? t("Remove from Watch Later") : t("Watch Later"),
                                    systemImage: savedLater ? "bookmark.slash" : "bookmark"
                                )
                            }
                            if rec.section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: rec.item.id) {
                                Button {
                                    startDownload(rec.item, in: .movies)
                                } label: {
                                    Label(t("Download"), systemImage: "arrow.down.circle")
                                }
                            }
                            Button {
                                markAlreadyWatched(rec.item, in: rec.section)
                            } label: {
                                Label(t("Already Watched"), systemImage: "checkmark.circle")
                            }
                            Button(role: .destructive) {
                                dismissRecommendation(rec.item, in: rec.section)
                            } label: {
                                Label(t("Not Interested"), systemImage: "hand.thumbsdown")
                            }
                        }
                    }
                }
                .padding(.vertical, 22)
                .padding(.horizontal, 18)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    @ViewBuilder
    private func wideUpNextButton(_ entry: WatchHistoryEntry) -> some View {
        let favourited = userStore.isFavourite(entry.item, in: entry.section)
        Button {
            lastFocusedHomeTarget = .continueWatching(entry.id)
            resumeHistoryEntry(entry)
        } label: {
            TVWideUpNextCard(entry: entry, isFavourite: favourited)
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.04))
        .contextMenu {
            if entry.resumeSeconds > 0 {
                Button {
                    resumeHistoryEntry(entry, startFromBeginning: true)
                } label: {
                    Label(t("Start from Beginning"), systemImage: "gobackward")
                }
            }
            if entry.section == .series {
                Button {
                    activePlaybackSeries = entry.item
                    selectedSeries = entry.item
                } label: {
                    Label(t("View All Episodes"), systemImage: "tv")
                }
            }
            Button {
                toggleFavourite(entry.item, in: entry.section)
            } label: {
                Label(
                    favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                    systemImage: favourited ? "heart.slash" : "heart"
                )
            }
            Button {
                markAlreadyWatched(entry.item, in: entry.section)
            } label: {
                Label(t("Already Watched"), systemImage: "checkmark.circle")
            }
            Button(role: .destructive) {
                userStore.hideFromContinueWatching(entry, playbackURLProvider: resolvePlaybackURL)
            } label: {
                Label(t("Remove from Continue Watching"), systemImage: "eye.slash")
            }
        }
    }

    @ViewBuilder
    private func historyEntryButton(_ entry: WatchHistoryEntry, posterHeight: CGFloat = 330) -> some View {
        let favourited = userStore.isFavourite(entry.item, in: entry.section)
        Button {
            lastFocusedHomeTarget = .continueWatching(entry.id)
            resumeHistoryEntry(entry)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                StreamCard(
                    item: entry.item,
                    section: entry.section,
                    isFavourite: favourited,
                    progress: entry.progress ?? 0.06,
                    posterHeight: posterHeight
                )
                    Text(entry.subtitle)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
            .contextMenu {
            if entry.resumeSeconds > 0 {
                Button {
                    resumeHistoryEntry(entry, startFromBeginning: true)
                } label: {
                    Label(t("Start from Beginning"), systemImage: "gobackward")
                }
            }
            if entry.section == .series {
                Button {
                    activePlaybackSeries = entry.item
                    selectedSeries = entry.item
                } label: {
                    Label(t("View All Episodes"), systemImage: "tv")
                }
            }
            Button {
                toggleFavourite(entry.item, in: entry.section)
            } label: {
                Label(
                    favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                    systemImage: favourited ? "heart.slash" : "heart"
                )
            }
            Button {
                markAlreadyWatched(entry.item, in: entry.section)
            } label: {
                Label(t("Already Watched"), systemImage: "checkmark.circle")
            }
            Button(role: .destructive) {
                userStore.hideFromContinueWatching(entry, playbackURLProvider: resolvePlaybackURL)
            } label: {
                Label(t("Remove from Continue Watching"), systemImage: "eye.slash")
            }
        }
    }

    private var favouritesScreen: some View {
        let favouriteEntries = userStore.favourites

        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 18) {
                Button {
                    showingFavourites = false
                } label: {
                    Label(t("Home"), systemImage: "chevron.left")
                        .font(.system(size: 26, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                Text(t("Favourites"))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .lineLimit(1)

                Spacer()

                Text(tf(favouriteEntries.count == 1 ? "{1} title" : "{1} titles", favouriteEntries.count.formatted()))
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .focusSection()

            if favouriteEntries.isEmpty {
                ContentUnavailableView(
                    t("No favourites yet"),
                    systemImage: "heart.fill",
                    description: Text(t("Tap the heart button in the player or series view, or press and hold Select on any title."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let effectiveFavFilter: LibrarySection? = {
                    guard let filter = favouritesSectionFilter,
                          favouriteEntries.contains(where: { $0.section == filter }) else { return nil }
                    return filter
                }()
                let favSections: [LibrarySection] = effectiveFavFilter.map { [$0] } ?? LibrarySection.allCases
                if Set(favouriteEntries.map(\.section)).count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            Button {
                                favouritesSectionFilter = nil
                            } label: {
                                Text("\(t("All")) (\(favouriteEntries.count))")
                                    .font(.system(size: 21, weight: .bold))
                            }
                            .buttonStyle(OzButtonStyle(variant: effectiveFavFilter == nil ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))

                            ForEach(LibrarySection.allCases) { sec in
                                let count = favouriteEntries.filter { $0.section == sec }.count
                                if count > 0 {
                                    Button {
                                        favouritesSectionFilter = sec
                                    } label: {
                                        Text("\(sec.localizedName(in: activeLanguage)) (\(count))")
                                            .font(.system(size: 21, weight: .semibold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: effectiveFavFilter == sec ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    .focusSection()
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 28) {
                            ForEach(favSections) { section in
                                let sectionFavs = favouriteEntries.filter { $0.section == section }
                                if !sectionFavs.isEmpty {
                                    VStack(alignment: .leading, spacing: 18) {
                                        Text(section.localizedName(in: activeLanguage))
                                            .font(.system(size: 32, weight: .bold, design: .rounded))
                                        LazyVGrid(columns: columns(for: section), spacing: 22) {
                                            ForEach(sectionFavs) { fav in
                                                let queue = sectionFavs.map(\.item)
                                                Button {
                                                    lastFocusedFavouriteID = fav.id
                                                    select(fav.item, in: fav.section, queue: queue)
                                                } label: {
                                                    StreamCard(
                                                        item: fav.item,
                                                        section: fav.section,
                                                        isFavourite: true,
                                                        progress: userStore.historyEntry(for: fav.item.id, in: fav.section)?.progress
                                                    )
                                                    .frame(maxWidth: .infinity)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                                .focused($focusedFavouriteID, equals: fav.id)
                                                .id(fav.id)
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        toggleFavourite(fav.item, in: fav.section)
                                                    } label: {
                                                        Label(t("Remove from Favourites"), systemImage: "heart.slash")
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    .focusSection()
                                }
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: focusedFavouriteID) { _, newValue in
                        if let newValue {
                            lastFocusedFavouriteID = newValue
                        }
                    }
                    .onAppear {
                        let target = lastFocusedFavouriteID ?? favouriteEntries.first?.id
                        guard let target else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo(target, anchor: .center)
                            focusedFavouriteID = target
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 54)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var downloadsScreen: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 18) {
                Button {
                    showingDownloads = false
                } label: {
                    Label(t("Home"), systemImage: "chevron.left")
                        .font(.system(size: 26, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                Text(t("Downloads"))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .lineLimit(1)

                if downloadManager.totalStorageBytes > 0 {
                    Text(downloadManager.formattedTotalStorage)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(activeTheme.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(activeTheme.accent.opacity(0.16), in: Capsule())
                }

                Spacer()

                if downloadManager.hasAnyItems {
                    Button {
                        downloadManager.deleteAllDownloads()
                    } label: {
                        Label(t("Delete All Downloads"), systemImage: "trash")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                }
            }
            .focusSection()

            Text(t("Apple TV may clear cached downloads when storage is low."))
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))

            if let notice = downloadManager.statusNotice {
                Text(t(notice))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.orange)
            }

            if !downloadManager.hasAnyItems {
                ContentUnavailableView(
                    t("No downloads yet"),
                    systemImage: "arrow.down.circle",
                    description: Text(t("Download movies or episodes from their details screen to watch offline."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 28) {
                        if !downloadManager.activeJobs.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(t("Downloading"))
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                ForEach(downloadManager.activeJobs) { job in
                                    HStack(spacing: 20) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text(job.displayTitle)
                                                .font(.system(size: 24, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            switch job.state {
                                            case .queued:
                                                Text(t("Queued"))
                                                    .font(.system(size: 19, weight: .medium))
                                                    .foregroundStyle(.white.opacity(0.65))
                                            case .downloading:
                                                VStack(alignment: .leading, spacing: 6) {
                                                    HStack(spacing: 12) {
                                                        ProgressView(value: job.progress)
                                                            .tint(activeTheme.accent)
                                                            .frame(maxWidth: 420)
                                                        Text("\(Int(job.progress * 100))%")
                                                            .font(.system(size: 19, weight: .bold, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(activeTheme.accent)
                                                    }
                                                    if !job.formattedTransferStats.isEmpty {
                                                        Text(job.formattedTransferStats)
                                                            .font(.system(size: 17, weight: .medium, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.white.opacity(0.66))
                                                    }
                                                }
                                            case .paused:
                                                VStack(alignment: .leading, spacing: 6) {
                                                    HStack(spacing: 12) {
                                                        ProgressView(value: job.progress)
                                                            .tint(.orange)
                                                            .frame(maxWidth: 420)
                                                        Text("\(t("Paused")) · \(Int(job.progress * 100))%")
                                                            .font(.system(size: 19, weight: .bold, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.orange)
                                                    }
                                                    if !job.formattedTransferStats.isEmpty {
                                                        Text(job.formattedTransferStats)
                                                            .font(.system(size: 17, weight: .medium, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.white.opacity(0.58))
                                                    }
                                                }
                                            case .failed(let err):
                                                Text("\(t("Download Failed")): \(err)")
                                                    .font(.system(size: 19, weight: .medium))
                                                    .foregroundStyle(.orange)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if job.state == .downloading || job.state == .queued {
                                            Button(t("Pause")) {
                                                downloadManager.pauseDownload(id: job.id)
                                            }
                                            .font(.system(size: 21, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        } else if job.state == .paused {
                                            Button(t("Resume")) {
                                                downloadManager.resumeDownload(id: job.id)
                                            }
                                            .font(.system(size: 21, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        } else if case .failed = job.state {
                                            Button(t("Retry")) {
                                                downloadManager.retryDownload(id: job.id)
                                            }
                                            .font(.system(size: 21, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        }
                                        Button(t("Cancel")) {
                                            downloadManager.cancelDownload(id: job.id)
                                        }
                                        .font(.system(size: 21, weight: .semibold))
                                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                    }
                                    .padding(22)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(Color(red: 0.08, green: 0.11, blue: 0.17).opacity(0.92))
                                    )
                                }
                            }
                            .focusSection()
                        }

                        if !downloadManager.downloads.isEmpty {
                            let grouped = DownloadGroupHelper.group(downloadManager.downloads)

                            if !grouped.movies.isEmpty {
                                VStack(alignment: .leading, spacing: 18) {
                                    HStack {
                                        Text(t("Movies"))
                                            .font(.system(size: 30, weight: .bold, design: .rounded))
                                        Spacer()
                                        Text("\(grouped.movies.count)")
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.65))
                                    }
                                    LazyVGrid(columns: columns(for: .movies), spacing: 22) {
                                        ForEach(grouped.movies) { entry in
                                            Button {
                                                playDownloadedItem(entry)
                                            } label: {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    StreamCard(
                                                        item: StreamItem(
                                                            id: entry.item.id,
                                                            name: entry.displayTitle,
                                                            artwork: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork
                                                        ),
                                                        section: .movies,
                                                        isFavourite: false,
                                                        progress: userStore.historyEntry(for: entry.item.id, in: .movies)?.progress,
                                                        isDownloaded: true
                                                    )
                                                    Text("\(t("Offline")) · \(entry.formattedSize)")
                                                        .font(.system(size: 17, weight: .bold, design: .rounded))
                                                        .foregroundStyle(.green)
                                                        .padding(.horizontal, 6)
                                                }
                                                .frame(maxWidth: .infinity)
                                            }
                                            .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                            .contextMenu {
                                                Button(role: .destructive) {
                                                    downloadManager.deleteDownload(id: entry.id)
                                                } label: {
                                                    Label(t("Delete Download"), systemImage: "trash")
                                                }
                                            }
                                        }
                                    }
                                }
                                .focusSection()
                            }

                            ForEach(grouped.seriesGroups) { seriesGroup in
                                VStack(alignment: .leading, spacing: 16) {
                                    HStack(spacing: 16) {
                                        Text(seriesGroup.title)
                                            .font(.system(size: 30, weight: .bold, design: .rounded))
                                            .lineLimit(1)
                                        Text("\(seriesGroup.episodes.count) \(t("Episodes")) · \(seriesGroup.formattedSize)")
                                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                                            .foregroundStyle(activeTheme.accent)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(activeTheme.accent.opacity(0.14), in: Capsule())
                                        Spacer()
                                        Button {
                                            for ep in seriesGroup.episodes {
                                                downloadManager.deleteDownload(id: ep.id)
                                            }
                                        } label: {
                                            Label(t("Remove Series"), systemImage: "trash")
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(.orange)
                                        }
                                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 12, horizontalPadding: 18, verticalPadding: 10))
                                    }

                                    ScrollView(.horizontal) {
                                        HStack(spacing: 22) {
                                            ForEach(seriesGroup.episodes) { entry in
                                                let savedSeries = userStore.historyEntry(for: (entry.parentSeries ?? entry.item).id, in: .series)
                                                let epProgress = (savedSeries?.episode?.id == entry.item.id) ? savedSeries?.progress : nil
                                                Button {
                                                    playDownloadedItem(entry)
                                                } label: {
                                                    VStack(alignment: .leading, spacing: 6) {
                                                        StreamCard(
                                                            item: StreamItem(
                                                                id: entry.item.id,
                                                                name: entry.seasonNumber.map { "S\($0) · \(entry.item.episodeTitle())" } ?? entry.item.episodeTitle(),
                                                                artwork: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork ?? seriesGroup.artwork
                                                            ),
                                                            section: .series,
                                                            isFavourite: false,
                                                            progress: epProgress,
                                                            isDownloaded: true,
                                                            posterHeight: 260
                                                        )
                                                        .frame(width: 215)
                                                        Text("\(t("Offline")) · \(entry.formattedSize)")
                                                            .font(.system(size: 17, weight: .bold, design: .rounded))
                                                            .foregroundStyle(.green)
                                                            .padding(.horizontal, 6)
                                                    }
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        downloadManager.deleteDownload(id: entry.id)
                                                    } label: {
                                                        Label(t("Delete Download"), systemImage: "trash")
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 22)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                }
                                .focusSection()
                            }
                        }
                    }
                    .padding(12)
                }
            }
        }
        .padding(.horizontal, 54)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func sectionCategoriesTopBar(_ section: LibrarySection, showBackButton: Bool = true) -> some View {
        let allCategories = store.categories[section] ?? []
        let hiddenInSection = allCategories.filter {
            userStore.isCategoryHidden($0.id, in: section)
        }.count
        let visibleCategoryCount = showHiddenCategories ? allCategories.count : max(0, allCategories.count - hiddenInSection)

        return HStack(spacing: 18) {
            if browseRawFoldersInSection {
                Button {
                    browseRawFoldersInSection = false
                } label: {
                    Label(t("Featured"), systemImage: "sparkles")
                        .font(.system(size: 22, weight: .bold))
                }
                .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 16, horizontalPadding: 20, verticalPadding: 12))
            } else if showBackButton {
                Button {
                    selectedSection = nil
                    showingSearchOverlay = false
                    searchText = ""
                } label: {
                    Label(t("Home"), systemImage: "chevron.left")
                        .font(.system(size: 24, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 16, horizontalPadding: 20, verticalPadding: 12))
            }

            HStack(spacing: 12) {
                Text(section.localizedName(in: activeLanguage))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                if visibleCategoryCount > 0 {
                    Text(tf("{1} categories", visibleCategoryCount.formatted()))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(activeTheme.accent)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(activeTheme.accent.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 14)

            HStack(spacing: 12) {
                if store.isLoading {
                    ProgressView().tint(activeTheme.accent)
                }

                Button {
                    showingSearchOverlay = true
                } label: {
                    Label(t("Search"), systemImage: "magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 20, verticalPadding: 12))

                if hiddenInSection > 0 || showHiddenCategories {
                    Button {
                        if showHiddenCategories {
                            showHiddenCategories = false
                        } else if appSettings.hasParentalPIN {
                            pinPromptMode = .unlockHiddenCategories
                        } else {
                            showHiddenCategories = true
                        }
                    } label: {
                        Label(
                            showHiddenCategories ? t("Hide Hidden") : tf("Hidden ({1})", "\(hiddenInSection)"),
                            systemImage: showHiddenCategories ? "eye.slash" : "eye"
                        )
                        .font(.system(size: 22, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 18, verticalPadding: 12))
                }

                Button {
                    Task {
                        await store.connect(
                            credentials: credentials,
                            forceRefresh: true,
                            refreshIntervalHours: appSettings.libraryRefreshHours
                        )
                        userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 23, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 18, verticalPadding: 12))
                .accessibilityLabel(t("Refresh"))
            }
        }
        .padding(.horizontal, 54)
        .padding(.top, showsCollapsibleSidebar ? 90 : 20)
        .padding(.bottom, 10)
        .focusSection()
    }

    private func sectionScreen(_ section: LibrarySection) -> some View {
        VStack(alignment: .leading, spacing: selectedCategoryID == nil ? 0 : 22) {
            if selectedCategoryID != nil {
                HStack(spacing: 18) {
                    Button {
                        selectedCategoryID = nil
                        categorySortOrder = .provider
                    } label: {
                        Label(t("Categories"), systemImage: "chevron.left")
                            .font(.system(size: 26, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                    Text(
                        (store.categories[section] ?? [])
                            .first(where: { $0.id == selectedCategoryID })?.name
                            ?? tf("{1} Categories", section.localizedName(in: activeLanguage))
                    )
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                    if section != .live {
                        Button {
                            categorySortOrder = categorySortOrder.next()
                        } label: {
                            Label(t(categorySortOrder.rawValue), systemImage: categorySortOrder.icon)
                                .font(.system(size: 21, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 20, verticalPadding: 12))
                    }

                    Spacer()

                    if store.isLoading {
                        ProgressView().tint(.cyan)
                    }

                    Button {
                        Task {
                            await store.connect(
                                credentials: credentials,
                                forceRefresh: true,
                                refreshIntervalHours: appSettings.libraryRefreshHours
                            )
                            userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                        }
                    } label: {
                        Label(t("Refresh"), systemImage: "arrow.clockwise")
                            .font(.system(size: 24, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary))
                }
                .padding(.horizontal, section != .live ? 18 : 0)
                .padding(.vertical, section != .live ? 12 : 0)
                .background(
                    section != .live
                        ? Color(red: 0.025, green: 0.15, blue: 0.18)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 24)
                )
                .focusSection()
            }

            library
                .frame(maxHeight: .infinity, alignment: .top)
                .focusSection()
        }
        .padding(.horizontal, 54)
        .padding(.top, selectedCategoryID == nil ? 6 : 30)
        .padding(.bottom, selectedCategoryID == nil ? 22 : 30)
    }

    @ViewBuilder
    private var library: some View {
        let categories = store.categories[activeSection] ?? []
        let allItems = store.items[activeSection] ?? []
        let previews = store.categoryPreviews[activeSection] ?? [:]

        if categories.isEmpty {
            ContentUnavailableView(
                t("No categories available"),
                systemImage: activeSection.icon,
                description: Text(t("Refresh your provider to reload its library."))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if selectedCategoryID == nil {
            let displayedCategories = HiddenCategories.visibleCategories(
                from: categories,
                in: activeSection,
                hiddenKeys: userStore.hiddenCategoryKeys,
                includeHidden: showHiddenCategories
            ).sorted { lhs, rhs in
                let lp = userStore.isPinnedCategory(lhs.id, in: activeSection)
                let rp = userStore.isPinnedCategory(rhs.id, in: activeSection)
                if lp != rp { return lp }
                return false
            }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 20) {
                        if activeSection == .live {
                            // Dedicated Live Tools + Inline Custom Channel Lists strip above categories
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 18) {
                                    Button {
                                        showingTVGuide = true
                                    } label: {
                                        Label(t("TV Guide"), systemImage: "calendar.day.timeline.left")
                                            .font(.system(size: 23, weight: .bold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 16, horizontalPadding: 24, verticalPadding: 14))

                                    Button {
                                        showingMultiView = true
                                    } label: {
                                        Label(t("Multi-View"), systemImage: "rectangle.split.2x2")
                                            .font(.system(size: 23, weight: .semibold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 24, verticalPadding: 14))

                                    Button {
                                        showingCustomLists = true
                                    } label: {
                                        Label(t("Custom Channel Lists"), systemImage: "list.star")
                                            .font(.system(size: 23, weight: .semibold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 24, verticalPadding: 14))

                                    ForEach(userStore.customChannelLists) { list in
                                        let listChannels = CustomChannelListManager.resolveItems(for: list, allLiveItems: allItems)
                                        Button {
                                            if let first = listChannels.first {
                                                select(first, in: .live, queue: listChannels)
                                            } else {
                                                showingCustomLists = true
                                            }
                                        } label: {
                                            Label("\(list.name) (\(listChannels.count))", systemImage: "play.circle.fill")
                                                .font(.system(size: 22, weight: .semibold))
                                        }
                                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 22, verticalPadding: 14))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                            }
                            .focusSection()
                        }

                        LazyVGrid(
                            columns: Array(
                                repeating: GridItem(.flexible(), spacing: 28),
                                count: 3
                            ),
                            alignment: .center,
                            spacing: 26
                        ) {
                        ForEach(displayedCategories) { category in
                            let preview = previews[category.id]
                            let count = preview?.itemCount ?? 0
                            let isHidden = userStore.isCategoryHidden(category.id, in: activeSection)
                            let isPinned = userStore.isPinnedCategory(category.id, in: activeSection)
                            Button {
                                lastFocusedCategoryBySection[activeSection] = category.id
                                selectedCategoryID = category.id
                                searchText = ""
                                categorySortOrder = (activeSection != .live && appSettings.defaultSortAlphabetically) ? .alphabetical : .provider
                            } label: {
                                CategoryMosaicCard(
                                    title: isPinned ? "📌 \(category.name)" : category.name,
                                    subtitle: isHidden ? tf("Hidden · {1} titles", count.formatted()) : tf("{1} titles", count.formatted()),
                                    section: activeSection,
                                    artworkURLs: preview?.artworkURLs ?? [],
                                    sampleTitles: preview?.sampleTitles ?? [],
                                    isHidden: isHidden,
                                    isFocused: focusedCategoryID == category.id
                                )
                            }
                            .buttonStyle(CategoryMosaicButtonStyle())
                            .focusEffectDisabled()
                            .focused($focusedCategoryID, equals: category.id)
                            .id(category.id)
                            .contextMenu {
                                Button {
                                    userStore.togglePinnedCategory(category.id, in: activeSection)
                                } label: {
                                    Label(
                                        isPinned ? t("Unpin Category") : t("Pin Category to Top"),
                                        systemImage: isPinned ? "pin.slash" : "pin"
                                    )
                                }
                                Button(role: isHidden ? nil : .destructive) {
                                    userStore.toggleCategoryHidden(category.id, in: activeSection)
                                } label: {
                                    Label(
                                        isHidden ? t("Unhide Category") : t("Hide Category"),
                                        systemImage: isHidden ? "eye" : "eye.slash"
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
                    }
                }
                .onChange(of: focusedCategoryID) { _, newValue in
                    if let newValue {
                        lastFocusedCategoryBySection[activeSection] = newValue
                    }
                }
                .onAppear {
                    let target = lastFocusedCategoryBySection[activeSection] ?? displayedCategories.first?.id
                    guard let target else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: .center)
                        focusedCategoryID = target
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let categoryItems = allItems.filter { $0.categoryID == selectedCategoryID }
            let dedupedItems = activeSection == .live
                ? categoryItems
                : store.stackedGroups(in: activeSection, categoryID: selectedCategoryID).map(\.primary)
            let visibleItems = activeSection == .live ? dedupedItems : categorySortOrder.sort(dedupedItems)
            let alphaIndex = (activeSection != .live && categorySortOrder == .alphabetical && visibleItems.count > 24)
                ? CategorySortOrder.alphabetIndex(for: visibleItems)
                : []
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(activeSection == .live ? t("CHANNELS") : t("TITLES"))
                        .font(.system(size: 21, weight: .bold))
                        .tracking(2)
                        .foregroundStyle(.white.opacity(0.62))
                    Spacer()
                    Text(tf("{1} titles", visibleItems.count.formatted()))
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.white.opacity(0.70))
                }

                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        t("This category is empty"),
                        systemImage: activeSection.icon,
                        description: Text(t("Choose another category or refresh the provider."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if activeSection == .live {
                    let categoryName = (store.categories[.live] ?? [])
                        .first(where: { $0.id == selectedCategoryID })?.name ?? "Live TV"
                    let categoryFocusKey = "\(activeSection.id):\(selectedCategoryID ?? "")"
                    LiveChannelBrowserView(
                        channels: visibleItems,
                        categoryName: categoryName,
                        initialFocusedChannelID: lastFocusedItemByCategory[categoryFocusKey],
                        livePreviewEnabled: appSettings.livePreviewEnabled && !isLowDataActive,
                        livePreviewMuted: appSettings.livePreviewMuted,
                        liveCachingMs: appSettings.liveCachingMs,
                        onFocusChange: { channelID in
                            lastFocusedItemByCategory[categoryFocusKey] = channelID
                        },
                        isFavourite: { userStore.isFavourite($0, in: .live) },
                        onToggleFavourite: { toggleFavourite($0, in: .live) },
                        onMarkAlreadyWatched: { markAlreadyWatched($0, in: .live) },
                        onNotInterested: { dismissRecommendation($0, in: .live) },
                        onSelect: { channel in
                            lastFocusedItemByCategory[categoryFocusKey] = channel.id
                            select(channel, in: .live, queue: visibleItems)
                        },
                        resolvePlaybackURL: { channel in
                            resolvePlaybackURL(for: channel, section: .live)
                        },
                        loadEPG: { channel in
                            await store.fetchFullEPG(for: channel, credentials: credentials)
                        }
                    )
                } else {
                    let categoryFocusKey = "\(activeSection.id):\(selectedCategoryID ?? "")"
                    ScrollViewReader { proxy in
                        VStack(alignment: .leading, spacing: 14) {
                            if !alphaIndex.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(alphaIndex, id: \.letter) { entry in
                                            Button(entry.letter) {
                                                withAnimation(.easeInOut(duration: 0.2)) {
                                                    proxy.scrollTo(entry.firstItemID, anchor: .top)
                                                }
                                                focusedTitleItemID = entry.firstItemID
                                            }
                                            .font(.system(size: 19, weight: .bold, design: .rounded))
                                            .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 10, horizontalPadding: 14, verticalPadding: 8))
                                        }
                                    }
                                    .padding(.horizontal, 4)
                                }
                                .focusSection()
                            }

                            ScrollView(.vertical) {
                                LazyVGrid(
                                    columns: columns(for: activeSection),
                                    alignment: .center,
                                    spacing: 20
                                ) {
                                ForEach(visibleItems) { item in
                                    let favourited = userStore.isFavourite(item, in: activeSection)
                                    Button {
                                        lastFocusedItemByCategory[categoryFocusKey] = item.id
                                        select(item, in: activeSection, queue: visibleItems)
                                    } label: {
                                        StreamCard(
                                            item: item,
                                            section: activeSection,
                                            isFavourite: favourited,
                                            progress: userStore.historyEntry(for: item.id, in: activeSection)?.progress,
                                            downloadProgress: downloadManager.activeJob(section: activeSection, itemID: item.id)?.progress,
                                            isDownloaded: downloadManager.isDownloaded(section: activeSection, itemID: item.id)
                                        )
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    .focused($focusedTitleItemID, equals: item.id)
                                    .id(item.id)
                                    .contextMenu {
                                        let savedLater = userStore.isWatchLater(item, in: activeSection)
                                        Button {
                                            toggleFavourite(item, in: activeSection)
                                        } label: {
                                            Label(
                                                favourited ? t("Remove from Favourites") : t("Add to Favourites"),
                                                systemImage: favourited ? "heart.slash" : "heart"
                                            )
                                        }
                                        if activeSection == .movies || activeSection == .series {
                                            Button {
                                                toggleWatchLater(item, in: activeSection)
                                            } label: {
                                                Label(
                                                    savedLater ? t("Remove from Watch Later") : t("Watch Later"),
                                                    systemImage: savedLater ? "bookmark.slash" : "bookmark"
                                                )
                                            }
                                        }
                                        if activeSection == .movies && !downloadManager.isDownloaded(section: .movies, itemID: item.id) {
                                            Button {
                                                startDownload(item, in: .movies)
                                            } label: {
                                                Label(t("Download"), systemImage: "arrow.down.circle")
                                            }
                                        }
                                        Button {
                                            markAlreadyWatched(item, in: activeSection)
                                        } label: {
                                            Label(t("Already Watched"), systemImage: "checkmark.circle")
                                        }
                                        Button(role: .destructive) {
                                            dismissRecommendation(item, in: activeSection)
                                        } label: {
                                            Label(t("Not Interested"), systemImage: "hand.thumbsdown")
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 14)
                        }
                        }
                        .onChange(of: focusedTitleItemID) { _, newValue in
                            if let newValue {
                                lastFocusedItemByCategory[categoryFocusKey] = newValue
                            }
                        }
                        .onAppear {
                            let target = lastFocusedItemByCategory[categoryFocusKey] ?? visibleItems.first?.id
                            guard let target else { return }
                            DispatchQueue.main.async {
                                proxy.scrollTo(target, anchor: .center)
                                focusedTitleItemID = target
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            TextField(prompt, text: $text)
                .font(.system(size: 25, weight: .medium))
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(isFocused)
                .onSubmit(onSubmit)
                .accessibilityLabel(prompt)
                .accessibilityIdentifier("library-search")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 18, horizontalPadding: 10, verticalPadding: 6))
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
    }
}

private struct OzButtonStyle: ButtonStyle {
    enum Variant {
        case primary
        case secondary
        case subtle
    }

    let variant: Variant
    var cornerRadius: CGFloat = 14
    var horizontalPadding: CGFloat = 22
    var verticalPadding: CGFloat = 12
    var focusScale: CGFloat = 1.04

    func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            variant: variant,
            cornerRadius: cornerRadius,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            focusScale: focusScale
        )
    }

    private struct BodyView: View {
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.ozTheme) private var theme
        let configuration: Configuration
        let variant: Variant
        let cornerRadius: CGFloat
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let focusScale: CGFloat

        private var fillColor: Color {
            switch variant {
            case .primary:
                if !isEnabled { return theme.primaryIdle.opacity(0.45) }
                if configuration.isPressed { return theme.primaryPressed }
                if isFocused { return theme.primaryFocused }
                return theme.primaryIdle
            case .secondary:
                if configuration.isPressed { return Color(red: 0.14, green: 0.18, blue: 0.25) }
                if isFocused { return Color(red: 0.19, green: 0.24, blue: 0.33) }
                return Color(red: 0.11, green: 0.14, blue: 0.20).opacity(0.88)
            case .subtle:
                if configuration.isPressed { return Color(red: 0.14, green: 0.18, blue: 0.25) }
                if isFocused { return Color(red: 0.18, green: 0.23, blue: 0.32) }
                return Color.white.opacity(0.06)
            }
        }

        private var borderColor: Color {
            switch variant {
            case .primary:
                if !isEnabled { return .white.opacity(0.08) }
                return isFocused ? theme.accent : theme.accent.opacity(0.42)
            case .secondary:
                return isFocused ? theme.accent.opacity(0.88) : Color.white.opacity(0.14)
            case .subtle:
                return isFocused ? theme.accent.opacity(0.78) : Color.white.opacity(0.09)
            }
        }

        var body: some View {
            configuration.label
                .foregroundStyle(isEnabled ? (isFocused ? .white : .white.opacity(0.90)) : .white.opacity(0.38))
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(borderColor, lineWidth: isFocused ? 2.5 : 1)
                )
                .shadow(
                    color: isFocused ? theme.accent.opacity(0.22) : .clear,
                    radius: isFocused ? 14 : 0,
                    y: isFocused ? 4 : 0
                )
                .scaleEffect(configuration.isPressed ? 0.985 : (isFocused ? focusScale : 1.0))
                .animation(.easeOut(duration: 0.14), value: isFocused)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .focusEffectDisabled()
        }
    }
}

private struct CategoryMosaicButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct CategoryMosaicCard: View {
    @Environment(\.ozTheme) private var theme
    let title: String
    let subtitle: String
    let section: LibrarySection
    let artworkURLs: [URL]
    var sampleTitles: [String] = []
    let isHidden: Bool
    let isFocused: Bool

    private var slotGradients: [(Color, Color)] {
        switch section {
        case .live:
            [
                (Color(red: 0.05, green: 0.25, blue: 0.30), Color(red: 0.03, green: 0.09, blue: 0.14)),
                (Color(red: 0.09, green: 0.21, blue: 0.34), Color(red: 0.04, green: 0.08, blue: 0.14)),
                (Color(red: 0.06, green: 0.28, blue: 0.26), Color(red: 0.03, green: 0.09, blue: 0.13))
            ]
        case .movies:
            [
                (Color(red: 0.24, green: 0.13, blue: 0.36), Color(red: 0.07, green: 0.06, blue: 0.14)),
                (Color(red: 0.12, green: 0.22, blue: 0.38), Color(red: 0.05, green: 0.08, blue: 0.15)),
                (Color(red: 0.34, green: 0.14, blue: 0.20), Color(red: 0.09, green: 0.05, blue: 0.11))
            ]
        case .series:
            [
                (Color(red: 0.32, green: 0.18, blue: 0.09), Color(red: 0.09, green: 0.06, blue: 0.09)),
                (Color(red: 0.10, green: 0.24, blue: 0.34), Color(red: 0.05, green: 0.08, blue: 0.14)),
                (Color(red: 0.22, green: 0.14, blue: 0.34), Color(red: 0.07, green: 0.06, blue: 0.13))
            ]
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 3-slot real artwork mosaic backdrop
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    let url: URL? = index < artworkURLs.count ? artworkURLs[index] : nil
                    let badge: String? = index < sampleTitles.count ? sampleTitles[index] : nil
                    mosaicSlot(url: url, badge: badge, index: index)
                }
            }
            .opacity(isHidden ? 0.35 : 0.94)

            // Dark bottom scrim so category title & count stay legible over any artwork
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.08), location: 0.0),
                    .init(color: Color(red: 0.03, green: 0.05, blue: 0.09).opacity(0.55), location: 0.45),
                    .init(color: Color(red: 0.03, green: 0.05, blue: 0.09).opacity(0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Bottom title, count, and focus indicator
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)

                    Text(subtitle)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(
                            isHidden
                                ? Color.orange.opacity(0.92)
                                : (isFocused ? theme.accent : Color.white.opacity(0.74))
                        )
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isFocused {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(isHidden ? .orange : theme.accent)
                        .padding(.bottom, 4)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 18)
            .padding(.top, 20)
        }
        .overlay(alignment: .topTrailing) {
            if isHidden {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().stroke(Color.orange.opacity(0.55), lineWidth: 1))
                    .padding(14)
            } else if artworkURLs.isEmpty && (section != .live || sampleTitles.isEmpty) {
                Image(systemName: section.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isFocused ? theme.accent : .white.opacity(0.55))
                    .padding(10)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .padding(14)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 244)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    isFocused
                        ? (isHidden ? Color.orange.opacity(0.95) : theme.accent.opacity(0.95))
                        : Color.white.opacity(0.12),
                    lineWidth: isFocused ? 3.5 : 1.2
                )
        )
        .shadow(
            color: isFocused
                ? (isHidden ? Color.orange.opacity(0.32) : theme.accent.opacity(0.34))
                : Color.black.opacity(0.35),
            radius: isFocused ? 22 : 10,
            y: isFocused ? 8 : 4
        )
        .scaleEffect(isFocused ? 1.035 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isFocused)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func mosaicSlot(url: URL?, badge: String?, index: Int) -> some View {
        let pair = slotGradients[index % slotGradients.count]
        let baseGradient = LinearGradient(
            colors: [pair.0, pair.1],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        if section == .live {
            ZStack(alignment: .top) {
                baseGradient
                // Soft frosted badge tile so both light and dark channel logos read crisply
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.15), lineWidth: 1)
                        )
                    if let url {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .padding(10)
                            default:
                                liveSlotFallbackLabel(badge)
                            }
                        }
                    } else {
                        liveSlotFallbackLabel(badge)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 92)
                .padding(.horizontal, 12)
                .padding(.top, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        } else {
            Color.clear
                .background(baseGradient)
                .overlay {
                    if let url {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
    }

    @ViewBuilder
    private func liveSlotFallbackLabel(_ badge: String?) -> some View {
        if let badge, !badge.isEmpty {
            Text(badge)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.78))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 8)
        } else {
            Image(systemName: section.icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}

private struct LibrarySectionCard: View {
    @Environment(\.appLanguage) private var lang
    let section: LibrarySection
    let isSelected: Bool
    var subtitle: String = ""
    var minHeight: CGFloat = 340
    var maxHeight: CGFloat = 500

    private var tileColors: [Color] {
        switch section {
        case .live:
            [Color(red: 0.04, green: 0.30, blue: 0.34), Color(red: 0.02, green: 0.13, blue: 0.19)]
        case .movies:
            [Color(red: 0.25, green: 0.16, blue: 0.42), Color(red: 0.10, green: 0.08, blue: 0.22)]
        case .series:
            [Color(red: 0.40, green: 0.24, blue: 0.08), Color(red: 0.20, green: 0.10, blue: 0.08)]
        }
    }

    private var tileAccent: Color {
        switch section {
        case .live: .cyan
        case .movies: .purple
        case .series: .orange
        }
    }

    var body: some View {
        let isCompact = minHeight < 200
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 22)
                .fill(
                    LinearGradient(
                        colors: tileColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: section.icon)
                .font(.system(size: isCompact ? 50 : 88, weight: .medium))
                .foregroundStyle(tileAccent)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCompact ? .topTrailing : .center)
                .padding(isCompact ? 22 : 0)
                .padding(.bottom, isCompact ? 0 : 64)
            VStack(alignment: .leading, spacing: isCompact ? 6 : 10) {
                Text(section.localizedName(in: lang).uppercased())
                    .font(.system(size: isCompact ? 30 : 38, weight: .heavy, design: .rounded))
                    .tracking(lang.isRTL ? 0 : 1.8)
                    .foregroundStyle(.white)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: isCompact ? 20 : 24, weight: .medium))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(isCompact ? 22 : 28)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: maxHeight)
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(tileAccent.opacity(isSelected ? 0.85 : 0.45), lineWidth: isSelected ? 3 : 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

private struct StreamCard: View {
    @Environment(\.ozTheme) private var theme
    let item: StreamItem
    let section: LibrarySection
    var isFavourite = false
    var progress: Double? = nil
    var downloadProgress: Double? = nil
    var isDownloaded = false
    var posterHeight: CGFloat = 330

    @ViewBuilder
    var body: some View {
        if section == .live {
            VStack(spacing: 14) {
                artwork(size: 74)
                Text(item.name)
                    .font(.system(size: 27, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.80)
                    .frame(maxWidth: .infinity)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 164)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .topTrailing) {
                if isFavourite {
                    favouriteBadge
                        .padding(12)
                }
            }
        } else {
            let ratingText = TopShelfEntry.formatRating(item.rating)
            let qualityTag = TopShelfEntry.inferQualityTags(from: item.name).first
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    GeometryReader { geometry in
                        OzResilientImage(
                            urls: [item.artwork, item.backdrop],
                            contentMode: .fill,
                            fallbackTitle: item.name,
                            allowIMDbRescue: section != .live
                        ) {
                            LinearGradient(
                                colors: [.indigo.opacity(0.55), .cyan.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .overlay {
                                Image(systemName: section.icon)
                                    .font(.system(size: 48, weight: .light))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                    }

                    if let downloadProgress {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.black.opacity(0.55))
                                Capsule()
                                    .fill(theme.accent)
                                    .frame(width: max(8, bar.size.width * min(max(downloadProgress, 0), 1)))
                            }
                        }
                        .frame(height: 6)
                        .padding(12)
                    } else if let progress, progress > 0.02, progress < 0.96 {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.black.opacity(0.55))
                                Capsule()
                                    .fill(theme.accent)
                                    .frame(width: max(8, bar.size.width * min(max(progress, 0), 1)))
                            }
                        }
                        .frame(height: 6)
                        .padding(12)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let downloadProgress {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
                                Circle()
                                    .trim(from: 0, to: max(0.05, downloadProgress))
                                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                            .frame(width: 18, height: 18)
                            Text("\(Int(downloadProgress * 100))%")
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.76), in: Capsule())
                        .padding(10)
                    } else if isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.green)
                            .padding(8)
                            .background(.black.opacity(0.74), in: Circle())
                            .padding(10)
                    } else if let qualityTag {
                        Text(qualityTag)
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(theme.accent, in: Capsule())
                            .padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 6) {
                        if let ratingText {
                            Text("★ \(ratingText)")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.yellow)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.76), in: Capsule())
                        }
                        if isFavourite {
                            favouriteBadge
                        }
                    }
                    .padding(10)
                }
                .frame(maxWidth: .infinity)
                .frame(height: posterHeight)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text(item.name)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.94))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
            }
        }
    }

    private var favouriteBadge: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.pink)
            .padding(9)
            .background(.black.opacity(0.68), in: Circle())
    }

    @ViewBuilder
    private func artwork(size: CGFloat) -> some View {
        AsyncImage(url: item.artwork) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [.indigo.opacity(0.65), .cyan.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    Image(systemName: section.icon)
                        .font(.system(size: min(size * 0.7, 52)))
                        .foregroundStyle(.white.opacity(0.8))
                )
        }
        .frame(maxWidth: .infinity)
        .frame(height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct LivePreviewVideoView: UIViewRepresentable {
    let player: VLCMediaPlayer

    func makeUIView(context: Context) -> OzVLCAutoLayoutView {
        let view = OzVLCAutoLayoutView()
        view.onVideoSubviewAttachedOrResized = { [weak player, weak view] in
            guard let player else { return }
            OzVLCPlayerConfig.syncVideoOutputGeometry(player: player, aspectRatio: "default", drawableView: view)
        }
        player.drawable = view
        return view
    }

    func updateUIView(_ uiView: OzVLCAutoLayoutView, context: Context) {
        if player.drawable as? UIView !== uiView {
            player.drawable = uiView
        }
    }
}

private struct LiveChannelBrowserView: View {
    @Environment(\.appLanguage) private var lang
    let channels: [StreamItem]
    let categoryName: String
    let initialFocusedChannelID: String?
    let livePreviewEnabled: Bool
    let livePreviewMuted: Bool
    let liveCachingMs: Int
    let onFocusChange: (String) -> Void
    let isFavourite: (StreamItem) -> Bool
    let onToggleFavourite: (StreamItem) -> Void
    let onMarkAlreadyWatched: (StreamItem) -> Void
    let onNotInterested: (StreamItem) -> Void
    let onSelect: (StreamItem) -> Void
    let resolvePlaybackURL: (StreamItem) -> URL?
    let loadEPG: (StreamItem) async -> [EPGProgram]

    @FocusState private var focusedChannelID: String?
    @State private var previewPlayer = VLCMediaPlayer()
    @State private var isPreviewPlaying = false
    @State private var previewEPG: [EPGProgram] = []
    @State private var isLoadingEPG = false

    private let listColumns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 2)

    private static let epgTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private var previewChannel: StreamItem? {
        if let focusedChannelID, let match = channels.first(where: { $0.id == focusedChannelID }) {
            return match
        }
        return channels.first
    }

    private var previewChannelIndex: Int {
        guard let previewChannel, let idx = channels.firstIndex(where: { $0.id == previewChannel.id }) else {
            return 1
        }
        return idx + 1
    }

    private var previewNowNext: EPGNowNext {
        EPGNowNext.resolve(from: previewEPG, at: .now)
    }

    private func stopPreview() {
        isPreviewPlaying = false
        previewPlayer.stop()
        previewPlayer.media = nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 30) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVGrid(columns: listColumns, spacing: 16) {
                        ForEach(Array(channels.enumerated()), id: \.element.id) { index, channel in
                            let favourited = isFavourite(channel)
                            let isFocused = focusedChannelID == channel.id
                            Button {
                                stopPreview()
                                onSelect(channel)
                            } label: {
                                HStack(spacing: 16) {
                                    channelLogo(channel.artwork, width: 68, height: 46)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(String(format: "%02d", index + 1))
                                            .font(.system(size: 17, weight: .bold, design: .monospaced))
                                            .foregroundStyle(isFocused ? .cyan : .white.opacity(0.45))
                                        Text(channel.name)
                                            .font(.system(size: 24, weight: isFocused ? .bold : .semibold))
                                            .foregroundStyle(isFocused ? .white : .white.opacity(0.90))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                    if favourited {
                                        Image(systemName: "heart.fill")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundStyle(.pink)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(
                                            isFocused
                                                ? Color(red: 0.16, green: 0.22, blue: 0.31)
                                                : Color(red: 0.09, green: 0.12, blue: 0.18).opacity(0.92)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(
                                            isFocused ? Color.cyan.opacity(0.88) : Color.white.opacity(0.09),
                                            lineWidth: isFocused ? 2.5 : 1
                                        )
                                )
                                .shadow(
                                    color: isFocused ? Color.cyan.opacity(0.20) : .clear,
                                    radius: isFocused ? 14 : 0,
                                    y: isFocused ? 4 : 0
                                )
                                .scaleEffect(isFocused ? 1.025 : 1.0)
                                .animation(.easeOut(duration: 0.13), value: isFocused)
                            }
                            .buttonStyle(PlainRowButtonStyle())
                            .focusEffectDisabled()
                            .focused($focusedChannelID, equals: channel.id)
                            .id(channel.id)
                            .contextMenu {
                                Button {
                                    onToggleFavourite(channel)
                                } label: {
                                    Label(
                                        L10n.t(favourited ? "Remove from Favourites" : "Add to Favourites", language: lang),
                                        systemImage: favourited ? "heart.slash" : "heart"
                                    )
                                }
                                Button {
                                    onMarkAlreadyWatched(channel)
                                } label: {
                                    Label(L10n.t("Already Watched", language: lang), systemImage: "checkmark.circle")
                                }
                                Button(role: .destructive) {
                                    onNotInterested(channel)
                                } label: {
                                    Label(L10n.t("Not Interested", language: lang), systemImage: "hand.thumbsdown")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                }
                .onChange(of: focusedChannelID) { _, newValue in
                    if let newValue {
                        onFocusChange(newValue)
                    }
                }
                .onAppear {
                    let target = initialFocusedChannelID ?? channels.first?.id
                    guard let target else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: .center)
                        focusedChannelID = target
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let channel = previewChannel {
                livePreviewPanel(channel: channel, number: previewChannelIndex)
                    .frame(width: 560)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusSection()
        .task(id: previewChannel?.id) {
            stopPreview()
            previewEPG = []
            guard let channel = previewChannel else { return }
            isLoadingEPG = true
            // Debounce rapid D-pad navigation so we don't open extra streams on single-connection IPTV accounts
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }

            let epgTask = Task { await loadEPG(channel) }
            defer { epgTask.cancel() }
            if livePreviewEnabled, let url = resolvePlaybackURL(channel), let media = VLCMedia(url: url) {
                media.addOption(":network-caching=\(liveCachingMs)")
                media.addOption(":live-caching=\(liveCachingMs)")
                if livePreviewMuted {
                    // libVLC ignores audio.isMuted before aout initializes; :no-audio disables audio decoding/output cleanly
                    media.addOption(":no-audio")
                }
                previewPlayer.media = media
                previewPlayer.play()
                previewPlayer.audio?.isMuted = livePreviewMuted
                previewPlayer.audio?.volume = livePreviewMuted ? 0 : 100
            }

            previewEPG = await epgTask.value
            isLoadingEPG = false

            guard livePreviewEnabled else { return }
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                if previewPlayer.isPlaying {
                    previewPlayer.audio?.isMuted = livePreviewMuted
                    previewPlayer.audio?.volume = livePreviewMuted ? 0 : 100
                    isPreviewPlaying = true
                    return
                }
            }
        }
        .onDisappear {
            stopPreview()
        }
    }

    private struct PlainRowButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.78 : 1.0)
                .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
        }
    }

    @ViewBuilder
    private func channelLogo(_ url: URL?, width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.07))
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
                    .padding(6)
            } placeholder: {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: min(height * 0.45, 24), weight: .medium))
                    .foregroundStyle(.cyan.opacity(0.75))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func livePreviewPanel(channel: StreamItem, number: Int) -> some View {
        let nowNext = previewNowNext
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(red: 0.18, green: 0.88, blue: 0.44))
                        .frame(width: 10, height: 10)
                    Text("CH \(String(format: "%02d", number))")
                        .font(.system(size: 19, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.white.opacity(0.09), in: Capsule())

                Text(categoryName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.cyan)
                    .lineLimit(1)

                Spacer()

                if isFavourite(channel) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.pink)
                }
            }

            if livePreviewEnabled {
                ZStack(alignment: .topLeading) {
                    LivePreviewVideoView(player: previewPlayer)
                        .frame(maxWidth: .infinity)
                        .frame(height: 282)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(.white.opacity(0.14), lineWidth: 1)
                        )

                    if !isPreviewPlaying {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black.opacity(0.72))
                            VStack(spacing: 14) {
                                channelLogo(channel.artwork, width: 150, height: 92)
                                HStack(spacing: 10) {
                                    ProgressView().tint(.cyan)
                                    Text(L10n.t("Tuning live preview…", language: lang))
                                        .font(.system(size: 19, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 282)
                    } else {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(Color(red: 0.18, green: 0.88, blue: 0.44))
                                .frame(width: 9, height: 9)
                            Text(L10n.t(livePreviewMuted ? "LIVE PREVIEW · MUTED" : "LIVE PREVIEW", language: lang))
                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                .tracking(lang.isRTL ? 0 : 0.9)
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.68), in: Capsule())
                        .padding(12)
                    }
                }
            } else {
                HStack {
                    Spacer()
                    channelLogo(channel.artwork, width: 200, height: 120)
                    Spacer()
                }
                .padding(.vertical, 8)
            }

            Text(channel.name)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)

            Divider().overlay(.white.opacity(0.12))

            VStack(alignment: .leading, spacing: 14) {
                if isLoadingEPG {
                    HStack(spacing: 12) {
                        ProgressView().tint(.cyan)
                        Text(L10n.t("Checking program guide…", language: lang))
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                } else if let current = nowNext.current {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(L10n.t("ON NOW", language: lang))
                                .font(.system(size: 16, weight: .heavy, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(.cyan, in: Capsule())
                            Text("\(Self.epgTimeFormatter.string(from: current.start)) – \(Self.epgTimeFormatter.string(from: current.end))")
                                .font(.system(size: 19, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        Text(current.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if !current.description.isEmpty {
                            Text(current.description)
                                .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(3)
                        }
                        if let progress = current.progress(at: .now) {
                            GeometryReader { bar in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.16))
                                    Capsule()
                                        .fill(Color.cyan)
                                        .frame(width: max(8, bar.size.width * progress))
                                }
                            }
                            .frame(height: 6)
                            .padding(.top, 4)
                        }
                    }

                    if let next = nowNext.next {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.format("UP NEXT · {1}", Self.epgTimeFormatter.string(from: next.start), language: lang))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.55))
                            Text(next.title)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)
                        }
                        .padding(.top, 6)
                    }
                } else {
                    Text(L10n.t("Live broadcast ready to play.", language: lang))
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }

            Spacer(minLength: 0)

            Text(L10n.t("Press Select to Watch · Hold Select for Favourite", language: lang))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white.opacity(0.50))
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color(red: 0.08, green: 0.11, blue: 0.17).opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(.white.opacity(0.11), lineWidth: 1.5)
                )
        )
        .padding(.vertical, 10)
    }
}

private struct SeriesDetailsView: View {
    @Environment(\.appLanguage) private var lang
    @State private var details: SeriesDetails?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var isLoadingMediaInfo = true
    @State private var showingParentsGuide = false
    @State private var selectedSeason: String?
    @State private var errorMessage: String?
    @FocusState private var focusedEpisodeID: String?

    let series: StreamItem
    let historyEntry: WatchHistoryEntry?
    let isFavourite: Bool
    let isWatchLater: Bool
    let downloadManager: DownloadManager
    let maxMovieRating: String
    let initialFocusedEpisodeID: String?
    let onEpisodeFocusChange: (String) -> Void
    let onToggleFavourite: (StreamItem) -> Void
    let onToggleWatchLater: (StreamItem) -> Void
    let onDownloadEpisode: (StreamItem, String?, StreamItem) -> Void
    let loadDetails: () async throws -> SeriesDetails
    let loadMediaInfo: (SeriesDetails?) async -> MediaInfoDetails
    let onBack: () -> Void
    let onPlayEpisode: (StreamItem, String?, [StreamItem], StreamItem, Bool, Bool) -> Void

    private var activeSeason: String? {
        selectedSeason ?? details?.seasons.first
    }

    private var isRestricted: Bool {
        ParentalRatingGuard.isRestricted(ageRating: mediaInfo?.parentsGuide?.ageRating, maxAllowed: maxMovieRating)
    }

    private var resolvedSeries: StreamItem {
        var copy = series
        if let cover = details?.info?.cover {
            copy.artwork = cover
        }
        return copy
    }

    private let snapshotEpisodeColumns = Array(repeating: GridItem(.flexible(), spacing: 20), count: 4)
    private let compactEpisodeColumns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 5)

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            GeometryReader { geo in
                OzResilientImage(
                    urls: [details?.info?.backdropURL, mediaInfo?.backdropURL, series.backdrop, series.artwork, details?.info?.cover],
                    contentMode: .fill
                ) {
                    Color.clear
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .blur(radius: 18)
                .opacity(0.32)
            }
            .ignoresSafeArea()
            .overlay(
                LinearGradient(
                    colors: [
                        Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.45),
                        Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.88),
                        Color(red: 0.035, green: 0.045, blue: 0.075)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                    HStack {
                        Button {
                            onBack()
                        } label: {
                            Label(L10n.t("Back", language: lang), systemImage: "chevron.left")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                        Spacer()
                    }
                    .focusSection()

                    HStack(alignment: .top, spacing: 36) {
                        OzResilientImage(
                            urls: [series.artwork, details?.info?.cover, mediaInfo?.artwork],
                            contentMode: .fill
                        ) {
                            RoundedRectangle(cornerRadius: 18)
                                .fill(.white.opacity(0.08))
                                .overlay(Image(systemName: "tv").font(.system(size: 60)).foregroundStyle(.white.opacity(0.5)))
                        }
                        .frame(width: 230, height: 325)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(.white.opacity(0.16), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)

                        VStack(alignment: .leading, spacing: 16) {
                            Text(
                                mediaInfo?.title
                                    ?? MediaInfoParser.preferredDisplayTitle(
                                        providerName: details?.info?.name,
                                        originalName: details?.info?.originalName,
                                        catalogTitle: series.name
                                    )
                            )
                                .font(.system(size: 44, weight: .bold, design: .rounded))

                            if let mediaInfo {
                                MediaMetadataChipsBar(info: mediaInfo)
                            }

                            if let plot = mediaInfo?.plot ?? details?.info?.plot, !plot.isEmpty {
                                Text(plot)
                                    .font(.system(size: 24))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(3)
                            }

                            HStack(spacing: 18) {
                                if let historyEntry, let episode = historyEntry.episode {
                                    Button {
                                        let episodes = details?.allEpisodes ?? [episode]
                                        let season = historyEntry.seasonNumber ?? details?.seasonNumber(containing: episode.id)
                                        onPlayEpisode(episode, season, episodes, resolvedSeries, false, isRestricted)
                                    } label: {
                                        Label(
                                            isRestricted
                                                ? L10n.t("Restricted · Enter PIN to Play", language: lang)
                                                : (historyEntry.isCompleted
                                                    ? L10n.format("Watch {1}", episode.episodeTitle(), language: lang)
                                                    : L10n.format("Continue {1}", episode.episodeTitle(), language: lang)),
                                            systemImage: isRestricted ? "lock.fill" : "play.fill"
                                        )
                                        .font(.system(size: 24, weight: .bold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))
                                }

                                Button {
                                    onToggleFavourite(resolvedSeries)
                                } label: {
                                    Label(
                                        L10n.t(isFavourite ? "Favourited" : "Add to Favourites", language: lang),
                                        systemImage: isFavourite ? "heart.fill" : "heart"
                                    )
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(isFavourite ? .pink : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))

                                Button {
                                    onToggleWatchLater(resolvedSeries)
                                } label: {
                                    Label(
                                        L10n.t(isWatchLater ? "In Watch Later" : "Watch Later", language: lang),
                                        systemImage: isWatchLater ? "bookmark.fill" : "bookmark"
                                    )
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(isWatchLater ? .cyan : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))

                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showingParentsGuide.toggle()
                                    }
                                } label: {
                                    let badgeSuffix: String = {
                                        if let cert = mediaInfo?.parentsGuide?.ageRating {
                                            return " · \(cert)"
                                        }
                                        return ""
                                    }()
                                    Label(
                                        "\(L10n.t("Parents Guide", language: lang))\(badgeSuffix)",
                                        systemImage: "shield.lefthalf.filled"
                                    )
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(showingParentsGuide ? .cyan : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))
                            }

                            if details == nil && errorMessage == nil {
                                ProgressView(L10n.t("Loading episodes…", language: lang))
                                    .font(.system(size: 25, weight: .medium))
                                    .tint(.cyan)
                            }
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .focusSection()

                    if showingParentsGuide {
                        ParentsGuideCardView(info: mediaInfo, isLoading: isLoadingMediaInfo)
                            .focusable()
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let details, !details.seasons.isEmpty {
                        let seasonEpisodes = details.episodes[activeSeason ?? ""] ?? []
                        let allEpisodes = details.allEpisodes

                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.t("Episodes", language: lang))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                            Spacer()
                            Text(L10n.format("{1} episodes", seasonEpisodes.count.formatted(), language: lang))
                                .font(.system(size: 25, weight: .medium))
                                .foregroundStyle(.white.opacity(0.70))
                        }

                        ScrollView(.horizontal) {
                            HStack(spacing: 16) {
                                ForEach(details.seasons, id: \.self) { season in
                                    Button(L10n.format("Season {1}", season, language: lang)) { selectedSeason = season }
                                        .font(.system(size: 25, weight: activeSeason == season ? .bold : .semibold))
                                        .buttonStyle(OzButtonStyle(variant: activeSeason == season ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .focusSection()

                        let hasEpisodeSnapshots = seasonEpisodes.contains { $0.artwork != nil }
                        LazyVGrid(
                            columns: hasEpisodeSnapshots ? snapshotEpisodeColumns : compactEpisodeColumns,
                            spacing: hasEpisodeSnapshots ? 20 : 16
                        ) {
                            ForEach(Array(seasonEpisodes.enumerated()), id: \.offset) { index, episode in
                                let number = episode.episodeNumber ?? (index + 1)
                                let isCurrentEpisode = historyEntry?.episode?.id == episode.id
                                let epDLJob = downloadManager.activeJob(section: .series, itemID: episode.id)
                                let epIsDownloaded = downloadManager.isDownloaded(section: .series, itemID: episode.id)
                                Button {
                                    onEpisodeFocusChange(episode.id)
                                    onPlayEpisode(episode, activeSeason, allEpisodes, resolvedSeries, false, isRestricted)
                                } label: {
                                    if hasEpisodeSnapshots {
                                        ZStack(alignment: .bottomLeading) {
                                            GeometryReader { geo in
                                                AsyncImage(url: episode.artwork) { image in
                                                    image.resizable()
                                                        .scaledToFill()
                                                        .frame(width: geo.size.width, height: geo.size.height)
                                                        .clipped()
                                                } placeholder: {
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.10, green: 0.17, blue: 0.28),
                                                            Color(red: 0.06, green: 0.09, blue: 0.16)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                }
                                            }

                                            LinearGradient(
                                                colors: [.black.opacity(0.10), .black.opacity(0.45), .black.opacity(0.92)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )

                                            VStack(alignment: .leading, spacing: 8) {
                                                HStack(spacing: 8) {
                                                    Text(String(format: "E%02d", number))
                                                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 4)
                                                        .background(
                                                            isCurrentEpisode
                                                                ? Color.pink.opacity(0.88)
                                                                : Color(red: 0.08, green: 0.44, blue: 0.54).opacity(0.92),
                                                            in: Capsule()
                                                        )
                                                    if let epDLJob {
                                                        Text("\(Int(epDLJob.progress * 100))%")
                                                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.white)
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 3)
                                                            .background((epDLJob.state == .paused ? Color.orange : Color.cyan).opacity(0.85), in: Capsule())
                                                    } else if epIsDownloaded {
                                                        Image(systemName: "arrow.down.circle.fill")
                                                            .font(.system(size: 18, weight: .bold))
                                                            .foregroundStyle(.green)
                                                    }
                                                    Spacer()
                                                    Image(systemName: isCurrentEpisode ? "play.circle.fill" : "play.circle")
                                                        .font(.system(size: 28, weight: .semibold))
                                                        .foregroundStyle(isCurrentEpisode ? .pink : .white.opacity(0.88))
                                                }

                                                Spacer(minLength: 0)

                                                Text(episode.episodeTitle(fallbackNumber: number))
                                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white)
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(2)
                                                    .minimumScaleFactor(0.82)

                                                if let epDLJob {
                                                    GeometryReader { bar in
                                                        ZStack(alignment: .leading) {
                                                            Capsule().fill(.white.opacity(0.24))
                                                            Capsule()
                                                                .fill(epDLJob.state == .paused ? Color.orange : Color.cyan)
                                                                .frame(width: max(8, bar.size.width * min(max(epDLJob.progress, 0), 1)))
                                                        }
                                                    }
                                                    .frame(height: 5)
                                                } else if isCurrentEpisode, let progress = historyEntry?.progress {
                                                    GeometryReader { bar in
                                                        ZStack(alignment: .leading) {
                                                            Capsule().fill(.white.opacity(0.24))
                                                            Capsule()
                                                                .fill(Color(red: 0.96, green: 0.22, blue: 0.20))
                                                                .frame(width: max(8, bar.size.width * min(max(progress, 0), 1)))
                                                        }
                                                    }
                                                    .frame(height: 5)
                                                }
                                            }
                                            .padding(16)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 170)
                                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .stroke(
                                                    isCurrentEpisode ? Color.pink.opacity(0.55) : Color.white.opacity(0.12),
                                                    lineWidth: isCurrentEpisode ? 2 : 1
                                                )
                                        )
                                    } else {
                                        VStack(alignment: .leading, spacing: 10) {
                                            HStack(spacing: 8) {
                                                Text(String(format: "E%02d", number))
                                                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 11)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        isCurrentEpisode
                                                            ? Color.pink.opacity(0.88)
                                                            : Color(red: 0.08, green: 0.42, blue: 0.52).opacity(0.92),
                                                        in: Capsule()
                                                    )
                                                Spacer()
                                                Image(systemName: isCurrentEpisode ? "play.circle.fill" : "play.circle")
                                                    .font(.system(size: 26, weight: .semibold))
                                                    .foregroundStyle(isCurrentEpisode ? .pink : .cyan.opacity(0.85))
                                            }

                                            Text(episode.episodeTitle(fallbackNumber: number))
                                                .font(.system(size: 21, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.94))
                                                .multilineTextAlignment(.leading)
                                                .lineLimit(2)
                                                .minimumScaleFactor(0.82)
                                                .frame(maxWidth: .infinity, alignment: .leading)

                                            if isCurrentEpisode, let progress = historyEntry?.progress {
                                                GeometryReader { bar in
                                                    ZStack(alignment: .leading) {
                                                        Capsule().fill(.white.opacity(0.22))
                                                        Capsule()
                                                            .fill(Color(red: 0.96, green: 0.22, blue: 0.20))
                                                            .frame(width: max(8, bar.size.width * min(max(progress, 0), 1)))
                                                    }
                                                }
                                                .frame(height: 4)
                                            }
                                        }
                                        .padding(16)
                                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                                        .background(
                                            Color(red: 0.09, green: 0.12, blue: 0.19).opacity(0.95),
                                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .stroke(
                                                    isCurrentEpisode ? Color.pink.opacity(0.55) : Color.white.opacity(0.11),
                                                    lineWidth: isCurrentEpisode ? 2 : 1
                                                )
                                        )
                                    }
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 15, focusScale: 1.04))
                                .focused($focusedEpisodeID, equals: episode.id)
                                .id(episode.id)
                                .contextMenu {
                                    let epDownloaded = downloadManager.downloadedItem(section: .series, itemID: episode.id)
                                    let epJob = downloadManager.activeJob(section: .series, itemID: episode.id)
                                    if isCurrentEpisode, (historyEntry?.resumeSeconds ?? 0) > 0 {
                                        Button {
                                            onEpisodeFocusChange(episode.id)
                                            onPlayEpisode(episode, activeSeason, allEpisodes, resolvedSeries, true, isRestricted)
                                        } label: {
                                            Label(L10n.t("Start from Beginning", language: lang), systemImage: "gobackward")
                                        }
                                    }
                                    if let epDownloaded {
                                        Button(role: .destructive) {
                                            downloadManager.deleteDownload(id: epDownloaded.id)
                                        } label: {
                                            Label("\(L10n.t("Delete Download", language: lang)) (\(epDownloaded.formattedSize))", systemImage: "trash")
                                        }
                                    } else if let epJob {
                                        Button(role: .destructive) {
                                            downloadManager.cancelDownload(id: epJob.id)
                                        } label: {
                                            Label(L10n.t("Cancel Download", language: lang), systemImage: "xmark.circle")
                                        }
                                    } else {
                                        Button {
                                            onDownloadEpisode(episode, activeSeason, resolvedSeries)
                                        } label: {
                                            Label(L10n.t("Download", language: lang), systemImage: "arrow.down.circle")
                                        }
                                    }
                                }
                            }
                        }
                        .id(activeSeason)
                        .focusSection()
                    }
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 36)
                }
                .onChange(of: focusedEpisodeID) { _, newValue in
                    if let newValue {
                        onEpisodeFocusChange(newValue)
                    }
                }
                .task(id: series.id) {
                    var loadedDetails: SeriesDetails?
                    do {
                        let loaded = try await loadDetails()
                        loadedDetails = loaded
                        details = loaded
                        let targetEpisodeID = initialFocusedEpisodeID ?? historyEntry?.episode?.id
                        if let targetEpisodeID, let targetSeason = loaded.seasonNumber(containing: targetEpisodeID) {
                            selectedSeason = targetSeason
                        } else if let savedSeason = historyEntry?.seasonNumber, loaded.seasons.contains(savedSeason) {
                            selectedSeason = savedSeason
                        } else {
                            selectedSeason = loaded.seasons.first
                        }
                        if let targetEpisodeID {
                            DispatchQueue.main.async {
                                proxy.scrollTo(targetEpisodeID, anchor: .center)
                                focusedEpisodeID = targetEpisodeID
                            }
                        }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    isLoadingMediaInfo = true
                    mediaInfo = await loadMediaInfo(loadedDetails)
                    isLoadingMediaInfo = false
                }
            }
        }
    }
}

private struct MediaMetadataChipsBar: View {
    @Environment(\.appLanguage) private var lang
    let info: MediaInfoDetails

    private func formattedVotes(_ votes: Int) -> String {
        if votes >= 1_000_000 {
            return String(format: "%.1fM", Double(votes) / 1_000_000.0)
        }
        if votes >= 1_000 {
            return "\(votes / 1_000)K"
        }
        return "\(votes)"
    }

    @ViewBuilder
    private func chip(_ text: String, tint: Color, filled: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 20, weight: .bold, design: .rounded))
            .foregroundStyle(filled ? .black : tint)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(filled ? tint : tint.opacity(0.14), in: Capsule())
    }

    var body: some View {
        HStack(spacing: 12) {
            if let year = info.releaseYear {
                chip(year, tint: .white.opacity(0.88))
            }
            if let cert = info.parentsGuide?.ageRating {
                chip(cert, tint: .orange, filled: true)
            }
            if let age = info.parentsGuide?.recommendedAge {
                chip(L10n.format("Ages {1}", age, language: lang), tint: .cyan)
            }
            if let rating = info.rating {
                let voteSuffix = info.imdbVotes.map { " (\(formattedVotes($0)))" } ?? ""
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                    Text("\(rating) IMDb\(voteSuffix)")
                        .foregroundStyle(.white)
                }
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.yellow.opacity(0.16), in: Capsule())
            }
            if let rt = info.rottenTomatoesScore {
                chip("RT \(rt)%", tint: Color(red: 0.96, green: 0.34, blue: 0.30))
            }
            if let duration = info.duration {
                chip(duration, tint: .white.opacity(0.78))
            }
        }
    }
}

private struct ParentsGuideCardView: View {
    @Environment(\.appLanguage) private var lang
    let info: MediaInfoDetails?
    let isLoading: Bool

    private func safetyBadgeColor(for score: Int) -> Color {
        if score >= 75 { return Color(red: 0.18, green: 0.84, blue: 0.44) }
        if score >= 50 { return .orange }
        return Color(red: 0.96, green: 0.28, blue: 0.26)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Label(L10n.t("Parents Guide & Content Advisory", language: lang), systemImage: "shield.lefthalf.filled")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Spacer()

                if let score = info?.parentsGuide?.safetyScore {
                    let badgeColor = safetyBadgeColor(for: score)
                    Text(L10n.format("Family Safety {1}/100", "\(score)", language: lang))
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(badgeColor.opacity(0.16), in: Capsule())
                }

                if let imdbID = info?.imdbID {
                    Text("IMDb · \(imdbID)")
                        .font(.system(size: 18, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.yellow.opacity(0.88))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.yellow.opacity(0.12), in: Capsule())
                }
            }

            if isLoading {
                Text(L10n.t("Checking certification and content advisories…", language: lang))
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.60))
            } else if let guide = info?.parentsGuide, guide.hasContent {
                if let watchFor = guide.watchFor {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.orange)
                            .padding(.top, 2)
                        Text(watchFor)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if let safetySummary = guide.safetySummary {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("VIOLENCE, MATURE CONTENT & SAFETY", language: lang))
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.cyan)
                        Text(safetySummary)
                            .font(.system(size: 22))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                }

                if let themesSummary = guide.themesSummary {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("THEMES & TONE", language: lang))
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.white.opacity(0.62))
                        Text(themesSummary)
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }
            } else {
                Text(L10n.t("No detailed Parents Guide advisory found for this title.", language: lang))
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.58))
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.08, green: 0.11, blue: 0.17).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(.white.opacity(0.11), lineWidth: 1.5)
                )
        )
    }
}

private struct MovieDetailsView: View {
    @Environment(\.appLanguage) private var lang
    @State private var info: MediaInfoDetails?
    @State private var isLoading = true
    @FocusState private var focusedPlay: Bool

    let movie: StreamItem
    let historyEntry: WatchHistoryEntry?
    let isFavourite: Bool
    let isWatchLater: Bool
    let downloadManager: DownloadManager
    let maxMovieRating: String
    let onToggleFavourite: () -> Void
    let onToggleWatchLater: () -> Void
    let onStartDownload: () -> Void
    let loadDetails: () async -> MediaInfoDetails
    let onBack: () -> Void
    let onPlay: (Bool, Bool) -> Void

    private var isRestricted: Bool {
        ParentalRatingGuard.isRestricted(ageRating: info?.parentsGuide?.ageRating, maxAllowed: maxMovieRating)
    }

    private var canResume: Bool {
        guard let historyEntry else { return false }
        return !historyEntry.isCompleted && historyEntry.resumeSeconds >= 10
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            GeometryReader { geo in
                OzResilientImage(
                    urls: [info?.backdropURL, movie.backdrop, movie.artwork, info?.artwork],
                    contentMode: .fill
                ) {
                    Color.clear
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .blur(radius: 18)
                .opacity(0.35)
            }
            .ignoresSafeArea()
            .overlay(
                LinearGradient(
                    colors: [
                        Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.42),
                        Color(red: 0.035, green: 0.045, blue: 0.075).opacity(0.86),
                        Color(red: 0.035, green: 0.045, blue: 0.075)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack {
                        Button {
                            onBack()
                        } label: {
                            Label(L10n.t("Back", language: lang), systemImage: "chevron.left")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                        Spacer()
                    }
                    .focusSection()

                    HStack(alignment: .top, spacing: 40) {
                        OzResilientImage(
                            urls: [movie.artwork, info?.artwork, info?.backdropURL, movie.backdrop],
                            contentMode: .fill
                        ) {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(.white.opacity(0.08))
                                .overlay(
                                    Image(systemName: "film")
                                        .font(.system(size: 64))
                                        .foregroundStyle(.white.opacity(0.45))
                                )
                        }
                        .frame(width: 260, height: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(.white.opacity(0.16), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 20, y: 8)

                        VStack(alignment: .leading, spacing: 18) {
                            Text(info?.title ?? movie.name)
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            if let info {
                                MediaMetadataChipsBar(info: info)
                            }

                            if let genre = info?.genre {
                                Text(genre)
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.cyan)
                                    .lineLimit(1)
                            }

                            if isLoading {
                                HStack(spacing: 14) {
                                    ProgressView().tint(.cyan)
                                    Text(L10n.t("Loading IMDb details & Parents Guide…", language: lang))
                                        .font(.system(size: 23, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            } else if let plot = info?.plot {
                                Text(plot)
                                    .font(.system(size: 24))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(5)
                            }

                            if let cast = info?.cast {
                                Text(L10n.format("Cast: {1}", cast, language: lang))
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .lineLimit(2)
                            }

                            if let director = info?.director {
                                Text(L10n.format("Director: {1}", director, language: lang))
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(1)
                            }

                            HStack(spacing: 14) {
                                Button {
                                    onPlay(false, isRestricted)
                                } label: {
                                    Label(
                                        L10n.t(
                                            isRestricted
                                                ? "Restricted · Enter PIN to Play"
                                                : (canResume ? "Continue Watching" : "Play Movie"),
                                            language: lang
                                        ),
                                        systemImage: isRestricted ? "lock.fill" : "play.fill"
                                    )
                                    .font(.system(size: 24, weight: .bold))
                                    .lineLimit(1)
                                }
                                .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 15, horizontalPadding: 26, verticalPadding: 14))
                                .focused($focusedPlay)

                                if canResume {
                                    Button {
                                        onPlay(true, isRestricted)
                                    } label: {
                                        Label(L10n.t("Start from Beginning", language: lang), systemImage: "gobackward")
                                            .font(.system(size: 21, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                }

                                Button {
                                    onToggleFavourite()
                                } label: {
                                    Image(systemName: isFavourite ? "heart.fill" : "heart")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundStyle(isFavourite ? .pink : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                .accessibilityLabel(L10n.t(isFavourite ? "Favourited" : "Add to Favourites", language: lang))

                                Button {
                                    onToggleWatchLater()
                                } label: {
                                    Image(systemName: isWatchLater ? "bookmark.fill" : "bookmark")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundStyle(isWatchLater ? .cyan : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                .accessibilityLabel(L10n.t(isWatchLater ? "In Watch Later" : "Watch Later", language: lang))

                                let downloadedMovie = downloadManager.downloadedItem(section: .movies, itemID: movie.id)
                                let movieDownloadJob = downloadManager.activeJob(section: .movies, itemID: movie.id)
                                if let downloadedMovie {
                                    Button {
                                        downloadManager.deleteDownload(id: downloadedMovie.id)
                                    } label: {
                                        Label(downloadedMovie.formattedSize, systemImage: "checkmark.circle.fill")
                                            .font(.system(size: 21, weight: .semibold))
                                            .foregroundStyle(.green)
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                    .accessibilityLabel(L10n.t("Downloaded", language: lang))
                                } else if let movieDownloadJob {
                                    let jobLabel: String = switch movieDownloadJob.state {
                                    case .queued: L10n.t("Queued", language: lang)
                                    case .downloading: "\(Int(movieDownloadJob.progress * 100))%"
                                    case .paused: "\(L10n.t("Resume", language: lang)) · \(Int(movieDownloadJob.progress * 100))%"
                                    case .failed: L10n.t("Retry", language: lang)
                                    }
                                    Button {
                                        switch movieDownloadJob.state {
                                        case .failed:
                                            downloadManager.retryDownload(id: movieDownloadJob.id)
                                        case .paused:
                                            downloadManager.resumeDownload(id: movieDownloadJob.id)
                                        case .downloading, .queued:
                                            downloadManager.pauseDownload(id: movieDownloadJob.id)
                                        }
                                    } label: {
                                        Label(
                                            jobLabel,
                                            systemImage: movieDownloadJob.state == .paused ? "play.circle.fill" : "pause.circle.fill"
                                        )
                                        .font(.system(size: 21, weight: .semibold))
                                        .foregroundStyle(movieDownloadJob.state == .paused ? .orange : .cyan)
                                        .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                } else {
                                    Button {
                                        onStartDownload()
                                    } label: {
                                        Label(L10n.t("Download", language: lang), systemImage: "arrow.down.circle")
                                            .font(.system(size: 21, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                }
                            }
                            .padding(.top, 6)

                            if let notice = downloadManager.statusNotice {
                                Text(L10n.t(notice, language: lang))
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .focusSection()

                    ParentsGuideCardView(info: info, isLoading: isLoading)
                        .focusable()
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 34)
            }
        }
        .onAppear {
            focusedPlay = true
        }
        .task(id: movie.id) {
            isLoading = true
            info = await loadDetails()
            isLoading = false
        }
    }
}

@MainActor
@Observable
private final class PhoneSetupServer {
    private var listener: NWListener?
    private let sessionToken = String(UUID().uuidString.prefix(8))
    private let ciContext = CIContext()

    var setupURL: String?
    var qrImage: UIImage?
    var statusMessage: String?

    func start(current: ProviderCredentials, onReceive: @escaping @MainActor @Sendable (ProviderCredentials) -> Void) {
        stop()
        guard let ip = Self.localWiFiIPv4Address() else {
            statusMessage = "Connect Apple TV to Wi-Fi to enable iPhone QR setup."
            return
        }
        guard let listener = try? NWListener(using: .tcp) else {
            statusMessage = "Could not start local iPhone setup server."
            return
        }
        let token = sessionToken
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            Self.handle(connection: connection, token: token, current: current, onReceive: onReceive)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { @MainActor in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        let urlString = "http://\(ip):\(port)/?t=\(token)"
                        self.setupURL = "http://\(ip):\(port)"
                        self.qrImage = self.makeQRImage(from: urlString)
                        self.statusMessage = nil
                    }
                case .failed:
                    self.stop()
                    self.statusMessage = "Local setup server stopped."
                default:
                    break
                }
            }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        setupURL = nil
        qrImage = nil
    }

    nonisolated private static func handle(
        connection: NWConnection,
        token: String,
        current: ProviderCredentials,
        onReceive: @escaping @MainActor @Sendable (ProviderCredentials) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            guard let data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let lines = request.components(separatedBy: "\r\n")
            let requestLine = (lines.first ?? "").split(separator: " ")
            let method = requestLine.first.map(String.init) ?? "GET"
            let target = requestLine.count > 1 ? String(requestLine[1]) : "/"
            let reqToken = PhoneSetupHTTP.extractQueryToken(fromRequestTarget: target)

            guard reqToken == token else {
                Self.sendHTTP(connection: connection, status: "403 Forbidden", body: "<h3>Scan the QR code on your Apple TV.</h3>")
                return
            }

            if method == "POST", let bodyRange = request.range(of: "\r\n\r\n") {
                let body = String(request[bodyRange.upperBound...])
                if let creds = PhoneSetupHTTP.parseCredentials(fromFormBody: body) {
                    let html = PhoneSetupHTTP.renderHTMLPage(current: creds, saved: true, token: token)
                    Self.sendHTTP(connection: connection, status: "200 OK", body: html)
                    Task { @MainActor in
                        onReceive(creds)
                    }
                    return
                }
            }

            let html = PhoneSetupHTTP.renderHTMLPage(current: current, saved: false, token: token)
            Self.sendHTTP(connection: connection, status: "200 OK", body: html)
        }
    }

    nonisolated private static func sendHTTP(connection: NWConnection, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)
        connection.send(content: response, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func makeQRImage(from text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func localWiFiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(decoding: hostBuffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
                    let name = String(cString: current.pointee.ifa_name)
                    if name == "en0" || name == "en1" {
                        return ip
                    }
                    if fallback == nil {
                        fallback = ip
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return fallback
    }
}

private struct ProviderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @State private var sourceType: ProviderSourceType
    @State private var server: String
    @State private var username: String
    @State private var password: String
    @State private var xmltvURL: String
    @State private var epgOffsetMinutes: Int
    @State private var syncWithICloud: Bool
    @State private var nearbySync = NearbyProviderSync()
    @State private var phoneServer = PhoneSetupServer()
    @State private var savedProviders: [SavedProviderProfile] = []
    @State private var didAutoImport = false
    let allowsCancel: Bool
    let isDemoMode: Bool
    let onTryDemo: (() -> Void)?
    let onSave: (ProviderCredentials, Bool) -> Void

    init(
        initialCredentials: ProviderCredentials,
        initialSyncWithICloud: Bool,
        allowsCancel: Bool = true,
        isDemoMode: Bool = false,
        onTryDemo: (() -> Void)? = nil,
        onSave: @escaping (ProviderCredentials, Bool) -> Void
    ) {
        _sourceType = State(initialValue: initialCredentials.isM3U ? .m3u : .xtream)
        _server = State(initialValue: initialCredentials.server)
        _username = State(initialValue: initialCredentials.username)
        _password = State(initialValue: initialCredentials.password)
        _xmltvURL = State(initialValue: initialCredentials.xmltvURL)
        _epgOffsetMinutes = State(initialValue: initialCredentials.epgOffsetMinutes)
        _syncWithICloud = State(initialValue: initialSyncWithICloud)
        self.allowsCancel = allowsCancel
        self.isDemoMode = isDemoMode
        self.onTryDemo = onTryDemo
        self.onSave = onSave
    }

    private var draft: ProviderCredentials {
        ProviderCredentials(
            server: server,
            username: sourceType == .m3u ? "" : username,
            password: sourceType == .m3u ? "" : password,
            sourceType: sourceType,
            xmltvURL: xmltvURL,
            epgOffsetMinutes: epgOffsetMinutes
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 44) {
            VStack(alignment: .leading, spacing: 22) {
                if !allowsCancel {
                    Text("OzOTV")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                }
                Text(L10n.t("Connect your provider", language: lang))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                HStack(spacing: 14) {
                    Button {
                        sourceType = .xtream
                    } label: {
                        Text("Xtream Codes")
                            .font(.system(size: 22, weight: .bold))
                    }
                    .buttonStyle(OzButtonStyle(variant: sourceType == .xtream ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))

                    Button {
                        sourceType = .m3u
                    } label: {
                        Text("M3U / M3U8 Playlist")
                            .font(.system(size: 22, weight: .bold))
                    }
                    .buttonStyle(OzButtonStyle(variant: sourceType == .m3u ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                }
                Text(
                    L10n.t(
                        syncWithICloud
                            ? "Scan the QR code with your iPhone to paste or AutoFill from iCloud Passwords, or enter details below."
                            : "Saved only on this device. Not synced with iCloud.",
                        language: lang
                    )
                )
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                TextField(
                    L10n.t(sourceType == .m3u ? "M3U Playlist URL (https://example.com/playlist.m3u)" : "Server URL (https://example.com:8080)", language: lang),
                    text: $server
                )
                    .font(.system(size: 25))
#if !os(macOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
#endif
                if sourceType == .xtream {
                    TextField(L10n.t("Username", language: lang), text: $username)
                        .font(.system(size: 25))
#if !os(macOS)
                        .textInputAutocapitalization(.never)
#endif
                    SecureField(L10n.t("Password", language: lang), text: $password)
                        .font(.system(size: 25))
                }
                TextField(L10n.t("Optional XMLTV EPG URL (.xml / .xml.gz)", language: lang), text: $xmltvURL)
                    .font(.system(size: 23))
#if !os(macOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
#endif
                Button {
                    let opts = EPGOffsetFormatter.standardMinuteOptions
                    let idx = opts.firstIndex(of: epgOffsetMinutes) ?? (opts.firstIndex(of: 0) ?? 0)
                    epgOffsetMinutes = opts[(idx + 1) % opts.count]
                } label: {
                    HStack {
                        Text("EPG Time Shift")
                            .font(.system(size: 22, weight: .semibold))
                        Spacer()
                        Text(EPGOffsetFormatter.label(forMinutes: epgOffsetMinutes))
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.cyan)
                    }
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                Toggle(isOn: $syncWithICloud) {
                    Text(L10n.t("Sync with iCloud", language: lang))
                        .font(.system(size: 25, weight: .semibold))
                }
                .tint(.cyan)

                if !nearbySync.discoveredPeers.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("NEARBY APPLE TV ON WI-FI", language: lang))
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.cyan)
                        HStack(spacing: 14) {
                            ForEach(nearbySync.discoveredPeers) { peer in
                                Button {
                                    nearbySync.importCredentials(from: peer) { imported in
                                        guard let imported else { return }
                                        sourceType = imported.isM3U ? .m3u : .xtream
                                        server = imported.server
                                        username = imported.username
                                        password = imported.password
                                        xmltvURL = imported.xmltvURL
                                        epgOffsetMinutes = imported.epgOffsetMinutes
                                        onSave(imported, syncWithICloud)
                                        if allowsCancel {
                                            dismiss()
                                        }
                                    }
                                } label: {
                                    Label(L10n.format("Import from {1}", peer.name, language: lang), systemImage: "appletv.fill")
                                        .font(.system(size: 22, weight: .bold))
                                }
                                .buttonStyle(OzButtonStyle(variant: .primary))
                            }
                        }
                    }
                }

                if let status = nearbySync.statusMessage ?? phoneServer.statusMessage {
                    Text(status)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.cyan.opacity(0.9))
                }

                if !savedProviders.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("Saved Providers", language: lang).uppercased())
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.cyan)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(savedProviders) { profile in
                                    let isCurrent = profile.credentials.normalized == draft.normalized && !isDemoMode
                                    HStack(spacing: 8) {
                                        Button {
                                            sourceType = profile.credentials.isM3U ? .m3u : .xtream
                                            server = profile.credentials.server
                                            username = profile.credentials.username
                                            password = profile.credentials.password
                                            xmltvURL = profile.credentials.xmltvURL
                                            epgOffsetMinutes = profile.credentials.epgOffsetMinutes
                                            onSave(profile.credentials, syncWithICloud)
                                            if allowsCancel { dismiss() }
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: isCurrent ? "checkmark.circle.fill" : "server.rack")
                                                    .foregroundStyle(isCurrent ? .cyan : .white.opacity(0.8))
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(profile.name)
                                                        .font(.system(size: 19, weight: .bold))
                                                        .lineLimit(1)
                                                    Text(profile.credentials.isM3U ? "M3U Playlist" : profile.credentials.username)
                                                        .font(.system(size: 15))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                        .buttonStyle(OzButtonStyle(variant: isCurrent ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))

                                        if savedProviders.count > 1 || !isCurrent {
                                            Button {
                                                savedProviders = SavedProvidersStore.remove(id: profile.id, syncToICloud: syncWithICloud)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 18, weight: .semibold))
                                            }
                                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 14, verticalPadding: 12))
                                            .accessibilityLabel(L10n.t("Remove", language: lang))
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .focusSection()
                }

                HStack(spacing: 18) {
                    if allowsCancel {
                        Button(L10n.t("Cancel", language: lang)) { dismiss() }
                            .font(.system(size: 24, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: .secondary))
                    }
                    if let onTryDemo {
                        Button {
                            onTryDemo()
                            if allowsCancel { dismiss() }
                        } label: {
                            Label(
                                L10n.t(isDemoMode ? "Exit Demo" : "Try Demo Streams", language: lang),
                                systemImage: isDemoMode ? "xmark.circle" : "play.rectangle.on.rectangle"
                            )
                            .font(.system(size: 22, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary))
                    }
                    if draft.isComplete {
                        Button {
                            if nearbySync.isSharing {
                                nearbySync.stopSharing()
                            } else {
                                nearbySync.startSharing(credentials: draft)
                            }
                        } label: {
                            Label(
                                L10n.t(nearbySync.isSharing ? "Stop Sharing" : "Share on Wi-Fi", language: lang),
                                systemImage: nearbySync.isSharing ? "wifi.slash" : "wifi"
                            )
                            .font(.system(size: 23, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary))
                    }
                    Button(L10n.t("Save & Connect", language: lang)) {
                        onSave(draft, syncWithICloud)
                        if allowsCancel {
                            dismiss()
                        }
                    }
                    .font(.system(size: 24, weight: .semibold))
                    .buttonStyle(OzButtonStyle(variant: .primary))
                    .disabled(!draft.isComplete)
                }
                .focusSection()

                Text(L10n.t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions.", language: lang))
                    .font(.system(size: 17))
                    .foregroundStyle(.white.opacity(0.48))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 720, alignment: .leading)

            VStack(spacing: 18) {
                Label(L10n.t("iPhone Quick Setup", language: lang), systemImage: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.cyan)

                if let qrImage = phoneServer.qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding(18)
                        .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.white.opacity(0.06))
                        .frame(width: 276, height: 276)
                        .overlay(ProgressView().tint(.cyan))
                }

                Text(L10n.t("Point your iPhone camera here to paste or AutoFill from iCloud Passwords.", language: lang))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 290)

                if let urlText = phoneServer.setupURL {
                    Text(urlText)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.50))
                }
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(.white.opacity(0.10), lineWidth: 1)
                    )
            )
        }
        .padding(48)
        .onAppear {
            savedProviders = SavedProvidersStore.load(includeICloud: syncWithICloud)
            nearbySync.startBrowsing()
            phoneServer.start(current: draft) { received in
                server = received.server
                username = received.username
                password = received.password
                onSave(received, syncWithICloud)
                if allowsCancel {
                    dismiss()
                }
            }
        }
        .onChange(of: nearbySync.discoveredPeers) { _, peers in
            guard !allowsCancel, syncWithICloud, !didAutoImport, let firstPeer = peers.first else { return }
            didAutoImport = true
            nearbySync.importCredentials(from: firstPeer) { imported in
                guard let imported else {
                    didAutoImport = false
                    return
                }
                server = imported.server
                username = imported.username
                password = imported.password
                onSave(imported, syncWithICloud)
            }
        }
        .onDisappear {
            nearbySync.stopSharing()
            nearbySync.stopBrowsing()
            phoneServer.stop()
        }
    }
}

private struct PINPromptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    let existingPIN: String
    let isConfiguring: Bool
    let onSuccess: (String) -> Void
    let onRemovePIN: () -> Void

    @State private var pinInput = ""
    @State private var errorText: String?

    private var sanitizedPIN: String {
        String(pinInput.filter(\.isNumber).prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(L10n.t(isConfiguring ? "Set 4-Digit PIN" : "Enter 4-Digit PIN", language: lang))
                .font(.system(size: 36, weight: .bold, design: .rounded))

            SecureField(L10n.t("4-digit PIN", language: lang), text: $pinInput)
                .font(.system(size: 28, weight: .bold, design: .monospaced))
#if !os(macOS)
                .keyboardType(.numberPad)
#endif

            if let errorText {
                Text(errorText)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 18) {
                Button(L10n.t("Cancel", language: lang)) { dismiss() }
                    .font(.system(size: 24, weight: .semibold))
                    .buttonStyle(OzButtonStyle(variant: .secondary))

                if isConfiguring && existingPIN.count == 4 {
                    Button(L10n.t("Remove PIN", language: lang)) {
                        onRemovePIN()
                        dismiss()
                    }
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.orange)
                    .buttonStyle(OzButtonStyle(variant: .secondary))
                }

                Button(L10n.t("Confirm", language: lang)) {
                    let clean = sanitizedPIN
                    if isConfiguring {
                        onSuccess(clean)
                        dismiss()
                    } else if clean == existingPIN {
                        onSuccess(clean)
                        dismiss()
                    } else {
                        errorText = L10n.t("Incorrect PIN. Try again.", language: lang)
                        pinInput = ""
                    }
                }
                .font(.system(size: 24, weight: .bold))
                .buttonStyle(OzButtonStyle(variant: .primary))
                .disabled(sanitizedPIN.count != 4)
            }
        }
        .padding(48)
        .frame(width: 720)
    }
}

private struct TasteOnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let profileName: String
    let isKidsProfile: Bool
    let libraryItems: [LibrarySection: [StreamItem]]
    let categories: [LibrarySection: [ProviderCategory]]
    let hiddenCategoryKeys: Set<String>
    let onSave: (TasteProfile, [(section: LibrarySection, item: StreamItem)]) -> Void

    @State private var step = 1
    @State private var draft: TasteProfile
    @State private var studioBuckets: [RecommendationEngine.ProviderStudioBucket] = []
    @State private var seedCandidates: [RecommendationItem] = []
    @FocusState private var focusedAction: String?

    private var totalSteps: Int { isKidsProfile ? 2 : 5 }

    init(
        profileName: String,
        isKidsProfile: Bool,
        initialProfile: TasteProfile,
        defaultLanguageCode: String,
        libraryItems: [LibrarySection: [StreamItem]],
        categories: [LibrarySection: [ProviderCategory]],
        hiddenCategoryKeys: Set<String>,
        onSave: @escaping (TasteProfile, [(section: LibrarySection, item: StreamItem)]) -> Void
    ) {
        self.profileName = profileName
        self.isKidsProfile = isKidsProfile
        self.libraryItems = libraryItems
        self.categories = categories
        self.hiddenCategoryKeys = hiddenCategoryKeys
        self.onSave = onSave
        var starting = initialProfile
        if starting.contentLanguages.isEmpty {
            let validCodes = Set(RecommendationEngine.languageOptions.map(\.id))
            var defaults: [String] = []
            if validCodes.contains(defaultLanguageCode) {
                defaults.append(defaultLanguageCode)
            }
            if !defaults.contains("en") {
                defaults.append("en")
            }
            starting.contentLanguages = defaults
        }
        _draft = State(initialValue: starting)
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }
    private func tf(_ key: String, _ arg: String) -> String { L10n.format(key, arg, language: lang) }

    private func toggleValue(_ value: String, in array: inout [String]) {
        if let idx = array.firstIndex(of: value) {
            array.remove(at: idx)
        } else {
            array.append(value)
        }
    }

    /// 3-state genre cycling: Neutral → Love ❤️ → Never Show 🚫 → Neutral
    private func cycleGenre(_ id: String) {
        if draft.genres.contains(id) {
            draft.genres.removeAll { $0 == id }
            if !draft.excludedGenres.contains(id) {
                draft.excludedGenres.append(id)
            }
        } else if draft.excludedGenres.contains(id) {
            draft.excludedGenres.removeAll { $0 == id }
        } else {
            draft.genres.append(id)
        }
    }

    /// 3-state provider studio cycling: Neutral → Boost ⭐ → Mute 🚫 → Neutral
    private func cycleStudio(_ key: String) {
        if draft.boostedCategoryKeys.contains(key) {
            draft.boostedCategoryKeys.removeAll { $0 == key }
            if !draft.excludedCategoryKeys.contains(key) {
                draft.excludedCategoryKeys.append(key)
            }
        } else if draft.excludedCategoryKeys.contains(key) {
            draft.excludedCategoryKeys.removeAll { $0 == key }
        } else {
            draft.boostedCategoryKeys.append(key)
        }
    }

    /// 3-state title calibration: Neutral → Love ❤️ → Not for Me 👎 → Neutral
    private func cycleCalibration(_ rec: RecommendationItem) {
        let entryID = rec.id
        if draft.lovedItemIDs.contains(entryID) {
            draft.lovedItemIDs.removeAll { $0 == entryID }
            draft.seedItemIDs.removeAll { $0 == entryID }
            if !draft.dislikedItemIDs.contains(entryID) {
                draft.dislikedItemIDs.append(entryID)
            }
            if !draft.dismissedItemIDs.contains(entryID) {
                draft.dismissedItemIDs.append(entryID)
            }
            if let cid = rec.item.categoryID {
                let key = "\(rec.section.id)-\(cid)"
                draft.downvotedCategoryKeys[key, default: 0] += 1
            }
        } else if draft.dislikedItemIDs.contains(entryID) {
            draft.dislikedItemIDs.removeAll { $0 == entryID }
            draft.dismissedItemIDs.removeAll { $0 == entryID }
        } else {
            draft.lovedItemIDs.append(entryID)
            if !draft.seedItemIDs.contains(entryID) {
                draft.seedItemIDs.append(entryID)
            }
            draft.dislikedItemIDs.removeAll { $0 == entryID }
            draft.dismissedItemIDs.removeAll { $0 == entryID }
        }

        var catKeys: [String] = []
        for selectedID in draft.lovedItemIDs {
            if let match = seedCandidates.first(where: { $0.id == selectedID }),
               let catID = match.item.categoryID {
                let key = "\(match.section.id)-\(catID)"
                if !catKeys.contains(key) { catKeys.append(key) }
            }
        }
        draft.seedCategoryKeys = catKeys
    }

    private func finishAndSave() {
        var finalProfile = draft
        finalProfile.hasCompletedOnboarding = true
        finalProfile.dismissedOnboardingBanner = true
        let lovedItems: [(section: LibrarySection, item: StreamItem)] = seedCandidates
            .filter { finalProfile.lovedItemIDs.contains($0.id) }
            .map { ($0.section, $0.item) }
        onSave(finalProfile, lovedItems)
        dismiss()
    }

    private func advanceStep() {
        if isKidsProfile {
            if step < totalSteps {
                withAnimation(.easeInOut(duration: 0.18)) { step += 1 }
            } else {
                finishAndSave()
            }
            return
        }

        if step == 3 {
            let langs = draft.contentLanguages
            let items = libraryItems
            let cats = categories
            let hidden = hiddenCategoryKeys
            Task {
                let studios = await Task.detached(priority: .userInitiated) {
                    RecommendationEngine.discoverProviderStudios(
                        categories: cats,
                        items: items,
                        hiddenCategoryKeys: hidden,
                        preferredLanguages: langs,
                        kidsMode: false,
                        limit: 12
                    )
                }.value
                studioBuckets = studios
                withAnimation(.easeInOut(duration: 0.18)) { step = 4 }
            }
        } else if step == 4 {
            let draftCopy = draft
            let items = libraryItems
            let cats = categories
            let hidden = hiddenCategoryKeys
            Task {
                let picks = await Task.detached(priority: .userInitiated) {
                    RecommendationEngine.onboardingSeedCandidates(
                        for: draftCopy,
                        libraryItems: items,
                        categories: cats,
                        hiddenCategoryKeys: hidden,
                        limit: 12
                    )
                }.value
                seedCandidates = picks
                withAnimation(.easeInOut(duration: 0.18)) { step = 5 }
            }
        } else if step < totalSteps {
            withAnimation(.easeInOut(duration: 0.18)) { step += 1 }
        } else {
            finishAndSave()
        }
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.048, blue: 0.082).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 30) {
                // Header + profile scope badge + step indicator
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            Text(t("Personalize OzOTV"))
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Label(
                                isKidsProfile ? "\(t("Kids")) · \(profileName)" : profileName,
                                systemImage: isKidsProfile ? "figure.and.child.holdinghands" : "person.crop.circle.fill"
                            )
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(isKidsProfile ? Color.orange : theme.accent, in: Capsule())
                        }
                        HStack(spacing: 10) {
                            ForEach(1...totalSteps, id: \.self) { idx in
                                Capsule()
                                    .fill(idx <= step ? (isKidsProfile ? Color.orange : theme.accent) : Color.white.opacity(0.18))
                                    .frame(width: idx == step ? 64 : 32, height: 6)
                                    .animation(.easeOut(duration: 0.2), value: step)
                            }
                            Text("\(step) / \(totalSteps)")
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.68))
                                .padding(.leading, 8)
                        }
                    }

                    Spacer()

                    if step > 1 || draft.hasCompletedOnboarding {
                        Button(t("Save & Close")) {
                            finishAndSave()
                        }
                        .font(.system(size: 22, weight: .bold))
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))
                    }

                    Button(t("Cancel")) {
                        dismiss()
                    }
                    .font(.system(size: 22, weight: .semibold))
                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 22, verticalPadding: 12))
                }
                .focusSection()

                Spacer(minLength: 0)

                Group {
                    if isKidsProfile {
                        switch step {
                        case 1: stepKidsAgeAndLanguageView
                        default: stepKidsWorldsView
                        }
                    } else {
                        switch step {
                        case 1: stepLanguagesAndFormatView
                        case 2: stepGenresThreeStateView
                        case 3: stepQualityEraMoodView
                        case 4: stepProviderStudiosAndSportsView
                        default: stepCalibrateTitlesView
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)

                HStack(spacing: 20) {
                    if step > 1 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
                        } label: {
                            Label(t("Back"), systemImage: "chevron.left")
                                .font(.system(size: 24, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 28, verticalPadding: 14))
                    }

                    Spacer()

                    Button {
                        advanceStep()
                    } label: {
                        HStack(spacing: 10) {
                            Text(t(step < totalSteps ? "Next" : "Finish"))
                            if step < totalSteps {
                                Image(systemName: "chevron.right")
                            }
                        }
                        .font(.system(size: 25, weight: .bold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 40, verticalPadding: 14))
                    .focused($focusedAction, equals: "primary")
                }
                .focusSection()
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 46)
        }
        .onExitCommand {
            if step > 1 {
                withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
            } else {
                dismiss()
            }
        }
    }

    // MARK: Adult Step 1 — Languages, Audio/Sub & Format

    private var stepLanguagesAndFormatView: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("Content Languages"))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 4), spacing: 16) {
                    ForEach(RecommendationEngine.languageOptions) { opt in
                        let selected = draft.contentLanguages.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.contentLanguages)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                Text(t(opt.titleKey))
                                    .font(.system(size: 22, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 14))
                    }
                }
            }
            .focusSection()

            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Movies vs. TV Series"))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("balanced", "Balanced"), ("movies", "Mostly Movies"), ("series", "Mostly Series")], id: \.0) { code, label in
                            let selected = draft.contentMix == code
                            Button(t(label)) { draft.contentMix = code }
                                .font(.system(size: 20, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Audio & Subtitles Style"))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("any", "No Preference"), ("subtitled", "Subtitled"), ("dubbed", "Dubbed")], id: \.0) { code, label in
                            let selected = draft.dubSubPreference == code
                            Button(t(label)) { draft.dubSubPreference = code }
                                .font(.system(size: 20, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                        }
                    }
                }
            }
            .focusSection()
        }
    }

    // MARK: Adult Step 2 — 3-State Genres (Love ❤️ / Never Show 🚫 / Neutral)

    private var stepGenresThreeStateView: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("Love It or Never Show"))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(t("Click once to Love ❤️ · Click again to Never Show 🚫 · Click a third time to reset"))
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.70))
                }
                Spacer()
                HStack(spacing: 12) {
                    if !draft.genres.isEmpty {
                        Text("❤️ \(draft.genres.count)")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(theme.accent, in: Capsule())
                    }
                    if !draft.excludedGenres.isEmpty {
                        Text("🚫 \(draft.excludedGenres.count)")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.80), in: Capsule())
                    }
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 5), spacing: 18) {
                ForEach(RecommendationEngine.genreOptions) { opt in
                    let isLoved = draft.genres.contains(opt.id)
                    let isBlocked = draft.excludedGenres.contains(opt.id)
                    Button {
                        cycleGenre(opt.id)
                    } label: {
                        VStack(spacing: 10) {
                            Image(systemName: isLoved ? "heart.fill" : (isBlocked ? "nosign" : opt.icon))
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(isLoved ? .black : (isBlocked ? .red : .white))
                            Text(t(opt.titleKey))
                                .font(.system(size: 21, weight: .semibold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            Text(isLoved ? t("Love") : (isBlocked ? t("Never") : " "))
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(isLoved ? .black.opacity(0.75) : (isBlocked ? .red : .clear))
                        }
                        .frame(maxWidth: .infinity, minHeight: 126)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(isBlocked ? Color.red.opacity(0.75) : .clear, lineWidth: 2.5)
                        )
                    }
                    .buttonStyle(OzButtonStyle(variant: isLoved ? .primary : .secondary, cornerRadius: 18, horizontalPadding: 14, verticalPadding: 14))
                }
            }
            .focusSection()
        }
    }

    // MARK: Adult Step 3 — Quality Bar, Release Era & Moods

    private var stepQualityEraMoodView: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Minimum IMDb Rating"))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([(0.0, "Anything"), (6.5, "★ 6.5+ Solid"), (7.5, "★ 7.5+ Acclaimed")], id: \.0) { val, label in
                            let selected = abs(draft.minRating - val) < 0.05
                            Button(t(label)) { draft.minRating = val }
                                .font(.system(size: 20, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 13))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Release Era"))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("all", "All Eras"), ("recent", "2021+ Latest"), ("modern", "2010s+"), ("classics", "Classics")], id: \.0) { code, label in
                            let selected = draft.preferredEra == code
                            Button(t(label)) {
                                draft.preferredEra = code
                                draft.recency = (code == "recent") ? "new" : "all"
                            }
                            .font(.system(size: 20, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 13))
                        }
                    }
                }
            }
            .focusSection()

            VStack(alignment: .leading, spacing: 14) {
                Text(t("Mood & Vibe"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 3), spacing: 16) {
                    ForEach(RecommendationEngine.moodOptions) { opt in
                        let selected = draft.moods.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.moods)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                    .font(.system(size: 24, weight: .semibold))
                                Text(t(opt.titleKey))
                                    .font(.system(size: 22, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 54)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 16, horizontalPadding: 22, verticalPadding: 16))
                    }
                }
            }
            .focusSection()
        }
    }

    // MARK: Adult Step 4 — Provider Studios/Categories (Boost ⭐ / Mute 🚫) + Sports

    private var stepProviderStudiosAndSportsView: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !studioBuckets.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Your Provider's Top Studios & Categories"))
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(t("Click once to Boost ⭐ · Click again to Mute 🚫 · Third click resets"))
                                .font(.system(size: 19))
                                .foregroundStyle(.white.opacity(0.68))
                        }
                        Spacer()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 14) {
                        ForEach(studioBuckets.prefix(12)) { bucket in
                            let isBoosted = draft.boostedCategoryKeys.contains(bucket.key)
                            let isMuted = draft.excludedCategoryKeys.contains(bucket.key)
                            Button {
                                cycleStudio(bucket.key)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isBoosted ? "star.fill" : (isMuted ? "nosign" : bucket.section.icon))
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundStyle(isBoosted ? .black : (isMuted ? .red : theme.accent))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bucket.category.name)
                                            .font(.system(size: 19, weight: .semibold))
                                            .lineLimit(1)
                                        Text("\(bucket.itemCount) \(t(bucket.section.rawValue))")
                                            .font(.system(size: 14, weight: .medium))
                                            .opacity(0.70)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(isMuted ? Color.red.opacity(0.75) : .clear, lineWidth: 2)
                                )
                            }
                            .buttonStyle(OzButtonStyle(variant: isBoosted ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 16, verticalPadding: 12))
                        }
                    }
                }
                .focusSection()
            }

            VStack(alignment: .leading, spacing: 12) {
                Text(t("Sports Interests"))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 14) {
                    ForEach(RecommendationEngine.sportOptions) { opt in
                        let selected = draft.sports.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.sports)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                Text(t(opt.titleKey)).lineLimit(1)
                            }
                            .font(.system(size: 19, weight: .semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 14, verticalPadding: 12))
                    }
                }
            }
            .focusSection()
        }
    }

    // MARK: Adult Step 5 — Quick-Fire Title Calibration (Love ❤️ / Not for Me 👎 / Skip)

    private var stepCalibrateTitlesView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("Calibrate Your Taste"))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(t("Click once if you Love it ❤️ · Click again for Not for Me 👎 · Leave unseen titles blank"))
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.68))
                }
                Spacer()
                HStack(spacing: 10) {
                    if !draft.lovedItemIDs.isEmpty {
                        Text("❤️ \(draft.lovedItemIDs.count)")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(theme.accent, in: Capsule())
                    }
                    if !draft.dislikedItemIDs.isEmpty {
                        Text("👎 \(draft.dislikedItemIDs.count)")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.80), in: Capsule())
                    }
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 6), spacing: 22) {
                ForEach(seedCandidates.prefix(12)) { rec in
                    let isLoved = draft.lovedItemIDs.contains(rec.id)
                    let isDisliked = draft.dislikedItemIDs.contains(rec.id)
                    Button {
                        cycleCalibration(rec)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            StreamCard(
                                item: rec.item,
                                section: rec.section,
                                isFavourite: false,
                                progress: nil,
                                posterHeight: 235
                            )
                            .opacity(isDisliked ? 0.45 : 1.0)
                            if isLoved {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .background(Color.pink, in: Circle())
                                    .padding(10)
                            } else if isDisliked {
                                Image(systemName: "hand.thumbsdown.fill")
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .background(Color.red, in: Circle())
                                    .padding(10)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(isLoved ? Color.pink : (isDisliked ? Color.red : .clear), lineWidth: 4)
                        )
                    }
                    .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                }
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .focusSection()
        }
    }

    // MARK: Kids Profile 2-Step Flow

    private var stepKidsAgeAndLanguageView: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("Kids Age Group"))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 16) {
                    ForEach([("3-6", "Ages 3–6"), ("7-9", "Ages 7–9"), ("10-12", "Ages 10–12"), ("all", "All Kids")], id: \.0) { code, label in
                        let selected = draft.kidsAgeBand == code
                        Button(t(label)) { draft.kidsAgeBand = code }
                            .font(.system(size: 23, weight: .bold))
                            .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 16, horizontalPadding: 28, verticalPadding: 18))
                    }
                }
            }
            .focusSection()

            VStack(alignment: .leading, spacing: 14) {
                Text(t("Content Languages"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 4), spacing: 16) {
                    ForEach(RecommendationEngine.languageOptions.prefix(4)) { opt in
                        let selected = draft.contentLanguages.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.contentLanguages)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                Text(t(opt.titleKey)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 22, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 14))
                    }
                }
            }
            .focusSection()
        }
    }

    private var stepKidsWorldsView: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(t("Favourite Kids Worlds"))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: 3), spacing: 20) {
                ForEach(RecommendationEngine.kidsWorldOptions) { opt in
                    let selected = draft.kidsWorlds.contains(opt.id)
                    Button {
                        toggleValue(opt.id, in: &draft.kidsWorlds)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                .font(.system(size: 28, weight: .bold))
                            Text(t(opt.titleKey))
                                .font(.system(size: 24, weight: .bold))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 18, horizontalPadding: 24, verticalPadding: 18))
                }
            }
            .focusSection()
        }
    }
}

private struct SettingsView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
    @Binding var settings: AppSettings
    let store: IPTVStore
    let credentials: ProviderCredentials
    let preferredLanguages: [String]
    let syncWithICloud: Bool
    let isRefreshingLibrary: Bool
    let lastLibrarySyncDate: Date?
    let hiddenCategoriesCount: Int
    let watchHistoryCount: Int
    let learnedSeriesCount: Int
    let hasTasteProfile: Bool
    let tasteSummary: String
    let dismissedRecsCount: Int
    let onBack: () -> Void
    let onEditProvider: () -> Void
    var onCycleGlobalEPGOffset: (Int) -> Void = { _ in }
    let onManageProfiles: () -> Void
    let onConfigureTaste: () -> Void
    let onResetDismissedRecs: () -> Void
    let onConfigurePIN: () -> Void
    let onSignOutProvider: () -> Void
    let onRefreshLibrary: () async -> Void
    let onUnhideAllCategories: () -> Void
    let onClearWatchHistory: () -> Void
    let onResetLearnedTimings: () -> Void
    var activeProfileName: String = "Main"
    var profiles: [UserProfile] = []
    var activeProfileID: String = UserProfile.defaultID
    var onSwitchProfile: (UserProfile) -> Void = { _ in }

    @State private var feedbackMessage: String?
    @State private var showAdvanced = false
    @State private var showTraktSheet = false
    @State private var showEPGPacksSheet = false
    @FocusState private var focusedPrimaryButton: Bool

    private func t(_ key: String) -> String {
        L10n.t(key, language: lang)
    }

    private func tf(_ key: String, _ args: String...) -> String {
        var text = t(key)
        for (idx, arg) in args.enumerated() {
            text = text.replacingOccurrences(of: "{\(idx + 1)}", with: arg)
        }
        return text
    }

    private func cycle<T: Equatable>(_ value: T, in options: [T]) -> T {
        guard let idx = options.firstIndex(of: value) else { return options.first ?? value }
        return options[(idx + 1) % options.count]
    }

    private func formatSecondsLabel(_ seconds: Int, zeroLabel: String = "Off") -> String {
        if seconds <= 0 { return t(zeroLabel) }
        if seconds < 60 { return "\(seconds)s" }
        return "\(seconds / 60)m"
    }

    private func languageLabel(_ code: String, allowOff: Bool = false) -> String {
        switch code {
        case "off": return t(allowOff ? "Off" : "System Default")
        case "ar": return t("Arabic")
        case "en": return t("English")
        default: return t("System Default")
        }
    }

    private func appLanguageLabel(_ code: String) -> String {
        let selected = AppLanguage(rawValue: code) ?? .system
        if selected == .system {
            return t("System Default")
        }
        return selected.displayName
    }

    private func cachingLabel(_ ms: Int) -> String {
        switch ms {
        case 600: return t("Low Latency (0.6s)")
        case 3000: return t("Stable (3.0s)")
        default: return t("Balanced (1.5s)")
        }
    }

    private func startScreenLabel(_ raw: String) -> String {
        switch raw {
        case "live": return t("Live TV")
        case "favourites": return t("Favourites")
        case "lastChannel": return t("Resume Last Channel")
        default: return t("Home")
        }
    }

    private func themeLabel(_ raw: String) -> String {
        switch raw {
        case "crimson": return t("Crimson")
        case "amber": return t("Amber Gold")
        case "emerald": return t("Emerald")
        default: return t("Cyan Cinema")
        }
    }

    private func audioDelayLabel(_ ms: Int) -> String {
        if ms == 0 { return "0 ms" }
        return ms > 0 ? "+\(ms) ms" : "\(ms) ms"
    }

    private func movieRatingLimitLabel(_ raw: String) -> String {
        switch raw {
        case "PG-13": return t("Up to PG-13")
        case "PG": return t("Up to PG")
        default: return t("All Movies")
        }
    }

    private func libraryRefreshLabel(_ hours: Int) -> String {
        switch hours {
        case 0: return t("Every Launch")
        case 6: return t("Every 6 Hours")
        case 12: return t("Every 12 Hours")
        case 72: return t("Every 3 Days")
        case 168: return t("Weekly")
        case let h where h < 0: return t("Manual Only")
        default: return t("Every 24 Hours")
        }
    }

    private var refreshLibrarySubtitle: String {
        guard let lastLibrarySyncDate else {
            return t("Re-download channels, movies, and series from your provider")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: lang.localeIdentifier)
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: lastLibrarySyncDate, relativeTo: .now)
        return "\(t("Re-download channels, movies, and series from your provider")) · \(relative)"
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 18) {
                        Button {
                            onBack()
                        } label: {
                            Label(t("Home"), systemImage: "chevron.left")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                        Text(t("Settings"))
                            .font(.system(size: 42, weight: .bold, design: .rounded))

                        Spacer()

                        if let feedbackMessage {
                            Text(feedbackMessage)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(.cyan.opacity(0.14), in: Capsule())
                        }
                    }
                    .focusSection()

                    // 1. Provider & Library
                    settingsSection(t("PROVIDER & LIBRARY"), icon: "server.rack") {
                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(credentials.server.isEmpty ? t("No provider configured") : credentials.server)
                                    .font(.system(size: 25, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(
                                    credentials.username.isEmpty
                                        ? t("Add your Xtream Codes account")
                                        : tf("Account: {1} · {2}", credentials.username, t(syncWithICloud ? "iCloud / Wi-Fi Sync" : "Local Device Only"))
                                )
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                            }
                            Spacer()
                            Button {
                                onEditProvider()
                            } label: {
                                Label(t("Edit / iPhone QR"), systemImage: "qrcode")
                                    .font(.system(size: 22, weight: .bold))
                            }
                            .buttonStyle(OzButtonStyle(variant: .primary))
                            .focused($focusedPrimaryButton)

                            Button {
                                onSignOutProvider()
                            } label: {
                                Label(t("Sign Out"), systemImage: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(OzButtonStyle(variant: .secondary))
                        }
                        .focusSection()

                        settingRow(
                            title: t("Refresh Library Now"),
                            subtitle: refreshLibrarySubtitle,
                            value: t(isRefreshingLibrary ? "Refreshing…" : "Refresh Now"),
                            disabled: isRefreshingLibrary || !credentials.isComplete
                        ) {
                            Task {
                                await onRefreshLibrary()
                                feedbackMessage = t("Library refreshed")
                            }
                        }

                        let realLiveTotal = store.realLiveChannelCount > 0 ? store.realLiveChannelCount : (store.items[.live]?.count ?? 0)
                        let epgMatched = store.linkedEPGChannelByStreamID.count
                        settingRow(
                            title: "Smart EPG & Regional Packs",
                            subtitle: store.activeEPGPackNames.isEmpty
                                ? "Auto-matched regional XMLTV packs + iCloud overrides"
                                : "Active: \(store.activeEPGPackNames.prefix(3).joined(separator: " · "))",
                            value: store.isLoadingXMLTV ? "Syncing…" : "\(epgMatched) / \(realLiveTotal) Linked"
                        ) {
                            showEPGPacksSheet = true
                        }

                        settingRow(
                            title: "Global EPG Time Shift",
                            subtitle: "Shift all TV Guide & Live schedules if your provider timezone is offset",
                            value: EPGOffsetFormatter.label(forMinutes: credentials.epgOffsetMinutes)
                        ) {
                            let next = cycle(credentials.epgOffsetMinutes, in: EPGOffsetFormatter.standardMinuteOptions)
                            onCycleGlobalEPGOffset(next)
                        }
                    }

                    // 2. Everyday Playback Essentials
                    settingsSection(t("PLAYBACK"), icon: "play.rectangle.fill") {
                        settingRow(
                            title: t("Taste & Recommendations"),
                            subtitle: "\(activeProfileName) · \(tasteSummary)",
                            value: t(hasTasteProfile ? "Update Preferences" : "Set Up")
                        ) {
                            onConfigureTaste()
                        }
                        settingRow(
                            title: t("Preferred Audio Language"),
                            subtitle: t("Automatically selects a matching audio track when available"),
                            value: languageLabel(settings.preferredAudioLanguage)
                        ) {
                            settings.preferredAudioLanguage = cycle(settings.preferredAudioLanguage, in: ["system", "ar", "en", "fr", "es", "de", "tr"])
                        }
                        settingRow(
                            title: t("Preferred Subtitles"),
                            subtitle: t("Default subtitle track selection on playback start"),
                            value: languageLabel(settings.preferredSubtitleLanguage, allowOff: true)
                        ) {
                            settings.preferredSubtitleLanguage = cycle(settings.preferredSubtitleLanguage, in: ["off", "system", "ar", "en", "fr", "es", "de", "tr"])
                        }
                        settingRow(
                            title: t("Remember Track Languages"),
                            subtitle: t("Automatically remember your chosen audio & subtitle language across episodes"),
                            value: t(settings.rememberTrackLanguages ? "On" : "Off")
                        ) {
                            settings.rememberTrackLanguages.toggle()
                        }
                        settingRow(
                            title: t("Subtitle Size"),
                            subtitle: t("Adjust rendered subtitle text size"),
                            value: t(settings.subtitleSize == "small" ? "Small" : (settings.subtitleSize == "large" ? "Large" : "Medium"))
                        ) {
                            settings.subtitleSize = cycle(settings.subtitleSize, in: ["small", "medium", "large"])
                        }
                        settingRow(
                            title: t("Subtitle Color"),
                            subtitle: t("Customize subtitle text color"),
                            value: t(settings.subtitleColor.capitalized)
                        ) {
                            settings.subtitleColor = cycle(settings.subtitleColor, in: ["white", "yellow", "cyan", "green"])
                        }
                        settingRow(
                            title: t("Subtitle Background"),
                            subtitle: t("Subtitle backdrop box opacity for readability"),
                            value: settings.subtitleBackgroundOpacity == 0 ? t("None") : (settings.subtitleBackgroundOpacity >= 180 ? "80%" : "50%")
                        ) {
                            settings.subtitleBackgroundOpacity = cycle(settings.subtitleBackgroundOpacity, in: [0, 128, 204])
                        }
                        settingRow(
                            title: t("Default Playback Speed"),
                            subtitle: t("Default VOD playback speed"),
                            value: String(format: "%.2g×", settings.defaultPlaybackSpeed)
                        ) {
                            settings.defaultPlaybackSpeed = cycle(settings.defaultPlaybackSpeed, in: [0.75, 1.0, 1.25, 1.5, 2.0])
                        }
                        settingRow(
                            title: t("Low Data Mode"),
                            subtitle: t("Auto-switch to lower-quality streams, cap adaptive HLS bitrate, and pause live previews & background refreshes"),
                            value: t(settings.lowDataMode == "on" ? "Always On" : (settings.lowDataMode == "cellular" ? "Auto (Cellular / System)" : "Off"))
                        ) {
                            settings.lowDataMode = cycle(settings.lowDataMode, in: ["off", "cellular", "on"])
                        }
                        settingRow(
                            title: t("Auto-Play Next Episode"),
                            subtitle: t("Automatically start the next episode in the final 15 seconds"),
                            value: t(settings.autoPlayNextEpisode ? "On" : "Off")
                        ) {
                            settings.autoPlayNextEpisode.toggle()
                        }
                    }

                    // 3. Appearance & Language
                    settingsSection(t("APPEARANCE & LANGUAGE"), icon: "sparkles") {
                        settingRow(
                            title: t("App Language"),
                            subtitle: t("Switch interface language immediately (Arabic enables right-to-left layout)"),
                            value: appLanguageLabel(settings.appLanguage)
                        ) {
                            let allCodes = AppLanguage.allCases.map(\.rawValue)
                            settings.appLanguage = cycle(settings.appLanguage, in: allCodes)
                        }
                        settingRow(
                            title: t("Accent Theme"),
                            subtitle: t("Customize highlight borders and primary buttons across the app"),
                            value: themeLabel(settings.accentTheme)
                        ) {
                            settings.accentTheme = cycle(settings.accentTheme, in: ["cyan", "crimson", "amber", "emerald"])
                        }
                        settingRow(
                            title: t("Top Shelf Style"),
                            subtitle: t("Choose Apple TV Home Screen banner layout"),
                            value: t(settings.topShelfStyle == "poster" ? "Up Next Shelf" : "Cinematic Spotlight")
                        ) {
                            settings.topShelfStyle = settings.topShelfStyle == "poster" ? "carousel" : "poster"
                        }
                    }

                    // 4. Family & Parental Controls
                    settingsSection(t("FAMILY & PARENTAL CONTROL"), icon: "lock.shield.fill") {
                        if !profiles.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(profiles) { profile in
                                        let isActive = profile.id == activeProfileID
                                        Button {
                                            onSwitchProfile(profile)
                                            feedbackMessage = "\(t("Profiles")): \(profile.name)"
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: profile.isKids ? "figure.and.child.holdinghands" : "person.crop.circle.fill")
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(isActive ? .black : (profile.isKids ? .orange : theme.accent))
                                                Text(profile.name)
                                                    .font(.system(size: 21, weight: .bold, design: .rounded))
                                                if isActive {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.system(size: 18, weight: .bold))
                                                }
                                            }
                                        }
                                        .buttonStyle(OzButtonStyle(variant: isActive ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                                    }

                                    Button {
                                        onManageProfiles()
                                    } label: {
                                        Label(t("Add Profile"), systemImage: "person.badge.plus")
                                            .font(.system(size: 21, weight: .semibold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 4)
                            }
                            .scrollClipDisabled()
                            .focusSection()
                        }

                        settingRow(
                            title: t("Profiles & Kids Mode"),
                            subtitle: t("Separate Favourites, Watch History, and age limits per family member"),
                            value: activeProfileName
                        ) {
                            onManageProfiles()
                        }
                        if profiles.count > 1 {
                            settingRow(
                                title: t("Ask Who's Watching on Launch"),
                                subtitle: t("Show the profile picker when OzOTV starts so each family member gets their own feed"),
                                value: t(settings.showProfilePickerOnLaunch ? "On" : "Off")
                            ) {
                                settings.showProfilePickerOnLaunch.toggle()
                            }
                        }
                        settingRow(
                            title: t("Parental Control PIN"),
                            subtitle: t("Require a 4-digit PIN to unhide categories or play restricted movies"),
                            value: t(settings.hasParentalPIN ? "Change / Remove PIN" : "Set PIN")
                        ) {
                            onConfigurePIN()
                        }
                        if settings.hasParentalPIN {
                            settingRow(
                                title: t("Movie Rating Limit"),
                                subtitle: t("Require PIN before playing movies above this certification"),
                                value: movieRatingLimitLabel(settings.maxMovieRating)
                            ) {
                                settings.maxMovieRating = cycle(settings.maxMovieRating, in: ["all", "PG-13", "PG"])
                            }
                        }
                    }

                    // 5. Collapsed Advanced Section (power-user & troubleshooting knobs)
                    settingsSection(t("ADVANCED"), icon: "slider.horizontal.3") {
                        settingRow(
                            title: t("Advanced Settings"),
                            subtitle: t("Startup, previews, buffering, audio delay & data"),
                            value: t(showAdvanced ? "Hide" : "Show")
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAdvanced.toggle()
                            }
                        }

                        if showAdvanced {
                            Divider().overlay(.white.opacity(0.10)).padding(.vertical, 6)

                            settingRow(
                                title: t("Start Screen on Launch"),
                                subtitle: t("Choose which screen opens automatically when launching OzOTV"),
                                value: startScreenLabel(settings.startScreen)
                            ) {
                                settings.startScreen = cycle(settings.startScreen, in: ["home", "live", "favourites", "lastChannel"])
                            }
                            settingRow(
                                title: t("Default Category Sort"),
                                subtitle: t("Default order for Movies and Series inside categories"),
                                value: t(settings.defaultSortAlphabetically ? "A–Z" : "Provider Order")
                            ) {
                                settings.defaultSortAlphabetically.toggle()
                            }
                            settingRow(
                                title: t("Continue Watching on Home"),
                                subtitle: t("Show or hide the Continue Watching shelf on the Home screen"),
                                value: t(settings.showContinueWatchingOnHome ? "Show" : "Hide")
                            ) {
                                settings.showContinueWatchingOnHome.toggle()
                            }
                            settingRow(
                                title: t("Top Shelf Content"),
                                subtitle: t("Choose what appears on the Apple TV Home Screen"),
                                value: t(settings.topShelfContent == "personal" ? "My History & Favourites Only" : "Adaptive (Up Next, Picks & Live)")
                            ) {
                                settings.topShelfContent = settings.topShelfContent == "personal" ? "featured" : "personal"
                            }
                            settingRow(
                                title: t("Movie Details Screen"),
                                subtitle: t("Show IMDb info & Parents Guide before playing a movie"),
                                value: t(settings.showMovieDetailsScreen ? "Show Details" : "Play Immediately")
                            ) {
                                settings.showMovieDetailsScreen.toggle()
                            }
                            settingRow(
                                title: t("Live Channel Preview on Focus"),
                                subtitle: t("Play live video inside the right preview panel while browsing"),
                                value: t(settings.livePreviewEnabled ? "On" : "Off")
                            ) {
                                settings.livePreviewEnabled.toggle()
                            }
                            if settings.livePreviewEnabled {
                                settingRow(
                                    title: t("Mute Live Preview"),
                                    subtitle: t("Keep channel preview silent until opened full-screen"),
                                    value: t(settings.livePreviewMuted ? "Muted" : "Audio On")
                                ) {
                                    settings.livePreviewMuted.toggle()
                                }
                            }
                            settingRow(
                                title: t("Skip Step Duration"),
                                subtitle: t("Jump size for the player's - / + skip buttons"),
                                value: formatSecondsLabel(settings.skipStepSeconds)
                            ) {
                                settings.skipStepSeconds = cycle(settings.skipStepSeconds, in: [15, 30, 60, 120])
                            }
                            settingRow(
                                title: t("Live Buffer / Caching"),
                                subtitle: t("Increase if live channels stutter on your connection"),
                                value: cachingLabel(settings.liveCachingMs)
                            ) {
                                settings.liveCachingMs = cycle(settings.liveCachingMs, in: [600, 1500, 3000])
                            }
                            settingRow(
                                title: t("Audio Delay Offset"),
                                subtitle: t("Fine-tune lip-sync for Bluetooth headphones or soundbars"),
                                value: audioDelayLabel(settings.audioDelayMs)
                            ) {
                                settings.audioDelayMs = cycle(settings.audioDelayMs, in: [0, 100, 200, 300, 500, -500, -300, -200, -100])
                            }
                            settingRow(
                                title: t("Broadcast Deinterlace"),
                                subtitle: t("Smooth interlaced 1080i live TV sports broadcasts"),
                                value: t(settings.deinterlaceMode == "on" ? "On (Yadif 2x)" : (settings.deinterlaceMode == "off" ? "Off" : "Auto"))
                            ) {
                                settings.deinterlaceMode = cycle(settings.deinterlaceMode, in: ["auto", "on", "off"])
                            }
                            settingRow(
                                title: t("Audio Loudness Normalization"),
                                subtitle: t("Night-mode volume leveling for quiet broadcast channels"),
                                value: t(settings.audioNormalization ? "On" : "Off")
                            ) {
                                settings.audioNormalization.toggle()
                            }
                            settingRow(
                                title: t("Default Audio Boost"),
                                subtitle: t("Boost software gain on quiet live streams"),
                                value: "\(settings.audioBoostPercent)%"
                            ) {
                                settings.audioBoostPercent = cycle(settings.audioBoostPercent, in: [100, 125, 150, 175, 200])
                            }
                            settingRow(
                                title: t("Stream Diagnostics (Stats for Nerds)"),
                                subtitle: t("Show resolution, codec, FPS, bitrate & dropped frames by default"),
                                value: t(settings.showStreamStats ? "On" : "Off")
                            ) {
                                settings.showStreamStats.toggle()
                            }
                            settingRow(
                                title: "Trakt.tv Sync",
                                subtitle: t("Auto-scrobble movies and episodes to your Trakt account"),
                                value: t(TraktConfigStore.load().isReady ? "Connected" : "Off")
                            ) {
                                showTraktSheet = true
                            }
                            settingRow(
                                title: t("Player HUD Auto-Hide"),
                                subtitle: t("How long controls stay visible before fading out"),
                                value: "\(settings.hudAutoHideSeconds)s"
                            ) {
                                settings.hudAutoHideSeconds = cycle(settings.hudAutoHideSeconds, in: [4, 6, 10])
                            }
                            settingRow(
                                title: t("Hardware Decoding"),
                                subtitle: t("Switch to Software Fallback if a stream stutters or shows artifacts"),
                                value: t(settings.hardwareDecoding ? "Auto (Recommended)" : "Software Fallback")
                            ) {
                                settings.hardwareDecoding.toggle()
                            }
                            settingRow(
                                title: t("Library Auto-Refresh"),
                                subtitle: t("How often OzOTV re-downloads your provider catalog"),
                                value: libraryRefreshLabel(settings.libraryRefreshHours)
                            ) {
                                settings.libraryRefreshHours = cycle(settings.libraryRefreshHours, in: [6, 12, 24, 72, 168, -1, 0])
                            }
                            settingRow(
                                title: t("Hidden Categories"),
                                subtitle: t("Restore all categories hidden via long-press"),
                                value: hiddenCategoriesCount > 0 ? tf("Unhide All ({1})", "\(hiddenCategoriesCount)") : t("None Hidden"),
                                disabled: hiddenCategoriesCount == 0
                            ) {
                                onUnhideAllCategories()
                                feedbackMessage = t("All categories unhidden")
                            }
                            settingRow(
                                title: t("Watch History & Continue Watching"),
                                subtitle: t("Clear recently watched titles and Top Shelf history"),
                                value: watchHistoryCount > 0 ? tf("Clear ({1})", "\(watchHistoryCount)") : t("Empty"),
                                disabled: watchHistoryCount == 0
                            ) {
                                onClearWatchHistory()
                                feedbackMessage = t("Watch history cleared")
                            }
                            if dismissedRecsCount > 0 {
                                settingRow(
                                    title: t("Reset Not Interested"),
                                    subtitle: t("Taste & Recommendations"),
                                    value: tf("Reset ({1})", "\(dismissedRecsCount)")
                                ) {
                                    onResetDismissedRecs()
                                    feedbackMessage = t("Reset Not Interested")
                                }
                            }
                        }
                    }

                    // 6. About & Legal
                    settingsSection(t("ABOUT & LEGAL"), icon: "info.circle.fill") {
                        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                        VStack(alignment: .leading, spacing: 8) {
                            Text("OzOTV  •  \(tf("Version {1} ({2})", version, build))")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                            Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                                .font(.system(size: 19))
                                .foregroundStyle(.white.opacity(0.62))
                            Text(t("Powered by VLCKit (LGPLv2.1+)"))
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.white.opacity(0.48))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 20)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                )
                        )
                        .focusable()
                    }
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 34)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                focusedPrimaryButton = true
            }
        }
        .sheet(isPresented: $showTraktSheet) {
            TraktSettingsSheet()
        }
        .fullScreenCover(isPresented: $showEPGPacksSheet) {
            EPGRegionalPacksSheet(
                store: store,
                credentials: credentials,
                preferredLanguages: preferredLanguages
            )
            .environment(\.appLanguage, lang)
            .environment(\.ozTheme, theme)
        }
    }

    @ViewBuilder
    private func settingsSection<Content: View>(
        _ title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.system(size: 19, weight: .heavy, design: .rounded))
                .tracking(lang.isRTL ? 0 : 1.3)
                .foregroundStyle(theme.accent)
            VStack(spacing: 12) {
                content()
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.11, blue: 0.17).opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(.white.opacity(0.10), lineWidth: 1.2)
                    )
            )
        }
    }

    @ViewBuilder
    private func settingRow(
        title: String,
        subtitle: String,
        value: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(disabled ? .white.opacity(0.42) : .white)
                    Text(subtitle)
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(disabled ? 0.32 : 0.62))
                }
                Spacer(minLength: 16)
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(disabled ? .white.opacity(0.38) : theme.accent)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(disabled ? 0.04 : 0.08))
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(
            OzButtonStyle(
                variant: .subtle,
                cornerRadius: 16,
                horizontalPadding: 22,
                verticalPadding: 14,
                focusScale: 1.012
            )
        )
        .disabled(disabled)
    }
}

private final class PlayerSurfaceView: UIView {
    let videoView = OzVLCAutoLayoutView()
    var isIdleFocusable = false
    var onWake: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onQuickLeft: (() -> Void)?
    var onQuickRight: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        videoView.backgroundColor = .black
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.frame = bounds
        videoView.isUserInteractionEnabled = false
        addSubview(videoView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if videoView.frame != bounds {
            videoView.frame = bounds
            videoView.setNeedsLayout()
            videoView.layoutIfNeeded()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFocused: Bool {
        isIdleFocusable
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isIdleFocusable else {
            super.pressesBegan(presses, with: event)
            return
        }
        for press in presses {
            switch press.type {
            case .playPause:
                onPlayPause?()
                return
            case .leftArrow:
                if let onQuickLeft {
                    onQuickLeft()
                } else {
                    onWake?()
                }
                return
            case .rightArrow:
                if let onQuickRight {
                    onQuickRight()
                } else {
                    onWake?()
                }
                return
            case .select, .upArrow, .downArrow:
                onWake?()
                return
            default:
                break
            }
        }
        super.pressesBegan(presses, with: event)
    }
}

private struct VLCPlayerSurface: UIViewRepresentable {
    let player: VLCMediaPlayer
    let isIdleFocusable: Bool
    let onWake: () -> Void
    let onPlayPause: () -> Void
    let onQuickLeft: () -> Void
    let onQuickRight: () -> Void
    let onGeometryReady: (OzVLCAutoLayoutView) -> Void

    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.isIdleFocusable = isIdleFocusable
        view.onWake = onWake
        view.onPlayPause = onPlayPause
        view.onQuickLeft = onQuickLeft
        view.onQuickRight = onQuickRight
        view.videoView.onVideoSubviewAttachedOrResized = { [weak videoView = view.videoView] in
            if let videoView {
                onGeometryReady(videoView)
            }
        }
        player.drawable = view.videoView
        DispatchQueue.main.async {
            onGeometryReady(view.videoView)
        }
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        let becameIdleFocusable = !uiView.isIdleFocusable && isIdleFocusable
        uiView.isIdleFocusable = isIdleFocusable
        uiView.onWake = onWake
        uiView.onPlayPause = onPlayPause
        uiView.onQuickLeft = onQuickLeft
        uiView.onQuickRight = onQuickRight
        uiView.videoView.onVideoSubviewAttachedOrResized = { [weak videoView = uiView.videoView] in
            if let videoView {
                onGeometryReady(videoView)
            }
        }
        if player.drawable as? UIView !== uiView.videoView {
            player.drawable = uiView.videoView
        }
        if becameIdleFocusable {
            DispatchQueue.main.async {
                uiView.setNeedsFocusUpdate()
                uiView.updateFocusIfNeeded()
            }
        }
    }
}

private final class WindowAwareBridgeView: UIView {
    var onWindowChange: ((UIWindow?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(window)
    }
}

private struct TVScrubberPanBridge: UIViewRepresentable {
    let isEnabled: Bool
    let onPanBegan: () -> Void
    let onPanDelta: (_ deltaX: Double, _ velocityX: Double) -> Void
    let onPanEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isEnabled: isEnabled,
            onPanBegan: onPanBegan,
            onPanDelta: onPanDelta,
            onPanEnded: onPanEnded
        )
    }

    func makeUIView(context: Context) -> WindowAwareBridgeView {
        let view = WindowAwareBridgeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        view.onWindowChange = { window in
            coordinator.attachIfNeeded(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: WindowAwareBridgeView, context: Context) {
        let coordinator = context.coordinator
        coordinator.isEnabled = isEnabled
        coordinator.onPanBegan = onPanBegan
        coordinator.onPanDelta = onPanDelta
        coordinator.onPanEnded = onPanEnded
        coordinator.attachIfNeeded(to: uiView.window)
        coordinator.panRecognizer.isEnabled = isEnabled
    }

    static func dismantleUIView(_ uiView: WindowAwareBridgeView, coordinator: Coordinator) {
        uiView.onWindowChange = nil
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var onPanBegan: () -> Void
        var onPanDelta: (_ deltaX: Double, _ velocityX: Double) -> Void
        var onPanEnded: () -> Void

        let panRecognizer = UIPanGestureRecognizer()
        private weak var attachedWindow: UIWindow?
        private var lastTranslationX: CGFloat = 0
        private var didEmitBegin = false

        init(
            isEnabled: Bool,
            onPanBegan: @escaping () -> Void,
            onPanDelta: @escaping (_ deltaX: Double, _ velocityX: Double) -> Void,
            onPanEnded: @escaping () -> Void
        ) {
            self.isEnabled = isEnabled
            self.onPanBegan = onPanBegan
            self.onPanDelta = onPanDelta
            self.onPanEnded = onPanEnded
            super.init()
            panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
            panRecognizer.delegate = self
            panRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            panRecognizer.cancelsTouchesInView = false
            panRecognizer.delaysTouchesBegan = false
            panRecognizer.delaysTouchesEnded = false
            panRecognizer.isEnabled = isEnabled
        }

        func attachIfNeeded(to window: UIWindow?) {
            guard let window else {
                detach()
                return
            }
            if attachedWindow === window { return }
            detach()
            window.addGestureRecognizer(panRecognizer)
            attachedWindow = window
        }

        func detach() {
            panRecognizer.isEnabled = false
            attachedWindow?.removeGestureRecognizer(panRecognizer)
            attachedWindow = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            // Claim horizontal touch-surface drags while leaving vertical swipes free for focus movement
            return abs(v.x) > abs(v.y) * 1.15 && abs(v.x) > 10
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
            guard isEnabled else { return }
            let translation = pan.translation(in: pan.view)
            let velocity = pan.velocity(in: pan.view)
            switch pan.state {
            case .began:
                lastTranslationX = translation.x
                didEmitBegin = true
                onPanBegan()
            case .changed:
                if !didEmitBegin {
                    didEmitBegin = true
                    lastTranslationX = translation.x
                    onPanBegan()
                    return
                }
                let dx = Double(translation.x - lastTranslationX)
                lastTranslationX = translation.x
                if abs(dx) > 0.25 {
                    onPanDelta(dx, Double(velocity.x))
                }
            case .ended, .cancelled, .failed:
                if didEmitBegin {
                    didEmitBegin = false
                    onPanEnded()
                }
            default:
                break
            }
        }
    }
}

private struct PlayerView: View {
    @Environment(\.appLanguage) private var lang
    private enum Control: Hashable {
        case scrubber
        case previous, previousChapter, stepBack, playPause, goLive, startOver, stepForward, nextChapter, next
        case chapters, mediaInfo, queueToggle, splitScreen, download, favourite, lastChannel, aspectOptions, trackOptions, close
    }

    private let accentRed = Color(red: 1.0, green: 0.04, blue: 0.04)
    private let liveGreen = Color(red: 0.18, green: 0.88, blue: 0.44)

    @State private var player = VLCMediaPlayer()
    @State private var playbackMessage: String?
    @State private var isPaused = false
    @State private var hudHideTask: Task<Void, Never>?
    @State private var currentSeconds: Double = 0
    @State private var durationSeconds: Double = 0
    @State private var pendingResumeSeconds: Double = 0
    @State private var pendingSeekTarget: Double?
    @State private var lastSeekCommitTime: ContinuousClock.Instant?
    @State private var seekCommitTask: Task<Void, Never>?
    @State private var seekRecoveryTask: Task<Void, Never>?
    @State private var isPanScrubbing = false
    @State private var lastPanScrubTime: ContinuousClock.Instant?
    @State private var scrubOriginSeconds: Double?
    @State private var scrubStreak = 0
    @State private var scrubStreakDirection = 0
    @State private var lastDiscreteScrubTime: ContinuousClock.Instant?
    @State private var liveEdgeTracker = LiveEdgeTracker()
    @State private var showingAspectOptions = false
    @State private var showingTrackOptions = false
    @State private var showingChapterOptions = false
    @State private var audioTrackNames: [String] = []
    @State private var selectedAudioIndex: Int?
    @State private var subtitleTrackNames: [String] = []
    @State private var selectedSubtitleIndex: Int?
    @State private var startupTask: Task<Void, Never>?
    @State private var isApplyingResume = false
    @State private var epgPrograms: [EPGProgram] = []
    @State private var epgNow = Date.now
    @State private var showingUpNextCard = false
    @State private var upNextCountdown: Int?
    @State private var upNextDismissed = false
    @State private var upNextTask: Task<Void, Never>?
    @State private var detectedChapters: [MediaChapter] = []
    @State private var chapterCheckAttempts = 0
    @State private var mediaInfo: MediaInfoDetails?
    @State private var isLoadingMediaInfo = false
    @State private var didApplyPreferredTracks = false
    @State private var didSyncVideoGeometry = false
    @State private var lastObservedVideoSize: CGSize = .zero
    @State private var drawableContainer: OzVLCAutoLayoutView?
    @State private var activeAspectRatio: String = "default"
    @State private var activeAudioDelayMs: Int = 0
    @State private var activeSubtitleDelayMs: Int = 0
    @State private var activePlaybackSpeed: Double = 1.0
    @State private var showDiagnosticsHUD: Bool = false
    @State private var showExternalSubtitlesSheet: Bool = false
    @State private var activeAudioBoostPercent: Int = 100
    @State private var activeDeinterlaceMode: String = "auto"
    @State private var forceSoftwareDecoder: Bool = false
    @State private var reconnectAttempt = 0
    @State private var reconnectTask: Task<Void, Never>?
    @State private var reconnectFailed = false
    @State private var forceFullQuality = false
    @State private var activeVariantOverrideURL: URL?
    @State private var activeVariantItemID: String?
    @State private var activeVariantLabel: String?
    @State private var isPlayingCatchUpStartOver = false
    @State private var failedVariantIDs: Set<String> = []
    @State private var localDownloadedURL: URL?
    @State private var sleepRemainingSeconds: Int?
    @FocusState private var focusedControl: Control?
    @FocusState private var focusedDrawerChannelID: String?
    @FocusState private var focusedUpNextPlayNow: Bool
    @FocusState private var focusedInfoClose: Bool
    @FocusState private var focusedRetryButton: Bool

    let url: URL
    let lowDataActive: Bool
    let lowDataFallbackURL: URL?
    let lowDataQualityLabel: String?
    let isHighBandwidthSource: Bool
    let streamIdentity: String
    let playbackSection: LibrarySection
    let playableItemID: String
    let downloadManager: DownloadManager
    let onToggleDownload: (() -> Void)?
    let title: String
    let allowsSeeking: Bool
    let isSeriesPlayback: Bool
    let initialPositionSeconds: Double
    let isFavourite: Bool
    @Binding var controlsVisible: Bool
    @Binding var channelDrawerVisible: Bool
    @Binding var infoOverlayVisible: Bool
    @Binding var skipCardVisible: Bool
    let skipCardDismissToken: Int
    let appSettings: AppSettings
    let drawerTitle: String
    let drawerIcon: String
    let drawerItems: [StreamItem]
    let currentDrawerItemID: String?
    let onSelectDrawerItem: ((StreamItem) -> Void)?
    let loadMediaInfo: (() async -> MediaInfoDetails)?
    let nextEpisodeTitle: String?
    let seriesSkipProfile: SeriesSkipProfile?
    let onLearnIntroEnd: ((Double) -> Void)?
    let onLearnCreditsDuration: ((Double) -> Void)?
    let loadEPG: (() async -> [EPGProgram])?
    var buildCatchUpStartOverURL: ((EPGProgram) -> URL?)? = nil
    let onToggleFavourite: () -> Void
    let onPlaybackStarted: () -> Void
    let onRecallLastChannel: (() -> Void)?
    let onProgressUpdate: (Double, Double, Bool) -> Void
    let onSnapshot: (Data) -> Void
    let onBack: () -> Void
    var siblingVariants: [StreamVariant] = []
    var resolveVariantURL: ((StreamItem) -> URL?)? = nil
    var lanSync: NearbyProviderSync? = nil
    var onRemoteQueueNext: (() -> Bool)? = nil
    var isConciergePlayback: Bool = false
    var activeConciergeVibe: ConciergeVibe = .surprise
    var conciergeReason: String = ""
    var onPickConciergeVibe: ((ConciergeVibe) -> Void)? = nil
    var onOpenSplitScreen: (() -> Void)? = nil
    var onSelectInSightPerson: ((InSightPerson) -> Void)? = nil
    let onPrevious: (() -> Void)?
    let onNext: (() -> Void)?

    private var isBehindLive: Bool {
        !allowsSeeking && liveEdgeTracker.isBehindLive(isPaused: isPaused)
    }

    private var epgNowNext: EPGNowNext {
        EPGNowNext.resolve(from: epgPrograms, at: epgNow)
    }

    private var startedFromBeginning: Bool {
        initialPositionSeconds < 15
    }

    private var hasChapters: Bool {
        allowsSeeking && detectedChapters.count > 1
    }

    private var currentChapter: MediaChapter? {
        guard hasChapters else { return nil }
        return ChapterNavigator.currentChapter(in: detectedChapters, at: currentSeconds)
    }

    private var previousChapterTarget: MediaChapter? {
        guard hasChapters else { return nil }
        return ChapterNavigator.previousChapter(from: detectedChapters, at: currentSeconds)
    }

    private var nextChapterTarget: MediaChapter? {
        guard hasChapters else { return nil }
        return ChapterNavigator.nextChapter(from: detectedChapters, at: currentSeconds)
    }

    private var activeSkipCardKind: String? {
        guard !infoOverlayVisible, !channelDrawerVisible else { return nil }
        if showingUpNextCard && nextEpisodeTitle != nil && onNext != nil { return "upnext" }
        return nil
    }

    private var isAnySkipCardVisible: Bool {
        activeSkipCardKind != nil
    }

    private var activeCreditsStartSeconds: Double? {
        EpisodeSkipAdvisor.creditsStartSeconds(
            chapters: detectedChapters,
            durationSeconds: durationSeconds,
            profile: seriesSkipProfile
        )
    }

    private static let epgClockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private func formatEPGRange(_ program: EPGProgram) -> String {
        "\(Self.epgClockFormatter.string(from: program.start))–\(Self.epgClockFormatter.string(from: program.end))"
    }

    private var progressFraction: Double {
        if !allowsSeeking {
            guard isBehindLive else { return 1 }
            let lagRatio = min(max(liveEdgeTracker.lagSeconds, 4) / 120.0, 0.82)
            return max(0.18, 1.0 - lagRatio)
        }
        guard durationSeconds > 0 else { return 0 }
        return min(max(currentSeconds / durationSeconds, 0), 1)
    }

    private static func formatClock(_ seconds: Double, alwaysShowHours: Bool = false) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if alwaysShowHours || hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private var hasBottomShelf: Bool {
        !drawerItems.isEmpty && onSelectDrawerItem != nil
    }

    private var isBottomShelfOpen: Bool {
        hasBottomShelf && channelDrawerVisible
    }

    private func focusBottomShelf() {
        guard isBottomShelfOpen else { return }
        infoOverlayVisible = false
        focusedControl = nil
        focusedDrawerChannelID = currentDrawerItemID ?? drawerItems.first?.id
        hudHideTask?.cancel()
    }

    private func revealControls(preferPlayPause: Bool = false) {
        if !controlsVisible {
            controlsVisible = true
        }
        resetHUDAutoHideTimer()
        if preferPlayPause || focusedControl == nil {
            focusedControl = .playPause
        }
    }

    private func resetHUDAutoHideTimer() {
        hudHideTask?.cancel()
        guard controlsVisible, !isPaused, !showingAspectOptions, !showingTrackOptions, !showingChapterOptions, !channelDrawerVisible, !infoOverlayVisible else {
            return
        }
        let delaySeconds = max(2, appSettings.hudAutoHideSeconds)
        hudHideTask = Task {
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled,
                  controlsVisible,
                  !isPaused,
                  !showingAspectOptions,
                  !showingTrackOptions,
                  !showingChapterOptions,
                  !channelDrawerVisible,
                  !infoOverlayVisible,
                  playbackMessage == nil else { return }
            focusedControl = nil
            controlsVisible = false
        }
    }

    private var isUsingLowData: Bool {
        lowDataActive && !forceFullQuality && !effectivePlaybackURL.isFileURL
    }

    private var effectivePlaybackURL: URL {
        if let local = localDownloadedURL {
            return local
        }
        if let variantURL = activeVariantOverrideURL {
            return variantURL
        }
        if lowDataActive && !forceFullQuality, let fallback = lowDataFallbackURL {
            return fallback
        }
        return url
    }

    private func makeConfiguredMedia(forceFreshLive: Bool = false) -> VLCMedia? {
        let activeURL = effectivePlaybackURL
        guard let media = VLCMedia(url: activeURL) else { return nil }
        var effectiveSettings = appSettings
        effectiveSettings.hardwareDecoding = !forceSoftwareDecoder
        effectiveSettings.deinterlaceMode = activeDeinterlaceMode
        effectiveSettings.audioBoostPercent = activeAudioBoostPercent
        OzVLCPlayerConfig.applyMediaOptions(
            to: media,
            settings: effectiveSettings,
            isLive: !allowsSeeking,
            useLowData: isUsingLowData
        )
        if allowsSeeking && activeURL.pathExtension.lowercased() != "m3u8" {
            // VLC 4.0's native MKV demuxer opens extra HTTP Range connections without loading Cues and stalls on Xtream tokens
            media.addOption(":demux=avformat")
        }
        if !allowsSeeking {
            let baseCaching = forceFreshLive ? 600 : appSettings.liveCachingMs
            let caching = isUsingLowData ? min(baseCaching, 1000) : baseCaching
            media.addOption(":network-caching=\(caching)")
            media.addOption(":live-caching=\(caching)")
        } else if isUsingLowData {
            media.addOption(":network-caching=800")
            media.addOption(":file-caching=600")
        }
        return media
    }

    private func skipStepSymbol(forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        switch appSettings.skipStepSeconds {
        case 15: return "\(base).15"
        case 30: return "\(base).30"
        case 60: return "\(base).60"
        default: return base
        }
    }

    private func syncVideoGeometry() {
        OzVLCPlayerConfig.syncVideoOutputGeometry(
            player: player,
            aspectRatio: activeAspectRatio,
            drawableView: drawableContainer
        )
    }

    private func applyDefaultAspectAndTracksIfNeeded() {
        syncVideoGeometry()
        if allowsSeeking && abs(appSettings.defaultPlaybackSpeed - 1.0) > 0.01 {
            player.rate = Float(appSettings.defaultPlaybackSpeed)
        }
        if activeAudioDelayMs != 0 {
            player.currentAudioPlaybackDelay = activeAudioDelayMs * 1000
        }
        if activeSubtitleDelayMs != 0 {
            player.currentVideoSubTitleDelay = activeSubtitleDelayMs * 1000
        }
        guard !didApplyPreferredTracks else { return }
        let audioTracks = player.audioTracks
        let textTracks = player.textTracks
        guard !audioTracks.isEmpty || !textTracks.isEmpty else { return }
        didApplyPreferredTracks = true

        if appSettings.preferredAudioLanguage != "system", !audioTracks.isEmpty {
            let names = audioTracks.map { $0.trackName }
            if let idx = TrackLanguageMatcher.matchingIndex(in: names, languageCode: appSettings.preferredAudioLanguage) {
                audioTracks[idx].isSelectedExclusively = true
            }
        }
        if appSettings.preferredSubtitleLanguage == "off" {
            player.deselectAllTextTracks()
        } else if appSettings.preferredSubtitleLanguage != "system", !textTracks.isEmpty {
            let names = textTracks.map { $0.trackName }
            if let idx = TrackLanguageMatcher.matchingIndex(in: names, languageCode: appSettings.preferredSubtitleLanguage) {
                textTracks[idx].isSelectedExclusively = true
            }
        }
    }

    private func startPlayback(
        startSeconds: Double,
        forceFreshLive: Bool = false,
        silentReconnect: Bool = false
    ) {
        startupTask?.cancel()
        seekCommitTask?.cancel()
        seekRecoveryTask?.cancel()
        if !silentReconnect {
            reconnectTask?.cancel()
            reconnectAttempt = 0
            reconnectFailed = false
        }
        pendingSeekTarget = nil
        scrubOriginSeconds = nil
        isPanScrubbing = false
        scrubStreak = 0
        scrubStreakDirection = 0
        lastSeekCommitTime = nil
        isPaused = false
        currentSeconds = max(0, startSeconds)
        if !silentReconnect {
            durationSeconds = 0
        }
        if !allowsSeeking {
            liveEdgeTracker.reset()
        }
        pendingResumeSeconds = allowsSeeking ? max(0, startSeconds) : 0
        isApplyingResume = pendingResumeSeconds >= 3
        if silentReconnect {
            playbackMessage = nil
        } else if forceFreshLive {
            playbackMessage = L10n.t("Resetting to live stream…", language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        } else if isApplyingResume {
            playbackMessage = L10n.format("Resuming at {1}…", Self.formatClock(pendingResumeSeconds), language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        } else {
            playbackMessage = L10n.format("Opening {1}…", title, language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        }
        player.stop()
        player.media = nil
        didSyncVideoGeometry = false
        lastObservedVideoSize = .zero
        if let view = drawableContainer, player.drawable as? UIView !== view {
            player.drawable = view
        }
        player.audio?.isMuted = isApplyingResume
        player.media = makeConfiguredMedia(forceFreshLive: forceFreshLive)

        startupTask = Task {
            // Wait up to ~120ms if SwiftUI hasn't laid out the full-screen drawable bounds yet so VLCKit's vout never initializes at 0x0
            for _ in 0..<6 {
                if let view = drawableContainer, view.bounds.width > 10 && view.bounds.height > 10 {
                    break
                }
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled else { return }
            }
            if let view = drawableContainer, player.drawable as? UIView !== view {
                player.drawable = view
            }
            player.play()
            var runtimeSettings = appSettings
            runtimeSettings.deinterlaceMode = activeDeinterlaceMode
            runtimeSettings.audioBoostPercent = activeAudioBoostPercent
            OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: runtimeSettings, isLive: !allowsSeeking)
            if !silentReconnect {
                onPlaybackStarted()
                if allowsSeeking {
                    let config = TraktConfigStore.load()
                    if config.isReady {
                        let tTitle = title
                        let imdb = mediaInfo?.imdbID
                        let isEp = isSeriesPlayback
                        Task.detached(priority: .utility) {
                            await TraktScrobbler.scrobble(
                                action: .start,
                                title: tTitle,
                                imdbID: imdb,
                                isEpisode: isEp,
                                season: nil,
                                episode: nil,
                                progressPercent: 1,
                                config: config
                            )
                        }
                    }
                }
            }

            var retriedStopped = false
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                guard !Task.isCancelled else { return }
                if isPaused {
                    player.audio?.isMuted = false
                    isApplyingResume = false
                    playbackMessage = nil
                    return
                }
                if player.isPlaying {
                    if player.hasVideoOut {
                        syncVideoGeometry()
                        didSyncVideoGeometry = true
                        lastObservedVideoSize = player.videoSize
                    }
                    // Schedule a post-vout settle pass for adaptive HLS / MPEG-TS streams whose video track arrives slightly after audio
                    Task { @MainActor in
                        for delayMs in [250, 750] {
                            try? await Task.sleep(for: .milliseconds(delayMs))
                            if player.hasVideoOut {
                                syncVideoGeometry()
                                didSyncVideoGeometry = true
                                lastObservedVideoSize = player.videoSize
                            }
                        }
                    }
                    if !allowsSeeking {
                        playbackMessage = nil
                        liveEdgeTracker.recordSample(
                            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
                            isPlaying: player.isPlaying,
                            isPaused: isPaused,
                            mediaTimeSeconds: player.time.value.map { Double($0.intValue) / 1000.0 }
                        )
                        return
                    }
                    await applyPendingResumeIfNeeded()
                    if player.hasVideoOut {
                        syncVideoGeometry()
                    }
                    if !Task.isCancelled {
                        playbackMessage = nil
                    }
                    return
                }
                if player.state == .stopped && !retriedStopped {
                    retriedStopped = true
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, !isPaused else { return }
                    player.media = makeConfiguredMedia(forceFreshLive: forceFreshLive)
                    player.play()
                } else if player.state == .error {
                    player.audio?.isMuted = false
                    isApplyingResume = false
                    scheduleAutoReconnect()
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled, !isPaused else { return }
            player.audio?.isMuted = false
            isApplyingResume = false
            if player.isPlaying {
                playbackMessage = nil
            } else {
                scheduleAutoReconnect()
            }
        }
    }

    private func scheduleAutoReconnect() {
        guard !isPaused else { return }
        if reconnectTask != nil && !reconnectFailed { return }
        reconnectTask?.cancel()
        if reconnectAttempt < StreamReconnectPolicy.maxAttempts {
            reconnectAttempt += 1
            let attempt = reconnectAttempt
            reconnectFailed = false
            playbackMessage = L10n.format("Reconnecting ({1}/{2})…", "\(attempt)", "\(StreamReconnectPolicy.maxAttempts)", language: lang)
            let delay = StreamReconnectPolicy.delaySeconds(forAttempt: attempt)
            reconnectTask = Task {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, !isPaused else { return }
                reconnectTask = nil
                startPlayback(
                    startSeconds: allowsSeeking ? currentSeconds : 0,
                    forceFreshLive: !allowsSeeking,
                    silentReconnect: true
                )
            }
        } else {
            // Phase B: Automatic Sibling-Feed Failover before surfacing an error
            let currentID = activeVariantItemID ?? playableItemID
            failedVariantIDs.insert(currentID)
            if let nextVariant = siblingVariants.first(where: { !failedVariantIDs.contains($0.item.id) }),
               let backupURL = resolveVariantURL?(nextVariant.item) {
                activeVariantItemID = nextVariant.item.id
                activeVariantOverrideURL = backupURL
                activeVariantLabel = nextVariant.qualityLabel
                reconnectAttempt = 0
                reconnectFailed = false
                playbackMessage = L10n.format("Switching to {1} backup…", nextVariant.qualityLabel, language: lang)
                startPlayback(
                    startSeconds: allowsSeeking ? currentSeconds : 0,
                    forceFreshLive: !allowsSeeking,
                    silentReconnect: false
                )
                return
            }
            reconnectTask = nil
            reconnectFailed = true
            playbackMessage = L10n.t("Stream interrupted", language: lang)
            focusedRetryButton = true
        }
    }

    private func publishCompanionNowPlaying() {
        let castArray = mediaInfo?.cast?
            .split(separator: ",")
            .prefix(6)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let endsText = allowsSeeking && durationSeconds > currentSeconds
            ? OzMatchAndClockEngine.endsAtClockString(remainingSeconds: durationSeconds - currentSeconds)
            : nil
        lanSync?.publishedNowPlaying = CompanionNowPlayingState(
            deviceName: UIDevice.current.name,
            title: title,
            subtitle: epgNowNext.current?.title ?? playbackSection.rawValue,
            section: playbackSection,
            isPlaying: !isPaused,
            isMuted: player.audio?.isMuted ?? false,
            positionSeconds: allowsSeeking ? currentSeconds : 0,
            durationSeconds: allowsSeeking ? durationSeconds : 0,
            artworkURLString: mediaInfo?.backdropURL?.absoluteString ?? mediaInfo?.artwork?.absoluteString,
            updatedAt: .now,
            plot: mediaInfo?.plot,
            cast: castArray,
            director: mediaInfo?.director,
            rating: mediaInfo?.rating,
            ageRating: mediaInfo?.parentsGuide?.ageRating,
            endsAtText: endsText,
            sourceLabel: activeVariantLabel
        )
    }

    private func handleCompanionCommand(_ cmd: CompanionCommand) {
        switch cmd.action {
        case .playPause:
            togglePlayPause()
        case .seekDelta:
            if allowsSeeking, let delta = cmd.seconds {
                step(by: delta)
            }
        case .seekTo:
            if allowsSeeking, let target = cmd.seconds {
                let clamped = max(0, target)
                currentSeconds = clamped
                player.time = VLCTime(int: Int32(clamped * 1000))
            }
        case .zapNext:
            if onRemoteQueueNext?() != true {
                onNext?()
            }
        case .zapPrevious:
            onPrevious?()
        case .toggleMute:
            player.audio?.isMuted.toggle()
        case .cycleAudioTrack:
            let tracks = player.audioTracks
            if let nextIdx = TrackLanguageMatcher.nextTrackIndex(
                after: tracks.firstIndex(where: \.isSelected), count: tracks.count, includesOff: false
            ) {
                tracks[nextIdx].isSelectedExclusively = true
                let trackLabel = tracks[nextIdx].trackName.isEmpty ? "Audio \(nextIdx + 1)" : tracks[nextIdx].trackName
                playbackMessage = "\(L10n.t("Audio", language: lang)): \(trackLabel)"
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if playbackMessage?.contains(trackLabel) == true { playbackMessage = nil }
                }
            }
        case .cycleSubtitles:
            let subs = player.textTracks
            if !subs.isEmpty {
                if let next = TrackLanguageMatcher.nextTrackIndex(
                    after: subs.firstIndex(where: \.isSelected), count: subs.count, includesOff: true
                ) {
                    subs[next].isSelectedExclusively = true
                    let subLabel = subs[next].trackName.isEmpty ? "Sub \(next + 1)" : subs[next].trackName
                    playbackMessage = "\(L10n.t("Subtitles", language: lang)): \(subLabel)"
                } else {
                    player.deselectAllTextTracks()
                    playbackMessage = L10n.t("Subtitles Off", language: lang)
                }
                let notification = playbackMessage
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if playbackMessage == notification { playbackMessage = nil }
                }
            }
        case .switchSource:
            if siblingVariants.count > 1 {
                let currentID = activeVariantItemID ?? playableItemID
                let curIdx = siblingVariants.firstIndex(where: { $0.item.id == currentID }) ?? 0
                let nextVariant = siblingVariants[(curIdx + 1) % siblingVariants.count]
                if let nextURL = resolveVariantURL?(nextVariant.item) {
                    activeVariantItemID = nextVariant.item.id
                    activeVariantOverrideURL = nextURL
                    activeVariantLabel = nextVariant.qualityLabel
                    playbackMessage = L10n.format("Switched to {1}", nextVariant.qualityLabel, language: lang)
                    startPlayback(
                        startSeconds: allowsSeeking ? currentSeconds : 0,
                        forceFreshLive: !allowsSeeking,
                        silentReconnect: false
                    )
                }
            }
        default:
            break
        }
        publishCompanionNowPlaying()
    }

    private func resetToLiveStream() {
        guard !allowsSeeking else { return }
        if isPlayingCatchUpStartOver {
            isPlayingCatchUpStartOver = false
            activeVariantOverrideURL = nil
        }
        liveEdgeTracker.reset()
        startPlayback(startSeconds: 0, forceFreshLive: true)
    }

    private var liveStartOverCandidateURL: URL? {
        guard !allowsSeeking,
              !isPlayingCatchUpStartOver,
              let cur = epgNowNext.current,
              epgNow.timeIntervalSince(cur.start) >= 120 else {
            return nil
        }
        return buildCatchUpStartOverURL?(cur)
    }

    private func startUpNextCountdownIfNeeded() {
        guard upNextCountdown == nil, onNext != nil else { return }
        upNextCountdown = 10
        upNextTask?.cancel()
        upNextTask = Task {
            for remaining in stride(from: 9, through: 0, by: -1) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, !upNextDismissed else { return }
                if remaining == 0 {
                    upNextCountdown = nil
                    onNext?()
                    return
                }
                upNextCountdown = remaining
            }
        }
    }

    private func cancelUpNext() {
        upNextTask?.cancel()
        upNextTask = nil
        upNextCountdown = nil
        showingUpNextCard = false
    }

    private func refreshChaptersIfNeeded() {
        guard allowsSeeking, detectedChapters.isEmpty, chapterCheckAttempts < 5 else { return }
        chapterCheckAttempts += 1
        let titleIndex = player.currentTitleIndex >= 0 ? player.currentTitleIndex : 0
        let rawChapters = player.chapterDescriptions(ofTitle: titleIndex)
        guard !rawChapters.isEmpty else { return }
        detectedChapters = rawChapters.compactMap { chapter in
            let startMs = chapter.timeOffset.value?.intValue ?? 0
            let durMs = chapter.durationTime.value?.intValue ?? 0
            let start = Double(startMs) / 1000.0
            let end = start + Double(max(0, durMs)) / 1000.0
            guard end > start else { return nil }
            return MediaChapter(name: chapter.name ?? "", startSeconds: start, endSeconds: end)
        }
    }

    private func jumpToChapter(_ chapter: MediaChapter) {
        let clamped = durationSeconds > 4 ? min(chapter.startSeconds, durationSeconds - 2) : chapter.startSeconds
        currentSeconds = max(0, clamped)
        pendingSeekTarget = currentSeconds
        seekCommitTask?.cancel()
        commitPendingSeek()
        revealControls()
    }

    private func triggerNextEpisode(learnCredits: Bool) {
        if learnCredits,
           let creditsDuration = EpisodeSkipAdvisor.learnedCreditsDuration(
               positionSeconds: currentSeconds,
               durationSeconds: durationSeconds
           ) {
            onLearnCreditsDuration?(creditsDuration)
        }
        cancelUpNext()
        onNext?()
    }

    private func applyPendingResumeIfNeeded() async {
        guard allowsSeeking, pendingResumeSeconds >= 3 else {
            player.audio?.isMuted = false
            isApplyingResume = false
            return
        }
        let targetSeconds = pendingResumeSeconds
        pendingResumeSeconds = 0

        for _ in 0..<25 {
            guard !Task.isCancelled, !isPaused else {
                player.audio?.isMuted = false
                return
            }
            let initialMs = player.time.value?.intValue ?? -1
            if player.isPlaying && player.isSeekable && initialMs >= 0 {
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard !Task.isCancelled, !isPaused else {
            player.audio?.isMuted = false
            return
        }

        let mediaLenMs = player.media?.length.value?.intValue ?? 0
        if mediaLenMs > 0 {
            durationSeconds = Double(mediaLenMs) / 1000.0
        }
        let effectiveTarget = durationSeconds > 4 ? min(targetSeconds, durationSeconds - 3) : targetSeconds
        currentSeconds = effectiveTarget
        lastSeekCommitTime = .now
        if player.isSeekable {
            player.time = VLCTime(int: Int32(effectiveTarget * 1000))
        } else if durationSeconds > 0 {
            player.position = min(max(effectiveTarget / durationSeconds, 0), 0.995)
        }

        var landedMs: Int?
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, !isPaused else {
                player.audio?.isMuted = false
                return
            }
            if player.state == .paused {
                player.play()
            }
            let liveMs = player.time.value?.intValue ?? -1
            let liveSec = Double(liveMs) / 1000.0
            if player.isPlaying && liveSec + 8 >= effectiveTarget {
                if let firstLanded = landedMs {
                    if liveMs > firstLanded {
                        currentSeconds = liveSec
                        break
                    }
                } else {
                    landedMs = liveMs
                }
            }
        }

        player.audio?.isMuted = false
        isApplyingResume = false
    }

    private func samplePlaybackMetrics(forceReport: Bool = false, persistProgress: Bool = true) {
        let elapsedMs = player.time.value?.intValue ?? 0
        if !allowsSeeking {
            liveEdgeTracker.recordSample(
                uptimeSeconds: ProcessInfo.processInfo.systemUptime,
                isPlaying: player.isPlaying,
                isPaused: isPaused,
                mediaTimeSeconds: elapsedMs > 0 ? Double(elapsedMs) / 1000.0 : nil
            )
            return
        }

        guard !isApplyingResume else { return }

        let seekRecentlyCommitted = lastSeekCommitTime.map { ContinuousClock.now - $0 < .seconds(2) } ?? false
        if pendingSeekTarget == nil && !seekRecentlyCommitted && elapsedMs > 0 {
            currentSeconds = Double(elapsedMs) / 1000.0
        }

        let mediaLengthMs = player.media?.length.value?.intValue ?? 0
        let remainingMs = player.remainingTime?.value?.intValue ?? 0
        if mediaLengthMs > 0 {
            durationSeconds = Double(mediaLengthMs) / 1000.0
        } else if remainingMs < 0 {
            durationSeconds = currentSeconds + Double(-remainingMs) / 1000.0
        } else if player.position > 0.01 && currentSeconds > 1 {
            durationSeconds = currentSeconds / player.position
        }

        if (forceReport || persistProgress) && (forceReport || player.isPlaying || isPaused),
           currentSeconds > 0 || durationSeconds > 0 {
            onProgressUpdate(currentSeconds, durationSeconds, forceReport)
        }
    }

    private func captureSnapshotIfAvailable() async {
        guard player.isPlaying, player.hasVideoOut else { return }
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("ozotv-frame-\(UUID().uuidString).png")
        player.saveVideoSnapshot(at: path, withWidth: 480, andHeight: 270)
        try? await Task.sleep(for: .milliseconds(700))
        defer { try? FileManager.default.removeItem(atPath: path) }
        if let image = UIImage(contentsOfFile: path) ?? player.lastSnapshot,
           let jpeg = image.jpegData(compressionQuality: 0.52),
           jpeg.count < 28_000 {
            onSnapshot(jpeg)
        }
    }

    private func refreshAvailableTracks() {
        let audio = player.audioTracks
        audioTrackNames = audio.enumerated().map { idx, track in
            track.trackName.isEmpty ? "Audio Track \(idx + 1)" : track.trackName
        }
        selectedAudioIndex = audio.firstIndex(where: \.isSelected)

        let subs = player.textTracks
        subtitleTrackNames = subs.enumerated().map { idx, track in
            track.trackName.isEmpty ? "Subtitle \(idx + 1)" : track.trackName
        }
        selectedSubtitleIndex = subs.firstIndex(where: \.isSelected)
    }

    private func togglePlayPause() {
        player.audio?.isMuted = false
        isApplyingResume = false
        if isPaused || player.state == .paused {
            if player.state == .stopped || player.state == .error {
                if allowsSeeking {
                    startPlayback(startSeconds: currentSeconds)
                } else {
                    resetToLiveStream()
                }
                return
            }
            player.play()
            isPaused = false
            samplePlaybackMetrics()
        } else {
            seekCommitTask?.cancel()
            seekRecoveryTask?.cancel()
            if let pending = pendingSeekTarget {
                pendingSeekTarget = nil
                scrubOriginSeconds = nil
                isPanScrubbing = false
                player.time = VLCTime(int: Int32(pending * 1000))
            }
            player.pause()
            isPaused = true
            playbackMessage = nil
            samplePlaybackMetrics(forceReport: true)
        }
        revealControls()
    }

    private func step(by seconds: Double) {
        scrubPreview(by: seconds, commitDelayMs: 320)
    }

    private func handleDiscreteScrub(direction: Int) {
        guard allowsSeeking, durationSeconds > 0 else { return }
        if isPanScrubbing { return }
        if let lastPan = lastPanScrubTime, lastPan.duration(to: .now) < .milliseconds(300) {
            return
        }
        let now = ContinuousClock.now
        if scrubStreakDirection == direction,
           let lastDiscrete = lastDiscreteScrubTime,
           lastDiscrete.duration(to: now) < .milliseconds(650) {
            scrubStreak += 1
        } else {
            scrubStreak = 1
            scrubStreakDirection = direction
        }
        lastDiscreteScrubTime = now
        let magnitude = ScrubCalculator.discreteStep(durationSeconds: durationSeconds, streak: scrubStreak)
        scrubPreview(by: Double(direction) * magnitude, commitDelayMs: 320)
    }

    private func scrubPreview(by seconds: Double, commitDelayMs: Int?) {
        guard allowsSeeking else { return }
        if isApplyingResume {
            startupTask?.cancel()
            player.audio?.isMuted = false
            isApplyingResume = false
            pendingResumeSeconds = 0
            playbackMessage = nil
        }
        if scrubOriginSeconds == nil {
            scrubOriginSeconds = pendingSeekTarget ?? currentSeconds
        }
        let base = pendingSeekTarget ?? currentSeconds
        var target = max(0, base + seconds)
        if durationSeconds > 4 {
            target = min(target, durationSeconds - 3)
        }
        pendingSeekTarget = target
        currentSeconds = target

        seekCommitTask?.cancel()
        seekRecoveryTask?.cancel()
        if let delayMs = commitDelayMs {
            revealControls()
            // Coalesce rapid scrub presses/flicks into one Range seek so IPTV VOD streams stay smooth
            seekCommitTask = Task {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled else { return }
                commitPendingSeek()
            }
        } else {
            controlsVisible = true
            hudHideTask?.cancel()
        }
    }

    private func commitPendingSeek() {
        guard let target = pendingSeekTarget else { return }
        pendingSeekTarget = nil
        scrubOriginSeconds = nil
        scrubStreak = 0
        scrubStreakDirection = 0
        lastSeekCommitTime = .now
        if let learnedIntro = EpisodeSkipAdvisor.learnedIntroEnd(
            fromSeekTarget: target,
            startedAt: initialPositionSeconds
        ) {
            onLearnIntroEnd?(learnedIntro)
        }
        let shouldKeepPlaying = !isPaused

        if player.state == .stopped || player.state == .error {
            if shouldKeepPlaying {
                startPlayback(startSeconds: target, silentReconnect: true)
            }
            return
        }

        if player.isSeekable {
            player.time = VLCTime(int: Int32(target * 1000))
        } else if durationSeconds > 0 {
            player.position = min(max(target / durationSeconds, 0), 0.995)
        }

        if shouldKeepPlaying && player.state == .paused {
            player.play()
        }

        guard shouldKeepPlaying else { return }
        seekRecoveryTask?.cancel()
        seekRecoveryTask = Task {
            var postSeekBaselineMs: Int?
            for attempt in 0..<8 {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, !isPaused, pendingSeekTarget == nil else { return }

                switch player.state {
                case .paused:
                    player.play()
                case .stopped, .error, .nothingSpecial:
                    startPlayback(startSeconds: target, silentReconnect: true)
                    return
                case .playing:
                    let nowMs = player.time.value?.intValue ?? 0
                    if let baseline = postSeekBaselineMs {
                        if nowMs != baseline {
                            return
                        }
                        if attempt >= 7 {
                            startPlayback(startSeconds: target, silentReconnect: true)
                            return
                        }
                    } else if attempt >= 2 {
                        postSeekBaselineMs = nowMs
                    }
                default:
                    if attempt >= 7 {
                        startPlayback(startSeconds: target, silentReconnect: true)
                        return
                    }
                }
            }
        }
    }

    private struct TileButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.78 : 1.0)
        }
    }

    @ViewBuilder
    private func iconTile(
        _ control: Control,
        systemImage: String,
        tint: Color = .white,
        prominent: Bool = false,
        disabled: Bool = false,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        let isFocused = focusedControl == control
        let size: CGFloat = prominent ? 68 : 54
        let iconColor: Color = if disabled {
            .white.opacity(0.26)
        } else if isFocused {
            tint == .pink ? .pink : .black
        } else {
            tint
        }

        Button {
            revealControls()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: prominent ? 28 : 22, weight: .bold))
                .foregroundStyle(iconColor)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(
                            isFocused
                                ? Color.white
                                : Color.white.opacity(prominent ? 0.20 : 0.12)
                        )
                )
                .scaleEffect(isFocused ? 1.10 : 1.0)
                .animation(.easeOut(duration: 0.10), value: isFocused)
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .disabled(disabled)
        .focused($focusedControl, equals: control)
        .accessibilityLabel(accessibilityLabel)
    }

    private var liveStatusBadge: some View {
        let hasStarted = liveEdgeTracker.hasStarted
        let behind = isBehindLive
        let dotColor: Color = if !hasStarted {
            .white.opacity(0.65)
        } else if behind {
            .orange
        } else {
            accentRed
        }
        let labelText: String = if !hasStarted {
            L10n.t("CONNECTING", language: lang)
        } else if behind {
            liveEdgeTracker.lagSeconds >= 1
                ? "-\(Self.formatClock(liveEdgeTracker.lagSeconds))"
                : L10n.t("CACHED · PAUSED", language: lang)
        } else {
            L10n.t("LIVE", language: lang)
        }

        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 10, height: 10)
            Text(labelText)
                .font(.system(size: 21, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .tracking(1.0)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.42), in: Capsule())
        .overlay(
            Capsule()
                .stroke(dotColor.opacity(0.55), lineWidth: 1.2)
        )
    }

    private var descriptionPillButton: some View {
        let isFocused = focusedControl == .mediaInfo
        let label = L10n.t("Description", language: lang)

        return Button {
            revealControls()
            channelDrawerVisible = false
            infoOverlayVisible.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 20, weight: .bold))
                Text(label)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
            }
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
            .foregroundStyle(isFocused ? .black : (infoOverlayVisible ? .cyan : .white))
            .padding(.horizontal, 22)
            .frame(height: 54)
            .background(
                Capsule()
                    .fill(isFocused ? Color.white : Color.white.opacity(infoOverlayVisible ? 0.24 : 0.12))
            )
            .scaleEffect(isFocused ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isFocused)
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .focused($focusedControl, equals: .mediaInfo)
        .accessibilityLabel(label)
    }

    private var queueTogglePillButton: some View {
        let isFocused = focusedControl == .queueToggle
        let isOpen = isBottomShelfOpen

        return Button {
            revealControls()
            infoOverlayVisible = false
            withAnimation(.easeInOut(duration: 0.22)) {
                channelDrawerVisible.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isOpen ? "chevron.down" : drawerIcon)
                    .font(.system(size: 19, weight: .bold))
                Text(drawerTitle)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
            }
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
            .foregroundStyle(isFocused ? .black : (isOpen ? .cyan : .white))
            .padding(.horizontal, 22)
            .frame(height: 54)
            .background(
                Capsule()
                    .fill(isFocused ? Color.white : Color.white.opacity(isOpen ? 0.24 : 0.12))
            )
            .scaleEffect(isFocused ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isFocused)
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .focused($focusedControl, equals: .queueToggle)
        .accessibilityLabel(drawerTitle)
    }

    private var liveResetButton: some View {
        let isFocused = focusedControl == .goLive
        let behind = isBehindLive || isPlayingCatchUpStartOver

        return Button {
            revealControls()
            resetToLiveStream()
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(behind ? Color.orange : accentRed)
                    .frame(width: 10, height: 10)
                Text(isPlayingCatchUpStartOver ? "Back to Live" : L10n.t(behind ? "Go Live" : "Reset Live", language: lang))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(isFocused ? .black : .white)
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
            .background(
                Capsule()
                    .fill(isFocused ? Color.white : Color.white.opacity(behind ? 0.22 : 0.12))
            )
            .scaleEffect(isFocused ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isFocused)
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .focused($focusedControl, equals: .goLive)
        .accessibilityLabel("Reset to live stream")
    }

    @ViewBuilder
    private var liveStartOverButton: some View {
        if let catchUpURL = liveStartOverCandidateURL {
            let isFocused = focusedControl == .startOver
            Button {
                revealControls()
                activeVariantOverrideURL = catchUpURL
                isPlayingCatchUpStartOver = true
                startPlayback(startSeconds: 0, forceFreshLive: true)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 18, weight: .bold))
                    Text("Start Over")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                }
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 20)
                .frame(height: 54)
                .background(
                    Capsule()
                        .fill(isFocused ? Color.white : Color.white.opacity(0.14))
                )
                .scaleEffect(isFocused ? 1.08 : 1.0)
                .animation(.easeOut(duration: 0.10), value: isFocused)
            }
            .buttonStyle(TileButtonStyle())
            .focusEffectDisabled()
            .focused($focusedControl, equals: .startOver)
            .accessibilityLabel("Start current broadcast from beginning")
        }
    }

    private var mediaInfoOverlay: some View {
        let info = mediaInfo
        return VStack {
            Spacer()
            HStack(alignment: .top, spacing: 34) {
                AsyncImage(url: info?.artwork) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.white.opacity(0.08))
                        .overlay(
                            Image(systemName: isSeriesPlayback ? "tv" : "film")
                                .font(.system(size: 54))
                                .foregroundStyle(.white.opacity(0.45))
                        )
                }
                .frame(width: 220, height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(info?.title ?? title)
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            HStack(spacing: 12) {
                                if let year = info?.releaseYear {
                                    Text(year)
                                        .font(.system(size: 21, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                                if let rating = info?.rating {
                                    Label(rating, systemImage: "star.fill")
                                        .font(.system(size: 21, weight: .bold))
                                        .foregroundStyle(.yellow)
                                }
                                if let duration = info?.duration {
                                    Text(duration)
                                        .font(.system(size: 21, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                                if let genre = info?.genre {
                                    Text(genre)
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(.cyan)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer()
                        Button(L10n.t("Close", language: lang)) {
                            infoOverlayVisible = false
                        }
                        .font(.system(size: 22, weight: .semibold))
                        .buttonStyle(OzButtonStyle(variant: .primary))
                        .focused($focusedInfoClose)
                    }

                    if isLoadingMediaInfo {
                        HStack(spacing: 14) {
                            ProgressView().tint(.cyan)
                            Text(L10n.t("Loading details from provider & IMDb…", language: lang))
                                .font(.system(size: 23))
                                .foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(.vertical, 12)
                    } else {
                        if let plot = info?.plot {
                            Text(plot)
                                .font(.system(size: 23))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(5)
                        } else {
                            Text(L10n.t("No synopsis available for this title.", language: lang))
                                .font(.system(size: 23))
                                .foregroundStyle(.white.opacity(0.60))
                        }

                        if let cast = info?.cast {
                            Text(L10n.format("Cast: {1}", cast, language: lang))
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(2)
                        }

                        if let director = info?.director {
                            Text(L10n.format("Director: {1}", director, language: lang))
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }

                        HStack(spacing: 12) {
                            if let imdbID = info?.imdbID {
                                Text("IMDb: \(imdbID)")
                                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.yellow.opacity(0.9))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(.yellow.opacity(0.14), in: Capsule())
                            }
                            if let sources = info?.sources, !sources.isEmpty {
                                Text(L10n.format("Source: {1}", sources.joined(separator: " · "), language: lang))
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(38)
            .frame(maxWidth: 1280)
            .background(
                RoundedRectangle(cornerRadius: 28)
                    .fill(.black.opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28)
                            .stroke(.white.opacity(0.14), lineWidth: 1.5)
                    )
            )
            Spacer()
        }
        .padding(.horizontal, 60)
    }

    var body: some View {
        ZStack {
            VLCPlayerSurface(
                player: player,
                isIdleFocusable: !controlsVisible && !channelDrawerVisible && !infoOverlayVisible && !showingUpNextCard,
                onWake: { revealControls(preferPlayPause: true) },
                onPlayPause: { togglePlayPause() },
                onQuickLeft: {
                    if allowsSeeking {
                        step(by: -15)
                    } else if let onPrevious {
                        onPrevious()
                    } else {
                        revealControls(preferPlayPause: true)
                    }
                },
                onQuickRight: {
                    if allowsSeeking {
                        step(by: 15)
                    } else if let onNext {
                        onNext()
                    } else {
                        revealControls(preferPlayPause: true)
                    }
                },
                onGeometryReady: { videoContainer in
                    drawableContainer = videoContainer
                    if player.hasVideoOut {
                        syncVideoGeometry()
                    }
                }
            )
            .ignoresSafeArea()

            if controlsVisible && !infoOverlayVisible && !isAnySkipCardVisible {
                ZStack {
                    // YouTube TV edge-to-edge top & bottom scrims (deepens when bottom shelf expands)
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.84), .black.opacity(0.36), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 220)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(isBottomShelfOpen ? 0.70 : 0.55), .black.opacity(0.95)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: isBottomShelfOpen ? 540 : 380)
                        .animation(.easeInOut(duration: 0.22), value: isBottomShelfOpen)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                    VStack(spacing: 0) {
                        // Top-left unboxed Title & EPG / Sleep badges
                        HStack(alignment: .top, spacing: 24) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(title)
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .shadow(color: .black.opacity(0.6), radius: 6, y: 2)

                                if !allowsSeeking, !epgNowNext.isEmpty {
                                    HStack(spacing: 16) {
                                        if let current = epgNowNext.current {
                                            HStack(spacing: 8) {
                                                Text(L10n.t("NOW", language: lang))
                                                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 3)
                                                    .background(.white, in: Capsule())
                                                Text(current.title)
                                                    .font(.system(size: 22, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.92))
                                                    .lineLimit(1)
                                                Text(formatEPGRange(current))
                                                    .font(.system(size: 19, weight: .medium, design: .rounded))
                                                    .foregroundStyle(.white.opacity(0.65))
                                                    .lineLimit(1)
                                            }
                                        }
                                        if let next = epgNowNext.next {
                                            HStack(spacing: 8) {
                                                Text(L10n.t("NEXT", language: lang))
                                                    .font(.system(size: 15, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white.opacity(0.80))
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 3)
                                                    .background(.white.opacity(0.16), in: Capsule())
                                                Text(next.title)
                                                    .font(.system(size: 20, weight: .medium))
                                                    .foregroundStyle(.white.opacity(0.75))
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                }
                            }

                            Spacer(minLength: 20)

                            HStack(spacing: 12) {
                                if effectivePlaybackURL.isFileURL {
                                    Label(L10n.t("Offline", language: lang), systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 18, weight: .bold, design: .rounded))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.green.opacity(0.18), in: Capsule())
                                } else if let activeDL = downloadManager.activeJob(section: playbackSection, itemID: playableItemID) {
                                    let dlText = activeDL.state == .paused
                                        ? "\(L10n.t("Paused", language: lang)) · \(Int(activeDL.progress * 100))%"
                                        : "\(L10n.t("Downloading", language: lang)) \(Int(activeDL.progress * 100))%"
                                    Label(dlText, systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 18, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(activeDL.state == .paused ? .orange : .cyan)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background((activeDL.state == .paused ? Color.orange : Color.cyan).opacity(0.18), in: Capsule())
                                }

                                if isUsingLowData {
                                    if let quality = lowDataQualityLabel {
                                        Label(L10n.format("Low Data · Playing {1}", quality, language: lang), systemImage: "leaf.fill")
                                            .font(.system(size: 18, weight: .bold, design: .rounded))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.green.opacity(0.18), in: Capsule())
                                    } else if isHighBandwidthSource {
                                        Label(L10n.t("Low Data · 4K Stream", language: lang), systemImage: "exclamationmark.triangle.fill")
                                            .font(.system(size: 18, weight: .bold, design: .rounded))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.orange.opacity(0.18), in: Capsule())
                                    }
                                }

                                if activeAudioDelayMs != 0 {
                                    Text("\(activeAudioDelayMs > 0 ? "+" : "")\(activeAudioDelayMs) ms")
                                        .font(.system(size: 18, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.16), in: Capsule())
                                }

                                if let sleepRemainingSeconds, sleepRemainingSeconds > 0 {
                                    let mins = max(1, (sleepRemainingSeconds + 59) / 60)
                                    Label(L10n.format("Sleep in {1}m", "\(mins)", language: lang), systemImage: "moon.zzz.fill")
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.16), in: Capsule())
                                } else if appSettings.sleepTimerMinutes < 0 && allowsSeeking {
                                    Label(L10n.t("Sleep after episode", language: lang), systemImage: "moon.zzz.fill")
                                        .font(.system(size: 19, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.16), in: Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 74)
                        .padding(.top, 52)

                        if isConciergePlayback, allowsSeeking, let onPickConciergeVibe {
                            TVConciergeVibeBar(
                                activeVibe: activeConciergeVibe,
                                currentReason: conciergeReason,
                                onPickNext: onPickConciergeVibe
                            )
                            .padding(.horizontal, 74)
                            .padding(.top, 14)
                            .focusSection()
                        }

                        Spacer()

                        // OzOTV 3.0 Apple TV+ "InSight" Pause Strip (Cast, Director, Age Rating & Ends-At Clock)
                        if isPaused, allowsSeeking, !isBottomShelfOpen {
                            InSightPauseStrip(
                                info: mediaInfo,
                                endsAtText: durationSeconds > currentSeconds
                                    ? OzMatchAndClockEngine.endsAtClockString(remainingSeconds: durationSeconds - currentSeconds)
                                    : nil
                            ) { person in
                                onSelectInSightPerson?(person)
                            }
                            .padding(.horizontal, 74)
                            .padding(.bottom, 14)
                            .focusSection()
                        }

                        // Bottom YouTube TV stack: Timecode -> Edge-to-Edge Red Scrubber -> Circular Controls
                        let isScrubbingActive = allowsSeeking && durationSeconds > 0 && (focusedControl == .scrubber || pendingSeekTarget != nil)
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(alignment: .center, spacing: 16) {
                                if allowsSeeking && durationSeconds > 0 {
                                    HStack(spacing: 8) {
                                        Text(Self.formatClock(currentSeconds))
                                            .font(.system(size: 26, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white)
                                        Text("/")
                                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.white.opacity(0.45))
                                        Text(Self.formatClock(durationSeconds))
                                            .font(.system(size: 25, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white.opacity(0.72))
                                        if let chapterTitle = currentChapter?.name.trimmingCharacters(in: .whitespacesAndNewlines), !chapterTitle.isEmpty {
                                            Text("·  \(chapterTitle)")
                                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                                .foregroundStyle(.white.opacity(0.86))
                                                .lineLimit(1)
                                        }
                                    }
                                    .opacity(isScrubbingActive ? 0 : 1)
                                    .animation(.easeOut(duration: 0.12), value: isScrubbingActive)
                                } else if !allowsSeeking {
                                    liveStatusBadge
                                    Text(
                                        L10n.t(
                                            !liveEdgeTracker.hasStarted
                                                ? "Connecting to live stream…"
                                                : (isBehindLive ? "Behind live · Cached stream" : "Real-time live stream"),
                                            language: lang
                                        )
                                    )
                                    .font(.system(size: 21, weight: .medium, design: .rounded))
                                    .foregroundStyle(isBehindLive ? .orange : .white.opacity(0.74))
                                }

                                Spacer()

                                if allowsSeeking && durationSeconds > currentSeconds {
                                    HStack(spacing: 12) {
                                        if let endsAt = OzMatchAndClockEngine.endsAtClockString(remainingSeconds: durationSeconds - currentSeconds) {
                                            Label("\(L10n.t("Ends", language: lang)) \(endsAt)", systemImage: "clock")
                                                .font(.system(size: 19, weight: .semibold, design: .rounded))
                                                .foregroundStyle(.white.opacity(0.76))
                                        }
                                        Text("-\(Self.formatClock(durationSeconds - currentSeconds))")
                                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white.opacity(0.68))
                                    }
                                }
                            }

                            scrubberBar
                                .environment(\.layoutDirection, .leftToRight)

                            ZStack {
                                // Left: Description & Channels/Episodes toggle pills
                                if (allowsSeeking && loadMediaInfo != nil) || hasBottomShelf {
                                    HStack(spacing: 12) {
                                        if allowsSeeking && loadMediaInfo != nil {
                                            descriptionPillButton
                                        }
                                        if hasBottomShelf {
                                            queueTogglePillButton
                                        }
                                        Spacer()
                                    }
                                }

                                // Right: Utility icons
                                HStack {
                                    Spacer()
                                    HStack(spacing: 14) {
                                        if hasChapters {
                                            iconTile(
                                                .chapters,
                                                systemImage: "bookmark.fill",
                                                accessibilityLabel: L10n.t("Chapters", language: lang)
                                            ) {
                                                showingChapterOptions = true
                                            }
                                        }

                                        if allowsSeeking, let onToggleDownload {
                                            let isLocal = effectivePlaybackURL.isFileURL || downloadManager.isDownloaded(section: playbackSection, itemID: playableItemID)
                                            let dlJob = downloadManager.activeJob(section: playbackSection, itemID: playableItemID)
                                            let dlIcon: String = if isLocal {
                                                "checkmark.circle.fill"
                                            } else if let dlJob {
                                                dlJob.state == .paused ? "play.circle.fill" : "pause.circle.fill"
                                            } else {
                                                "arrow.down.circle"
                                            }
                                            let dlTint: Color = if isLocal {
                                                .green
                                            } else if let dlJob {
                                                dlJob.state == .paused ? .orange : .cyan
                                            } else {
                                                .white
                                            }
                                            iconTile(
                                                .download,
                                                systemImage: dlIcon,
                                                tint: dlTint,
                                                accessibilityLabel: L10n.t(isLocal ? "Downloaded" : "Download", language: lang)
                                            ) {
                                                onToggleDownload()
                                            }
                                        }

                                        iconTile(
                                            .favourite,
                                            systemImage: isFavourite ? "heart.fill" : "heart",
                                            tint: isFavourite ? .pink : .white,
                                            accessibilityLabel: isFavourite ? "Remove from Favourites" : "Add to Favourites"
                                        ) {
                                            onToggleFavourite()
                                        }

                                        if let onOpenSplitScreen {
                                            iconTile(
                                                .splitScreen,
                                                systemImage: "rectangle.split.2x2",
                                                accessibilityLabel: L10n.t("Multi-View", language: lang)
                                            ) {
                                                onOpenSplitScreen()
                                            }
                                        }

                                        if let onRecallLastChannel {
                                            iconTile(
                                                .lastChannel,
                                                systemImage: "arrow.uturn.backward.circle",
                                                accessibilityLabel: L10n.t("Last Channel Recall", language: lang)
                                            ) {
                                                onRecallLastChannel()
                                            }
                                        }

                                        iconTile(
                                            .trackOptions,
                                            systemImage: "captions.bubble",
                                            accessibilityLabel: "Audio and subtitle tracks"
                                        ) {
                                            refreshAvailableTracks()
                                            showingTrackOptions = true
                                        }

                                        iconTile(
                                            .aspectOptions,
                                            systemImage: "gearshape.fill",
                                            accessibilityLabel: L10n.t("Player Options", language: lang)
                                        ) {
                                            showingAspectOptions = true
                                        }

                                        iconTile(
                                            .close,
                                            systemImage: "xmark",
                                            accessibilityLabel: "Close player"
                                        ) {
                                            onBack()
                                        }
                                    }
                                }

                                // Center: Playback transport controls (always left-to-right even in RTL languages)
                                if allowsSeeking {
                                    HStack(spacing: 14) {
                                        iconTile(
                                            .previous,
                                            systemImage: "backward.end.fill",
                                            disabled: onPrevious == nil,
                                            accessibilityLabel: "Previous"
                                        ) {
                                            onPrevious?()
                                        }

                                        if hasChapters {
                                            iconTile(
                                                .previousChapter,
                                                systemImage: "backward.frame.fill",
                                                disabled: previousChapterTarget == nil,
                                                accessibilityLabel: L10n.t("Previous Chapter", language: lang)
                                            ) {
                                                if let target = previousChapterTarget {
                                                    jumpToChapter(target)
                                                }
                                            }
                                        }

                                        let skipStep = Double(appSettings.skipStepSeconds)
                                        let skipLabel = appSettings.skipStepSeconds < 60
                                            ? "\(appSettings.skipStepSeconds) seconds"
                                            : "\(appSettings.skipStepSeconds / 60) minute"

                                        iconTile(
                                            .stepBack,
                                            systemImage: skipStepSymbol(forward: false),
                                            accessibilityLabel: "Back \(skipLabel)"
                                        ) {
                                            step(by: -skipStep)
                                        }

                                        iconTile(
                                            .playPause,
                                            systemImage: isPaused ? "play.fill" : "pause.fill",
                                            prominent: true,
                                            accessibilityLabel: isPaused ? "Play" : "Pause"
                                        ) {
                                            togglePlayPause()
                                        }

                                        iconTile(
                                            .stepForward,
                                            systemImage: skipStepSymbol(forward: true),
                                            accessibilityLabel: "Forward \(skipLabel)"
                                        ) {
                                            step(by: skipStep)
                                        }

                                        if hasChapters {
                                            iconTile(
                                                .nextChapter,
                                                systemImage: "forward.frame.fill",
                                                disabled: nextChapterTarget == nil,
                                                accessibilityLabel: L10n.t("Next Chapter", language: lang)
                                            ) {
                                                if let target = nextChapterTarget {
                                                    jumpToChapter(target)
                                                }
                                            }
                                        }

                                        iconTile(
                                            .next,
                                            systemImage: "forward.end.fill",
                                            disabled: onNext == nil,
                                            accessibilityLabel: "Next"
                                        ) {
                                            triggerNextEpisode(learnCredits: true)
                                        }
                                    }
                                } else {
                                    HStack(spacing: 14) {
                                        iconTile(
                                            .previous,
                                            systemImage: "backward.end.fill",
                                            disabled: onPrevious == nil,
                                            accessibilityLabel: "Previous channel"
                                        ) {
                                            onPrevious?()
                                        }

                                        iconTile(
                                            .playPause,
                                            systemImage: isPaused ? "play.fill" : "pause.fill",
                                            prominent: true,
                                            accessibilityLabel: isPaused ? "Play" : "Pause"
                                        ) {
                                            togglePlayPause()
                                        }

                                        liveResetButton

                                        liveStartOverButton

                                        iconTile(
                                            .next,
                                            systemImage: "forward.end.fill",
                                            disabled: onNext == nil,
                                            accessibilityLabel: "Next channel"
                                        ) {
                                            onNext?()
                                        }
                                    }
                                }
                            }
                            .environment(\.layoutDirection, .leftToRight)
                            .focusSection()
                            .onMoveCommand { direction in
                                if direction == .down, isBottomShelfOpen {
                                    focusBottomShelf()
                                }
                            }
                        }
                        .padding(.horizontal, 74)
                        .padding(.bottom, isBottomShelfOpen ? 18 : 48)

                        // Episodes / Channels carousel slides in below controls only when toggled on
                        if isBottomShelfOpen, let onSelectDrawerItem {
                            bottomQueueShelf(onSelect: onSelectDrawerItem)
                                .focusSection()
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.easeInOut(duration: 0.22), value: isBottomShelfOpen)
                    .ignoresSafeArea(edges: isBottomShelfOpen ? .bottom : [])
                }
                .onAppear {
                    if focusedControl == nil && focusedDrawerChannelID == nil {
                        focusedControl = .playPause
                    }
                }
            }

            if infoOverlayVisible {
                mediaInfoOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if let playbackMessage {
                VStack(spacing: 18) {
                    Text(playbackMessage)
                        .font(.system(size: 28, weight: .semibold))
                        .multilineTextAlignment(.center)
                    if reconnectFailed {
                        Button {
                            reconnectTask?.cancel()
                            reconnectTask = nil
                            reconnectAttempt = 0
                            reconnectFailed = false
                            startPlayback(
                                startSeconds: allowsSeeking ? currentSeconds : 0,
                                forceFreshLive: !allowsSeeking
                            )
                        } label: {
                            Label(L10n.t("Retry", language: lang), systemImage: "arrow.clockwise")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                        }
                        .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 32, verticalPadding: 14))
                        .focused($focusedRetryButton)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 26)
                .background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 18))
                .allowsHitTesting(reconnectFailed)
            }
        }
        .overlay(alignment: .topLeading) {
            if showDiagnosticsHUD {
                StreamDiagnosticsOverlay(player: player, hardwareDecoding: !forceSoftwareDecoder)
                    .padding(.top, 52)
                    .padding(.leading, 56)
            }
        }
        .sheet(isPresented: $showingAspectOptions) {
            tvPlayerOptionsSheet
        }
        .sheet(isPresented: $showExternalSubtitlesSheet) {
            ExternalSubtitleSheet(
                initialQuery: title,
                imdbID: mediaInfo?.imdbID
            ) { localURL, _ in
                _ = player.addPlaybackSlave(localURL, type: .subtitle, enforce: true)
            }
        }
        .confirmationDialog(L10n.t("Audio & Subtitles", language: lang), isPresented: $showingTrackOptions, titleVisibility: .visible) {
            ForEach(Array(audioTrackNames.enumerated()), id: \.offset) { index, name in
                let prefix = selectedAudioIndex == index ? "✓ " : ""
                Button("\(prefix)\(L10n.format("Audio: {1}", name, language: lang))") {
                    if index < player.audioTracks.count {
                        player.audioTracks[index].isSelectedExclusively = true
                        if appSettings.rememberTrackLanguages,
                           let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
                            var updated = AppSettingsStore.load()
                            updated.preferredAudioLanguage = code
                            AppSettingsStore.save(updated)
                        }
                    }
                }
            }
            if !subtitleTrackNames.isEmpty {
                Button(selectedSubtitleIndex == nil ? "✓ \(L10n.t("Subtitles Off", language: lang))" : L10n.t("Subtitles Off", language: lang)) {
                    player.deselectAllTextTracks()
                    if appSettings.rememberTrackLanguages {
                        var updated = AppSettingsStore.load()
                        updated.preferredSubtitleLanguage = "off"
                        AppSettingsStore.save(updated)
                    }
                }
                ForEach(Array(subtitleTrackNames.enumerated()), id: \.offset) { index, name in
                    let prefix = selectedSubtitleIndex == index ? "✓ " : ""
                    Button("\(prefix)\(L10n.format("Subtitle: {1}", name, language: lang))") {
                        if index < player.textTracks.count {
                            player.textTracks[index].isSelectedExclusively = true
                            if appSettings.rememberTrackLanguages,
                               let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
                                var updated = AppSettingsStore.load()
                                updated.preferredSubtitleLanguage = code
                                AppSettingsStore.save(updated)
                            }
                        }
                    }
                }
            }
            Button(L10n.t("Search External Subtitles (.srt / .vtt)", language: lang)) {
                showExternalSubtitlesSheet = true
            }
            Button(L10n.t("Cancel", language: lang), role: .cancel) {}
        }
        .confirmationDialog(L10n.t("Chapters", language: lang), isPresented: $showingChapterOptions, titleVisibility: .visible) {
            ForEach(Array(detectedChapters.enumerated()), id: \.offset) { index, chapter in
                let isCurrent = currentChapter == chapter
                let prefix = isCurrent ? "✓ " : ""
                let name = chapter.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = name.isEmpty ? "\(L10n.t("Chapters", language: lang)) \(index + 1)" : name
                Button("\(prefix)\(Self.formatClock(chapter.startSeconds)) · \(label)") {
                    jumpToChapter(chapter)
                }
            }
            Button(L10n.t("Cancel", language: lang), role: .cancel) {}
        }
        .onPlayPauseCommand {
            togglePlayPause()
        }
        .onChange(of: controlsVisible) { _, isVisible in
            if !isVisible {
                channelDrawerVisible = false
                focusedControl = nil
                focusedDrawerChannelID = nil
            }
        }
        .onChange(of: channelDrawerVisible) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
                infoOverlayVisible = false
                let targetID = currentDrawerItemID ?? drawerItems.first?.id
                DispatchQueue.main.async {
                    focusedControl = nil
                    focusedDrawerChannelID = targetID
                }
            } else {
                focusedDrawerChannelID = nil
                if controlsVisible {
                    focusedControl = hasBottomShelf ? .queueToggle : .playPause
                    resetHUDAutoHideTimer()
                }
            }
        }
        .onChange(of: focusedControl) { _, newFocus in
            if controlsVisible, newFocus != nil {
                resetHUDAutoHideTimer()
            }
        }
        .onChange(of: playbackMessage == nil) { _, isReady in
            if isReady && controlsVisible {
                resetHUDAutoHideTimer()
            }
        }
        .onChange(of: onPrevious == nil) { _, hasNoPrevious in
            if hasNoPrevious && focusedControl == .previous {
                focusedControl = .playPause
            }
        }
        .onChange(of: onNext == nil) { _, hasNoNext in
            if hasNoNext && focusedControl == .next {
                focusedControl = .playPause
            }
        }
        .onChange(of: previousChapterTarget == nil) { _, noPrevChapter in
            if noPrevChapter && focusedControl == .previousChapter {
                focusedControl = .playPause
            }
        }
        .onChange(of: nextChapterTarget == nil) { _, noNextChapter in
            if noNextChapter && focusedControl == .nextChapter {
                focusedControl = .playPause
            }
        }
        .task(id: streamIdentity) {
            epgPrograms = []
            epgNow = .now
            mediaInfo = nil
            infoOverlayVisible = false
            didApplyPreferredTracks = false
            activeAspectRatio = appSettings.defaultAspectRatio
            activeAudioDelayMs = appSettings.audioDelayMs
            activeSubtitleDelayMs = 0
            activePlaybackSpeed = appSettings.defaultPlaybackSpeed
            showDiagnosticsHUD = appSettings.showStreamStats
            activeAudioBoostPercent = appSettings.audioBoostPercent
            activeDeinterlaceMode = appSettings.deinterlaceMode
            forceSoftwareDecoder = !appSettings.hardwareDecoding
            forceFullQuality = false
            activeVariantOverrideURL = nil
            activeVariantItemID = playableItemID
            activeVariantLabel = siblingVariants.first(where: { $0.item.id == playableItemID })?.qualityLabel
            failedVariantIDs = []
            localDownloadedURL = url.isFileURL ? url : downloadManager.localMediaURL(section: playbackSection, itemID: playableItemID)
            reconnectAttempt = 0
            reconnectFailed = false
            reconnectTask?.cancel()
            reconnectTask = nil
            sleepRemainingSeconds = appSettings.sleepTimerMinutes > 0 ? appSettings.sleepTimerMinutes * 60 : nil
            detectedChapters = []
            chapterCheckAttempts = 0
            upNextDismissed = false
            cancelUpNext()
            startPlayback(startSeconds: initialPositionSeconds)
            publishCompanionNowPlaying()
            if let loadEPG {
                epgPrograms = await loadEPG()
                epgNow = .now
                publishCompanionNowPlaying()
            }
            if allowsSeeking, let loadMediaInfo {
                let loaded = await loadMediaInfo()
                if !Task.isCancelled {
                    mediaInfo = loaded
                    publishCompanionNowPlaying()
                }
            }
        }
        .onChange(of: lanSync?.incomingCompanionCommand) { _, cmd in
            guard let cmd else { return }
            lanSync?.incomingCompanionCommand = nil
            handleCompanionCommand(cmd)
        }
        .onChange(of: isPaused) { _, _ in
            publishCompanionNowPlaying()
        }
        .task(id: infoOverlayVisible) {
            guard infoOverlayVisible, mediaInfo == nil, let loadMediaInfo else { return }
            isLoadingMediaInfo = true
            mediaInfo = await loadMediaInfo()
            isLoadingMediaInfo = false
        }
        .onChange(of: isAnySkipCardVisible, initial: true) { _, isVisible in
            skipCardVisible = isVisible
            if isVisible {
                controlsVisible = false
                focusedControl = nil
                if showingUpNextCard {
                    focusedUpNextPlayNow = true
                }
            }
        }
        .onChange(of: skipCardDismissToken) { _, _ in
            if showingUpNextCard {
                upNextDismissed = true
                cancelUpNext()
            }
            skipCardVisible = false
            revealControls(preferPlayPause: true)
        }
        .task(id: activeSkipCardKind) {
            guard let kind = activeSkipCardKind, appSettings.skipCardDismissSeconds > 0 else { return }
            try? await Task.sleep(for: .seconds(appSettings.skipCardDismissSeconds))
            guard !Task.isCancelled, activeSkipCardKind == kind else { return }
            if kind == "upnext", upNextCountdown == nil {
                upNextDismissed = true
                cancelUpNext()
            }
        }
        // Include nextEpisodeTitle so async queue loads (e.g. Continue Watching) refresh captured nextEpisodeTitle/onNext closures
        .task(id: "\(streamIdentity)-telemetry-\(nextEpisodeTitle ?? "")") {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                tick += 1
                samplePlaybackMetrics(persistProgress: tick % 10 == 0)
                if player.isPlaying {
                    if reconnectAttempt > 0 || reconnectFailed {
                        reconnectAttempt = 0
                        reconnectFailed = false
                        playbackMessage = nil
                    }
                } else if !isPaused, !isApplyingResume, pendingSeekTarget == nil, !reconnectFailed {
                    let isNaturalVODEnd = allowsSeeking && durationSeconds > 0 && currentSeconds + 20 >= durationSeconds
                    if player.state == .error || (player.state == .stopped && !isNaturalVODEnd && tick > 3) {
                        scheduleAutoReconnect()
                    }
                }
                if !didApplyPreferredTracks && player.isPlaying {
                    applyDefaultAspectAndTracksIfNeeded()
                }
                if player.hasVideoOut && (!didSyncVideoGeometry || player.videoSize != lastObservedVideoSize) {
                    syncVideoGeometry()
                    didSyncVideoGeometry = true
                    lastObservedVideoSize = player.videoSize
                }
                if let remaining = sleepRemainingSeconds {
                    if remaining <= 1 {
                        sleepRemainingSeconds = nil
                        player.stop()
                        onBack()
                        return
                    }
                    sleepRemainingSeconds = remaining - 1
                }
                if tick % 30 == 0 && !allowsSeeking {
                    epgNow = .now
                }
                if allowsSeeking && detectedChapters.isEmpty && chapterCheckAttempts < 5 && player.isPlaying {
                    refreshChaptersIfNeeded()
                }
                if allowsSeeking, !isPaused, !isApplyingResume, pendingSeekTarget == nil {
                    let isEnded = player.state == .stopping || (player.state == .stopped && durationSeconds > 0 && currentSeconds + 20 >= durationSeconds)
                    if isEnded {
                        if appSettings.sleepTimerMinutes < 0 {
                            player.stop()
                            onBack()
                            return
                        }
                        if appSettings.autoPlayNextEpisode, let onNext {
                            onNext()
                            return
                        }
                    }
                }
            }
        }
        .onChange(of: downloadManager.downloads.count) { _, _ in
            guard allowsSeeking, !effectivePlaybackURL.isFileURL else { return }
            if let readyLocal = downloadManager.localMediaURL(section: playbackSection, itemID: playableItemID) {
                localDownloadedURL = readyLocal
                // Seamlessly switch from online stream to the freshly downloaded local file at the exact playback position
                startPlayback(startSeconds: currentSeconds, silentReconnect: true)
            }
        }
        .onChange(of: showingAspectOptions) { _, _ in resetHUDAutoHideTimer() }
        .onChange(of: showingTrackOptions) { _, _ in resetHUDAutoHideTimer() }
        .onChange(of: showingChapterOptions) { _, _ in resetHUDAutoHideTimer() }
        .onChange(of: focusedDrawerChannelID) { _, newID in
            if controlsVisible, newID != nil {
                resetHUDAutoHideTimer()
            }
        }
        .onChange(of: infoOverlayVisible) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
                focusedInfoClose = true
            } else if controlsVisible {
                resetHUDAutoHideTimer()
                focusedControl = .mediaInfo
            }
        }
        .onDisappear {
            hudHideTask?.cancel()
            channelDrawerVisible = false
            infoOverlayVisible = false
            skipCardVisible = false
            cancelUpNext()
            player.audio?.isMuted = false
            if !isApplyingResume {
                samplePlaybackMetrics(forceReport: true)
            }
            isApplyingResume = false
            startupTask?.cancel()
            seekCommitTask?.cancel()
            seekRecoveryTask?.cancel()
            reconnectTask?.cancel()
            player.stop()
            player.drawable = nil
            lanSync?.publishedNowPlaying = nil
        }
    }

    private var tvPlayerOptionsSheet: some View {
        let sleepOptions = [0, 15, 30, 60, 90]
        let delayOptions = [-300, -200, -100, 0, 100, 200, 300]
        let subDelayOptions = [-500, -300, -200, -100, 0, 100, 200, 300, 500]
        let aspectOptions = ["default", "16:9", "crop16:9", "4:3", "21:9"]

        let currentSleepMinutes: Int = {
            guard let remaining = sleepRemainingSeconds, remaining > 0 else { return 0 }
            let mins = (remaining + 59) / 60
            return sleepOptions.min(by: { abs($0 - mins) < abs($1 - mins) }) ?? 0
        }()
        let sleepValueLabel = currentSleepMinutes == 0
            ? L10n.t("Off", language: lang)
            : "\(currentSleepMinutes)m"
        let delayValueLabel = activeAudioDelayMs == 0
            ? "0 ms"
            : "\(activeAudioDelayMs > 0 ? "+" : "")\(activeAudioDelayMs) ms"
        let subDelayValueLabel = activeSubtitleDelayMs == 0
            ? "0 ms"
            : "\(activeSubtitleDelayMs > 0 ? "+" : "")\(activeSubtitleDelayMs) ms"
        let aspectValueLabel: String = switch activeAspectRatio {
        case "default": L10n.t("Auto (Default)", language: lang)
        case "crop16:9": "Fill / Crop 16:9"
        default: activeAspectRatio
        }

        return VStack(spacing: 24) {
            Text(L10n.t("Player Options", language: lang))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            ScrollView(.vertical) {
            VStack(spacing: 16) {
                Button {
                    let idx = sleepOptions.firstIndex(of: currentSleepMinutes) ?? 0
                    let nextMins = sleepOptions[(idx + 1) % sleepOptions.count]
                    sleepRemainingSeconds = nextMins > 0 ? nextMins * 60 : nil
                } label: {
                    HStack {
                        Label(L10n.t("Sleep Timer", language: lang), systemImage: "moon.zzz.fill")
                        Spacer()
                        Text(sleepValueLabel)
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                Button {
                    let idx = delayOptions.firstIndex(of: activeAudioDelayMs) ?? 3
                    let nextDelay = delayOptions[(idx + 1) % delayOptions.count]
                    activeAudioDelayMs = nextDelay
                    player.currentAudioPlaybackDelay = nextDelay * 1000
                } label: {
                    HStack {
                        Label(L10n.t("Audio Delay", language: lang), systemImage: "speaker.wave.2.fill")
                        Spacer()
                        Text(delayValueLabel)
                            .monospacedDigit()
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                Button {
                    let idx = subDelayOptions.firstIndex(of: activeSubtitleDelayMs) ?? 4
                    let nextDelay = subDelayOptions[(idx + 1) % subDelayOptions.count]
                    activeSubtitleDelayMs = nextDelay
                    player.currentVideoSubTitleDelay = nextDelay * 1000
                } label: {
                    HStack {
                        Label(L10n.t("Subtitle Delay", language: lang), systemImage: "captions.bubble.fill")
                        Spacer()
                        Text(subDelayValueLabel)
                            .monospacedDigit()
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                Button {
                    let idx = aspectOptions.firstIndex(of: activeAspectRatio) ?? 0
                    let nextAspect = aspectOptions[(idx + 1) % aspectOptions.count]
                    activeAspectRatio = nextAspect
                    syncVideoGeometry()
                } label: {
                    HStack {
                        Label(L10n.t("Aspect Ratio", language: lang), systemImage: "aspectratio.fill")
                        Spacer()
                        Text(aspectValueLabel)
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                if allowsSeeking {
                    let speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                    Button {
                        let idx = speedOptions.firstIndex(where: { abs($0 - activePlaybackSpeed) < 0.02 }) ?? 2
                        let next = speedOptions[(idx + 1) % speedOptions.count]
                        activePlaybackSpeed = next
                        player.rate = Float(next)
                    } label: {
                        HStack {
                            Label(L10n.t("Playback Speed", language: lang), systemImage: "gauge.with.needle")
                            Spacer()
                            Text(String(format: "%.2g×", activePlaybackSpeed))
                                .monospacedDigit()
                                .foregroundStyle(.cyan)
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .frame(width: 640)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
                } else if let onRecallLastChannel {
                    Button {
                        showingAspectOptions = false
                        onRecallLastChannel()
                    } label: {
                        HStack {
                            Label(L10n.t("Last Channel Recall", language: lang), systemImage: "arrow.uturn.backward.circle")
                            Spacer()
                            Text(L10n.t("Switch", language: lang))
                                .foregroundStyle(.cyan)
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .frame(width: 640)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
                }

                Button {
                    showDiagnosticsHUD.toggle()
                } label: {
                    HStack {
                        Label(L10n.t("Stream Diagnostics", language: lang), systemImage: "waveform.path.ecg")
                        Spacer()
                        Text(L10n.t(showDiagnosticsHUD ? "On" : "Off", language: lang))
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                Button {
                    let boostOptions = [100, 125, 150, 175, 200]
                    let idx = boostOptions.firstIndex(of: activeAudioBoostPercent) ?? 0
                    let next = boostOptions[(idx + 1) % boostOptions.count]
                    activeAudioBoostPercent = next
                    player.audio?.volume = Int32(next)
                } label: {
                    HStack {
                        Label(L10n.t("Audio Boost", language: lang), systemImage: "speaker.wave.3.fill")
                        Spacer()
                        Text("\(activeAudioBoostPercent)%")
                            .monospacedDigit()
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                if !allowsSeeking {
                    Button {
                        let modes = ["auto", "on", "off"]
                        let idx = modes.firstIndex(of: activeDeinterlaceMode) ?? 0
                        activeDeinterlaceMode = modes[(idx + 1) % modes.count]
                        var rt = appSettings
                        rt.deinterlaceMode = activeDeinterlaceMode
                        OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: rt, isLive: true)
                    } label: {
                        HStack {
                            Label(L10n.t("Deinterlace", language: lang), systemImage: "lines.measurement.horizontal")
                            Spacer()
                            Text(L10n.t(activeDeinterlaceMode == "on" ? "On (Yadif 2x)" : (activeDeinterlaceMode == "off" ? "Off" : "Auto"), language: lang))
                                .foregroundStyle(.cyan)
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .frame(width: 640)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
                }

                Button {
                    forceSoftwareDecoder.toggle()
                    showingAspectOptions = false
                    startPlayback(
                        startSeconds: allowsSeeking ? currentSeconds : 0,
                        forceFreshLive: !allowsSeeking
                    )
                } label: {
                    HStack {
                        Label(L10n.t("Decoder Mode", language: lang), systemImage: "cpu")
                        Spacer()
                        Text(L10n.t(forceSoftwareDecoder ? "Software" : "Hardware", language: lang))
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                Button {
                    showingAspectOptions = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showExternalSubtitlesSheet = true
                    }
                } label: {
                    HStack {
                        Label(L10n.t("External Subtitles", language: lang), systemImage: "captions.bubble")
                        Spacer()
                        Text(L10n.t("Search", language: lang))
                            .foregroundStyle(.cyan)
                    }
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .frame(width: 640)
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))

                if siblingVariants.count > 1, let resolveVariantURL {
                    let currentID = activeVariantItemID ?? playableItemID
                    let currentLabel = activeVariantLabel
                        ?? siblingVariants.first(where: { $0.item.id == currentID })?.qualityLabel
                        ?? "Auto"
                    Button {
                        let idx = siblingVariants.firstIndex(where: { $0.item.id == currentID }) ?? 0
                        let next = siblingVariants[(idx + 1) % siblingVariants.count]
                        if let nextURL = resolveVariantURL(next.item) {
                            activeVariantItemID = next.item.id
                            activeVariantOverrideURL = nextURL
                            activeVariantLabel = next.qualityLabel
                            failedVariantIDs = []
                            showingAspectOptions = false
                            startPlayback(
                                startSeconds: allowsSeeking ? currentSeconds : 0,
                                forceFreshLive: !allowsSeeking
                            )
                        }
                    } label: {
                        HStack {
                            Label(L10n.t("Source / Quality", language: lang), systemImage: "sparkles.tv")
                            Spacer()
                            Text("\(currentLabel) (\(siblingVariants.count))")
                                .foregroundStyle(.cyan)
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .frame(width: 640)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
                }

                if lowDataActive {
                    let qualityLabel = forceFullQuality
                        ? L10n.t("Full Quality", language: lang)
                        : (lowDataQualityLabel.map { L10n.format("Low Data · Playing {1}", $0, language: lang) } ?? L10n.t("Low Data Mode", language: lang))
                    Button {
                        forceFullQuality.toggle()
                        showingAspectOptions = false
                        startPlayback(
                            startSeconds: allowsSeeking ? currentSeconds : 0,
                            forceFreshLive: !allowsSeeking
                        )
                    } label: {
                        HStack {
                            Label(L10n.t("Stream Quality", language: lang), systemImage: "leaf.fill")
                            Spacer()
                            Text(qualityLabel)
                                .foregroundStyle(forceFullQuality ? .cyan : .green)
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .frame(width: 640)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 18))
                }
            }
            .padding(.vertical, 8)
            }
            .frame(maxHeight: 620)

            Button(L10n.t("Done", language: lang)) {
                showingAspectOptions = false
            }
            .font(.system(size: 25, weight: .bold, design: .rounded))
            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 16, horizontalPadding: 42, verticalPadding: 14))
        }
        .padding(44)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 0.07, green: 0.09, blue: 0.14).opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(.white.opacity(0.14), lineWidth: 1.5)
                )
        )
    }

    private func bottomQueueShelf(onSelect: @escaping (StreamItem) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label(drawerTitle, systemImage: drawerIcon)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text("\(drawerItems.count)")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.56))
                Spacer()
            }
            .padding(.horizontal, 74)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 20) {
                        ForEach(Array(drawerItems.enumerated()), id: \.element.id) { index, entry in
                            let isCurrent = entry.id == currentDrawerItemID
                            let isCardFocused = focusedDrawerChannelID == entry.id
                            let number = isSeriesPlayback ? (entry.episodeNumber ?? (index + 1)) : (index + 1)
                            let label = isSeriesPlayback ? entry.episodeTitle(fallbackNumber: number) : entry.name

                            Button {
                                focusedDrawerChannelID = nil
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    channelDrawerVisible = false
                                }
                                onSelect(entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ZStack(alignment: .topLeading) {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [Color(red: 0.12, green: 0.15, blue: 0.22), Color(red: 0.06, green: 0.08, blue: 0.13)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )

                                        if let artwork = entry.artwork {
                                            AsyncImage(url: artwork) { image in
                                                if isSeriesPlayback {
                                                    image.resizable().scaledToFill()
                                                } else {
                                                    image.resizable().scaledToFit().padding(18)
                                                }
                                            } placeholder: {
                                                Image(systemName: isSeriesPlayback ? "film" : "tv")
                                                    .font(.system(size: 28, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.32))
                                            }
                                            .frame(width: 252, height: 142)
                                            .clipped()
                                        } else {
                                            Image(systemName: isSeriesPlayback ? "film" : "tv")
                                                .font(.system(size: 28, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.32))
                                                .frame(width: 252, height: 142)
                                        }

                                        HStack(spacing: 6) {
                                            Text(isSeriesPlayback ? String(format: "E%02d", number) : String(format: "%02d", number))
                                                .font(.system(size: 14, weight: .heavy, design: .rounded))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                                            if isCurrent {
                                                HStack(spacing: 5) {
                                                    Circle()
                                                        .fill(isSeriesPlayback ? Color.white : accentRed)
                                                        .frame(width: 7, height: 7)
                                                    Text(L10n.t(isSeriesPlayback ? "PLAYING" : "LIVE", language: lang))
                                                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                                                        .foregroundStyle(.white)
                                                }
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background((isSeriesPlayback ? accentRed : Color.black.opacity(0.78)), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            }
                                        }
                                        .padding(9)
                                    }
                                    .frame(width: 252, height: 142)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .stroke(
                                                isCardFocused ? Color.white : (isCurrent ? accentRed.opacity(0.9) : Color.white.opacity(0.14)),
                                                lineWidth: isCardFocused ? 3.5 : (isCurrent ? 2 : 1)
                                            )
                                    )

                                    Text(label)
                                        .font(.system(size: 18, weight: isCardFocused || isCurrent ? .bold : .medium))
                                        .foregroundStyle(isCardFocused ? .white : .white.opacity(0.86))
                                        .lineLimit(1)
                                        .frame(width: 252, alignment: .leading)
                                }
                                .scaleEffect(isCardFocused ? 1.06 : 1.0)
                                .animation(.easeOut(duration: 0.12), value: isCardFocused)
                            }
                            .buttonStyle(TileButtonStyle())
                            .focusEffectDisabled()
                            .focused($focusedDrawerChannelID, equals: entry.id)
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 74)
                    .padding(.vertical, 10)
                }
                .frame(height: 196)
                .onAppear {
                    if let targetID = currentDrawerItemID ?? drawerItems.first?.id {
                        proxy.scrollTo(targetID, anchor: .center)
                    }
                }
                .onChange(of: currentDrawerItemID) { _, newID in
                    if let newID {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
            .onMoveCommand { direction in
                if direction == .up {
                    focusedDrawerChannelID = nil
                    focusedControl = .playPause
                    resetHUDAutoHideTimer()
                }
            }
        }
        .frame(height: 254, alignment: .top)
        .padding(.bottom, 16)
    }

    private var scrubberBar: some View {
        let isScrubberFocused = focusedControl == .scrubber
        let showTooltip = allowsSeeking && durationSeconds > 0 && (isScrubberFocused || pendingSeekTarget != nil)
        let barColor: Color = if allowsSeeking {
            accentRed
        } else {
            isBehindLive ? .orange : accentRed
        }
        let activeChapterName: String? = detectedChapters.first {
            currentSeconds >= $0.startSeconds && currentSeconds < $0.endSeconds
        }?.name.trimmingCharacters(in: .whitespacesAndNewlines)

        return GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let knobX = min(max(width * progressFraction, 12), max(width - 12, 12))
            let tooltipX = min(max(knobX, 135), max(width - 135, 135))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.30))
                    .frame(height: isScrubberFocused ? 10 : 6)

                Capsule()
                    .fill(barColor)
                    .frame(width: max(knobX, 6), height: isScrubberFocused ? 10 : 6)

                if allowsSeeking && durationSeconds > 0 {
                    ForEach(detectedChapters, id: \.startSeconds) { chapter in
                        if chapter.startSeconds > 0 && chapter.startSeconds < durationSeconds {
                            let markX = width * (chapter.startSeconds / durationSeconds)
                            Rectangle()
                                .fill(.black.opacity(0.75))
                                .frame(width: 3, height: isScrubberFocused ? 10 : 6)
                                .position(x: markX, y: geo.size.height / 2)
                        }
                    }
                }

                Circle()
                    .fill(isScrubberFocused ? Color.white : barColor)
                    .frame(width: isScrubberFocused ? 28 : 18, height: isScrubberFocused ? 28 : 18)
                    .overlay(
                        Circle()
                            .stroke(barColor, lineWidth: isScrubberFocused ? 4 : 0)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
                    .position(x: knobX, y: geo.size.height / 2)

                if showTooltip {
                    let deltaSec = scrubOriginSeconds.map { currentSeconds - $0 }
                    VStack(spacing: 2) {
                        HStack(spacing: 8) {
                            Text(Self.formatClock(currentSeconds))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                            if let deltaSec, abs(deltaSec) >= 1 {
                                Text("\(deltaSec >= 0 ? "+" : "-")\(Self.formatClock(abs(deltaSec)))")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(accentRed)
                            }
                        }
                        if let activeChapterName, !activeChapterName.isEmpty {
                            Text(activeChapterName)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.80))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(.white.opacity(0.18), lineWidth: 1)
                    )
                    .position(x: tooltipX, y: -26)
                }
            }
            .animation(.easeOut(duration: 0.12), value: isScrubberFocused)
        }
        .frame(height: 30)
        .background(
            TVScrubberPanBridge(
                isEnabled: isScrubberFocused && allowsSeeking && durationSeconds > 0,
                onPanBegan: {
                    isPanScrubbing = true
                    lastPanScrubTime = .now
                    if scrubOriginSeconds == nil {
                        scrubOriginSeconds = pendingSeekTarget ?? currentSeconds
                    }
                    seekCommitTask?.cancel()
                    hudHideTask?.cancel()
                },
                onPanDelta: { dx, vx in
                    let delta = ScrubCalculator.panDeltaSeconds(
                        deltaX: dx,
                        velocityX: vx,
                        durationSeconds: durationSeconds
                    )
                    scrubPreview(by: delta, commitDelayMs: nil)
                },
                onPanEnded: {
                    isPanScrubbing = false
                    lastPanScrubTime = .now
                    if pendingSeekTarget != nil {
                        scrubPreview(by: 0, commitDelayMs: 160)
                    } else {
                        resetHUDAutoHideTimer()
                    }
                }
            )
            .allowsHitTesting(false)
        )
        .focusable(allowsSeeking && durationSeconds > 0)
        .focusEffectDisabled()
        .focused($focusedControl, equals: .scrubber)
        .onTapGesture {
            if pendingSeekTarget != nil {
                seekCommitTask?.cancel()
                commitPendingSeek()
            } else {
                togglePlayPause()
            }
        }
        .onMoveCommand { direction in
            guard focusedControl == .scrubber else { return }
            switch direction {
            case .left:
                handleDiscreteScrub(direction: -1)
            case .right:
                handleDiscreteScrub(direction: 1)
            case .down:
                focusedControl = .playPause
            default:
                break
            }
        }
    }
}


#Preview {
    ContentView()
}
